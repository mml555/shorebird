# Cell e6e7c334 x86_64 EMULATOR ANDROID run (2026-12-01), CLI = the runtime checkout at 4a1ee69a made by the clean bootstrap from tag selfhost-v3.1.0 (f6f6e2bb). The arm64 phone run is android-cell-e6e7c334.
export R=~/Developer/shorebird-wt/devrun/android-x64-e6e7c334; export CLI=~/Developer/shorebird-wt/clean-v310/runtime; export PATH=/opt/homebrew/bin:$PATH
export CELL=e6e7c33421330e22480048899a7bb83d2bf7305f FLUTTER_REV=a80b03bc207fdf86848e02bf145295a9e23c2463
export ADB=~/Library/Android/sdk/platform-tools/adb DEV=localhost:15585; export PKG=dev.selfhost.untab.android; export VERSION=1.0.0+1
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"; export ANDROID_HOME=~/Library/Android/sdk
# The device reaches the server through `adb reverse`, so host and device use the same URL.
export PORT=18290 BASE=http://localhost:18290
export HTTPS_PROXY=http://127.0.0.1:18188 HTTP_PROXY=http://127.0.0.1:18188 NO_PROXY=localhost,127.0.0.1,10.0.0.41,10.0.0.115,10.0.0.242
export JAVA_TOOL_OPTIONS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=18188 -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=18188 -Dhttp.nonProxyHosts=localhost|127.*|10.0.0.41"
export SHOREBIRD_ARTIFACT_ORIGIN=http://127.0.0.1:18185; export FLUTTER_STORAGE_BASE_URL=http://127.0.0.1:18185
export CI=true LANG=en_US.UTF-8; export SB=$CLI/bin/shorebird
export FLUTTER=$CLI/bin/cache/flutter/$FLUTTER_REV/bin/flutter
export LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
. $R/secrets.sh; export SHOREBIRD_HOSTED_URL=$BASE SHOREBIRD_TOKEN=${API_KEY:-}
lock()   { until mkdir "$LOCK" 2>/dev/null; do sleep 20; done; echo "devrun-e6e7c334-androidx64 pid $$ $(date +%T) $*" > "$LOCK/owner"; }
unlock() { grep -q "pid $$ " "$LOCK/owner" 2>/dev/null && { rm -f "$LOCK/owner"; rmdir "$LOCK"; }; return 0; }
