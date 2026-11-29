#!/usr/bin/env bash
# cspell:words Dhttp Dhttps getprop getsockname nullglob genrsa pubout pidof setsid fetchone
# Releases and patches an Android app with this checkout's CLI, against a
# throwaway self-hosted code_push_server, on a phone from ci-build's device pool
# (qa-pool), and checks that the phone runs the patch.
#
#   selfhost/ci/android_pool_e2e.sh
#
# The phone reaches the server through `adb reverse`, so the app's base_url is
# http://127.0.0.1:<port> and the app allows cleartext traffic. Engine
# artifacts come from the CDN mirror (SHOREBIRD_ARTIFACT_ORIGIN). The release is
# built before a phone is checked out, so the pool's phone is held only for
# the install, the patch and the launches.
#
# Settings (environment):
#   QA_POOL_URL                 the device pool, default http://127.0.0.1:5550
#   SHOREBIRD_ARTIFACT_ORIGIN   the CDN mirror, default http://127.0.0.1:8085
#   E2E_POOL_OWNER              the pool reservation's owner name; make it unique
#   E2E_WORK                    scratch directory, default a new one under
#                               $RUNNER_TEMP (or $TMPDIR)
#   E2E_FLUTTER_REVISION        run on this Shorebird Flutter commit instead of the
#                               pinned one (rewrites bin/internal/flutter.version in
#                               this checkout, so use a throwaway one)
#
#   E2E_SCENARIOS               quick (default): release, patch 1, patched boot.
#                               full: also consecutive patches, rollback, version
#                               targeting, signing, a refused native change,
#                               a server outage, a server restart, a staged
#                               rollout, and a backup and restore of the server's
#                               data, each asserted from the device log, the
#                               server API or the CLI's exit code.
#
# Needs java, curl, python3, openssl and timeout on PATH, and adb in
# $ANDROID_HOME/platform-tools. Exits non-zero,
# with the server log, the device log and the pool's lease, on any failure.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
POOL=${QA_POOL_URL:-http://127.0.0.1:5550}
export SHOREBIRD_ARTIFACT_ORIGIN=${SHOREBIRD_ARTIFACT_ORIGIN:-http://127.0.0.1:8085}
SCENARIOS=${E2E_SCENARIOS:-quick}
[[ $SCENARIOS == quick || $SCENARIOS == full ]] || { echo "E2E_SCENARIOS must be quick or full" >&2; exit 2; }
OWNER=${E2E_POOL_OWNER:-shorebird-e2e-$(hostname)-$$}
if [[ -n ${E2E_WORK:-} ]]; then
  WORK=$E2E_WORK
  rm -rf "$WORK"
  mkdir -p "$WORK"
else
  WORK=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/sb-e2e.XXXXXX")
fi
# qa-pool's ttl and wait are minutes. The phone is held for the install, the patches and the launches. The
# checkout asks for a short lease, renewed as soon as the phone is in hand, so a
# checkout a cancelled job leaves behind holds a phone for minutes, not half an
# hour.
CHECKOUT_TTL=10
LEASE_TTL=30
PKG=dev.selfhost.e2e.app
API_KEY=sb_api_e2e_$(openssl rand -hex 16)
[[ -n ${GITHUB_ACTIONS:-} ]] && echo "::add-mask::$API_KEY"
URL_SECRET=$(openssl rand -hex 32)
[[ -n ${GITHUB_ACTIONS:-} ]] && echo "::add-mask::$URL_SECRET"
SERIAL=
ARCH=
DEVICE=
SERVER_PID=
ADB_STARTED=

log() { printf '\n=== %s\n' "$*"; }

# Stops the server and the VM it may have spawned: it runs in its own process
# group (setsid), so the group gets the signal and no child is left behind.
stop_server() {
  [[ -n $SERVER_PID ]] || return 0
  local i
  kill -TERM -- "-$SERVER_PID" 2>/dev/null || true
  for i in $(seq 20); do
    kill -0 -- "-$SERVER_PID" 2>/dev/null || break
    sleep 0.5
    if ((i == 20)); then kill -KILL -- "-$SERVER_PID" 2>/dev/null || true; fi
  done
  # A server killed by a signal exits non-zero; that is expected here.
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=
  return 0
}

cleanup() {
  local status=$?
  set +e
  # On failure, read the phone and its lease before releasing it: the release
  # resets the phone to its snapshot. Bounded, as the phone may be wedged, and
  # skipped when the job got SIGINT or SIGTERM (cancelled or timed out): the runner
  # kills it seconds later, and the release must go out first.
  local diagnose=
  ((status != 0 && status != 130 && status != 143)) && diagnose=1
  if [[ -n $diagnose && -n $ADB_STARTED ]]; then
    timeout 10 adb -s "$SERIAL" logcat -d 2>/dev/null |
      grep -E 'flutter|shorebird|AndroidRuntime' | tail -60 >"$WORK/device.log"
  fi
  if [[ -n $diagnose && -n $DEVICE ]]; then
    curl -sS --max-time 5 "$POOL/lease?device=$DEVICE" >"$WORK/lease.json" 2>&1
  fi
  # The release resets the phone, so the app needs no uninstall.
  if ! curl -fsS --max-time 15 -X POST "$POOL/release?owner=$OWNER" >/dev/null 2>&1 && [[ -n $DEVICE ]]; then
    echo "::warning::could not release $DEVICE (owner $OWNER); the pool frees it when its lease runs out"
  fi
  if [[ $status -ne 0 ]]; then
    log "FAILED (exit $status); server log tail"
    tail -40 "$WORK/server.log" 2>/dev/null
    if [[ -n $diagnose && -n $ADB_STARTED ]]; then
      log "device log before release (flutter and updater lines)"
      cat "$WORK/device.log" 2>/dev/null
    fi
    if [[ -n $diagnose && -n $DEVICE ]]; then
      log "pool lease of $DEVICE before release"
      cat "$WORK/lease.json" 2>/dev/null
      echo
    fi
  fi
  stop_server
  rm -rf "$WORK/keys"
  # Only the job's own adb server, never the default one on 5037.
  [[ -n $ADB_STARTED ]] && timeout 15 adb kill-server >/dev/null 2>&1
  exit "$status"
}
trap cleanup EXIT

# A free port from the kernel's ephemeral range, which ci-build's egress rules let
# a job use on loopback (selfhost/ci-host/bin/gha-egress-apply).
free_port() {
  python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}

# Waits up to $3 seconds for the device log since $2 (device time, seconds)
# to show a line matching $1.
wait_log() {
  local pattern=$1 since=$2 limit=$3 start=$SECONDS out
  while :; do
    # Captured first: `logcat | grep -q` fails under pipefail once grep stops
    # reading a long log.
    out=$(timeout 30 adb -s "$SERIAL" logcat -d -T "$since.000" 2>/dev/null) || true
    if grep -qE "$pattern" <<<"$out"; then
      echo "seen: $pattern"
      return 0
    fi
    if ((SECONDS - start > limit)); then
      echo "no device log line matching '$pattern' within ${limit}s" >&2
      return 1
    fi
    sleep 3
  done
}

# Cold-starts the app and sets LAUNCHED_AT to the device time just before the
# launch. Called directly, not in $(...), so set -e covers each step.
LAUNCHED_AT=
# Runs an idempotent adb command (adb -s $SERIAL "$@") with a 30 s timeout, up
# to three times. A pool phone's adb connection now and then wedges: the
# command hangs past its timeout (exit 124), which under set -e used to end a
# run in the middle of a scenario. Between tries the connection is re-made and
# the lease renewed. Only a successful try's output is printed, so a try that
# printed and then hung can't leave its output in the caller's $(...).
adb_try() {
  local try rc out
  for try in 1 2 3; do
    rc=0
    out=$(timeout 30 adb -s "$SERIAL" "$@") && { printf '%s\n' "$out"; return 0; } || rc=$?
    echo "adb $1 $2 failed (exit $rc), try $try of 3" >&2
    ((try < 3)) || break
    adb_recover
  done
  return "$rc"
}
# Re-makes a wedged adb connection and renews the lease. Never fails.
adb_recover() {
  renew || true
  timeout 15 adb -s "$SERIAL" reconnect >/dev/null 2>&1 || true
  timeout 15 adb -s "$SERIAL" wait-for-device >/dev/null 2>&1 || true
  sleep 2
}
adb_shell() { adb_try shell "$@"; }
# The device log since the launch at epoch second $1. A capture that fails ends
# the run, rather than handing `lacks` an empty log it would pass.
device_log() { adb_try logcat -d -T "$1.000"; }
launch() {
  adb_shell am force-stop "$PKG"
  # An empty buffer, so no line of the previous launch can be read as this one's.
  timeout 30 adb -s "$SERIAL" logcat -c || true
  LAUNCHED_AT=$(adb_shell date +%s)
  LAUNCHED_AT=${LAUNCHED_AT//$'\r'/}
  [[ $LAUNCHED_AT =~ ^[0-9]+$ ]] || { echo "bad device time '$LAUNCHED_AT'" >&2; return 1; }
  # monkey starts the launcher activity; a retry after the app started only
  # re-delivers the intent to it (unless the app died in between).
  adb_shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null
}

renew() { curl -fsS --max-time 15 -X POST "$POOL/renew?owner=$OWNER&ttl=$LEASE_TTL" >/dev/null; }

# Cold-starts the app, waits for the Dart line $1 and for the updater's update
# thread to finish (so a download or a rollback has happened), and keeps the
# launch's device log in BOOT_LOG for has and lacks. The wait for the update
# thread also bounds a server that hangs.
BOOT_LOG=
boot() {
  renew
  launch
  wait_log "$1" "$LAUNCHED_AT" 60
  wait_log 'Update thread finished with status' "$LAUNCHED_AT" 120
  BOOT_LOG=$(device_log "$LAUNCHED_AT")
}
# What the launch's log must hold (waited for, as the launch path and the update
# thread log on their own schedules) or must not hold (read after the update
# thread finished).
has() {
  wait_log "$1" "$LAUNCHED_AT" 30
}
lacks() {
  BOOT_LOG=$(device_log "$LAUNCHED_AT")
  grep -qE "$1" <<<"$BOOT_LOG" || { echo "ok: log has no '$1'"; return 0; }
  echo "FAIL: found a line matching '$1' in this launch's log" >&2
  grep -E "$1" <<<"$BOOT_LOG" | tail -10 >&2
  return 1
}
expect_equal() {
  [[ $1 == "$2" ]] && { echo "ok: $3: $1"; return 0; }
  echo "FAIL: $3: got '$1', want '$2'" >&2
  return 1
}

# The server's own answer to the device's patch check ($1 release version, $2
# the patch the device runs, $3 the client id, default a probe's): "<patch
# number or none> <rolled back numbers>".
patch_check() {
  local out client=${3:-e2e-probe}
  out=$(curl -fsS --max-time 15 -X POST "$BASE/api/v1/patches/check" -H 'Content-Type: application/json' \
    -d "{\"app_id\":\"$app_id\",\"release_version\":\"$1\",\"platform\":\"android\",\"arch\":\"$ARCH\",\"channel\":\"stable\",\"client_id\":\"$client\",\"current_patch_number\":$2}")
  python3 -c 'import json,sys; d = json.load(sys.stdin); p = d.get("patch"); print(p["number"] if p else "none", d.get("rolled_back_patch_numbers"))' <<<"$out"
}
# The sha256 of the artifact the server's check offers for release version $1 at
# current patch $2, downloaded through its signed download_url.
patch_artifact_sha() {
  local url
  url=$(curl -fsS --max-time 15 -X POST "$BASE/api/v1/patches/check" -H 'Content-Type: application/json' \
    -d "{\"app_id\":\"$app_id\",\"release_version\":\"$1\",\"platform\":\"android\",\"arch\":\"$ARCH\",\"channel\":\"stable\",\"client_id\":\"e2e-probe\",\"current_patch_number\":$2}" |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["patch"]["download_url"])')
  curl -fsS --max-time 60 "$url" | sha256sum | cut -d' ' -f1
}
api() { curl -fsS --max-time 30 -H "Authorization: Bearer $API_KEY" "$@"; }
# The patch numbers the server holds for release version $1, e.g. "1 2".
server_patches() {
  local rid
  rid=$(api "$BASE/api/v1/apps/$app_id/releases" |
    python3 -c 'import json,sys; v = sys.argv[1]; print(next(r["id"] for r in json.load(sys.stdin)["releases"] if r["version"] == v))' "$1")
  api "$BASE/api/v1/apps/$app_id/releases/$rid/patches" |
    python3 -c 'import json,sys; print(" ".join(str(p["number"]) for p in sorted(json.load(sys.stdin)["patches"], key=lambda p: p["number"])))'
}
# The release versions the server lists, sorted, e.g. "0.1.0+1 0.2.0+2".
server_releases() {
  api "$BASE/api/v1/apps/$app_id/releases" |
    python3 -c 'import json,sys; print(" ".join(sorted(r["version"] for r in json.load(sys.stdin)["releases"])))'
}
# The id of patch number $2 of release version $1.
patch_id_of() {
  local rid
  rid=$(api "$BASE/api/v1/apps/$app_id/releases" |
    python3 -c 'import json,sys; v = sys.argv[1]; print(next(r["id"] for r in json.load(sys.stdin)["releases"] if r["version"] == v))' "$1")
  api "$BASE/api/v1/apps/$app_id/releases/$rid/patches" |
    python3 -c 'import json,sys; n = int(sys.argv[1]); print(next(p["id"] for p in json.load(sys.stdin)["patches"] if p["number"] == n))' "$2"
}
# The rollout bucket of a client, 0..9999, as rollout.dart in code_push_server
# computes it: the first four bytes of sha256("app:channel:patch:client"), big
# endian, masked to 31 bits, modulo 10000. A client is offered a partial rollout
# of R percent when its bucket is below R * 100.
bucket_of() { # app channel patch client
  python3 -I -c 'import hashlib,sys; d = hashlib.sha256(":".join(sys.argv[1:5]).encode()).digest(); print((int.from_bytes(d[:4], "big") & 0x7fffffff) % 10000)' "$@"
}
# The highest id in the server's events table (0 when empty).
max_event_id() {
  python3 -I - "$WORK/server-data/code_push.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True, timeout=10)
print(db.execute("SELECT COALESCE(MAX(id), 0) FROM events").fetchone()[0])
PY
}
# The client id the phone's updater sent the server for release version $1, in
# an event newer than id $2 (default 0): it is in the events the updater posts,
# which the server stores (events table). A reinstall gets a new client id, so
# $2 keeps an earlier install's id from answering.
device_client_id() {
  local cid='' i
  for i in $(seq 30); do
    cid=$(python3 -I - "$WORK/server-data/code_push.db" "$app_id" "$1" "${2:-0}" <<'PY' || true
import sqlite3, sys
db = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True, timeout=10)
row = db.execute("SELECT client_id FROM events WHERE app_id = ? AND release_version = ? "
                 "AND id > ? AND client_id IS NOT NULL AND client_id != '' ORDER BY id DESC LIMIT 1",
                 (sys.argv[2], sys.argv[3], int(sys.argv[4]))).fetchone()
print(row[0] if row else "")
PY
)
    [[ -n $cid ]] && break
    sleep 2
  done
  [[ -n $cid ]] || { echo "no event from the phone with a client_id for $1 in the server's events" >&2; return 1; }
  printf '%s\n' "$cid"
}
# Runs a CLI command that must exit with code $1 and print $2 (a fixed string);
# its output goes to OUT. Any other failure (a typo, a crash) does not pass.
OUT=
RC=0
must_fail() {
  local want_rc=$1 want_text=$2
  shift 2
  RC=0
  OUT=$("$@" 2>&1) || RC=$?
  printf '%s\n' "$OUT" | tail -15
  [[ $RC == "$want_rc" ]] || { echo "FAIL: '$*' exited $RC, want $want_rc" >&2; return 1; }
  grep -qF -- "$want_text" <<<"$OUT" || { echo "FAIL: no '$want_text' in the output of '$*'" >&2; return 1; }
  echo "ok: exit $RC with '$want_text'"
}
# The app's Dart source: a line to print and, when $2 is given, a class and a
# function with real logic behind it.
write_main() {
  cat >"$APP/lib/main.dart" <<DART
class Greeter {
  const Greeter(this.tag);
  final String tag;
  String greet(int n) => '\$tag-\${_fib(n)}';
}

int _fib(int n) => n < 2 ? n : _fib(n - 1) + _fib(n - 2);

void main() {
  print('$1:\${const Greeter('g').greet($2)}');
}
DART
}
# Releases the app as version $1 with its main.dart as written, and keeps the APK.
release_apk() {
  perl -pi -e "s/^version: .*/version: $1/" "$APP/pubspec.yaml"
  # A self-hosted release with no key is refused, so a release that is not
  # given one (--public-key-path) says it ships unsigned.
  local sign_args=(--no-patch-signing)
  (( $# > 2 )) && sign_args=()
  "$SB" release android --artifact apk --no-confirm ${sign_args[@]+"${sign_args[@]}"} "${@:3}"
  cp "$APP/build/app/outputs/flutter-apk/app-release.apk" "$WORK/$2.apk"
}
# Prints yes or no: is the app installed? Fails when adb can't answer. The
# whole package list must include the platform package `android`, so an adb
# that exits 0 with empty or cut-off output fails here instead of reading as
# "not installed". tr drops the CRs adb adds; -x matches the whole line, so a
# package whose name starts with $PKG doesn't count.
installed() {
  local out
  out=$(adb_shell pm list packages) || return 1
  out=$(tr -d '\r' <<<"$out")
  grep -qxF 'package:android' <<<"$out" || { echo "pm list packages answered without package:android" >&2; return 1; }
  if grep -qxF "package:$PKG" <<<"$out"; then echo yes; else echo no; fi
}
# Installs the kept APK $1 fresh (the old app's updater state goes with it).
# The app must be gone before the install: a wedged uninstall used to be
# ignored, so a lower version code went on top of a higher one and failed as
# INSTALL_FAILED_VERSION_DOWNGRADE. An uninstall isn't idempotent (a retry on an
# app a hung try already removed exits 1), so its exit status is ignored and the
# package list decides; a failed try re-makes the connection first.
install_apk() {
  local state try
  for try in 1 2 3; do
    state=$(installed) || { echo "FAIL: install_apk $1: adb can't say whether $PKG is installed" >&2; return 1; }
    [[ $state == no ]] && break
    ((try < 3)) || { echo "FAIL: $PKG is still installed after two uninstalls, so $1 can't go on fresh" >&2; return 1; }
    timeout 60 adb -s "$SERIAL" uninstall "$PKG" >/dev/null 2>&1 || adb_recover
  done
  timeout 300 adb -s "$SERIAL" install -r "$WORK/$1.apk"
}

# The Android build installs SDK packages it lacks (build-tools 36 for Flutter
# 3.47), and ci-build's shared SDK isn't writable by jobs. Give the job its own
# SDK: links to the shared one, with build-tools and platforms as directories
# of links it can add to.
if [[ ! -w ${ANDROID_HOME:?set ANDROID_HOME to the Android SDK} ]]; then
  sdk=$WORK/android-sdk
  mkdir -p "$sdk"
  shopt -s nullglob
  for d in "$ANDROID_HOME"/*; do
    n=${d##*/}
    if [[ $n == build-tools || $n == platforms ]]; then
      mkdir -p "$sdk/$n"
      for v in "$d"/*; do ln -s "$v" "$sdk/$n/${v##*/}"; done
    else
      ln -s "$d" "$sdk/$n"
    fi
  done
  shopt -u nullglob
  export ANDROID_HOME=$sdk ANDROID_SDK_ROOT=$sdk
  echo "the shared Android SDK isn't writable; using $sdk over it"
fi
# The runner sets ANDROID_HOME but doesn't put adb on PATH.
export PATH=$ANDROID_HOME/platform-tools:$PATH
command -v adb >/dev/null || { echo "adb not found in $ANDROID_HOME/platform-tools" >&2; exit 1; }

log "CLI and its Flutter"
if [[ -n ${E2E_FLUTTER_REVISION:-} ]]; then
  [[ $E2E_FLUTTER_REVISION =~ ^[0-9a-f]{40}$ ]] || { echo "E2E_FLUTTER_REVISION must be a full commit hash" >&2; exit 2; }
  echo "$E2E_FLUTTER_REVISION" >"$ROOT/bin/internal/flutter.version"
  echo "Flutter overridden to $E2E_FLUTTER_REVISION"
fi
SB=$ROOT/bin/shorebird
# Not SHOREBIRD_DOWNLOAD_URL: the CLI reads it as upstream's layout
# (<url>/shorebird/<engine>/...), which the mirror doesn't serve. The launcher
# falls back to SHOREBIRD_ARTIFACT_ORIGIN by itself.
"$SB" --version
FLUTTER_DIR=$ROOT/bin/cache/flutter/$(cat "$ROOT/bin/internal/flutter.version")
DART=$FLUTTER_DIR/bin/cache/dart-sdk/bin/dart

log "throwaway code_push_server"
(cd "$ROOT/packages/code_push_server" && "$DART" pub get >/dev/null)
PORT=
# Starts the server and waits for it. Without a port it picks one; a port picked
# here can be taken by another job before the server binds it, so a server that
# exits early is started again on a new port. With a port (a restart) it keeps
# it, because the app's base_url names it.
start_server() {
  local attempt keep=${PORT:-}
  for attempt in 1 2 3; do
    [[ -n $keep ]] || PORT=$(free_port)
    BASE=http://127.0.0.1:$PORT
    # shellcheck disable=SC2016 # $1 and $2 are for the inner shell
    API_KEY=$API_KEY URL_SIGNING_SECRET=$URL_SECRET PORT=$PORT PUBLIC_BASE_URL=$BASE \
      DATA_DIR=$WORK/server-data \
      setsid bash -c 'cd "$1" && exec "$2" run bin/server.dart' _ \
      "$ROOT/packages/code_push_server" "$DART" >>"$WORK/server.log" 2>&1 &
    SERVER_PID=$!
    for _ in $(seq 60); do
      curl -fsS --max-time 5 "$BASE/readyz" >/dev/null 2>&1 && return 0
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 2
    done
    stop_server
    echo "the server did not come up on $PORT (attempt $attempt):" >&2
    tail -5 "$WORK/server.log" >&2
  done
  echo "giving up on the server" >&2
  return 1
}
start_server
echo "listening on $BASE"

log "app"
cd "$WORK"
FLUTTER_STORAGE_BASE_URL=$SHOREBIRD_ARTIFACT_ORIGIN "$FLUTTER_DIR/bin/flutter" create \
  --org dev.selfhost.e2e --project-name app --platforms android --empty app >"$WORK/create.log"
APP=$WORK/app
# The version `shorebird release` releases.
perl -pi -e 's/^version: .*/version: 0.1.0+1/' "$APP/pubspec.yaml"
VERSION=$(sed -n 's/^version: *//p' "$APP/pubspec.yaml")
[[ -n $VERSION ]] || { echo "no version in the app's pubspec.yaml" >&2; exit 1; }
echo "void main() { print('SB-E2E-V1'); }" >"$APP/lib/main.dart"
app_json=$(curl -fsS --max-time 30 -X POST "$BASE/api/v1/apps" -H @- \
  -H 'Content-Type: application/json' -d '{"display_name":"android-pool-e2e"}' \
  <<<"Authorization: Bearer $API_KEY")
app_id=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$app_json")
printf 'app_id: %s\nbase_url: %s\n' "$app_id" "$BASE" >"$APP/shorebird.yaml"
python3 -I "$ROOT/selfhost/scripts/lib/add_shorebird_asset.py" "$APP/pubspec.yaml"
# Gradle and Kotlin without long-lived daemons: Gradle's single-use daemon ends
# with each build, and none left by an earlier build (with another SDK path)
# serves this one. Set in
# the job's own Gradle user home, so it also covers Flutter's Gradle plugin,
# an included build that ignores the app's gradle.properties. A Kotlin daemon
# listens on 17001-18000, which ci-build's runner rules don't let a job reach on
# loopback: the plugin's compile waited 22 minutes for it before falling back.
export GRADLE_USER_HOME=$WORK/gradle-home
mkdir -p "$GRADLE_USER_HOME"
printf '%s\n' org.gradle.daemon=false kotlin.compiler.execution.strategy=in-process \
  >"$GRADLE_USER_HOME/gradle.properties"
# The app talks to the server over http://127.0.0.1 (adb reverse).
perl -pi -e 's/<application/<application android:usesCleartextTraffic="true"/' \
  "$APP/android/app/src/main/AndroidManifest.xml"
grep -q 'usesCleartextTraffic="true"' "$APP/android/app/src/main/AndroidManifest.xml"

export SHOREBIRD_HOSTED_URL=$BASE SHOREBIRD_TOKEN=$API_KEY
# Gradle ignores HTTPS_PROXY; hand it the job's proxy as Java properties.
if [[ ${HTTPS_PROXY:-} =~ ^https?://([^:/@]+):([0-9]+)/?$ ]]; then
  export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:-} -Dhttps.proxyHost=${BASH_REMATCH[1]} -Dhttps.proxyPort=${BASH_REMATCH[2]} -Dhttp.proxyHost=${BASH_REMATCH[1]} -Dhttp.proxyPort=${BASH_REMATCH[2]} -Dhttp.nonProxyHosts=localhost|127.*|10.0.2.2"
fi
cd "$APP"

# A new app's release manifest lacks the INTERNET permission the updater needs.
"$SB" doctor --fix
grep -q 'android.permission.INTERNET' android/app/src/main/AndroidManifest.xml

log "release $VERSION"
"$SB" release android --artifact apk --no-confirm --no-patch-signing

if [[ $SCENARIOS == full ]]; then
  cp build/app/outputs/flutter-apk/app-release.apk "$WORK/v1.apk"
  # Everything that needs only the CLI and the server runs before the phone is
  # checked out.
  log "scenario 7: a native change is refused, and nothing is published"
  KT=$(find android/app/src/main -name MainActivity.kt)
  [[ -n $KT ]] || { echo "no MainActivity.kt" >&2; exit 1; }
  cp "$KT" "$WORK/MainActivity.kt.orig"
  perl -0pi -e 's/class MainActivity *: *FlutterActivity\(\)/class MainActivity : FlutterActivity() {\n    override fun onCreate(savedInstanceState: android.os.Bundle?) {\n        android.util.Log.i("SB-E2E-NATIVE", "native change")\n        super.onCreate(savedInstanceState)\n    }\n}/' "$KT"
  grep -q SB-E2E-NATIVE "$KT"
  before=$(server_patches "$VERSION")
  must_fail 70 'Not publishing: native code changed' "$SB" patch android --release-version "$VERSION" --no-confirm
  after=$(server_patches "$VERSION")
  expect_equal "$after" "$before" "the server's patches for $VERSION after the refused native patch"
  cp "$WORK/MainActivity.kt.orig" "$KT"

  log "release 0.2.0+2 (W1) and a signed release 0.3.0+3 (S1)"
  write_main SB-E2E-W1 10
  release_apk 0.2.0+2 v2
  mkdir "$WORK/keys"
  for k in good other; do
    openssl genrsa -out "$WORK/keys/$k.pem" 2048 2>/dev/null
    openssl rsa -in "$WORK/keys/$k.pem" -pubout -out "$WORK/keys/$k.pub.pem" 2>/dev/null
  done
  write_main SB-E2E-S1 10
  release_apk 0.3.0+3 v3 --public-key-path "$WORK/keys/good.pub.pem"
  [[ -s $WORK/keys/good.pub.pem ]]
fi

log "phone from the pool (owner $OWNER)"
# Short server-side waits (2 minutes, plus up to 3 while a stopped phone boots)
# in a loop: a job cancelled mid-request then leaves at most one wait's worth of
# orphaned checkout, and the release in cleanup (by owner) frees any lease that
# did land.
# Gives up after 15 minutes (a try started then can run 5 more), inside the
# job's timeout.
lease=
deadline=$((SECONDS + 15 * 60))
while ((SECONDS < deadline)); do
  rc=0
  lease=$(curl -fsS --max-time 330 -X POST \
    "$POOL/checkout?owner=$OWNER&ttl=$CHECKOUT_TTL&wait=2&why=shorebird+android+e2e" 2>&1) || rc=$?
  ((rc == 0)) && break
  # 7: nothing listens, so waiting won't help.
  ((rc == 7)) && { echo "the device pool at $POOL is unreachable: $lease" >&2; exit 1; }
  echo "no free phone yet (curl exit $rc: $lease)"
  lease=
  sleep 10
done
[[ -n $lease ]] || { echo "no phone within 15 minutes" >&2; exit 1; }
read -r DEVICE SERIAL < <(python3 -c 'import json,sys; d = json.load(sys.stdin); print(d["device"], d["serial"])' <<<"$lease")
[[ -n ${SERIAL:-} ]] || { echo "unexpected checkout answer: $lease" >&2; exit 1; }
echo "checked out $DEVICE ($SERIAL)"
curl -fsS --max-time 15 -X POST "$POOL/renew?owner=$OWNER&ttl=$LEASE_TTL" >/dev/null

# Not adb's default 5037: ci-build's own adb server holds it, and a job may not
# reach it. Started right away, so the port can't be taken in between.
export ANDROID_ADB_SERVER_PORT
ANDROID_ADB_SERVER_PORT=$(free_port)
ADB_STARTED=1
timeout 30 adb start-server
connected=$(timeout 30 adb connect "$SERIAL" 2>&1) || true
echo "$connected"
[[ $connected == *"connected to"* ]] || { echo "adb could not connect to $SERIAL" >&2; exit 1; }
timeout 60 adb -s "$SERIAL" wait-for-device
booted=
for _ in $(seq 60); do
  booted=$(timeout 10 adb -s "$SERIAL" shell getprop sys.boot_completed 2>/dev/null) || true
  [[ ${booted//$'\r'/} == 1 ]] && break
  sleep 2
done
[[ ${booted//$'\r'/} == 1 ]] || { echo "$SERIAL did not finish booting" >&2; exit 1; }
ABI=$(adb_shell getprop ro.product.cpu.abi)
ABI=${ABI//$'\r'/}
echo "$ABI"
case $ABI in
  arm64-v8a) ARCH=aarch64 ;;
  armeabi-v7a) ARCH=arm ;;
  x86_64 | x86) ARCH=$ABI ;;
  *) echo "unknown ABI $ABI" >&2; exit 1 ;;
esac
timeout 30 adb -s "$SERIAL" reverse "tcp:$PORT" "tcp:$PORT"

# In full mode the build directory holds the last release built, not 0.1.0+1.
FIRST_APK=build/app/outputs/flutter-apk/app-release.apk
[[ $SCENARIOS == full ]] && FIRST_APK=$WORK/v1.apk
timeout 300 adb -s "$SERIAL" install -r "$FIRST_APK"
launch
wait_log 'I flutter : SB-E2E-V1' "$LAUNCHED_AT" 60

log "patch 1"
perl -pi -e "s/^version: .*/version: $VERSION/" pubspec.yaml
if [[ $SCENARIOS == full ]]; then
  # A new class and function and different logic, not just another string.
  write_main SB-E2E-V2 10
else
  echo "void main() { print('SB-E2E-V2'); }" >lib/main.dart
fi
"$SB" patch android --release-version "$VERSION" --no-confirm
curl -fsS --max-time 15 -X POST "$POOL/renew?owner=$OWNER&ttl=$LEASE_TTL" >/dev/null

# This launch still runs the release and downloads the patch; the next one
# boots it.
launch
wait_log 'I flutter : SB-E2E-V1' "$LAUNCHED_AT" 60
wait_log 'Patch 1 successfully' "$LAUNCHED_AT" 120
launch
wait_log 'I flutter : SB-E2E-V2' "$LAUNCHED_AT" 60

log "PASS (quick): the phone ran the release, downloaded patch 1 and booted it"
[[ $SCENARIOS == full ]] || exit 0


# ---- E2E_SCENARIOS=full ----
sb_patch() { # $1 release version, then the patch command's own flags
  local v=$1 rc=0
  shift
  renew || { echo "could not renew the phone's lease" >&2; return 1; }
  # The version the patch is for, in the pubspec too, as a user's would be.
  perl -pi -e "s/^version: .*/version: $v/" "$APP/pubspec.yaml"
  "$SB" patch android --release-version "$v" --no-confirm "$@" || rc=$?
  renew || { echo "could not renew the phone's lease" >&2; return 1; }
  return "$rc"
}
PASSED=()
pass() { PASSED+=("$1"); log "SCENARIO OK: $1"; }
V1_VERSION=$VERSION # 0.1.0+1

log "scenario 2: patch 1 is a real Dart change (a class, a function, other logic)"
boot 'I flutter : SB-E2E-V2:g-55'
has 'Launch success for patch 1:'
expect_equal "$(server_patches "$V1_VERSION")" "1" "patches on $V1_VERSION"
pass "patch 1 runs: V2 with the new class and function"

log "scenario 3: patch 2, consecutive"
write_main SB-E2E-V3 12
sb_patch "$V1_VERSION"
boot 'I flutter : SB-E2E-V2:g-55'
has 'Patch 2 successfully downloaded'
boot 'I flutter : SB-E2E-V3:g-144'
has 'Launch success for patch 2:'
expect_equal "$(server_patches "$V1_VERSION")" "1 2" "patches on $V1_VERSION"
pass "patch 2 runs: V3, after V2"

# ROLLBACK_NEWEST_RESTORES_PREVIOUS is the one switch for what rolling back the
# newest patch does. 1, since #138: the server restores the patch the rolled-back
# one superseded (rollbackAndRestore and _restorePriorIn in repository.dart), as
# the CLI's help says ("revert to the prior patch", rollback_command.dart:7).
# The device deleted patch 1 when patch 2 booted (cleanup_older_than), so it
# downloads patch 1 again. 0 is the old behavior, where nothing is left and the device runs the
# base release; a server without #138 fails here.
ROLLBACK_NEWEST_RESTORES_PREVIOUS=1

log "scenario 4: roll back patch 2 (the server restores patch 1; see ROLLBACK_NEWEST_RESTORES_PREVIOUS)"
# From the updater: the patch check lists rolled_back_patch_numbers, the updater
# uninstalls those patches (roll_back_patches_if_needed), but the running process
# keeps its patch (running_patch), so the launch that learns of the rollback
# still prints V3 and the next one boots without it.
renew
"$SB" patches rollback --release-version "$V1_VERSION" --patch-number 2
if ((ROLLBACK_NEWEST_RESTORES_PREVIOUS)); then
  expect_equal "$(patch_check "$V1_VERSION" 0)" "1 [2]" "the server offers patch 1 again to a device with no patch"
  # What the phone itself sends: it still reports patch 2, which the server
  # treats as no patch because 2 is rolled back (effectiveClientPatch).
  expect_equal "$(patch_check "$V1_VERSION" 2)" "1 [2]" "the server offers patch 1 again to a device on patch 2"
else
  expect_equal "$(patch_check "$V1_VERSION" 2)" "none [2]" "the server's patch check for a device on patch 2"
fi
boot 'I flutter : SB-E2E-V3:g-144'
has 'rolled_back_patch_numbers: Some\(\[2'
if ((ROLLBACK_NEWEST_RESTORES_PREVIOUS)); then
  # The launch that learned of the rollback also downloaded patch 1 again (the
  # device deleted it when patch 2 booted, cleanup_older_than), and the next
  # launch runs it.
  has 'Patch 1 successfully downloaded'
  boot 'I flutter : SB-E2E-V2:g-55'
  has 'Launch success for patch 1:'
  lacks 'SB-E2E-V3'
  pass "patch 2 rolled back: the device is back on patch 1, V2"
else
  boot 'I flutter : SB-E2E-V1'
  has 'Shorebird updater: no active patch'
  lacks 'SB-E2E-V[23]'
  pass "OBSERVED (contradicts the CLI help): patch 2 rolled back lands on the base release V1, not on patch 1"
fi

log "scenario 4b: rolling back patch 1, which patch 2 superseded"
if ((ROLLBACK_NEWEST_RESTORES_PREVIOUS)); then
  "$SB" patches rollback --release-version "$V1_VERSION" --patch-number 1
  # Nothing older to restore.
  expect_equal "$(patch_check "$V1_VERSION" 1)" "none [1, 2]" "the server's patch check for a device on patch 1"
  # The running process keeps patch 1 for the launch that learns of it.
  boot 'I flutter : SB-E2E-V2:g-55'
  has 'rolled_back_patch_numbers: Some\(\[1, 2'
  boot 'I flutter : SB-E2E-V1'
  has 'Shorebird updater: no active patch'
  lacks 'SB-E2E-V[23]'
  pass "patch 1 rolled back: the device is on the base release, V1"
else
  # The server answers 409 "not active on any channel", the CLI exits 70.
  must_fail 70 'not active on any channel' "$SB" patches rollback --release-version "$V1_VERSION" --patch-number 1
  expect_equal "$(server_patches "$V1_VERSION")" "1 2" "patches on $V1_VERSION"
  boot 'I flutter : SB-E2E-V1'
  has 'Shorebird updater: no active patch'
  pass "OBSERVED: a superseded patch cannot be rolled back (409, exit 70); the device stays on V1"
fi

log "scenario 5: version targeting"
write_main SB-E2E-V4 14
sb_patch "$V1_VERSION"
expect_equal "$(server_patches "$V1_VERSION")" "1 2 3" "patches on $V1_VERSION"
# With the prior-patch restore, scenario 4b rolled patch 1 back too, so both
# numbers are listed.
if ((ROLLBACK_NEWEST_RESTORES_PREVIOUS)); then rolled='[1, 2]'; else rolled='[2]'; fi
expect_equal "$(patch_check "$V1_VERSION" 0)" "3 $rolled" "the server offers patch 3 to $V1_VERSION"
install_apk v2
boot 'I flutter : SB-E2E-W1:g-55'
expect_equal "$(patch_check 0.2.0+2 0)" "none []" "the server's patch check for 0.2.0+2"
lacks 'Launch success for patch|successfully downloaded|SB-E2E-V'
boot 'I flutter : SB-E2E-W1:g-55'
lacks 'Launch success for patch|successfully downloaded|SB-E2E-V'
write_main SB-E2E-W2 11
sb_patch 0.2.0+2
expect_equal "$(patch_check 0.2.0+2 0)" "1 []" "the server offers patch 1 to 0.2.0+2"
boot 'I flutter : SB-E2E-W1:g-55'
has 'Patch 1 successfully downloaded'
boot 'I flutter : SB-E2E-W2:g-89'
has 'Launch success for patch 1:'
pass "0.2.0+2 ignored the patch for $V1_VERSION and took its own: W2"

log "scenario 4c: rolling back the only patch restores the release"
renew
"$SB" patches rollback --release-version 0.2.0+2 --patch-number 1
expect_equal "$(patch_check 0.2.0+2 1)" "none [1]" "the server's patch check for a device on patch 1"
boot 'I flutter : SB-E2E-W2:g-89'
has 'rolled_back_patch_numbers: Some\(\[1'
boot 'I flutter : SB-E2E-W1:g-55'
has 'Shorebird updater: no active patch'
lacks 'SB-E2E-W2'
pass "the only patch rolled back: the device is back on W1"

log "scenario 6: signing"
# The updater verifies in boot only when the release carries a public key
# (patch_public_key in the bundled shorebird.yaml) and the patch a signature; it
# logs nothing when it does verify, and "No public key configured" when it skips.
# So: the key is in the release, the signature is in what the server serves, and
# the skip line is absent.
bundled_yaml() { python3 -I -c 'import sys, zipfile; sys.stdout.write(zipfile.ZipFile(sys.argv[1]).read("assets/flutter_assets/shorebird.yaml").decode())' "$1"; }
yaml3=$(bundled_yaml "$WORK/v3.apk")
yaml1=$(bundled_yaml "$WORK/v1.apk")
grep -q '^patch_public_key:' <<<"$yaml3" || { echo "FAIL: the 0.3.0+3 release carries no patch_public_key" >&2; exit 1; }
echo "ok: the 0.3.0+3 release carries a patch_public_key"
if grep -q '^patch_public_key:' <<<"$yaml1"; then
  echo "FAIL: the unsigned 0.1.0+1 release carries a patch_public_key" >&2
  exit 1
fi
install_apk v3
boot 'I flutter : SB-E2E-S1:g-55'
write_main SB-E2E-S2 11
sb_patch 0.3.0+3 --public-key-path "$WORK/keys/good.pub.pem" --private-key-path "$WORK/keys/good.pem"
sig=$(curl -fsS --max-time 15 -X POST "$BASE/api/v1/patches/check" -H 'Content-Type: application/json' \
  -d "{\"app_id\":\"$app_id\",\"release_version\":\"0.3.0+3\",\"platform\":\"android\",\"arch\":\"$ARCH\",\"channel\":\"stable\",\"client_id\":\"e2e-probe\",\"current_patch_number\":0}" |
  python3 -c 'import json,sys; print(len(json.load(sys.stdin)["patch"].get("hash_signature") or ""))')
((sig > 100)) || { echo "FAIL: the server's patch carries no signature ($sig)" >&2; exit 1; }
echo "ok: the server serves patch 1 with a signature ($sig characters)"
boot 'I flutter : SB-E2E-S1:g-55'
has 'Patch 1 successfully downloaded'
boot 'I flutter : SB-E2E-S2:g-89'
has 'Launch success for patch 1:'
lacks 'No public key configured'
pass "a patch signed with the release's key boots with signature verification on"
write_main SB-E2E-S3 12
# The release's public key (another one would change the bundled shorebird.yaml,
# which the CLI refuses as an asset change) and another private key's signature.
# The CLI checks the signature against the public key before publishing, so the
# device is never offered the patch; the updater's own rejection is not exercised.
rc=0
sb_patch 0.3.0+3 --public-key-path "$WORK/keys/good.pub.pem" --private-key-path "$WORK/keys/other.pem" \
  >"$WORK/other-key-patch.log" 2>&1 || rc=$?
tail -15 "$WORK/other-key-patch.log"
[[ $rc == 70 ]] || { echo "FAIL: the patch signed with another key exited $rc, want 70 (a refusal)" >&2; exit 1; }
grep -qF 'Signature verification failed: the signature does not match the provided public key.' "$WORK/other-key-patch.log" ||
  { echo "FAIL: refused, but not with the signature message" >&2; exit 1; }
expect_equal "$(server_patches 0.3.0+3)" "1" "patches on 0.3.0+3 after the refused patch"
boot 'I flutter : SB-E2E-S2:g-89'
pass "a patch signed with another key was refused by the CLI before publication; the app runs S2"

log "scenario 8: the server is unavailable"
EV_BEFORE_V2=$(max_event_id) # scenario 9 needs this install's client id, not the first one's
install_apk v2
boot 'I flutter : SB-E2E-W1:g-55'
write_main SB-E2E-W3 12
sb_patch 0.2.0+2
log "scenario 8a: the server restarts on the same data dir after the patch is published and before the phone checks"
releases_before=$(server_releases)
patches_before=$(server_patches 0.2.0+2)
check_before=$(patch_check 0.2.0+2 0)
expect_equal "$check_before" "2 [1]" "the server offers patch 2 before the restart"
old_server=$SERVER_PID
stop_server
if curl -fsS --max-time 5 "$BASE/readyz" >/dev/null 2>&1; then echo "FAIL: the server still answers after the stop" >&2; exit 1; fi
start_server
[[ $SERVER_PID != "$old_server" ]] || { echo "FAIL: no new server process" >&2; exit 1; }
expect_equal "$(server_releases)" "$releases_before" "the releases the restarted server lists"
expect_equal "$(server_patches 0.2.0+2)" "$patches_before" "the patches the restarted server lists for 0.2.0+2"
expect_equal "$(patch_check 0.2.0+2 0)" "$check_before" "the restarted server's patch check"
pass "the server restarted on its data dir: releases, patches and the patch check are unchanged"
boot 'I flutter : SB-E2E-W1:g-55'
has 'Patch 2 successfully downloaded'
boot 'I flutter : SB-E2E-W3:g-144'
has 'Launch success for patch 2:'
stop_server
if curl -fsS --max-time 5 "$BASE/readyz" >/dev/null 2>&1; then echo "FAIL: the server still answers" >&2; exit 1; fi
# The patched app boots its patch with the server gone, without a crash or a hang.
boot 'I flutter : SB-E2E-W3:g-144'
has 'Launch success for patch 2:'
has 'Update failed: Network request failed; the server could not be reached'
lacks 'FATAL EXCEPTION'
alive=$(timeout 30 adb -s "$SERIAL" shell pidof "$PKG") || true
[[ -n ${alive//$'\r'/} ]] || { echo "FAIL: the app is not running with the server down" >&2; exit 1; }
echo "ok: the patched app runs (pid ${alive//$'\r'/}) with the server down"
start_server
curl -fsS --max-time 5 "$BASE/readyz" >/dev/null
expect_equal "$(patch_check 0.2.0+2 2)" "none [1]" "the restarted server's patch check"
write_main SB-E2E-W4 13
sb_patch 0.2.0+2
boot 'I flutter : SB-E2E-W3:g-144'
has 'Patch 3 successfully downloaded'
boot 'I flutter : SB-E2E-W4:g-233'
pass "the patched app booted its patch with the server down; the restarted server serves again (W4); the phone took a patch published before a restart (W3)"

log "scenario 9: staged rollout"
# The phone is on 0.2.0+2 patch 3 (W4). Patch 4 is published, then its rollout
# is set through the admin route (the CLI promotes at 100). The server buckets a
# client by sha256(app:channel:patch:client) (rollout.dart), so with the phone's
# own client id the bucket B is known and so is the verdict: not offered at any
# percent whose threshold (percent * 100) is at or below B, offered above it.
CLIENT=$(device_client_id 0.2.0+2 "$EV_BEFORE_V2")
echo "the phone's client id: $CLIENT"
write_main SB-E2E-W5 14
sb_patch 0.2.0+2
expect_equal "$(server_patches 0.2.0+2)" "1 2 3 4" "patches on 0.2.0+2"
PID4=$(patch_id_of 0.2.0+2 4)
CHANNEL_ID=$(api "$BASE/api/v1/apps/$app_id/channels" |
  python3 -c 'import json,sys; print(next(c["id"] for c in json.load(sys.stdin) if c["name"] == "stable"))')
BUCKET=$(bucket_of "$app_id" "$CHANNEL_ID" "$PID4" "$CLIENT")
R_OUT=$((BUCKET / 100)) # R_OUT * 100 <= BUCKET: the phone is outside the rollout
R_IN=$((R_OUT + 1))     # BUCKET < R_IN * 100: inside it
echo "bucket of the phone for patch $PID4 on channel $CHANNEL_ID: $BUCKET (outside at ${R_OUT}%, inside from ${R_IN}%)"
set_rollout() { api -X POST "$BASE/admin/apps/$app_id/patches/$PID4/rollout?channel=stable&percent=$1" >/dev/null; }
set_rollout "$R_OUT"
expect_equal "$(patch_check 0.2.0+2 3 "$CLIENT")" "none [1]" "the server's check for the phone at ${R_OUT}%, outside its bucket"
# Another client, chosen by the same bucket function, is inside at that percent.
if ((R_OUT >= 1)); then
  OTHER=$(python3 -I -c 'import hashlib,sys
a, c, p, t = sys.argv[1:5]
for i in range(1000000):
    cid = "probe-%d" % i
    d = hashlib.sha256(":".join((a, c, p, cid)).encode()).digest()
    if (int.from_bytes(d[:4], "big") & 0x7fffffff) % 10000 < int(t) * 100:
        print(cid)
        break' "$app_id" "$CHANNEL_ID" "$PID4" "$R_OUT")
  expect_equal "$(patch_check 0.2.0+2 3 "$OTHER")" "4 [1]" "the server's check for $OTHER, whose bucket is below ${R_OUT}%"
fi
boot 'I flutter : SB-E2E-W4:g-233'
lacks 'Patch 4 successfully downloaded'
lacks 'SB-E2E-W5'
boot 'I flutter : SB-E2E-W4:g-233'
lacks 'SB-E2E-W5'
pass "patch 4 at ${R_OUT}%: the phone (bucket $BUCKET) was not offered it and kept W4"
if ((R_IN <= 99)); then
  set_rollout "$R_IN"
  expect_equal "$(patch_check 0.2.0+2 3 "$CLIENT")" "4 [1]" "the server's check for the phone at ${R_IN}%, inside its bucket"
  pass "patch 4 at ${R_IN}%: the server offers it to the phone"
else
  echo "the phone's bucket is $BUCKET, at or above 9900: no partial percentage is inside it; going straight to 100"
fi
set_rollout 100
expect_equal "$(patch_check 0.2.0+2 3 "$CLIENT")" "4 [1]" "the server's check for the phone at 100%"
boot 'I flutter : SB-E2E-W4:g-233'
has 'Patch 4 successfully downloaded'
boot 'I flutter : SB-E2E-W5:g-377'
has 'Launch success for patch 4:'
pass "rollout raised to 100%: the phone took patch 4 (W5)"

log "scenario 10: backup and restore of the server's data"
# The certified single-profile path (selfhost/backup_restore/CERTIFICATION.md,
# setup.sh --backup and --restore) drives a docker compose deployment; the job has
# neither. setup.sh runs, on the data volume with the server stopped:
# ops/lib/write_manifest.sh, then tar czf of the volume without code_push.db-shm,
# and on restore ops/lib/verify_manifest.sh on the extracted archive, a wipe of
# the volume and tar xzf. This runs those two scripts and those tar commands on
# the data dir; setup.sh's image gate, sidecar manifest, tar tzf listing and
# quiesce checks need the compose deployment and are not exercised here. The scripts hard-code /data and /tmp (the busybox
# container's), so their copies here have those paths rewritten and nothing else.
LIB=$ROOT/packages/code_push_server/ops/lib
BR=$WORK/backup-restore
# The rewrite below puts $WORK into a sed replacement, where these are special.
[[ $WORK != *[\&#]* ]] || { echo "FAIL: E2E work dir $WORK has a character sed can't take (& # \\)" >&2; exit 1; }
mkdir -p "$BR/lib" "$BR/tmp"
for f in write_manifest.sh verify_manifest.sh; do
  # Placeholders first, so a $WORK under /tmp (or holding /data) is not rewritten twice.
  sed -e 's#/data#@SB_DATA@#g' -e 's#/tmp/#@SB_TMP@/#g' \
    -e "s#@SB_DATA@#$WORK/server-data#g" -e "s#@SB_TMP@#$BR/tmp#g" "$LIB/$f" >"$BR/lib/$f"
done
check_pre=$(patch_check 0.2.0+2 4)
expect_equal "$(patch_check 0.2.0+2 3)" "4 [1]" "the server's check from patch 3 before the backup"
sha_pre=$(patch_artifact_sha 0.2.0+2 3)
patches_pre=$(server_patches 0.2.0+2)
releases_pre=$(server_releases)
expect_equal "$patches_pre" "1 2 3 4" "patches on 0.2.0+2 before the backup"
stop_server # setup.sh --backup stops the server and requires it to be down
if curl -fsS --max-time 5 "$BASE/readyz" >/dev/null 2>&1; then echo "FAIL: the server still answers; refusing to snapshot a writable deployment" >&2; exit 1; fi
BID=$(openssl rand -hex 16) STAMP=$(date -u +%Y%m%dT%H%M%SZ) IMAGE=e2e IMAGE_ID=e2e sh "$BR/lib/write_manifest.sh"
tar czf "$BR/backup.tgz" -C "$WORK/server-data" --exclude='code_push.db-shm' .
rm -f "$WORK/server-data/MANIFEST.json"
[[ -s $BR/backup.tgz ]]
echo "backup: $(du -h "$BR/backup.tgz" | cut -f1)"
# Wipe: a new, empty data dir. A server on it knows nothing of the app.
rm -rf "$WORK/server-data"
start_server
wiped=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 -H "Authorization: Bearer $API_KEY" "$BASE/api/v1/apps/$app_id" || true)
expect_equal "$wiped" "404" "the wiped server's answer for the app (GET /apps/<id>: 404 for an unknown app)"
stop_server
# Restore, as setup.sh --restore: validate the archive before the wipe, then wipe and extract.
mkdir "$BR/extract"
(cd "$BR/extract" && tar xzf "$BR/backup.tgz" && sh "$BR/lib/verify_manifest.sh")
rm -rf "$BR/extract"
rm -rf "$WORK/server-data"
mkdir "$WORK/server-data"
tar xzf "$BR/backup.tgz" -C "$WORK/server-data"
rm -f "$WORK/server-data/MANIFEST.json"
start_server
expect_equal "$(server_releases)" "$releases_pre" "the releases after the restore"
expect_equal "$(server_patches 0.2.0+2)" "$patches_pre" "the patches on 0.2.0+2 after the restore"
expect_equal "$(patch_check 0.2.0+2 4)" "$check_pre" "the patch check after the restore"
expect_equal "$(patch_check 0.2.0+2 3)" "4 [1]" "the server's check from patch 3 after the restore"
expect_equal "$(patch_artifact_sha 0.2.0+2 3)" "$sha_pre" "patch 4's artifact after the restore (sha256)"
# The phone already runs patch 4: it keeps it, and the server has nothing newer.
boot 'I flutter : SB-E2E-W5:g-377'
has 'Launch success for patch 4:'
lacks 'FATAL EXCEPTION|SB-E2E-W[1-4]'
pass "backup, wipe and restore: the data is back, and the phone keeps patch 4 (W5)"
write_main SB-E2E-W6 15
sb_patch 0.2.0+2
expect_equal "$(server_patches 0.2.0+2)" "1 2 3 4 5" "patches on 0.2.0+2 after publishing on the restored server"
expect_equal "$(patch_check 0.2.0+2 4)" "5 [1]" "the restored server offers the new patch"
boot 'I flutter : SB-E2E-W5:g-377'
has 'Patch 5 successfully downloaded'
boot 'I flutter : SB-E2E-W6:g-610'
has 'Launch success for patch 5:'
pass "a patch published after the restore reached the phone (W6)"

log "PASS (full): $(printf '%s; ' "${PASSED[@]}")"
