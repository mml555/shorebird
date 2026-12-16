# cspell:words mkfifo fpid
# Cell f14e16e4 Android debug and profile: `flutter run --debug` and `flutter run --profile` on the OnePlus,
# Mac host, through the ci-build mirror (Maven debug/profile modules, the cell's own debug/profile engine zips).
# Run after steps.sh and down.sh: it starts its own origin proxy and connect logger and stops them at the end.
set -uo pipefail
. "$(dirname "$0")/../env.sh"
export PATH="$CLI/bin:$PATH"
APP=$R/work/assetsdemo; L=$R/logs
adb() { $ADB -s $DEV "$@"; }
cleanup() { for f in origin connproxy; do [ -f $R/$f.pid ] && kill "$(cat $R/$f.pid)" 2>/dev/null; rm -f $R/$f.pid; done; unlock; }
trap cleanup EXIT
trap "" PIPE
cd $R
for p in 18385 18388; do lsof -nP -iTCP:$p -sTCP:LISTEN >/dev/null 2>&1 && { echo "DP STOP: port $p is already in use"; exit 1; }; done
nohup python3 -I bin/dp_origin.py 18385 http://10.0.0.41:8085 $L/dp_origin.jsonl > $L/dp_origin.out 2>&1 & echo $! > origin.pid
nohup python3 -I bin/connproxy.py 18388 $L/dp_connproxy.jsonl > $L/dp_connproxy.out 2>&1 & echo $! > connproxy.pid
for p in 18385 18388; do for i in $(seq 1 60); do nc -z -w 1 127.0.0.1 $p 2>/dev/null && break; sleep 1; done; done
for mode in debug profile; do
  adb shell dumpsys window | grep -q 'isKeyguardShowing=true' && { echo "$mode: KEYGUARD SHOWING, skipped"; continue; }
  lock "flutter run --$mode"
  rm -f $R/dp.fifo; mkfifo $R/dp.fifo
  (cd $APP && exec $FLUTTER run -d $DEV --$mode -v < $R/dp.fifo > $L/dp_$mode.log 2>&1) & fpid=$!
  exec 7> $R/dp.fifo
  ok=0
  for i in $(seq 1 180); do
    grep -qaE 'Flutter run key commands|A Dart VM Service on' $L/dp_$mode.log && { ok=1; break; }
    kill -0 $fpid 2>/dev/null || break; sleep 5
  done
  sleep 15
  pid=$(adb shell pidof $PKG | tr -d '\r')
  adb shell screencap -p /sdcard/dp_shot.png >/dev/null 2>&1; adb pull /sdcard/dp_shot.png $R/shots/dp_$mode.png >/dev/null 2>&1; adb shell rm -f /sdcard/dp_shot.png
  [ -n "$pid" ] && adb logcat -d --pid=$pid > $L/dp_${mode}_logcat.txt 2>&1
  echo q >&7 2>/dev/null || true; sleep 10; exec 7>&-; kill $fpid 2>/dev/null; wait $fpid 2>/dev/null
  unlock
  echo "=== $mode: ready=$ok app_pid=${pid:-NONE}"
  grep -aE 'Built build/app/outputs|Installing|Syncing files|A Dart VM Service on|Flutter run key commands|FAILURE|Error|error:|404|Could not' $L/dp_$mode.log | grep -avE '^\[ +[0-9]+ ms\] *$' | cut -c1-220 | head -14
  grep -aoE 'engine (revision|hash)[^,]*|1\.0\.0-[0-9a-f]{40}' $L/dp_$mode.log | sort -u | head -4
  [ -f $L/dp_${mode}_logcat.txt ] && grep -aiE 'flutter|FATAL|Exception' $L/dp_${mode}_logcat.txt | cut -c1-200 | head -8
  echo "--- gen_snapshot/engine zips fetched for $mode:"; grep -aoE '"path": *"[^"]*(android-arm64|android-arm)[^"]*"' $L/dp_origin.jsonl | sort -u | tail -6
done
echo DP_DONE
