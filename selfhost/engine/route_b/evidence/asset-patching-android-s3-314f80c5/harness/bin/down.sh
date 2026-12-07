# cspell:words srvproxy
# Stop everything up.sh started; remove the adb reverse; release heavy.lock if this run holds it.
. "$(dirname "$0")/../env.sh"
for f in server origin connproxy logcat s3proxy srvproxy; do [ -f $R/$f.pid ] && kill "$(cat $R/$f.pid)" 2>/dev/null; rm -f $R/$f.pid; done
[ -f $R/container.id ] && docker rm -f "$(cat $R/container.id)" >/dev/null 2>&1; rm -f $R/container.id
$ADB -s $DEV reverse --remove tcp:$PORT 2>/dev/null
grep -q devrun-assets-314f80c5-android "$LOCK/owner" 2>/dev/null && { rm -f "$LOCK/owner"; rmdir "$LOCK"; }
echo DOWN_DONE
