# Native crash check, rerun: the first run's trigger file was created by adb as shell, mode 660 in a shell-owned
# dir, which the app cannot read, so nothing crashed. Here the dir is 777 and the file 666 (the app deletes it).
. "$(dirname "$0")/lib.sh"
crash_run() { # $1 = segv|abort
  keyguard_ok; adb shell am force-stop $PKG; sleep 2; adb logcat -c
  adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 15
  before=$(adb shell pidof $PKG | tr -d '\r')
  F=/sdcard/Android/data/$PKG/files
  adb shell "mkdir -p $F; chmod 777 $F/.. $F; echo $1 > $F/crash_trigger; chmod 666 $F/crash_trigger"; sleep 8
  echo "--- crash $1: pid before trigger '$before', after '$(adb shell pidof $PKG | tr -d '\r')'"
  adb logcat -d -b all > $R/logs/crash2_${1}_full.txt 2>&1
  grep -aE 'shape:crash|Fatal signal|DEBUG +: (signal|Abort message)|tombstone' $R/logs/crash2_${1}_full.txt | cut -c1-200 | head -6
  launch crash2_${1}_next
}
adb install -r $R/release.apk | tail -1
launch crash2_reinstalled
crash_run segv
crash_run abort
launch crash2_after
echo CRASH2_DONE
