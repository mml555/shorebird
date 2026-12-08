#!/usr/bin/env bash
# cspell:words updater_revision
#
# Fetches the updater source at the revision pinned in selfhost/compatibility.yaml
# (`shorebird.updater_revision`) from https://github.com/mml555/updater and prints
# the checkout's path on stdout (everything else goes to stderr).
#
#   tool/fetch_updater.sh [--patch-test-hooks] [dest]
#
# dest defaults to ${SHOREBIRD_UPDATER_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/shorebird-selfhost/updater}/<12-hex pin>,
# or <pin>-test-hooks with --patch-test-hooks, so the patched tree never stands in
# for the pin. A checkout already at the pin is reused. A new one is fetched into
# a temporary sibling directory and moved into place in one rename, so jobs that
# share the cache never see each other's half-finished tree. An explicit dest
# that exists and is not at the pin is refused rather than deleted.
#
# The pin is 12 hex characters and git cannot fetch a short SHA, so the full SHA
# is looked up through the GitHub API first (set GITHUB_TOKEN or GH_TOKEN to
# avoid the anonymous rate limit); when that is not possible the route-b*
# branches are fetched without blobs instead.
#
# --patch-test-hooks applies tool/updater_test_hooks.patch: the one fork-local
# edit the Dart-to-Rust seam test needs in library_test_hooks, which is not in
# mml555/updater.
#
# Exit: 0 checked out at the pin, 1 fetch or verification failed, 2 usage, the
# pin could not be read, or dest is in the way.
set -euo pipefail

repo_url=${UPDATER_REPO_URL:-https://github.com/mml555/updater.git}
api_repo=${UPDATER_API_REPO:-mml555/updater}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

patch_hooks=0
dest=
for a in "$@"; do
  case "$a" in
    --patch-test-hooks) patch_hooks=1 ;;
    -*) echo "fetch_updater: unknown option $a" >&2; exit 2 ;;
    *) dest=$a ;;
  esac
done

pin=$(awk '/^shorebird:/{on=1;next} /^[A-Za-z_]+:/{on=0} on && /^  updater_revision:/ && !got{print $2; got=1}' \
  "$root/selfhost/compatibility.yaml" | tr -d "\"'")
if ! [[ "$pin" =~ ^[0-9a-f]{12}$ ]]; then
  echo "fetch_updater: no 12-hex shorebird.updater_revision in selfhost/compatibility.yaml (got '${pin}')" >&2
  exit 2
fi
default_dest=0
if [ -z "$dest" ]; then
  default_dest=1
  dest=${SHOREBIRD_UPDATER_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/shorebird-selfhost/updater}/$pin
  [ "$patch_hooks" = 1 ] && dest=$dest-test-hooks
fi
patch_file=$root/tool/updater_test_hooks.patch

# At the pin, and for --patch-test-hooks with the patch applied; a tree that is
# neither is not reused.
ready() {
  local d=$1
  [ -d "$d/.git" ] && [[ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" == "$pin"* ]] || return 1
  if [ "$patch_hooks" = 1 ]; then
    git -C "$d" apply --check -R "$patch_file" >/dev/null 2>&1
  else
    [ -z "$(git -C "$d" status --porcelain 2>/dev/null)" ]
  fi
}

if ! ready "$dest"; then
  if [ -e "$dest" ] && [ "$default_dest" = 0 ]; then
    echo "fetch_updater: $dest exists and is not the updater at $pin; remove it or name another directory" >&2
    exit 2
  fi
  mkdir -p "$(dirname "$dest")"
  tmp=$(mktemp -d "$dest.tmp.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  git -C "$tmp" init -q
  git -C "$tmp" remote add origin "$repo_url"
  token=${GITHUB_TOKEN:-${GH_TOKEN:-}}
  full=
  if [ -z "${FETCH_UPDATER_NO_API:-}" ] && command -v curl >/dev/null 2>&1; then
    full=$(curl -fsS ${token:+-H "Authorization: Bearer $token"} -H 'Accept: application/vnd.github.sha' \
      "https://api.github.com/repos/$api_repo/commits/$pin" 2>"$tmp.curl.err") || {
      echo "fetch_updater: GitHub API lookup failed: $(head -c 300 "$tmp.curl.err")" >&2; full=; }
    rm -f "$tmp.curl.err"
  fi
  if [[ "$full" =~ ^[0-9a-f]{40}$ ]]; then
    git -C "$tmp" fetch -q --depth 1 origin "$full" >&2
    git -C "$tmp" checkout -q --detach FETCH_HEAD >&2
  else
    echo "fetch_updater: fetching route-b* branches without blobs to find $pin" >&2
    git -C "$tmp" fetch -q --filter=blob:none --no-tags origin '+refs/heads/route-b*:refs/remotes/origin/route-b*' >&2
    git -C "$tmp" checkout -q --detach "$pin" >&2
  fi
  if [ "$patch_hooks" = 1 ]; then
    git -C "$tmp" apply "$patch_file" >&2 || {
      echo "fetch_updater: tool/updater_test_hooks.patch does not apply to $pin" >&2; exit 1; }
  fi
  if ! ready "$tmp"; then
    echo "fetch_updater: fetched $(git -C "$tmp" rev-parse HEAD 2>/dev/null || echo nothing), not the pin $pin" >&2
    exit 1
  fi
  # Only a cache entry that is not ready is replaced; an explicit dest got here
  # only if it does not exist.
  if ! ready "$dest"; then
    [ "$default_dest" = 1 ] && [ -e "$dest" ] && rm -rf "$dest"
    # One rename. GNU mv -T fails rather than moving into a directory another
    # job created meanwhile (then that job's copy is kept); BSD mv has no -T.
    if mv --version >/dev/null 2>&1; then
      mv -T "$tmp" "$dest" 2>/dev/null || true
    elif [ ! -e "$dest" ]; then
      mv "$tmp" "$dest"
    fi
    ready "$dest" || { echo "fetch_updater: could not move the checkout to $dest" >&2; exit 1; }
  fi
fi

echo "$dest"
