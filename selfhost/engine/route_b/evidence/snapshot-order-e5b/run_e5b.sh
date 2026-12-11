#!/bin/bash
# cspell:words Ddart bidiff tsv runall normpath rsplit isdir
# e5b: the broader snapshot-order size measurement e5 asked for, on cell 992d30f0 (engine c15dd1de, Dart 52375874).
# Copy of snapshot-order-e5/run_e5.sh, extended: two apps, nine to ten edit kinds, every cell built twice from a fresh kernel.
# Plain (no flags) against ordered (release built with --print_ref_order_to, patch with --base_ref_order=<release's file>),
# sized with the updater's own `patch` tool (bidiff + zstd), on the .so as gen_snapshot writes it and stripped with the NDK's llvm-strip.
# Default mode: runs for real, but writes only under $WORK (default ~/Developer/shorebird-wt/e5b-work) and, at the end, the
# log in this folder. Holds ~/Developer/shorebird-wt/tmp/heavy.lock (a mkdir lock, as the runall.sh scripts under the devrun folders do) while it
# runs. Two apps run at once (2 jobs, under the cap of 3). Needs apps/<app> copies with `dart pub get --offline` done
# (see RESULT.md, "Setup").
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/Developer/shorebird-wt/e5b-work}
F=${F:-$HOME/shorebird-engine/flutter-350}; O=$F/engine/src/out
GS=${GS:-$O/android_release_arm64/clang_x64/gen_snapshot}
BIDIFF=${BIDIFF:-$WORK/bin/patch}
STRIP=${STRIP:-$HOME/Library/Android/sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip}
APPS=${APPS:-"new_gallery flutter_gallery"}
VARIANTS_COMMON="e0 e1 e2 e3 e4 m1 d1 r1 s1"
REPS=${REPS:-2}
LOCK=$HOME/Developer/shorebird-wt/tmp/heavy.lock
for f in "$GS" "$BIDIFF" "$STRIP" "$O/host_release_arm64/dart-sdk/bin/dartaotruntime"; do [ -x "$f" ] || { echo "missing input $f"; exit 1; }; done
for a in $APPS; do [ -f "$WORK/apps/$a/.dart_tool/package_config.json" ] || { echo "missing input apps/$a"; exit 1; }; done

until mkdir "$LOCK" 2>/dev/null; do /bin/sleep 20; done
echo "e5b pid $$ $(date +%T)" > "$LOCK/owner"
trap 'rm -f "$LOCK/owner"; rmdir "$LOCK"' EXIT
echo "e5b start $(date '+%F %T') gen_snapshot $GS"
arch -x86_64 "$GS" --version
shasum -a 256 "$GS" "$BIDIFF" | sed "s|$HOME|~|"

run_app() {  # $1 = app; runs in a subshell
  local app=$1 pkg; A=$WORK/apps/$1; D=$WORK/$1  # A and D are global: the EXIT trap uses them
  pkg=$(awk '/^name:/{print $2; exit}' "$A/pubspec.yaml")
  rm -rf "$D"; mkdir -p "$D/work"; cd "$D"
  local OPTS=(--deterministic --snapshot_kind=app-aot-elf)
  # Two package configs: base (older versions of the bumped packages, the release's) and up (a bump, for d1 and d2).
  python3 -I - "$A" "$D" "$O" "$app" <<'PY'
import json, os, sys
A, D, O, app = sys.argv[1:]
c = json.load(open(A + "/.dart_tool/package_config.json"))
DOWN = {"async": "async-2.13.0", "url_launcher_android": "url_launcher_android-6.3.28",
        "video_player": "video_player-2.11.0", "google_fonts": "google_fonts-6.3.3"}
def fix(p):
    r = p["rootUri"]
    if p["name"] == "sky_engine":
        p["rootUri"] = "file://" + O + "/android_release_arm64/gen/dart-pkg/sky_engine"
    elif not r.startswith("file:"):
        p["rootUri"] = "file://" + os.path.normpath(A + "/.dart_tool/" + r)
for p in c["packages"]:
    fix(p)
def variant(name, swaps):
    d = json.loads(json.dumps(c)); log = []
    for p in d["packages"]:
        if p["name"] in swaps:
            old = p["rootUri"]; p["rootUri"] = old.rsplit("/", 1)[0] + "/" + swaps[p["name"]]
            assert os.path.isdir(p["rootUri"][7:]), p["rootUri"]
            log.append((p["name"], old.rsplit("/", 1)[1], swaps[p["name"]]))
    json.dump(d, open(D + "/" + name, "w"), indent=1)
    return log
# base: the older versions (only for packages the app has); up1: the minors up (the resolved ones); up2: google_fonts 6.3.3 -> resolved
have = {p["name"] for p in c["packages"]}
down = {k: v for k, v in DOWN.items() if k in have}
upd = {}
for p in c["packages"]:
    if p["name"] in down:
        upd[p["name"]] = p["rootUri"].rsplit("/", 1)[1]
base = json.loads(json.dumps(c))
for p in base["packages"]:
    if p["name"] in down:
        p["rootUri"] = p["rootUri"].rsplit("/", 1)[0] + "/" + down[p["name"]]
        assert os.path.isdir(p["rootUri"][7:]), p["rootUri"]
json.dump(base, open(D + "/pc.base.json", "w"), indent=1)
def mk(name, names):
    d = json.loads(json.dumps(base))
    out = []
    for p in d["packages"]:
        if p["name"] in names:
            out.append((p["name"], p["rootUri"].rsplit("/", 1)[1], upd[p["name"]]))
            p["rootUri"] = p["rootUri"].rsplit("/", 1)[0] + "/" + upd[p["name"]]
    json.dump(d, open(D + "/" + name, "w"), indent=1)
    return out
d1 = mk("pc.d1.json", [n for n in upd if n != "google_fonts"])
d2 = mk("pc.d2.json", [n for n in upd if n == "google_fonts"])
print("bumps d1:", d1); print("bumps d2:", d2)
open(D + "/d1.txt", "w").write("\n".join("%s %s %s" % t for t in d1))
open(D + "/d2.txt", "w").write("\n".join("%s %s %s" % t for t in d2))
PY
  echo "[$app] package $pkg; d1 bumps: $(tr '\n' ';' < d1.txt); d2 bumps: $(tr '\n' ';' < d2.txt)"
  # How much of the bumped packages' code differs (a bump that changes no files proves nothing).
  for f in d1.txt d2.txt; do while read -r n from to || [ -n "$n" ]; do
    [ -n "$n" ] || continue
    r=$(python3 -I -c "import json,sys;print([p['rootUri'][7:] for p in json.load(open('pc.base.json'))['packages'] if p['name']=='$n'][0].rsplit('/',1)[0])")
    echo "[$app] $f $n $from -> $to: $(diff -rq "$r/$from/lib" "$r/$to/lib" 2>&1 | wc -l | tr -d ' ') differing lib entries"
  done < "$f"; done
  rm -rf lib.orig; cp -R "$A/lib" lib.orig
  restore() { rm -rf "$A/lib"; cp -R lib.orig "$A/lib"; }
  trap restore EXIT
  kernel() {  # $1 = out dill, $2 = package config
    "$O/host_release_arm64/dart-sdk/bin/dartaotruntime" "$O/host_release_arm64/dart-sdk/bin/snapshots/frontend_server_aot.dart.snapshot" \
      --sdk-root "$O/android_release_arm64/flutter_patched_sdk/" --target=flutter --no-print-incremental-dependencies \
      -Ddart.vm.profile=false -Ddart.vm.product=true --aot --tfa --target-os android \
      --packages "$2" --output-dill "$1" "package:$pkg/main.dart" >work/fe.log 2>&1
  }
  gs() { local dst=$1 log=$2; shift 2   # gs <dst.so> <log> <extra flags...> <dill>
    ( cd work && /usr/bin/time -l arch -x86_64 "$GS" "${OPTS[@]}" "${@:1:$#-1}" --elf=out.so "${@: -1}" ) >"work/$log" 2>&1 \
      && mv work/out.so "work/$dst"; }
  secs() { awk '/real/{print $1; exit}' "work/$1"; }
  sz() { stat -f %z "work/$1"; }
  stripped() { cp "work/$1" "work/$2" && "$STRIP" --strip-unneeded "work/$2"; }
  bd() { "$BIDIFF" "work/$1" "work/$2" "work/$3" >/dev/null 2>&1 && sz "$3"; }
  # releases (twice: the second only checks determinism)
  local r
  for r in $(seq 1 "$REPS"); do
    restore
    kernel work/rel$r.dill pc.base.json || { echo "[$app] RELEASE KERNEL FAILED"; tail -20 work/fe.log; return 1; }
    gs rel$r.so rel$r.log --print_ref_order_to=rel$r.ref rel$r.dill || { echo "[$app] RELEASE GEN_SNAPSHOT FAILED"; tail -20 work/rel$r.log; return 1; }
    stripped rel$r.so rel$r.s.so
    echo "[$app] release rep$r: $(sz rel$r.so) B ($(sz rel$r.s.so) stripped), $(wc -l < work/rel$r.ref | tr -d ' ') ref lines, $(secs rel$r.log)s, sha $(shasum -a 256 work/rel$r.so | cut -c1-12)"
  done
  if [ "$REPS" -ge 2 ]; then
    cmp -s work/rel1.so work/rel2.so && echo "[$app] release .so identical across reps" || echo "[$app] release .so DIFFERS across reps"
    cmp -s work/rel1.ref work/rel2.ref && echo "[$app] release order file identical across reps" || echo "[$app] release order file DIFFERS across reps"
  fi
  : > "$D/results.tsv"
  local v rep pc vars="$VARIANTS_COMMON"
  [ "$app" = new_gallery ] && vars="$vars d2"
  for v in $vars; do
    for rep in $(seq 1 "$REPS"); do
      pc=pc.base.json; [ "$v" = d1 ] && pc=pc.d1.json; [ "$v" = d2 ] && pc=pc.d2.json
      restore; python3 -I "$HERE/edit.py" "$A" "$app" "$v" || { echo "[$app] EDIT FAILED $v"; continue; }
      if ! kernel work/${v}_$rep.dill $pc; then
        echo "[$app] $v rep$rep KERNEL FAILED: $(tail -3 work/fe.log | tr '\n' ' ')"; printf "%s\t%s\t%s\tKERNEL_FAILED\n" "$app" "$v" "$rep" >> results.tsv; continue
      fi
      if ! gs ${v}_${rep}_plain.so ${v}_${rep}_plain.log ${v}_$rep.dill || ! gs ${v}_${rep}_ord.so ${v}_${rep}_ord.log --base_ref_order=rel1.ref --print_ref_order_to=${v}_$rep.ref ${v}_$rep.dill; then
        echo "[$app] $v rep$rep GEN_SNAPSHOT FAILED"; printf "%s\t%s\t%s\tGS_FAILED\n" "$app" "$v" "$rep" >> results.tsv; continue
      fi
      local dp do_ sp so_ m eqp eqo
      dp=$(bd rel1.so ${v}_${rep}_plain.so ${v}_${rep}_plain.bidiff); do_=$(bd rel1.so ${v}_${rep}_ord.so ${v}_${rep}_ord.bidiff)
      stripped ${v}_${rep}_plain.so ${v}_${rep}_plain.s.so; stripped ${v}_${rep}_ord.so ${v}_${rep}_ord.s.so
      sp=$(bd rel1.s.so ${v}_${rep}_plain.s.so ${v}_${rep}_plain.s.bidiff); so_=$(bd rel1.s.so ${v}_${rep}_ord.s.so ${v}_${rep}_ord.s.bidiff)
      m=$(grep -o -E 'Ref order: [0-9]+ of [0-9]+' work/${v}_${rep}_ord.log | head -1 | sed 's/Ref order: //; s/ of /\//' || true)
      eqp=-; eqo=-
      if [ "$rep" -ge 2 ]; then
        cmp -s work/${v}_1_plain.so work/${v}_${rep}_plain.so && eqp=same || eqp=DIFF
        cmp -s work/${v}_1_ord.so work/${v}_${rep}_ord.so && eqo=same || eqo=DIFF
      fi
      echo "[$app] $v rep$rep plain $dp ord $do_ | stripped plain $sp ord $so_ | match ${m:-?} | plain_s $(secs ${v}_${rep}_plain.log) ord_s $(secs ${v}_${rep}_ord.log) | vs rep1: plain $eqp ordered $eqo"
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$app" "$v" "$rep" "$dp" "$do_" "$sp" "$so_" "${m:-?}" "$eqp" "$eqo" >> results.tsv
      # keep disk small: the .so and dill files of a finished cell are not needed after sizing, except rep 1 for the repeat compare
      rm -f work/${v}_${rep}.dill work/${v}_${rep}_plain.s.so work/${v}_${rep}_ord.s.so
      [ "$rep" -ge 2 ] && rm -f work/${v}_*_plain.so work/${v}_*_ord.so
    done
  done
  grep -h -i -E 'warn|fewer than' work/*_ord.log | sort | uniq -c | head
  echo "[$app] DONE"
}

pids=()
for a in $APPS; do ( run_app "$a" ) > "$WORK/run_$a.log" 2>&1 & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done
for a in $APPS; do echo "=== $a"; cat "$WORK/run_$a.log"; done

python3 -I - "$WORK" $APPS <<'PY'
import sys, collections
W, apps = sys.argv[1], sys.argv[2:]
for app in apps:
    rows = collections.OrderedDict()
    for line in open("%s/%s/results.tsv" % (W, app)):
        f = line.rstrip("\n").split("\t")
        if len(f) < 10:
            rows.setdefault(f[1], []).append(f); continue
        rows.setdefault(f[1], []).append(f)
    print("\n## %s (ordered / plain; rep1, then rep2)" % app)
    print("| var | plain | ordered | ratio | stripped plain | stripped ordered | stripped ratio | match | repeat bytes (plain, ordered) |")
    print("|---|---:|---:|---:|---:|---:|---:|---|---|")
    for v, rs in rows.items():
        r1 = rs[0]
        if len(r1) < 10:
            print("| %s | %s |  |  |  |  |  |  |  |" % (v, r1[3])); continue
        rat = lambda a, b: "%.3f" % (int(a) / int(b)) if int(b) else "n/a"
        rep = ""
        if len(rs) > 1 and len(rs[1]) >= 10:
            r2 = rs[1]
            rep = "%s, %s; rep2 sizes %s/%s, stripped %s/%s" % (r2[8], r2[9], r2[3], r2[4], r2[5], r2[6])
        print("| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (v, r1[3], r1[4], rat(r1[4], r1[3]), r1[5], r1[6], rat(r1[6], r1[5]), r1[7], rep))
PY
echo "E5B DONE $(date '+%F %T')"
