#!/bin/bash
# kill.sh NAME PORT KILLS [MIN_IN_FLIGHT]: SIGKILL the server KILLS times, each time only while the
# cspell:words fetchall
# driver is still running AND the server reports at least MIN_IN_FLIGHT (default 3) other requests
# in flight (code_push_requests_in_flight from /metrics, minus the metrics request itself), then
# restart it. Replaces the 1.4.0 kill.sh, which killed on a fixed clock whether or not the driver
# had work in flight. Each kill is recorded in kills-NAME.txt with the sampled in-flight count.
. "$(dirname "$0")/lib.sh"
K=${3:?kills}; MIN=${4:-3}
start_server
python3 drive.py "http://127.0.0.1:$P" "sb_api_repro_$N" "out-$N.json" 10 8 interrupt > "drv-$N.txt" 2>&1 &
D=$!
: > "kills-$N.txt"
n=0
while (( n < K )) && kill -0 "$D" 2>/dev/null; do
  inf=$(curl -s --max-time 1 "localhost:$P/metrics" | awk '/^code_push_requests_in_flight/{print $2-1}')
  if [[ -n $inf && $inf -ge $MIN ]]; then
    docker kill "$C" >/dev/null
    n=$((n + 1))
    echo "kill $n at $(date +%H:%M:%S): sampled in-flight requests just before SIGKILL = $inf; driver still running = $(kill -0 "$D" 2>/dev/null && echo yes || echo no)" | tee -a "kills-$N.txt"
    sleep 1; docker start "$C" >/dev/null; wait_healthy
  fi
  sleep 0.05
done
wait "$D"
echo "kills done: $n of $K requested" | tee -a "kills-$N.txt"
cat "drv-$N.txt"
docker kill "$C" >/dev/null 2>&1 || true   # final unclean stop before reading
read_back
python3 -I - "db-$N" <<'PY' | tee -a "kills-$N.txt"
import sqlite3, sys
db = sqlite3.connect(f"file:{sys.argv[1]}/code_push.db?mode=ro", uri=True)
print("artifacts by status:", dict(db.execute("select status, count(*) from artifacts group by status").fetchall()))
PY
docker start "$C" >/dev/null 2>&1 && sleep 1 || true
log_summary
