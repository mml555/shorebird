# cspell:words OFFOFF offoff
# Ordering OFF release (2.0.0+1, release_off.sh) and the same two edits built with ordering OFF, published as patches 1 and 2 of that release only to read their sizes. Not launched.
. "$(dirname "$0")/lib.sh"
unset SHOREBIRD_SNAPSHOT_ORDER; export VERSION=2.0.0+1; APP=$R/work_off/gallery
off() { python3 -I $R/app/variants.py $APP "$2" || return 1
  lock "offoff $1"
  (cd $APP && timeout 2400 nice -n 10 $SB patch android --release-version $VERSION --public-key-path=$R/keys/public.pem --private-key-path=$R/keys/private.pem --no-confirm -v > $R/logs/patch_$1.log 2>&1); rc=$?
  unlock; echo "patch $1 exit=$rc"
  grep -aE "Platform: Android|Published Patch|base_ref_order=" $R/logs/patch_$1.log | cut -c1-200 | sort -u
}
off offoff_p1 C2
off offoff_p2 C3
echo STEPS_OFFOFF_DONE
