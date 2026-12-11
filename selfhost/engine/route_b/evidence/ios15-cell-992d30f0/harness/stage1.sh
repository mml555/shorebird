#!/usr/bin/env bash
# up + release (build and install), holding heavy.lock only while building. Leaves server/origin/proxy/syslog running (pids in $R/*.pid).
R=$(cd "$(dirname "$0")/.." && pwd); L=$R/logs; LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
mkdir -p ~/Developer/shorebird-wt/tmp
until mkdir "$LOCK" 2>/dev/null; do /bin/sleep 20; done
echo "devrun-ios15-cell-992d30f0 pid $$ $(date +%T)" > "$LOCK/owner"
trap 'rm -f "$LOCK/owner"; rmdir "$LOCK"' EXIT
bash "$R/bin/up.sh" > "$L/up.out" 2>&1; echo "up exit=$?" >> "$L/up.out"
tail -1 "$L/up.out" | grep -q 'exit=0' || { echo STAGE1_FAILED_UP; exit 1; }
bash "$R/bin/release.sh" > "$L/release.out" 2>&1; echo "release exit=$?" >> "$L/release.out"
tail -1 "$L/release.out" | grep -q 'exit=0' || { echo STAGE1_FAILED_RELEASE; exit 1; }
echo STAGE1_DONE
