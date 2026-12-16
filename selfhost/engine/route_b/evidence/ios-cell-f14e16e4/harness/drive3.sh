#!/usr/bin/env bash
# Second part of the run: steps3.sh again on a fresh release, with the corrected test edit.
R=$(cd "$(dirname "$0")" && pwd); export DEVRUN_ENV=$R/env.sh VERSION=1.0.0+96
H=$HOME/Developer/shorebird-wt/records-f14e16e4/selfhost/engine/route_b/device_run/bin
stop() { for f in server syslog connproxy origin; do [ -f "$R/$f.pid" ] && kill "$(cat "$R/$f.pid")" 2>/dev/null; done; }
trap stop EXIT
run() { local n=$1; shift; "$@" > "$R/logs/$n.out" 2>&1; local rc=$?; echo "RC $n $rc" | tee -a "$R/run.out"; return $rc; }
cp "$R/logs/release.log" "$R/logs/release_widgets.log"
mkdir -p "$R/logs/steps3_first"; cp "$R"/logs/{steps3.out,patch_drop3.log,patch_numbers_1.txt} "$R/logs/steps3_first/"; mv "$R"/logs/{add3,change3,drop3}_* "$R/logs/steps3_first/"; cp "$R/logs/syslog.txt" "$R/logs/steps3_first/"
echo "second run: steps3 on 1.0.0+96" >> "$R/run.out"
run up3 bash "$H/up.sh" || exit 1
run release3 bash "$H/release.sh" || exit 1
run steps3 bash "$H/steps3.sh"
echo ALL_DONE3 | tee -a "$R/run.out"
