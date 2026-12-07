# Cell 314f80c5 PHYSICAL ANDROID run (2026-12-07, S3 backend), CLI 22ed9b999 (#427 merge; run-314f80c5/cli; see ../cli_revision.txt).
export R=~/Developer/shorebird-wt/devrun/android-assets-s3-314f80c5; export CLI=~/Developer/shorebird-wt/devrun/run-314f80c5/cli; export PATH=/opt/homebrew/bin:$PATH
export CELL=314f80c580a9029cbe0c558eaad58602eca926c1 FLUTTER_REV=928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3
export ADB=~/Library/Android/sdk/platform-tools/adb DEV=<adb-serial>; export PKG=dev.selfhost.assets.s3; export VERSION=1.0.0+1
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"; export ANDROID_HOME=~/Library/Android/sdk
# The device reaches the server through `adb reverse`, so host and device use the same URL.
export PORT=18290 BASE=http://localhost:18290
export HTTPS_PROXY=http://127.0.0.1:18188 HTTP_PROXY=http://127.0.0.1:18188 NO_PROXY=localhost,127.0.0.1,<ci-build-ip>,<mac-lan-ip>,<other-lan-ip>
export JAVA_TOOL_OPTIONS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=18188 -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=18188 -Dhttp.nonProxyHosts=localhost|127.*|<ci-build-ip>"
export SHOREBIRD_ARTIFACT_ORIGIN=http://127.0.0.1:18185; export FLUTTER_STORAGE_BASE_URL=http://127.0.0.1:18185
export CI=true LANG=en_US.UTF-8; export SB=$CLI/bin/shorebird
export FLUTTER=$CLI/bin/cache/flutter/$FLUTTER_REV/bin/flutter
export LOCK=~/Developer/shorebird-wt/tmp/heavy.lock
. $R/secrets.sh; export SHOREBIRD_HOSTED_URL=$BASE SHOREBIRD_TOKEN=${API_KEY:-}
lock()   { until mkdir "$LOCK" 2>/dev/null; do sleep 20; done; echo "devrun-assets-s3-314f80c5 pid $$ $(date +%T) $*" > "$LOCK/owner"; }
unlock() { grep -q "pid $$ " "$LOCK/owner" 2>/dev/null && { rm -f "$LOCK/owner"; rmdir "$LOCK"; }; return 0; }

# S3 backend: SeaweedFS (the supported scale store; Docker Hub no longer serves minio/minio) in a container, bound to loopback.
# The device reaches it through the recording fault proxy on the Mac's LAN address (S3_PUBLIC_ENDPOINT); the server through loopback.
export LAN_IP=<mac-lan-ip> S3_PORT=19000 S3_PROXY_PORT=9001 SRV_PROXY_PORT=18291
export S3_PUBLIC_ENDPOINT=http://$LAN_IP:$S3_PROXY_PORT
. $R/s3secrets.sh
