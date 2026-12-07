# shared by steps.sh. cspell:words logcat pidof KEYGUARD Keyguard NUMS dumpsys keyevent keyguard unlaunchable verif
set -uo pipefail
. "$(dirname "$0")/../env.sh"
export PATH="$CLI/bin:$PATH"
trap unlock EXIT
APP=$R/work/gallery; NUMS=$R/logs/patch_numbers.txt
adb() { $ADB -s $DEV "$@"; }
keyguard_ok() { # a secure keyguard makes the app unlaunchable; wait for the owner, never bypass
  adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1; sleep 1
  for i in $(seq 1 90); do adb shell dumpsys window | grep -q 'isKeyguardShowing=true' || return 0; [ $i = 1 ] && echo "KEYGUARD SHOWING $(date +%T): waiting for an unlock"; sleep 20; adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1; done
  echo "KEYGUARD SHOWING for 30 minutes: stopping, not bypassing"; touch $R/KEYGUARD_STOP; exit 99
}
launch() { # $1 = name; $2 = "shot" to pull a screenshot while it runs
  [ -f $R/KEYGUARD_STOP ] && exit 99
  keyguard_ok
  adb shell am force-stop $PKG; sleep 2
  adb logcat -c
  adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  if [ "${2:-}" = shot ]; then sleep 12; adb shell screencap -p /sdcard/assets_shot.png >/dev/null 2>&1; adb pull /sdcard/assets_shot.png $R/shots/$1.png >/dev/null 2>&1; adb shell rm -f /sdcard/assets_shot.png; sleep 13; else sleep 25; fi
  pid=$(adb shell pidof $PKG | tr -d '\r'); echo "pid=${pid:-NONE}" > $R/logs/$1.pid
  if [ -n "$pid" ]; then adb logcat -d --pid=$pid > $R/logs/$1.txt 2>&1; else adb logcat -d | grep -aE "$PKG|AndroidRuntime|FATAL|libc.*Fatal" > $R/logs/$1.txt 2>&1; fi
  echo "--- $1: $(cat $R/logs/$1.pid); $(grep -aoE 'applied [0-9]+/[0-9]+ targets|no active patch|current_patch_number: [A-Za-z(0-9)]+|rolled_back_patch_numbers: [A-Za-z(\[0-9, \])]+' $R/logs/$1.txt | sort -u | tr '\n' ';')"
  grep -aiE 'shorebird|updater|patch|asset|manifest|blob' $R/logs/$1.txt | grep -avE 'shape:' | sed -E 's/^[0-9-]+ [0-9:.]+ +[0-9]+ +[0-9]+ //' | cut -c1-240 | head -16
  grep -aiE 'signature|verif|Unhandled|Exception|FATAL' $R/logs/$1.txt | cut -c1-220 | head -4
  grep -aoE 'shape:[a-z0-9-]+=[^<]*' $R/logs/$1.txt | sort -u | cut -c1-120
}
patch() { # $1 = log name, $2 = variant (C2, C3). Records "name number" in $NUMS when it publishes.
  local name=$1
  python3 -I $R/app/variants.py $APP "$2" || return 1
  lock "patch $name"
  (cd $APP && timeout 2400 nice -n 10 $SB patch android --release-version $VERSION --public-key-path=$R/keys/public.pem --private-key-path=$R/keys/private.pem --no-confirm -v > $R/logs/patch_$name.log 2>&1); rc=$?
  unlock
  echo "patch $name exit=$rc"
  n=$(grep -aoE 'Published Patch [0-9]+' $R/logs/patch_$name.log | grep -oE '[0-9]+$' | tail -1)
  [ -n "$n" ] && echo "$name $n" >> $NUMS
  grep -naiE "ref_order|ref.order|supplement|Published Patch|cannot|refus|warn|Platform: Android" $R/logs/patch_$name.log | cut -c1-260 | tail -24
  return $rc
}
rollback() { # $1 = patch number, $2 = log name
  (cd $APP; $SB patches rollback --release-version $VERSION --patch-number "$1" > $R/logs/$2.log 2>&1); echo "$2 (patch $1) exit=$?"; tail -3 $R/logs/$2.log
}
try_patch() { # $1 name, then write.py args
  local name=$1
  if patch "$@"; then echo "$name PUBLISHED"; launch ${name}_download; launch ${name}_boot shot; launch ${name}_boot2; else echo "$name NOT PUBLISHED (exit above)"; fi
}

dry() { # $1 = log name, $2 = variant; ordering OFF, nothing published: builds the patch and prints its size
  python3 -I $R/app/variants.py $APP "$2" || return 1
  lock "dry $1"
  (cd $APP && env -u SHOREBIRD_SNAPSHOT_ORDER timeout 2400 nice -n 10 $SB patch android --release-version $VERSION --public-key-path=$R/keys/public.pem --private-key-path=$R/keys/private.pem --dry-run --no-confirm -v > $R/logs/dry_$1.log 2>&1); rc=$?
  unlock; echo "dry $1 exit=$rc"; grep -naE "Platform: Android|ref_order|dry run|Dry run" $R/logs/dry_$1.log | cut -c1-240 | tail -6
}
