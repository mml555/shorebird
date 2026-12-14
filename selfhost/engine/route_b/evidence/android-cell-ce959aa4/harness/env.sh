# Cell ce959aa4 PHYSICAL ANDROID run, CLI 2c5ded30.
export R=~/Developer/shorebird-wt/devrun/android-cell-ce959aa4; export CLI=~/Developer/shorebird-wt/devrun-android-ce959aa4; export PATH=/opt/homebrew/bin:$PATH
export CELL=ce959aa4a15befaa042051b4ad849cb790004ced FLUTTER_REV=6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc
export ADB=~/Library/Android/sdk/platform-tools/adb DEV=<serial>; export PKG=dev.selfhost.assets.android; export VERSION=1.0.0+1
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"; export ANDROID_HOME=~/Library/Android/sdk
# The device reaches the server through `adb reverse`, so host and device use the same URL.
export PORT=18390 BASE=http://localhost:18390
export HTTPS_PROXY=http://127.0.0.1:18388 HTTP_PROXY=http://127.0.0.1:18388 NO_PROXY=localhost,127.0.0.1,10.0.0.41,<mac-lan-ip>
export JAVA_TOOL_OPTIONS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=18388 -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=18388 -Dhttp.nonProxyHosts=localhost|127.*|10.0.0.41"
export SHOREBIRD_ARTIFACT_ORIGIN=http://127.0.0.1:18385; export FLUTTER_STORAGE_BASE_URL=http://127.0.0.1:18385
export CI=true LANG=en_US.UTF-8; export SB=$CLI/bin/shorebird
export FLUTTER=$CLI/bin/cache/flutter/$FLUTTER_REV/bin/flutter
export LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
lock()   { until mkdir "$LOCK" 2>/dev/null; do sleep 20; done; echo "devrun-cell-ce959aa4-android pid $$ $(date +%T) $*" > "$LOCK/owner"; }
unlock() { grep -q "pid $$ " "$LOCK/owner" 2>/dev/null && { rm -f "$LOCK/owner"; rmdir "$LOCK"; }; return 0; }
. $R/secrets.sh  # secrets removed; export SHOREBIRD_HOSTED_URL=$BASE SHOREBIRD_TOKEN=${API_KEY:-}
