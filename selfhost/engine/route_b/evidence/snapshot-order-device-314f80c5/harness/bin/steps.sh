# cspell:words NUMS
# Cell 314f80c5, SHOREBIRD_SNAPSHOT_ORDER=1 for the release and the patches: p1 changes code in one function body,
# p2 adds a widget class (the case that shrank most); then p2 is rolled back. The same two patches are then built
# once more with ordering off (--dry-run, nothing published) to compare sizes.
. "$(dirname "$0")/lib.sh"
launch boot_release shot
launch boot_release2
try_patch p1 C2
try_patch p2 C3
echo "--- patches on server:"; (cd $APP; $SB patches list --release-version $VERSION 2>&1 | tail -20)
cat $NUMS
last=$(tail -1 $NUMS); rollback "${last#* }" rollback_p2
launch rb_learn; launch rb_boot shot; launch rb_boot2
dry off_p1 C2
dry off_p2 C3
echo STEPS_DONE
