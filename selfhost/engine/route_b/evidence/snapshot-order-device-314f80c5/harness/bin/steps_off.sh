# Ordering OFF for the same two edits, published as patches 3 and 4 only to read their sizes (--dry-run printed none); the app is not launched.
. "$(dirname "$0")/lib.sh"
off() { # $1 = log name, $2 = variant
  python3 -I $R/app/variants.py $APP "$2" || return 1
  lock "off $1"
  (cd $APP && env -u SHOREBIRD_SNAPSHOT_ORDER timeout 2400 nice -n 10 $SB patch android --release-version $VERSION --public-key-path=$R/keys/public.pem --private-key-path=$R/keys/private.pem --no-confirm -v > $R/logs/patch_$1.log 2>&1); rc=$?
  unlock; echo "patch $1 exit=$rc"
  grep -aE "Platform: Android|Published Patch|base_ref_order=" $R/logs/patch_$1.log | cut -c1-200 | sort -u
}
off off_p1 C2
off off_p2 C3
echo STEPS_OFF_DONE
