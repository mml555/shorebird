D="$(dirname "$0")"; L="$D/../logs"
bash $D/up.sh > $L/up3.out 2>&1; rc=$?; echo "up exit=$rc" >> $L/up3.out
[ $rc = 0 ] && { bash $D/crash2.sh > $L/crash2.out 2>&1; echo "crash2 exit=$?" >> $L/crash2.out; }
bash $D/down.sh > $L/down.out 2>&1
bash $D/dp.sh > $L/dp.out 2>&1
echo REST_DONE
