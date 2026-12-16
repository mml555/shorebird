#!/usr/bin/env bash
# iPhone 7 run of cell f14e16e4: up, release (upgrade install), steps 1 to 3, then a second
# release with keep_flutter_widgets and steps4. Stops what up.sh started.
R=$(cd "$(dirname "$0")" && pwd); export DEVRUN_ENV=$R/env.sh
H=$HOME/Developer/shorebird-wt/cell-f14e16e4/selfhost/engine/route_b/device_run/bin
: > "$R/run.out"
stop() { for f in server syslog connproxy origin; do [ -f "$R/$f.pid" ] && kill "$(cat "$R/$f.pid")" 2>/dev/null; done; }
trap stop EXIT
run() { local n=$1; shift; "$@" > "$R/logs/$n.out" 2>&1; local rc=$?; echo "RC $n $rc" | tee -a "$R/run.out"; return $rc; }
run up bash "$H/up.sh" || exit 1
run release bash "$H/release.sh" || exit 1
for s in steps steps2 steps3; do run $s bash "$H/$s.sh"; done
cp -R "$R/work/patch_numbers.txt" "$R/logs/patch_numbers_1.txt" 2>/dev/null
export KEEP_WIDGETS=1 VERSION=1.0.0+95
cp "$R/logs/release.log" "$R/logs/release_1.log" 2>/dev/null
run release_widgets bash "$H/release.sh" || exit 1
run steps4 bash "$H/steps4.sh"
echo ALL_DONE | tee -a "$R/run.out"
