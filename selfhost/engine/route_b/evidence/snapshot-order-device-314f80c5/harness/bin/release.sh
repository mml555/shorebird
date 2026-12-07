# Flutter's new_gallery (1.2 MB of Dart, as in the e5 measurement) as an Android app dev.selfhost.order, released with
# SHOREBIRD_SNAPSHOT_ORDER=1 (env.sh) against a local filesystem-backend server. Writes only under $R.
set -uo pipefail
. "$(dirname "$0")/../env.sh"
export PATH="$CLI/bin:$PATH"
trap unlock EXIT
die(){ echo "RELEASE STOP: $*"; exit 1; }
APP=$R/work/gallery; rm -rf $R/work; mkdir -p $R/work; cd $R/work
SRC=$CLI/bin/cache/flutter/$FLUTTER_REV/dev/integration_tests/new_gallery
mkdir gallery; cp -R $SRC/lib $SRC/pubspec.yaml gallery/
# Outside the Flutter workspace: no workspace resolution; the asset packages (rally_assets, shrine_images, ...) are not dependencies here, so drop their entries.
python3 -I - $APP/pubspec.yaml <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = s.replace('resolution: workspace\n', '')
s = s.replace('google_fonts: any', 'google_fonts: 6.3.3')  # newer google_fonts needs material_ui, which this Flutter does not ship
s = re.sub(r'    - packages/[^\n]*\n', '', s)
s = re.sub(r'\n  assets:\n(?=\n|  fonts:|\S)', '\n', s)
s = re.sub(r'\n  fonts:\n.*\Z', '\n', s, flags=re.S)  # the icon font also lives in the asset package
open(p, 'w').write(s)
PY
perl -pi -e "s/^version: .*/version: $VERSION/" $APP/pubspec.yaml
$FLUTTER create --org dev.selfhost --project-name gallery --platforms=android $APP > $R/logs/create.log 2>&1 || die "flutter create"
G=$(ls $APP/android/app/build.gradle*)
perl -pi -e 's/applicationId\s*=?\s*"dev\.selfhost\.gallery"/applicationId = "dev.selfhost.order"/' $G
grep -q 'dev.selfhost.order' $G || die "applicationId not rewritten"
perl -pi -e 's/android:label="[^"]*"/android:label="order-314f80c5" android:usesCleartextTraffic="true" android:allowBackup="false"/' $APP/android/app/src/main/AndroidManifest.xml
APP_ID=$(curl -fsS -m 20 -X POST "$BASE/api/v1/apps" -H "Authorization: Bearer $API_KEY" -H 'Content-Type: application/json' -d '{"display_name":"order-314f80c5"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["id"])') || die "create app"
printf 'app_id: %s\nbase_url: %s\n' $APP_ID $BASE > $APP/shorebird.yaml
python3 -I $CLI/selfhost/scripts/lib/add_shorebird_asset.py $APP/pubspec.yaml
echo "APP_ID=$APP_ID" > $R/app.env
python3 -I $R/app/variants.py $APP C1 || die "write app"
cd $APP
$FLUTTER pub get > $R/logs/pubget.log 2>&1 || { tail -20 $R/logs/pubget.log; die "pub get"; }
$SB doctor --fix > $R/logs/doctor.log 2>&1; grep -c INTERNET android/app/src/main/AndroidManifest.xml | sed 's/^/INTERNET manifest entries: /'
lock release; timeout 3600 nice -n 10 $SB release android --artifact apk --public-key-path=$R/keys/public.pem --no-confirm -v > $R/logs/release.log 2>&1; rc=$?
unlock; echo "release exit=$rc"; tail -6 $R/logs/release.log | cut -c1-240
[ $rc = 0 ] || die "shorebird release"
curl -fsS -m 20 "$BASE/api/v1/apps/$APP_ID/releases" -H "Authorization: Bearer $API_KEY" > $R/logs/releases.json; head -c 1500 $R/logs/releases.json; echo
APK=$(find build/app/outputs -name '*.apk' | head -1); echo "APK=$APK"; cp "$APK" $R/release.apk; shasum -a 256 $R/release.apk
$ADB -s $DEV uninstall $PKG 2>&1 | tail -1
$ADB -s $DEV install -r $R/release.apk 2>&1 | tail -2
echo RELEASE_DONE
