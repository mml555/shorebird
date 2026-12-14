# cspell:words hcppdemo
# HCPP default check: the same app built with the Flutter checkout the CLI installs,
# on a local `stable` branch (upstream #4644) and detached (before it). Read-only for ci-build.
set -uo pipefail
R=~/Developer/shorebird-wt/hcpp-check; CLI=~/Developer/shorebird-wt/cli-hcpp; L=$R/logs
REV=0fcf42b4b1d0b2f010ea016365e0d80e1c57845c; FD=$CLI/bin/cache/flutter/$REV; FLUTTER=$FD/bin/flutter
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ANDROID_HOME=~/Library/Android/sdk
export SHOREBIRD_ARTIFACT_ORIGIN=http://10.0.0.41:8085 CI=true LANG=en_US.UTF-8
# Gradle refuses a plain-http Maven repository unless it is on loopback, so Flutter's
# downloads go through a local forwarding relay (the one the cell 213c9dfe Android run used).
RP=18395; export CELL=213c9dfe0c66a2a78f845686ac85998ec7c9d903 FLUTTER_STORAGE_BASE_URL=http://127.0.0.1:$RP
LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
WAIT=20
until mkdir "$LOCK" 2>/dev/null; do sleep $WAIT; done; echo "hcpp-check pid $$ $(date +%T)" > "$LOCK/owner"
lsof -nP -iTCP:$RP -sTCP:LISTEN >/dev/null 2>&1 && { echo "STOP: port $RP in use"; exit 1; }
# bin/dp_origin.py is selfhost/engine/route_b/evidence/android-cell-213c9dfe/harness/bin/dp_origin.py
python3 -I $R/bin/dp_origin.py $RP http://10.0.0.41:8085 $L/origin.jsonl > $L/origin.out 2>&1 & echo $! > $R/origin.pid
trap 'kill "$(cat $R/origin.pid)" 2>/dev/null; rm -f $R/origin.pid; grep -q "pid $$ " "$LOCK/owner" 2>/dev/null && { rm -f "$LOCK/owner"; rmdir "$LOCK"; }' EXIT
(cd $CLI && git rev-parse HEAD && ./bin/shorebird --version) > $L/bootstrap.log 2>&1 || { echo BOOTSTRAP_FAILED; exit 1; }
echo "after bootstrap: branch=$(git -C $FD symbolic-ref --short -q HEAD || echo DETACHED)"
grep -rn 'EnableHcpp' $FD/packages/flutter_tools/lib $FD/packages/flutter_tools/gradle 2>/dev/null | head -5 > $L/hcpp_key_sites.txt
[ -d $R/app ] || (cd $R && $FLUTTER create --org dev.selfhost --project-name hcppdemo --platforms android app > $L/create.log 2>&1)
AAPT=$(ls -d $ANDROID_HOME/build-tools/*/ | sort -V | tail -1)aapt2
build() { # $1 = label
  (cd $R/app && $FLUTTER --version 2>&1 | head -1 && $FLUTTER clean >/dev/null 2>&1 && $FLUTTER build apk --release -v) > $L/build_$1.log 2>&1
  echo "=== $1: $(head -1 $L/build_$1.log) built=$(grep -c 'Built build/app/outputs' $L/build_$1.log)"
  $AAPT dump xmltree --file AndroidManifest.xml $R/app/build/app/outputs/flutter-apk/app-release.apk > $L/manifest_$1.txt 2>&1
  grep -n -i -A2 'hcpp' $L/manifest_$1.txt || echo "  (no hcpp entry in the built manifest)"
}
build stable
git -C $FD -c advice.detachedHead=false checkout -q --detach $REV && rm -f $FD/bin/cache/flutter.version.json
build detached
git -C $FD checkout -q -B stable $REV && rm -f $FD/bin/cache/flutter.version.json
echo "restored: branch=$(git -C $FD symbolic-ref --short -q HEAD)"
echo HCPP_CHECK_DONE
