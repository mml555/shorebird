# Cell ce959aa4 Android, filesystem backend: a1 code+text asset, a2 code+binary asset, rollback a2.
# a1 changes code + the text asset; a2 changes code + the binary asset; rolling back a2 must bring back a1's state.
. "$(dirname "$0")/lib.sh"
launch boot_release shot
launch boot_release2
try_patch a1 C2 'hello from patch a1' 1 256
try_patch a2 C3 'hello from patch a1' 2 384
echo "--- patches on server:"; (cd $APP; $SB patches list --release-version $VERSION 2>&1 | tail -20)
cat $NUMS
last=$(tail -1 $NUMS); rollback "${last#* }" rollback_a2
launch rb_learn; launch rb_boot shot; launch rb_boot2
# Native crash check, patch 1 active after the rollback: crash, then relaunch (sends the report), segv then abort.
crash_run() { # $1 = segv|abort
  keyguard_ok; adb shell am force-stop $PKG; sleep 2; adb logcat -c
  adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 15
  # The app must be able to read the trigger: adb creates it as shell, mode 660 (the 213c9dfe run's crash2.sh fix).
  F=/sdcard/Android/data/$PKG/files
  adb shell "mkdir -p $F; chmod 777 $F/.. $F; echo $1 > $F/crash_trigger; chmod 666 $F/crash_trigger"; sleep 8
  echo "--- crash $1: pidof after trigger: '$(adb shell pidof $PKG | tr -d '\r')'"
  adb logcat -d -b all > $R/logs/crash_${1}_full.txt 2>&1
  launch crash_${1}_next
}
crash_run segv
crash_run abort
launch crash_after
echo STEPS_DONE
