#!/bin/bash
# watch.sh <pid-file> <log-file> : kill the pid if NO log in the log file's directory has grown
# for WATCH_STALL_MIN minutes (default 90). Installed into every workspace by promo_clone.sh.
# A step such as 7 writes to its own log (rp.log) while chain.log stays quiet, so only the
# directory total is a fair measure of progress.
# Why 90: on a loaded ci-build (load 50-60) step 7's harness builds for well over 15 minutes
# without writing a line, and a 15-minute limit killed it. Set a different limit for one run
# with the variable in front of bg.sh: WATCH_STALL_MIN=30 bash bin/bg.sh chain bin/chain.sh
pf=$1; lf=$2; ld=$(dirname "$lf"); last=-1; idle=0
case ${WATCH_STALL_MIN:-90} in 0* | *[!0-9]*) echo "WATCH_STALL_MIN must be a positive number of minutes, got '$WATCH_STALL_MIN'; using 90" >&2; WATCH_STALL_MIN=90 ;; esac
lim=$(( ${WATCH_STALL_MIN:-90} * 60 ))
while kill -0 "$(cat "$pf")" 2>/dev/null; do
  sz=$(du -sb "$ld" 2>/dev/null | cut -f1)
  if [ "$sz" = "$last" ]; then idle=$((idle+30)); else idle=0; last=$sz; fi
  if [ $idle -ge $lim ]; then echo "WATCHDOG: no log growth in $ld for ${WATCH_STALL_MIN:-90} min, killing" >> "$lf"; pkill -TERM -P "$(cat "$pf")"; kill "$(cat "$pf")"; exit 1; fi
  sleep 30
done
