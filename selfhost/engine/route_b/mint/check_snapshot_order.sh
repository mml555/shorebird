#!/usr/bin/env bash
# cspell:words isdir Ddart bytearray maxsplit
# check_snapshot_order.sh -- after build_engine_mac.sh: checks the snapshot ref ordering flags of the Mac-built
# android_release_arm64 gen_snapshot on a small Flutter app, before the engine is published.
#
#   MINT_ENV=<env file> bash check_snapshot_order.sh          # PLAN: checks the tree and inputs
#   MINT_ENV=<env file> bash check_snapshot_order.sh --run    # compile the app, run the checks
#
# The Flutter tool passes --print_ref_order_to / --base_ref_order only when SHOREBIRD_SNAPSHOT_ORDER is set, so a
# default build never runs this code. It checks, with the gen_snapshot flags the tool passes for an Android release
# (the kernel step is a minimal AOT compile, not the tool's exact command):
#   1. printing the order leaves the ELF byte-identical;
#   2. ordering by the release's own order is a no-op (ELF and order file) and is accepted without a warning;
#   3. a patch that calls two functions in the other order, so that its own order differs from the release's, ordered by
#      the release's order: is accepted without a warning, reprints the release's order, differs from the unordered
#      patch (the order took effect), and is deterministic over two runs. A patch that only edits a function body
#      does not do: gen_snapshot already gives it the release's order, so ordering it changes nothing. The first of
#      these checks guards the test app, not the engine: if it fails, change the patch until its order differs;
#   4. a truncated, edited, empty or missing base file warns and gives the unordered ELF. The order file ends in a
#      SHA-256 trailer, so any cut or edit is rejected. (The tool passes only a base file that exists; missing is
#      checked anyway.)
# Needs out/host_release_arm64 (dart-sdk, frontend server) and out/android_release_arm64 from build_engine_mac.sh,
# and the Flutter package's dependencies in the pub cache. About 3 minutes.
# The ELF records its own file name, so every run writes the same name and is renamed after.
# The kernel comes from this engine's frontend server and patched SDK; the Flutter package's dependencies come
# from the tree's pubspec.lock and the pub cache. Reads MAC_TREE; writes only under $WORK/snapshot-order-check.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); . "$HERE/lib.sh"; load_env
RUN=0
for a in "$@"; do case "$a" in --run) RUN=1;; *) die "usage: $0 [--run]";; esac; done
T=${MAC_TREE:?set MAC_TREE=<engine checkout at E> in $MINT_ENV}
O=$T/engine/src/out
GS=$O/android_release_arm64/clang_x64/gen_snapshot
SDK=$O/host_release_arm64/dart-sdk
PSDK=$O/android_release_arm64/flutter_patched_sdk
SKY=$O/android_release_arm64/gen/dart-pkg/sky_engine
PUB=${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev
D=$WORK/snapshot-order-check

[[ "$(git -C "$T" rev-parse HEAD)" == "$E" ]] || die "$T is not at E=$E"
for f in "$GS" "$SDK/bin/dartaotruntime" "$SDK/bin/snapshots/frontend_server_aot.dart.snapshot" "$PSDK/platform_strong.dill" "$SKY/lib" "$T/pubspec.lock"; do
  [[ -e $f ]] || die "missing $f: run build_engine_mac.sh --run first"
done
gs_strings=$(strings "$GS")  # not `strings | grep -q`: grep -q exits early and pipefail reports the broken pipe
for flag in print_ref_order_to base_ref_order; do
  grep -qx "$flag" <<<"$gs_strings" || die "$GS does not list --$flag"
done
say "gen_snapshot $GS"
say "work dir $D"
[[ $RUN == 1 ]] || { echo "PLAN ONLY. Add --run to check."; exit 0; }

rm -rf "$D"; mkdir -p "$D/app/lib" "$D/app/.dart_tool" "$D/work"
python3 -I - "$T" "$SKY" "$PUB" "$D/app" <<'PY'
import json, os, pathlib, re, sys
T, SKY, PUB, APP = sys.argv[1:]
lock = open(os.path.join(T, "pubspec.lock")).read()
def locked(name):
    m = re.search(r"\n  %s:\n(?:    .*\n)*?    version: \"([^\"]+)\"" % re.escape(name), lock)
    if not m: sys.exit(f"{name} is not in {T}/pubspec.lock")
    root = os.path.join(PUB, f"{name}-{m.group(1)}")
    if not os.path.isdir(root): sys.exit(f"{root} is missing: run pub get in the tree once")
    return root
def lang(root):
    p = os.path.join(root, "pubspec.yaml")
    if not os.path.exists(p): return "3.10"  # the built sky_engine has no pubspec
    m = re.search(r"sdk:\s*['\"]?[\^>=]*\s*(\d+)\.(\d+)", open(p).read())
    return f"{m.group(1)}.{m.group(2)}" if m else "3.0"
flutter = os.path.join(T, "packages", "flutter")
# The dependencies: block runs to the next top-level key.
block = re.split(r"\n(?=\S)", open(os.path.join(flutter, "pubspec.yaml")).read().split("\ndependencies:", 1)[1], maxsplit=1)[0]
deps = re.findall(r"^  (\w+):", block, re.M)
roots = {"flutter": flutter, "sky_engine": SKY, "order_check": APP}
roots.update({d: locked(d) for d in deps if d not in ("sky_engine", "flutter")})
open(os.path.join(APP, "pubspec.yaml"), "w").write("name: order_check\nenvironment:\n  sdk: ^3.10.0\n")
pkgs = [{"name": n, "rootUri": pathlib.Path(r).as_uri(), "packageUri": "lib/", "languageVersion": lang(r)} for n, r in roots.items()]
json.dump({"configVersion": 2, "packages": pkgs}, open(os.path.join(APP, ".dart_tool", "package_config.json"), "w"), indent=1)
PY

app_main() {  # $1 $2: the two functions label() calls, in that order (never inlined, so each is its own code object)
  cat >"$D/app/lib/main.dart" <<DART
import 'package:flutter/material.dart';
void main() => runApp(const MaterialApp(home: Counter()));
class Counter extends StatefulWidget { const Counter({super.key}); @override State<Counter> createState() => _S(); }
class _S extends State<Counter> {
  int n = 0;
  @pragma('vm:never-inline') String first() => 'first \$n';
  @pragma('vm:never-inline') String second() => 'second \$n';
  String label() => 'Taps: \$n \${$1()} \${$2()}';
  @override Widget build(BuildContext c) => Scaffold(appBar: AppBar(title: const Text('order check')),
    body: Center(child: Text(label())),
    floatingActionButton: FloatingActionButton(onPressed: () => setState(() => n++), child: const Icon(Icons.add)));
}
DART
}
kernel() {
  "$SDK/bin/dartaotruntime" "$SDK/bin/snapshots/frontend_server_aot.dart.snapshot" \
    --sdk-root "$PSDK/" --target=flutter --no-print-incremental-dependencies \
    -Ddart.vm.profile=false -Ddart.vm.product=true --aot --tfa --target-os android \
    --packages "$D/app/.dart_tool/package_config.json" --output-dill "$1" package:order_check/main.dart \
    >"$D/work/frontend.log" 2>&1 || { tail -20 "$D/work/frontend.log"; die "kernel compile failed"; }
}
# gs <dst.so> <gen_snapshot args...> <dill>: the ELF is always written as out.so, then renamed.
gs() {
  local dst=$1; shift
  arch -x86_64 "$GS" --deterministic --snapshot_kind=app-aot-elf --elf=out.so "$@" >>"$D/work/gs.log" 2>&1 \
    || { tail -5 "$D/work/gs.log"; die "gen_snapshot failed: $*"; }
  mv out.so "$dst"
}
fails=0
check() { local what=$1; shift; if "$@"; then echo "  pass  $what"; else echo "  FAIL  $what"; fails=$((fails + 1)); fi; }
no_warning() { ! grep -q 'warning:' "$D/work/gs.log"; }

app_main first second; kernel "$D/work/release.dill"
app_main second first; kernel "$D/work/patch.dill"
cd "$D/work"
say "release"
gs a.so release.dill
gs b.so --print_ref_order_to=release.ref release.dill
: >"$D/work/gs.log"
gs c.so --base_ref_order=release.ref --print_ref_order_to=self.ref release.dill
check "its own order is accepted without a warning" no_warning
check "printing the order leaves the ELF unchanged" cmp -s a.so b.so
check "ordering by its own order leaves the ELF unchanged" cmp -s a.so c.so
check "ordering by its own order reprints the same order" cmp -s release.ref self.ref
echo "  order file: $(grep -vc '^#' release.ref) entries; $(cut -c1 release.ref | grep -v '#' | sort | uniq -c | tr -s ' ' | tr '\n' ';')"
say "patch"
gs p0.so --print_ref_order_to=p0.ref patch.dill
: >"$D/work/gs.log"
gs p1.so --base_ref_order=release.ref --print_ref_order_to=p1.ref patch.dill
gs p2.so --base_ref_order=release.ref --print_ref_order_to=p2.ref patch.dill
check "the release's order is accepted without a warning" no_warning
# Guards the test app: on failure, change app_main's patch until gen_snapshot orders it differently; the engine is not at fault.
check "the patch's own order differs from the release's (else ordering it proves nothing)" bash -c '[[ -s p0.ref ]] && ! cmp -s release.ref p0.ref'
# Holds because the patch only swaps two calls, so it has exactly the release's objects; a patch that adds or drops one would not reprint it.
check "ordered by the release's order, the patch reprints the release's order" cmp -s release.ref p1.ref
check "the release's order changes the patch's layout" bash -c '! cmp -s p0.so p1.so'
check "an ordered patch is deterministic (ELF)" cmp -s p1.so p2.so
check "an ordered patch is deterministic (order file)" cmp -s p1.ref p2.ref
say "bad base files"
(( $(wc -c <release.ref) > 4000 )) || die "release.ref is under 4000 bytes: too small to cut"
head -c 1000 release.ref >truncated.ref
python3 -I -c 'import sys; b = bytearray(open(sys.argv[1], "rb").read()); b[len(b) // 2] ^= 1; open(sys.argv[2], "wb").write(b)' release.ref edited.ref
: >empty.ref
for base in truncated.ref edited.ref empty.ref missing.ref; do
  : >"$D/work/gs.log"
  gs bad.so --base_ref_order="$base" release.dill
  check "$base gives the unordered ELF" cmp -s a.so bad.so
  check "$base warns" grep -q '^warning: .*--base_ref_order' "$D/work/gs.log"
done
[[ $fails == 0 ]] || die "$fails check(s) failed; outputs in $D/work"
say "SNAPSHOT_ORDER_CHECK_PASS"
