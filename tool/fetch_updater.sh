#!/usr/bin/env bash
# cspell:words updater_revision
#
# Fetches the updater source at the revision pinned in selfhost/compatibility.yaml
# (`shorebird.updater_revision`) from https://github.com/mml555/updater and prints
# the checkout's path on stdout (everything else goes to stderr).
#
#   tool/fetch_updater.sh [--patch-test-hooks] [dest]
#
# dest defaults to ${SHOREBIRD_UPDATER_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/shorebird-selfhost/updater}/<12-hex pin>.
# An existing checkout at the pin is reused. The pin is 12 hex characters and git
# cannot fetch a short SHA, so the full SHA is looked up through the GitHub API
# first (set GITHUB_TOKEN or GH_TOKEN to avoid the anonymous rate limit); when
# that is not possible the route-b* branches are fetched without blobs instead.
#
# --patch-test-hooks applies tool/updater_test_hooks.patch: the one fork-local
# edit the Dart-to-Rust seam test needs in library_test_hooks, which is not in
# mml555/updater. Already applied is fine.
#
# Exit: 0 checked out at the pin, 1 fetch or verification failed, 2 usage or the
# pin could not be read.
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
if [ -z "$dest" ]; then
  dest=${SHOREBIRD_UPDATER_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/shorebird-selfhost/updater}/$pin
fi

at_pin() { [ -d "$dest/.git" ] && [[ "$(git -C "$dest" rev-parse HEAD 2>/dev/null)" == "$pin"* ]]; }

if ! at_pin; then
  rm -rf "$dest"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "$repo_url"
  token=${GITHUB_TOKEN:-${GH_TOKEN:-}}
  full=
  if [ -z "${FETCH_UPDATER_NO_API:-}" ] && command -v curl >/dev/null 2>&1; then
    full=$(curl -fsS ${token:+-H "Authorization: Bearer $token"} -H 'Accept: application/vnd.github.sha' \
      "https://api.github.com/repos/$api_repo/commits/$pin" 2>/dev/null || true)
  fi
  if [[ "$full" =~ ^[0-9a-f]{40}$ ]]; then
    git -C "$dest" fetch -q --depth 1 origin "$full" >&2
    git -C "$dest" checkout -q --detach FETCH_HEAD >&2
  else
    echo "fetch_updater: GitHub API lookup unavailable, fetching route-b* branches without blobs" >&2
    git -C "$dest" fetch -q --filter=blob:none --no-tags origin '+refs/heads/route-b*:refs/remotes/origin/route-b*' >&2
    git -C "$dest" checkout -q --detach "$pin" >&2
  fi
  if ! at_pin; then
    echo "fetch_updater: $dest is at $(git -C "$dest" rev-parse HEAD 2>/dev/null || echo nothing), not the pin $pin" >&2
    exit 1
  fi
fi

if [ "$patch_hooks" = 1 ]; then
  patch_file=$root/tool/updater_test_hooks.patch
  if git -C "$dest" apply --check -R "$patch_file" >/dev/null 2>&1; then
    :  # already applied
  else
    git -C "$dest" apply "$patch_file" >&2 || {
      echo "fetch_updater: tool/updater_test_hooks.patch does not apply to $pin" >&2; exit 1; }
  fi
fi

echo "$dest"
