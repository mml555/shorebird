D="$(dirname "$0")"; L="$D/../logs"
bash $D/up.sh > $L/up2.out 2>&1; rc=$?; echo "up exit=$rc" >> $L/up2.out
if [ $rc = 0 ]; then bash $D/steps.sh > $L/steps.out 2>&1; echo "steps exit=$?" >> $L/steps.out; fi
bash $D/down.sh > $L/down.out 2>&1
echo RESUME_DONE
