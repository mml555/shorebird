#!/usr/bin/env bash
# iPhone 7 run of cell ce959aa4: up, release (upgrade install), steps.sh, then stop what up.sh started.
R=$(cd "$(dirname "$0")" && pwd); export DEVRUN_ENV=$R/env.sh
H=$HOME/Developer/shorebird-wt/devrun-android-ce959aa4/selfhost/engine/route_b/device_run/bin
mkdir -p $R/logs
stop() { for f in server syslog connproxy origin; do [ -f $R/$f.pid ] && kill "$(cat $R/$f.pid)" 2>/dev/null; done; }
trap stop EXIT
bash $H/up.sh > $R/logs/up.out 2>&1; echo "RC up $?" | tee -a $R/run.out; grep -q 'RC up 0' $R/run.out || exit 1
bash $H/release.sh > $R/logs/release.out 2>&1; rc=$?; echo "RC release $rc" | tee -a $R/run.out; [ $rc = 0 ] || exit 1
bash $H/steps.sh > $R/logs/steps.out 2>&1; echo "RC steps $?" | tee -a $R/run.out
echo ALL_DONE | tee -a $R/run.out
