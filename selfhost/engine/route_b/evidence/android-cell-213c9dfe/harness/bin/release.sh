# The asset app as an ordinary Android app (applicationId dev.selfhost.assets.android): flutter create, two assets,
# `shorebird doctor --fix`, then `shorebird release android --artifact apk` against a server with asset patching on.
set -uo pipefail
. "$(dirname "$0")/../env.sh"
export PATH="$CLI/bin:$PATH"
trap unlock EXIT
die(){ echo "RELEASE STOP: $*"; exit 1; }
APP=$R/work/assetsdemo; rm -rf $R/work; mkdir -p $R/work; cd $R/work
$FLUTTER create --org dev.selfhost --project-name assetsdemo --platforms=android assetsdemo > $R/logs/create.log 2>&1 || die "flutter create"
rm -rf $APP/test
perl -pi -e "s/^version: .*/version: $VERSION/" $APP/pubspec.yaml
G=$(ls $APP/android/app/build.gradle*)
perl -pi -e 's/applicationId\s*=?\s*"dev\.selfhost\.assetsdemo"/applicationId = "dev.selfhost.assets.android"/' $G
grep -q 'dev.selfhost.assets.android' $G || die "applicationId not rewritten"
perl -pi -e 's/android:label="[^"]*"/android:label="assets-android-213c9dfe" android:usesCleartextTraffic="true" android:allowBackup="false"/' $APP/android/app/src/main/AndroidManifest.xml
APP_ID=$(curl -fsS -m 20 -X POST "$BASE/api/v1/apps" -H "Authorization: Bearer $API_KEY" -H 'Content-Type: application/json' -d '{"display_name":"assets-android-213c9dfe"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])') || die "create app"
printf 'app_id: %s\nbase_url: %s\ncrash_reporting: true\n' $APP_ID $BASE > $APP/shorebird.yaml
python3 -I $CLI/selfhost/scripts/lib/add_shorebird_asset.py $APP/pubspec.yaml
python3 -I $R/app/add_assets.py $APP/pubspec.yaml || die "pubspec assets"
grep -nA4 '^  assets:' $APP/pubspec.yaml
echo "APP_ID=$APP_ID" > $R/app.env
python3 -I $R/app/write.py $APP C1 'hello from the release' 1 256 || die "write app"
cd $APP
$FLUTTER pub add crypto > $R/logs/pubadd.log 2>&1 || die "pub add crypto"
$FLUTTER analyze --no-fatal-infos lib > $R/logs/analyze.log 2>&1 || { cat $R/logs/analyze.log; die "analyze"; }
$SB doctor --fix > $R/logs/doctor.log 2>&1; grep -c INTERNET android/app/src/main/AndroidManifest.xml | sed 's/^/INTERNET manifest entries: /'
lock release; timeout 3600 nice -n 10 $SB release android --artifact apk --public-key-path=$R/keys/public.pem --no-confirm -v > $R/logs/release.log 2>&1; rc=$?
unlock; echo "release exit=$rc"; tail -6 $R/logs/release.log | cut -c1-240
[ $rc = 0 ] || die "shorebird release"
curl -fsS -m 20 "$BASE/api/v1/apps/$APP_ID/releases" -H "Authorization: Bearer $API_KEY" > $R/logs/releases.json; head -c 1500 $R/logs/releases.json; echo
APK=$(find build/app/outputs -name '*.apk' | head -1); echo "APK=$APK"; cp "$APK" $R/release.apk; shasum -a 256 $R/release.apk
# Our own test app only.
$ADB -s $DEV uninstall $PKG 2>&1 | tail -1
$ADB -s $DEV install -r $R/release.apk 2>&1 | tail -2
echo RELEASE_DONE
