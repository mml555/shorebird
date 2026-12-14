#!/usr/bin/env bash
# cspell:words armv realpath
# bootstrap_selfhost.sh -- THE supported way to stand up this stack from durable
# sources on a machine that has never seen it.
#
# It CONSTRUCTS state rather than assuming it. Nothing here refers to the
# qualification machine, and every byte it places comes from one of exactly
# three places, named in the output as it goes:
#
#   a durable git remote            the CLI repo, and the Flutter selector
#   the recorded cell distribution  the 30 member bytes (SUPPORTED_STATE.yaml
#                                   names the release and its digests)
#   the operator                    Xcode / Android SDK / Docker, listed by
#                                   PREREQ lines rather than assumed
#
#   bootstrap_selfhost.sh --root DIR [--ref TAG|REV] [--repo URL] [--start-mirror]
#                         [--android-debug-profile]
#
# --android-debug-profile also fetches what Android DEBUG and PROFILE builds need
# (`flutter build apk --debug|--profile`, `flutter run`): the Maven modules
# io/flutter/{flutter_embedding,arm64_v8a,armeabi_v7a,x86_64}_{debug,profile} (24
# files) and this cell's own android-{arm,arm64,x64}[-profile] engine zips (15
# files, including the profile gen_snapshot), about 1.6 GB in all. They are not in the
# default download (release builds do not need them): the cell release carries them
# only inside the full overlay, 3.3 GB in two parts, which this flag downloads,
# checks against PARTS.sha256 and reads without unpacking the rest. Each file is
# checked against files.sha256; then the version inside each .pom and
# .maven-metadata.xml is set to the cell address (the release ships them stamped
# with the engine build hash, which Gradle refuses). Needs about 5 GB of free disk
# at its peak (the parts, 3.3 GB, plus the files before they are placed); the parts
# stay in cell-dist/full-overlay-<cell> (delete that folder after a successful run).
# files.sha256 and PARTS.sha256 are checked against files_sha256 and parts_sha256 in
# the record; a tag whose record has no such keys falls back to the release's own
# copies, with a warning.
#
# --start-mirror starts the artifact mirror (selfhost/cdn, Docker) over the
# hydrated overlay on http://127.0.0.1:8085 and bootstraps the CLI through it.
# Without it, start the mirror yourself and set SHOREBIRD_ARTIFACT_ORIGIN; with
# neither, the CLI step only checks the Flutter clone.
#
# --ref should be an annotated selfhost-v* tag (immutable INTENT -- a tag can be
# force-moved, so the real guarantees are the digests committed in the record).
# It defaults to the newest one
# the remote advertises, because "clone the repo" lands on a branch that is not
# the supported stack.
set -uo pipefail
# Linux has sha256sum, and often no shasum (it ships with perl, which a minimal
# image lacks). Every call here is `shasum -a 256 [-c] ...`.
command -v shasum >/dev/null 2>&1 || shasum() { [[ "${1:-}" == -a ]] && shift 2; sha256sum "$@"; }
ROOT=""; REF=""; REPO_URL=https://github.com/mml555/shorebird.git; START_MIRROR=0; DEBUG_PROFILE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:?}"; shift 2 ;;
    --ref) REF="${2:?}"; shift 2 ;;
    --repo) REPO_URL="${2:?}"; shift 2 ;;
    --start-mirror) START_MIRROR=1; shift ;;
    --android-debug-profile) DEBUG_PROFILE=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ -n "$ROOT" ]] || { echo "usage: bootstrap_selfhost.sh --root DIR [--ref TAG] [--start-mirror] [--android-debug-profile]" >&2; exit 2; }
fail=0
ok()   { printf '  \033[32mPASS\033[0m  %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; fail=$((fail+1)); }
note() { printf '\n\033[1m== %s\033[0m\n' "$1"; }
prereq(){ printf '  \033[36mPREREQ\033[0m %s\n' "$1"; }
rec()  { sed -nE "s/^[[:space:]]*$1:[[:space:]]*([^[:space:]#]+).*/\\1/p" "$STATE" | head -1; }

mkdir -p "$ROOT"; ROOT=$(cd "$ROOT" && pwd)
CLONE="$ROOT/shorebird"
RUNTIME="$ROOT/runtime"
DIST="$ROOT/cell-dist"
# THE OVERLAY GOES WHERE BOTH CONSUMERS LOOK. verify_supported_state.sh reads
# cell members from <clone>/selfhost/cdn/overlay, and
# selfhost/cdn/docker-compose.cdn.yaml mounts ./overlay from that same
# directory. A first version of this script hydrated to $ROOT/overlay instead,
# and the cleanroom run failed on "no published compiler archive" -- correctly,
# because the bytes were somewhere neither consumer looks.
OVERLAY="$CLONE/selfhost/cdn/overlay"

note "1 - the distribution ref (annotated tag, immutable intent)"
if [[ -z "$REF" ]]; then
  REF=$(git ls-remote --tags "$REPO_URL" 'selfhost-v*' 2>/dev/null \
        | sed 's|.*refs/tags/||' | grep -v '\^{}' | sort -V | tail -1)
  [[ -n "$REF" ]] && echo "    newest selfhost-v* tag on the remote: $REF" \
                  || bad "the remote advertises no selfhost-v* tag"
fi
echo "    using ref: ${REF:-<none>}"
[[ -n "$REF" ]] || { echo; echo "  BOOTSTRAP FAILED: no ref to start from"; exit 1; }

note "2 - clone the repository at that ref"
if [[ ! -d "$CLONE/.git" ]]; then
  git clone --quiet "$REPO_URL" "$CLONE" || bad "clone failed"
fi
git -C "$CLONE" fetch --quiet --tags origin 2>/dev/null
git -C "$CLONE" checkout --quiet --detach "$REF" 2>/dev/null \
  && ok "checked out $REF ($(git -C "$CLONE" rev-parse --short HEAD))" \
  || bad "could not check out $REF"
STATE="$CLONE/selfhost/engine/route_b/SUPPORTED_STATE.yaml"
[[ -f "$STATE" ]] && ok "the supported-state record is present at that ref" \
                  || { bad "no record at $REF"; echo; echo "  BOOTSTRAP FAILED"; exit 1; }

note "3 - read the identities the record names"
CLI_REV=$(rec cli_revision); SELECTOR=$(rec flutter_selector); CELL=$(rec cell_address)
BUNDLE_SHA=$(rec bundle_sha256); DIST_TAG=$(rec tag); EXTRAS_SHA=$(rec host_extras_sha256)
printf '    %-22s %s\n' cli_revision "$CLI_REV" flutter_selector "$SELECTOR" \
                        cell_address "$CELL" cell_distribution "$DIST_TAG"
for v in CLI_REV SELECTOR CELL BUNDLE_SHA DIST_TAG; do
  [[ -n "${!v}" ]] || bad "the record does not name $v"
done

note "4 - create the runtime CLI checkout at cli_revision"
if [[ ! -d "$RUNTIME/.git" ]]; then
  # The clone's HEAD is detached at the tag, so a plain clone prints git's
  # detached-HEAD advice into step 4 even with --quiet.
  git -c advice.detachedHead=false clone --quiet "$CLONE" "$RUNTIME" || bad "runtime clone failed"
fi
git -C "$RUNTIME" fetch --quiet origin 2>/dev/null
git -C "$RUNTIME" checkout --quiet --detach "$CLI_REV" 2>/dev/null \
  && ok "runtime checkout at $CLI_REV" || bad "could not check out $CLI_REV"
[[ -z "$(git -C "$RUNTIME" status --porcelain 2>/dev/null)" ]] \
  && ok "runtime checkout is clean" || bad "runtime checkout is dirty"

note "5 - hydrate the cell from the RECORDED durable distribution"
BASEURL="https://github.com/mml555/shorebird/releases/download/$DIST_TAG"
mkdir -p "$DIST"
# host-extras is not part of the address, but a Linux machine needs it: it holds
# dart-sdk-linux-x64.zip, which the CLI downloads before anything else.
EXTRAS=""
[[ -n "$EXTRAS_SHA" ]] && EXTRAS="host-extras-$CELL.tar"
for f in "cell-$CELL.tar" cell_manifest.v2 LAYOUT.txt MANIFEST.sha256 CELL.txt $EXTRAS; do
  [[ -s "$DIST/$f" ]] && continue
  echo "    downloading $f"
  curl -fsSL "$BASEURL/$f" -o "$DIST/$f.part" && mv "$DIST/$f.part" "$DIST/$f" \
    || bad "could not download $f from $BASEURL"
done
GOT=$(shasum -a 256 "$DIST/cell-$CELL.tar" 2>/dev/null | cut -d' ' -f1)
[[ "$GOT" == "$BUNDLE_SHA" ]] && ok "the bundle matches the digest committed in the record" \
                              || bad "bundle digest $GOT != recorded $BUNDLE_SHA"
EXTRAS_ARG=()
# A tag from before host extras could be placed: its hydrate script rejects the
# option, and its other scripts do not run on Linux. Say so instead of failing
# inside the hydrate log.
if [[ -n "$EXTRAS" ]] && ! grep -q -- '--host-extras' "$CLONE/selfhost/scripts/sd1_hydrate_cell.sh"; then
  bad "$REF predates host-extras support (selfhost-v1.2.1); pass --ref with a newer selfhost-v* tag"
  EXTRAS=""
fi
if [[ -n "$EXTRAS" ]]; then
  GOT=$(shasum -a 256 "$DIST/$EXTRAS" 2>/dev/null | cut -d' ' -f1)
  if [[ "$GOT" == "$EXTRAS_SHA" ]]; then
    ok "the host extras match the digest committed in the record"
    EXTRAS_ARG=(--host-extras "$DIST/$EXTRAS")
  else
    bad "host extras digest $GOT != recorded $EXTRAS_SHA"
  fi
fi
if bash "$CLONE/selfhost/scripts/sd1_hydrate_cell.sh" --dist "$DIST" --overlay "$OVERLAY" \
     --cell "$CELL" ${EXTRAS_ARG[@]+"${EXTRAS_ARG[@]}"} > "$ROOT/hydrate.log" 2>&1; then
  ok "cell hydrated and verified 30/30 into $OVERLAY"
else
  bad "hydration failed — see $ROOT/hydrate.log"
fi

if [[ $DEBUG_PROFILE -eq 1 ]]; then
  note "5b - the Android debug and profile Maven modules and engine zips (--android-debug-profile)"
  # Only the full overlay carries them. Names come from files.sha256, so nothing
  # outside the published list can be placed. Everything for this step lives in a
  # folder named by the cell, so a later run with another --ref never reuses it.
  FULL="$DIST/full-overlay-$CELL"
  mkdir -p "$FULL"
  # Where the digests of the two lists come from: the record at the checked-out
  # tag, like the cell tar's. A tag from before the record named them falls back
  # to the release's own copies, which are only checked against each other.
  FILES_SHA=$(rec files_sha256); PARTS_SHA=$(rec parts_sha256)
  [[ -n "$FILES_SHA" ]] || echo "    WARNING: $REF's record names no files_sha256; using the release's own files.sha256, which nothing here can vouch for"
  [[ -n "$PARTS_SHA" ]] || echo "    WARNING: $REF's record names no parts_sha256; using the release's own PARTS.sha256, which nothing here can vouch for"
  dp_get() {  # dp_get NAME [curl-progress-flag]: download into $FULL unless present
    [[ -s "$FULL/$1" ]] && return 0
    echo "    downloading $1"
    # A .part left by a run killed after its last byte would make curl's resume
    # fail (416): move it on when it is as long as the published file.
    local want have
    want=$(curl -sIL "$BASEURL/$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:"{n=$2} END{print n}')
    have=$(wc -c < "$FULL/$1.part" 2>/dev/null | tr -d ' ')
    if [[ -f "$FULL/$1.part" && "${want:-0}" -gt 0 && "${have:-0}" -eq "$want" ]]; then mv "$FULL/$1.part" "$FULL/$1"; return 0; fi
    curl -fL ${2:--sS} --retry 3 -C - "$BASEURL/$1" -o "$FULL/$1.part" && mv "$FULL/$1.part" "$FULL/$1"
  }
  dp_digest_ok() {  # dp_digest_ok FILE WANTED: no digest recorded means nothing to compare
    [[ -z "$2" ]] && return 0
    [[ "$(shasum -a 256 "$FULL/$1" 2>/dev/null | cut -d' ' -f1)" == "$2" ]]
  }
  DP_READY=1
  for f in files.sha256 PARTS.sha256; do
    want=$FILES_SHA; [[ "$f" == PARTS.sha256 ]] && want=$PARTS_SHA
    # A cached copy that fails its digest is deleted and fetched once more.
    dp_get "$f" && ! dp_digest_ok "$f" "$want" && { echo "    $f in $FULL does not match the record; fetching it again"; rm -f "$FULL/$f"; }
    dp_get "$f" || { bad "could not download $f from $BASEURL"; DP_READY=0; continue; }
    dp_digest_ok "$f" "$want" || { bad "$f does not match the digest in the record at $REF"; DP_READY=0; }
  done
  DP_LIST="$FULL/names"; DP_SUMS="$FULL/sums"; DP_N=0
  if [[ $DP_READY -eq 1 ]]; then
    # Maven modules, and this cell's Android engine zips. [^[:space:]]+ and the
    # fixed first path part keep the name inside the overlay; '..' is refused below.
    sed -nE -e 's#^[0-9a-f]{64}[[:space:]]+(download\.flutter\.io/io/flutter/[^/]+_(debug|profile)/[^[:space:]]+)$#\1#p' \
            -e 's#^[0-9a-f]{64}[[:space:]]+(flutter_infra_release/flutter/[0-9a-f]{40}/android-(arm|arm64|x64)(-profile)?/(artifacts|symbols|linux-x64)\.zip)$#\1#p' \
      "$FULL/files.sha256" > "$DP_LIST"
    if grep -qE '(^/|(^|/)\.\.(/|$))' "$DP_LIST"; then
      bad "files.sha256 names a path outside the overlay"; DP_READY=0
    fi
    # The sums for exactly those names.
    awk 'NR==FNR{n[$0]=1;next} ($2 in n)' "$DP_LIST" "$FULL/files.sha256" > "$DP_SUMS"
    DP_N=$(wc -l < "$DP_LIST" | tr -d ' ')
    [[ "$DP_N" -gt 0 && "$(wc -l < "$DP_SUMS" | tr -d ' ')" -eq "$DP_N" ]] \
      || { bad "files.sha256 lists no Android debug/profile files, or lists one twice"; DP_READY=0; }
  fi
  # The release publishes the 24 Maven .pom and .maven-metadata.xml files as the
  # engine build wrote them: they name the engine's own build hash, not the cell
  # address the files sit under. Gradle refuses that ("inconsistent module
  # metadata found"), so after the check against files.sha256 every
  # `1.0.0-<40 hex>` token in those two kinds of file is set to the cell address
  # (the token is the version, the artifact file names and <latest>/<release>
  # alike). Nothing else is touched, so those files no longer match files.sha256
  # byte for byte. The list also holds this cell's Android debug and profile
  # ENGINE zips (android-{arm,arm64,x64}[-profile]/{artifacts,symbols,linux-x64}.zip,
  # ours, not rewritten): without them the mirror hands a stock Flutter engine's
  # profile gen_snapshot out under our hash and `flutter build apk --profile`
  # fails in the AOT step.
  dp_text() { case "$1" in *.pom|*.maven-metadata.xml) return 0 ;; *) return 1 ;; esac; }
  dp_tokens() { grep -oE '1\.0\.0-[0-9a-f]{40}' "$1" 2>/dev/null | sort -u; }
  dp_present() {  # every file there; untouched ones match files.sha256; text ones name only the cell
    local f t
    grep -v -E '\.(pom|maven-metadata\.xml)$' "$DP_SUMS" > "$FULL/sums.untouched"
    ( cd "$OVERLAY" 2>/dev/null && shasum -a 256 -c "$FULL/sums.untouched" >/dev/null 2>&1 ) || return 1
    while read -r f; do
      dp_text "$f" || continue
      [[ -f "$OVERLAY/$f" ]] || return 1
      t=$(dp_tokens "$OVERLAY/$f")
      [[ "$t" == "1.0.0-$CELL" ]] || return 1
    done < "$DP_LIST"
  }
  if [[ $DP_READY -eq 1 ]]; then
    if dp_present; then
      ok "all $DP_N debug/profile files are already in the overlay (the rest match files.sha256, the poms and metadata name only $CELL)"
    else
      PARTS=$(awk '{print $2}' "$FULL/PARTS.sha256" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')
      for f in $PARTS; do dp_get "$f" -# || { bad "could not download $f from $BASEURL"; DP_READY=0; }; done
      if [[ -n "$PARTS" && $DP_READY -eq 1 ]] && ( cd "$FULL" && shasum -a 256 -c PARTS.sha256 >/dev/null 2>&1 ); then
        ok "the overlay parts match PARTS.sha256"
        STAGE="$FULL/stage"
        rm -rf "$STAGE"; mkdir -p "$STAGE"
        # The parts are one tar cut in pieces: read them in order, extract only the
        # listed names.
        if ( cd "$FULL" && cat $PARTS ) | tar -x -f - -C "$STAGE" -T "$DP_LIST" 2>"$ROOT/debug-profile.log" \
           && ( cd "$STAGE" && shasum -a 256 -c "$DP_SUMS" >/dev/null 2>&1 ); then
          placed=1
          while read -r f; do
            if dp_text "$f"; then
              for t in $(dp_tokens "$STAGE/$f"); do
                [[ "$t" == "1.0.0-$CELL" ]] && continue
                sed "s|$t|1.0.0-$CELL|g" "$STAGE/$f" > "$STAGE/$f.new" && mv "$STAGE/$f.new" "$STAGE/$f" || placed=0
              done
            fi
            # mv, not a tar pipe: no AppleDouble entries on macOS, and no second copy on disk.
            mkdir -p "$OVERLAY/$(dirname "$f")" && mv -f "$STAGE/$f" "$OVERLAY/$f" || placed=0
          done < "$DP_LIST"
          [[ $placed -eq 1 ]] && dp_present \
            && ok "placed $DP_N debug/profile files in the overlay (each matched files.sha256 before its version was set to $CELL)" \
            || bad "could not place the debug/profile files in $OVERLAY"
        else
          bad "could not read the debug/profile files from the overlay parts, or one does not match files.sha256 (see $ROOT/debug-profile.log)"
        fi
        rm -rf "$STAGE"
      else
        # A bad part would fail the same way next time: delete them so a re-run fetches them again.
        [[ $DP_READY -eq 1 ]] && rm -f "$FULL"/*.part-* 2>/dev/null
        bad "the overlay parts are missing or do not match PARTS.sha256 (any part that was there is deleted; run again)"
      fi
    fi
  fi
fi

note "6 - bootstrap the CLI, which fetches the exact Flutter selector"
# The CLI clones Flutter from the fork that carries the selector and then
# resolves engine artifacts. SHOREBIRD_ARTIFACT_ORIGIN points it at the
# operator's own CDN over the overlay hydrated above.
if [[ $START_MIRROR -eq 1 ]]; then
  echo "    starting the artifact mirror (docker compose, port 8085)"
  if ( cd "$CLONE/selfhost/cdn" && docker compose -f docker-compose.cdn.yaml up -d --build ) \
       > "$ROOT/mirror.log" 2>&1; then
    export SHOREBIRD_ARTIFACT_ORIGIN=${SHOREBIRD_ARTIFACT_ORIGIN:-http://127.0.0.1:8085}
    probe="$SHOREBIRD_ARTIFACT_ORIGIN/flutter_infra_release/flutter/$CELL/engine_stamp.json"
    for _ in $(seq 1 60); do curl -fsS -o /dev/null "$probe" 2>/dev/null && break; sleep 2; done
    curl -fsS -o /dev/null "$probe" 2>/dev/null \
      && ok "the mirror serves the cell at $SHOREBIRD_ARTIFACT_ORIGIN" \
      || bad "the mirror does not serve $probe — see $ROOT/mirror.log"
  else
    bad "the mirror did not start — see $ROOT/mirror.log"
  fi
else
  prereq "serve $OVERLAY with the CDN in selfhost/cdn (docker compose -f selfhost/cdn/docker-compose.cdn.yaml up -d, or pass --start-mirror), then set SHOREBIRD_ARTIFACT_ORIGIN to it"
fi
# Where the CLI clones the selector; the version check below reads it either way.
FD="$RUNTIME/bin/cache/flutter/$SELECTOR"
if [[ -n "${SHOREBIRD_ARTIFACT_ORIGIN:-}" ]]; then
  ( cd "$RUNTIME" && ./bin/shorebird --version ) > "$ROOT/cli_bootstrap.log" 2>&1 \
    && ok "the CLI bootstrapped: $(grep -m1 'Flutter • revision' "$ROOT/cli_bootstrap.log")" \
    || bad "the CLI did not bootstrap — see $ROOT/cli_bootstrap.log"
  grep -m1 'Engine • revision' "$ROOT/cli_bootstrap.log" | sed 's/^/    /'
else
  echo "    SHOREBIRD_ARTIFACT_ORIGIN is unset, so the artifact step is skipped."
  echo "    Cloning the selector alone is still checked:"
  if [[ ! -d "$FD/.git" ]]; then
    git clone --quiet --filter=tree:0 --no-checkout \
      "${SHOREBIRD_FLUTTER_GIT_URL:-https://github.com/mml555/shorebird-flutter.git}" "$FD" 2>/dev/null
    # On a local `stable` branch, as the CLI checks it out (upstream #4644).
    git -C "$FD" checkout --quiet -B stable "$SELECTOR" 2>/dev/null
  fi
  [[ "$(git -C "$FD" rev-parse HEAD 2>/dev/null)" == "$SELECTOR" ]] \
    && ok "the Flutter selector fetched and checked out" || bad "could not fetch the selector"
  got=$(git -C "$FD" show "$SELECTOR:bin/internal/engine.version" 2>/dev/null | tr -d '[:space:]')
  [[ "$got" == "$CELL" ]] && ok "and its engine.version selects the recorded cell" \
                          || bad "the selector's engine.version is $got, not $CELL"
fi

# THE FLUTTER VERSION MUST RESOLVE, and this check exists because it did not.
#
# Flutter derives its version with `git describe --match '*.*.*' --first-parent
# --long --tags`. A clone whose remote carries no upstream VERSION TAGS yields
# `0.0.0-unknown`, and then `flutter pub get` refuses flutter_test --
# "leak_tracker_flutter_testing requires Flutter SDK >=3.18.0" -- so no app can
# be built at all. CI-NONINTERACTIVE-1 hit exactly that: the fork this script
# clones from had 3 tags where upstream has 1102, because
# SELFHOST-DISTRIBUTION-1 moved the default clone URL to it without carrying
# the tags across. Artifact hydration does not notice (precache needs no
# version solving), so only an actual app build exposes it.
#
# Asserted here rather than left to the first operator who tries to build.
FV=$(git -C "$FD" describe --match '*.*.*' --first-parent --long --tags 2>/dev/null)
if [[ -n "$FV" && "$FV" != 0.0.0* ]]; then
  ok "the Flutter version resolves from tags: $FV"
else
  bad "the Flutter version does not resolve (describe gave '${FV:-<nothing>}'). \
The clone's remote is missing upstream version tags, so `flutter pub get` will \
refuse flutter_test and no app can be built. Push the version tags to the \
remote named by flutter_selector_durability.remote."
fi

note "7 - derive SHOREBIRD_ROOT mechanically, so nothing has to be known"
printf '%s\n' "$RUNTIME" > "$CLONE/selfhost/engine/route_b/.runtime_root"
ok "wrote .runtime_root = $RUNTIME"

note "8 - verify the supported state"
out=$(cd "$CLONE" && bash selfhost/engine/route_b/verify_supported_state.sh 2>&1)
echo "$out" | grep -E "^  (ok|FAILED|--)" | sed 's/^/    /'
echo "$out" | tail -2 | sed 's/^/    /'
echo "$out" | grep -q "SUPPORTED STATE VERIFIED" && ok "SUPPORTED STATE VERIFIED" \
                                                 || bad "the supported state does not verify"

note "RESULT"
printf '  clone    %s\n  runtime  %s\n  overlay  %s\n' "$CLONE" "$RUNTIME" "$OVERLAY"
if [[ $fail -eq 0 ]]; then
  echo "  BOOTSTRAP COMPLETE"
  echo
  # shorebird, and the Flutter it pins (for `flutter create` and the like). The
  # CLI points its Flutter at the mirror itself; a bare `flutter` reads
  # FLUTTER_STORAGE_BASE_URL, or it asks download.shorebird.dev for this engine.
  ORIGIN=${SHOREBIRD_ARTIFACT_ORIGIN:-http://127.0.0.1:8085}
  echo "  Use this CLI from your shell (add these to your shell profile):"
  echo "    export PATH=\"$RUNTIME/bin:$RUNTIME/bin/cache/flutter/$SELECTOR/bin:\$PATH\""
  echo "    export SHOREBIRD_ARTIFACT_ORIGIN=$ORIGIN"
  echo "    export FLUTTER_STORAGE_BASE_URL=$ORIGIN"
else echo "  BOOTSTRAP: $fail FAILURE(S)"; exit 1; fi
