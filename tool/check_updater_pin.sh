#!/usr/bin/env bash
# cspell:words updater_revision getline
#
# Fails when the docs and the pin manifest stop describing the pinned updater.
# Greps only; no cargo build. The updater source is not in this repository: it is
# fetched at the pin by tool/fetch_updater.sh (a shallow fetch from
# https://github.com/mml555/updater), so a successful fetch also proves the pinned
# commit exists there.
#
#   1. updater yaml.rs: PatchVerificationMode defaults to InstallOnly.
#      selfhost/SIGNING.md and UPDATER_CONTRACT.md say so; a default change to
#      Strict (or anything else) makes them wrong, and an operator who trusts
#      them picks the wrong verification setting.
#   2. updater updater.rs: download_and_install_patch still calls
#      check_patch_signature as a statement, directly or through verify_sig(..)?.
#      Without that call a device installs
#      an unsigned or forged offer in InstallOnly mode, and the default above is
#      unsafe. A commented-out call does not count.
#   3. selfhost/compatibility.yaml `shorebird.updater_revision` equals
#      `lineage.updater_revision` in selfhost/engine/route_b/SUPPORTED_STATE.yaml,
#      and that commit exists in mml555/updater (the fetch above).
#   4. The selfhost fixtures that take shorebird_code_push from mml555/updater
#      (manual_api_app, trackprobe_app) name that commit's full SHA as the ref.
#
# WHAT THIS DOES NOT SEE: the updater the shipped engine builds. That is the
# `updater_rev` in the Flutter fork's DEPS, which is not in this repository, so
# hosted CI cannot read it. This script checks the pin in compatibility.yaml
# (which stands in for DEPS). The engine-side check is
# selfhost/ci/engine_updater_evidence_guard.sh (#206), run on a host that has the
# engine tree.
#
# Usage: tool/check_updater_pin.sh [checkout-root]   (default: this script's repo)
# Env:   UPDATER_DIR  an updater checkout to read instead of fetching the pin
#                     (offline use; its HEAD must be the pin).
# Exit:  0 all hold, 1 one or more drifted, 2 a file or line could not be found,
#        or the pinned updater could not be fetched (network, wrong pin).
set -euo pipefail

root=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
compat="$root/selfhost/compatibility.yaml"
state="$root/selfhost/engine/route_b/SUPPORTED_STATE.yaml"
for f in "$compat" "$state"; do
  [ -f "$f" ] || { echo "check_updater_pin: missing $f" >&2; exit 2; }
done

manifest_rev=$(awk '/^shorebird:/{on=1;next} /^[A-Za-z_]+:/{on=0} on && /^  updater_revision:/ && !got{print $2; got=1}' "$compat" | tr -d "\"'")
updater_dir=${UPDATER_DIR:-}
if [ -n "$updater_dir" ]; then
  have=$(git -C "$updater_dir" rev-parse HEAD 2>/dev/null || true)
  [[ -n "$manifest_rev" && "$have" == "$manifest_rev"* ]] || {
    echo "check_updater_pin: UPDATER_DIR=$updater_dir is at '${have:-no git commit}', not the pin ${manifest_rev:-?}" >&2; exit 2; }
else
  updater_dir=$("$root/tool/fetch_updater.sh") || {
    echo "check_updater_pin: could not fetch the pinned updater from mml555/updater (see above)" >&2; exit 2; }
fi
yaml_rs="$updater_dir/library/src/yaml.rs"
updater_rs="$updater_dir/library/src/updater.rs"

for f in "$yaml_rs" "$updater_rs"; do
  [ -f "$f" ] || { echo "check_updater_pin: missing $f" >&2; exit 2; }
done

fail=0
drift() { echo "check_updater_pin: DRIFT: $*" >&2; fail=1; }

# (awk programs below read all their input rather than exit early: under pipefail
# an early exit SIGPIPEs the sed upstream and the script dies with 141.)
# Rust source with // comments (and so /// docs) removed. Crude on purpose: a
# `//` inside a string literal is cut too, which only matters for these matches
# if the thing sought is inside such a string.
code() { sed 's,//.*$,,' "$1"; }

# 1. The default variant: the first variant after a #[default] attribute inside
#    the PatchVerificationMode enum, skipping further attributes and blank lines.
enum_body=$(code "$yaml_rs" | awk '/enum[[:space:]]+PatchVerificationMode/{on=1} on&&!done{print} on&&/^[[:space:]]*}/{done=1}')
[ -n "$enum_body" ] || { echo "check_updater_pin: PatchVerificationMode not found in $yaml_rs" >&2; exit 2; }
default_variant=$(printf '%s\n' "$enum_body" | awk '
  /^[[:space:]]*#\[default\]/ {armed=1; next}
  armed && /^[[:space:]]*#\[/ {next}
  armed && /^[[:space:]]*$/ {next}
  armed && !got {gsub(/[[:space:],]/,""); sub(/[({=].*/,""); print; got=1}')
if [ "$default_variant" != "InstallOnly" ]; then
  drift "PatchVerificationMode default in updater library/src/yaml.rs (mml555/updater) is '${default_variant:-none}', but selfhost/SIGNING.md and selfhost/UPDATER_CONTRACT.md say InstallOnly. Update both docs, and decide whether the CLI and operators need to change."
fi

# 2. The download-time check, inside download_and_install_patch (any visibility
#    and generics), as a call statement rather than a mention.
fn_body=$(code "$updater_rs" | awk '/^[[:space:]]*(pub(\([a-z]+\))?[[:space:]]+)?fn[[:space:]]+download_and_install_patch[[:space:]]*[<(]/{on=1} on&&!done{print} on&&/^}/{done=1}')
[ -n "$fn_body" ] || { echo "check_updater_pin: download_and_install_patch not found in $updater_rs" >&2; exit 2; }
# Upstream asset patching (#465-#467, in ae2b78b3) moved the call into verify_sig,
# which download_and_install_patch calls with `?`. Follow that one hop.
sig_call='(^|[^[:alnum:]_])(crate::cache::|cache::|signing::)?check_patch_signature[[:space:]]*\('
verify_body=$(code "$updater_rs" | awk '/^[[:space:]]*(pub(\([a-z]+\))?[[:space:]]+)?fn[[:space:]]+verify_sig[[:space:]]*[<(]/{on=1} on&&!done{print} on&&/^}/{done=1}')
if ! printf '%s\n' "$fn_body" | grep -Eq "$sig_call" &&
  ! { printf '%s\n' "$fn_body" | grep -Eq '(^|[^[:alnum:]_])verify_sig[[:space:]]*\(.*\)\?;' &&
      ! printf '%s\n' "$fn_body" | grep -E '(^|[^[:alnum:]_])verify_sig[[:space:]]*\(' | grep -Evq '\)\?;' &&
      printf '%s\n' "$verify_body" | grep -Eq "$sig_call"; }; then
  drift "download_and_install_patch in updater library/src/updater.rs (mml555/updater) no longer calls check_patch_signature. Install-time verification is gone; selfhost/SIGNING.md is wrong and InstallOnly verifies nothing."
fi

# 3. compatibility.yaml (current block only, which ends at the next top-level
#    key) against SUPPORTED_STATE.yaml's current lineage. The value may be quoted
#    and may carry a comment. That the commit exists upstream was proved by the fetch.
state_rev=$(awk '/^lineage:/{on=1;next} /^[A-Za-z_]+:/{on=0} on && /^  updater_revision:/ && !got{print $2; got=1}' "$state" | tr -d "\"'")
if [ -z "$manifest_rev" ]; then
  echo "check_updater_pin: no shorebird.updater_revision in $compat" >&2; exit 2
fi
if [ -z "$state_rev" ]; then
  echo "check_updater_pin: no lineage.updater_revision in $state" >&2; exit 2
fi
if [ "$state_rev" != "$manifest_rev" ]; then
  drift "selfhost/compatibility.yaml updater_revision is $manifest_rev, but selfhost/engine/route_b/SUPPORTED_STATE.yaml names $state_rev. Restamp one so they match."
fi

# 4. The fixtures that take shorebird_code_push from mml555/updater name the
#    pin's full SHA as their git ref.
for pubspec in "$root/selfhost/fixtures/manual_api_app/pubspec.yaml" "$root/selfhost/fixtures/trackprobe_app/pubspec.yaml"; do
  [ -f "$pubspec" ] || { echo "check_updater_pin: missing $pubspec" >&2; exit 2; }
  ref=$(sed -n 's/^ *ref: *\([0-9a-f]\{40\}\).*/\1/p' "$pubspec" | head -1)
  if [[ "$ref" != "$manifest_rev"* ]]; then
    drift "${pubspec#"$root"/} takes shorebird_code_push at ref '${ref:-none}', not the pin $manifest_rev. Set its ref to the pin's full SHA."
  fi
done

if [ "$fail" -ne 0 ]; then
  echo "check_updater_pin: FAILED" >&2
  exit 1
fi
echo "check_updater_pin: ok (default InstallOnly, download-time signature check present, updater_revision ${manifest_rev} matches SUPPORTED_STATE.yaml and the fixtures and exists in mml555/updater)"
