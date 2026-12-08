#!/bin/bash
# cspell:words Ddart
# e5: does snapshot ref ordering shrink Android patches?
# App: Flutter's dev/integration_tests/new_gallery (about 1.2 MB of Dart), copied to ./gallery with packages resolved.
# gen_snapshot: the Mac-built android_release_arm64 one in ~/shorebird-engine/flutter-350 (engine 7db2878e, Dart f4d110d2).
# Diff: the updater's own `patch` tool (bidiff + zstd), built from the pinned updater (tool/fetch_updater.sh) patch crate into ./cargo-target.
# Flags: what build.dart passes for a default Android release (--deterministic, app-aot-elf; AGP strips later).
# Stripped sizes: AGP strips libapp.so before the AAB, and the CLI diffs the AAB's copy, so each .so is also
# stripped with the NDK's llvm-strip (--strip-unneeded; AGP's exact flags were not checked) and diffed again.
# Writes only under this directory. Restores gallery/lib after every edit.
set -euo pipefail  # a failed edit or setup step must stop the run, not measure the wrong source
W=$(cd "$(dirname "$0")" && pwd); cd "$W"
F=$HOME/shorebird-engine/flutter-350; O=$F/engine/src/out
GS=${GS:-$O/android_release_arm64/clang_x64/gen_snapshot}  # GS=... to measure another build
BIDIFF=$W/cargo-target/release/patch
STRIP=${STRIP:-$HOME/Library/Android/sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip}
G=$W/gallery
[ -x "$GS" ] && [ -x "$BIDIFF" ] && [ -x "$STRIP" ] && [ -f "$G/.dart_tool/package_config.json" ] || { echo "missing input"; exit 1; }
rm -rf work; mkdir -p work
# The engine-built sky_engine, not bin/cache's, as the Flutter tool uses with a local engine.
python3 -I - "$G/.dart_tool/package_config.json" "$W/work/package_config.json" "$O" "$G" <<'PY'
import json, sys
src, dst, O, G = sys.argv[1:]
c = json.load(open(src))
for p in c["packages"]:
    if p["name"] == "sky_engine":
        p["rootUri"] = "file://" + O + "/android_release_arm64/gen/dart-pkg/sky_engine"
    elif not p["rootUri"].startswith("file:"):
        p["rootUri"] = "file://" + G + "/.dart_tool/" + p["rootUri"]
json.dump(c, open(dst, "w"), indent=1)
PY
rm -rf lib.orig; cp -R "$G/lib" lib.orig
restore() { rm -rf "$G/lib"; cp -R lib.orig "$G/lib"; }
trap restore EXIT
kernel() {  # $1 = out dill
  "$O/host_release_arm64/dart-sdk/bin/dartaotruntime" "$O/host_release_arm64/dart-sdk/bin/snapshots/frontend_server_aot.dart.snapshot" \
    --sdk-root "$O/android_release_arm64/flutter_patched_sdk/" --target=flutter --no-print-incremental-dependencies \
    -Ddart.vm.profile=false -Ddart.vm.product=true --aot --tfa --target-os android \
    --packages work/package_config.json --output-dill "$1" package:gallery/main.dart >work/fe.log 2>&1 \
    || { tail -30 work/fe.log; echo "KERNEL FAILED: $1"; exit 1; }
}
OPTS=(--deterministic --snapshot_kind=app-aot-elf)
# The ELF records its own file name, so every run writes out.so and is renamed after.
# gs <dst.so> <log> <extra flags...> <dill>
gs() { local dst=$1 log=$2; shift 2
  ( cd work && /usr/bin/time -l arch -x86_64 "$GS" "${OPTS[@]}" "${@:1:$#-1}" --elf=out.so "${@: -1}" ) >"work/$log" 2>&1 \
    || { tail -20 "work/$log"; echo "GEN_SNAPSHOT FAILED: $dst"; exit 1; }
  mv work/out.so "work/$dst"; }
secs() { awk '/real/{print $1; exit}' "work/$1"; }
rss() { awk '/maximum resident set size/{printf "%.0f", $1/1048576; exit}' "work/$1"; }
sz() { stat -f %z "work/$1"; }
stripped() { cp "work/$1" "work/$2" && "$STRIP" --strip-unneeded "work/$2"; }  # $1 = in .so, $2 = out .so
edit() {  # $1 = variant
  python3 -I - "$G/lib" "$1" <<'PY'
import sys, pathlib
lib, v = pathlib.Path(sys.argv[1]), sys.argv[2]
main = lib / "main.dart"; s = main.read_text()
anchor = "  Widget build(BuildContext context) {\n    return ModelBinding("
assert s.count(anchor) == 1
if v == "e1":   # one function body changes
    s = s.replace(anchor, "  Widget build(BuildContext context) {\n    debugPrint('e5 edit');\n    return ModelBinding(")
elif v == "e2": # a new top-level function, called
    s = s.replace(anchor, "  Widget build(BuildContext context) {\n    debugPrint('${e5Extra(3)}');\n    return ModelBinding(") + "\nint e5Extra(int x) => x * 31 + 7;\n"
elif v == "e3": # a new class, used
    s = s.replace(anchor, "  Widget build(BuildContext context) {\n    debugPrint(const E5Badge(label: 'new').toStringShort());\n    return ModelBinding(") + \
        "\nclass E5Badge extends StatelessWidget {\n  const E5Badge({super.key, required this.label});\n  final String label;\n" \
        "  @override\n  Widget build(BuildContext context) => Chip(label: Text(label));\n}\n"
elif v == "e4": # an unused declaration at the top of a large library: shifts every token position after it
    h = lib / "pages" / "home.dart"; t = h.read_text()
    i = t.index("\nconst ") if "\nconst " in t else t.index("\nclass ")
    h.write_text(t[:i] + "\nconst int e5Unused = 1;" + t[i:])
elif v != "e0":
    raise SystemExit("unknown variant " + v)
main.write_text(s)
PY
}
echo "== release ($GS)"
kernel work/rel.dill
gs a.so rel.log --print_ref_order_to=rel.ref rel.dill
stripped a.so a.s.so
echo "  libapp.so $(sz a.so) bytes ($(sz a.s.so) stripped), $(wc -l < work/rel.ref | tr -d ' ') lines in rel.ref, $(secs rel.log)s, $(rss rel.log) MiB"
printf "\n%-4s %-34s %12s %12s %12s %8s %10s %10s\n" var edit plain_diff ordered_diff ratio match "t plain/ord" "MiB p/o"
for v in e0 e1 e2 e3 e4; do
  restore; edit $v; kernel work/$v.dill
  gs ${v}_plain.so ${v}_plain.log $v.dill
  gs ${v}_ord.so ${v}_ord.log --base_ref_order=rel.ref --print_ref_order_to=$v.ref $v.dill
  "$BIDIFF" work/a.so work/${v}_plain.so work/${v}_plain.bidiff >/dev/null
  "$BIDIFF" work/a.so work/${v}_ord.so work/${v}_ord.bidiff >/dev/null
  dp=$(sz ${v}_plain.bidiff); do_=$(sz ${v}_ord.bidiff)
  stripped ${v}_plain.so ${v}_plain.s.so; stripped ${v}_ord.so ${v}_ord.s.so
  "$BIDIFF" work/a.s.so work/${v}_plain.s.so work/${v}_plain.s.bidiff >/dev/null
  "$BIDIFF" work/a.s.so work/${v}_ord.s.so work/${v}_ord.s.bidiff >/dev/null
  sp=$(sz ${v}_plain.s.bidiff); so_=$(sz ${v}_ord.s.bidiff)
  m=$(grep -o -E 'Ref order: [0-9]+ of [0-9]+' work/${v}_ord.log | head -1 | sed 's/Ref order: //; s/ of /\//' || true)
  case $v in e0) d="no change (rebuild)";; e1) d="one function body";; e2) d="new function, called";;
             e3) d="new widget class, used";; e4) d="unused decl atop pages/home.dart";; esac
  printf "%-4s %-34s %12s %12s %12s %8s %10s %10s\n" $v "$d" $dp $do_ $(python3 -c "print(f'{$do_/$dp:.3f}' if $dp else 'n/a')") "${m:-?}" \
    "$(secs ${v}_plain.log)/$(secs ${v}_ord.log)" "$(rss ${v}_plain.log)/$(rss ${v}_ord.log)"
  printf "     stripped: plain %s ordered %s ratio %s\n" $sp $so_ $(python3 -c "print(f'{$so_/$sp:.3f}' if $sp else 'n/a')")
done
grep -h -i -E 'warn|fewer than' work/*_ord.log | sort | uniq -c | head || true
echo "E5 DONE"
