#!/usr/bin/env bash
R=$(cd "$(dirname "$0")/.." && pwd); LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
until mkdir "$LOCK" 2>/dev/null; do /bin/sleep 20; done
echo "devrun-ios15 stage2 pid $$" > "$LOCK/owner"
trap 'rm -f "$LOCK/owner"; rmdir "$LOCK"' EXIT
date +%T > "$R/logs/steps.start"
bash "$R/bin/steps.sh" > "$R/run.out" 2>&1; echo "RC steps $?" >> "$R/run.out"; date +%T > "$R/logs/steps.end"
echo ALL_DONE >> "$R/run.out"
