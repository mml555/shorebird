# Cell 96785ad1 Android, filesystem backend: a1 code+text asset, a2 code+binary asset, rollback a2.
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
echo STEPS_DONE
