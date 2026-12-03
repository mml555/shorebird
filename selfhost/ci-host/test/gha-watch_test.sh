#!/bin/bash
# Tests for bin/gha-watch's queue check, with a fake curl and no network, issue or journal.
# Needs the GNU userland (stat -c, date -d, flock) and jq: CI runs it on Linux.
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
watch=$here/../bin/gha-watch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0

# Fake curl: answers the API paths from fixtures. Run 111 and 222 are queued, run 444 is in
# progress with a queued job, and every start time is long ago.
cat >"$work/curl" <<'FAKE'
#!/bin/bash
while (( $# )); do
  case $1 in -D) hdr=$2; shift ;; -o) out=$2; shift ;; -*) ;; *) url=$1 ;; esac
  shift
done
printf 'x-ratelimit-remaining: 100\r\n' >"$hdr"
old=2026-11-29T00:00:00Z
case $url in
  *status=queued*)
    echo "{\"workflow_runs\":[{\"id\":111,\"name\":\"ci\",\"run_started_at\":\"$old\"},{\"id\":222,\"name\":\"other\",\"run_started_at\":\"$old\"}]}" >"$out" ;;
  *status=in_progress*)
    echo "{\"workflow_runs\":[{\"id\":444,\"name\":\"chain\",\"run_started_at\":\"$old\"}]}" >"$out" ;;
  */runs/444/jobs*)
    echo "{\"jobs\":[{\"name\":\"build\",\"status\":\"queued\",\"created_at\":\"$old\"}]}" >"$out" ;;
  *) echo '{"message":"unexpected"}' >"$out"; printf 404; exit 0 ;;
esac
printf 200
FAKE
chmod +x "$work/curl"
: >"$work/journal"

run() {   # run <WATCH_IGNORE_RUNS line, may be empty>: sets $rc, $current, $shown
  rm -rf "${work:?}/state" "${work:?}/home"; mkdir -p "$work/home/.config"
  printf 'WATCH_REPOS="o/r"\n%s\n' "$1" >"$work/home/.config/gha-watch.env"
  chmod 600 "$work/home/.config/gha-watch.env"
  HOME=$work/home XDG_CONFIG_HOME=$work/home/.config GHA_WATCH_STATE=$work/state \
    GHA_WATCH_CURL=$work/curl GHA_WATCH_JOURNAL_FILE=$work/journal GHA_WATCH_NO_ISSUE=1 \
    "$watch" 2>"$work/stderr"
  rc=$?
  current=$(cat "$work/state/current" 2>/dev/null)
  shown=$(HOME=$work/home XDG_CONFIG_HOME=$work/home/.config GHA_WATCH_STATE=$work/state "$watch" --show)
}
check() {   # check <name> <command...>
  local name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}
has() { [[ $1 == *"$2"* ]]; }
lacks() { [[ $1 != *"$2"* ]]; }

run ''
check "nothing ignored: run 111 warned" has "$current" "run 111 "
check "nothing ignored: run 222 warned" has "$current" "run 222 "
check "nothing ignored: queued job of run 444 warned" has "$current" "(run 444)"
check "nothing ignored: exit 1" test $rc = 1

run 'WATCH_IGNORE_RUNS="111 444"'
check "ignored run 111 not warned" lacks "$current" "run 111 "
check "ignored run 444 jobs not warned" lacks "$current" "(run 444)"
check "ignored in-progress run 444 is shown" has "$shown" "ignoring in-progress run 444 in o/r"
check "other queued run 222 still warned" has "$current" "run 222 "
check "ignored run is shown, not a warning" has "$shown" "ignoring queued run 111 in o/r (WATCH_IGNORE_RUNS)"
check "ignore line is not in the warnings file" lacks "$current" "ignoring"
check "exit 1 while run 222 waits" test $rc = 1

run 'WATCH_IGNORE_RUNS="111 222 444"'
check "all ignored: exit 0 (the issue can close)" test $rc = 0
check "all ignored: no warnings" test -z "$current"
check "all ignored: both queued runs shown" has "$shown" "ignoring queued run 222"

run 'WATCH_IGNORE_RUNS="111 abc"'
check "non-numeric value ignored whole: run 111 warned" has "$current" "run 111 "
run 'WATCH_IGNORE_RUNS="11; 111"'
check "value with punctuation ignored whole" has "$current" "run 111 "
run 'WATCH_IGNORE_RUNS="11"'
check "an id is matched whole, not as a prefix" has "$current" "run 111 "

(( fails )) && { echo "$fails failed"; exit 1; }
echo "all passed"
