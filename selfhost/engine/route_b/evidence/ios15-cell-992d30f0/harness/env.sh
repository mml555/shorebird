export R=~/Developer/shorebird-wt/devrun/ios15-cell-992d30f0
export CLI=~/Developer/shorebird-wt/devrun/cli-fbba2099
export UDID=<udid>
export BASE=http://<mac-lan-ip>:18291
export ARTIFACT_UPSTREAM=http://10.0.0.41:8085
export ENGINE_REV=992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a
export FLUTTER_REV=273720bac6c184009837cd4376f41b93a76ae7a1
export SIGN_IDENTITY=<signing identity sha1>
export PROVISIONING_PROFILE=~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/94dbee59-269c-42f3-a232-bdbced744580.mobileprovision
export TEAM_ID=SK85S6YZP9
export VERSION=1.0.0+91
export NO_PROXY_HOSTS=localhost,127.0.0.1,10.0.0.41,<mac-lan-ip>
# --- Optional: defaults shown. ---
export BUNDLE="${BUNDLE:-dev.selfhost.untab}"
export VERSION=1.0.0+91
export SECRETS_FILE="${SECRETS_FILE:-$R/secrets.sh}"  # must export API_KEY and URL_SIGNING_SECRET
export ORIGIN_PORT="${ORIGIN_PORT:-18186}"
export PROXY_PORT="${PROXY_PORT:-18189}"
export SERVER_PORT="${SERVER_PORT:-18291}"
export NO_PROXY_HOSTS="${NO_PROXY_HOSTS:-localhost,127.0.0.1}"  # add the artifact upstream and Mac LAN hosts
export EXTRA_PATH="${EXTRA_PATH:-/opt/homebrew/bin}"           # where ios-deploy and libimobiledevice live
export KEYS_DIR="${KEYS_DIR:-$R/keys}"  # patch signing pair; release.sh creates private.pem/public.pem here if missing

# --- Checks and derived values. No edits needed below. ---
for v in R CLI UDID BASE ARTIFACT_UPSTREAM ENGINE_REV FLUTTER_REV SIGN_IDENTITY PROVISIONING_PROFILE TEAM_ID; do
  eval "val=\${$v:-}"
  if [ -z "$val" ] || [ "$val" = REPLACE_ME ]; then
    echo "env.sh: $v is not set; edit env.sh (see env.example.sh)" >&2
    return 1 2>/dev/null || exit 1
  fi
done
FLUTTER_DIR="$CLI/bin/cache/flutter/$FLUTTER_REV"
[ "$R" != / ] && [ -d "$R" ] || { echo "env.sh: ""R=$R must be an existing directory, dedicated to this harness (release.sh deletes $R/work and $R/signed)" >&2; return 1 2>/dev/null || exit 1; }
[ -d "$CLI" ] && [ -x "$CLI/bin/shorebird" ] || { echo "env.sh: ""CLI=$CLI must be a repo checkout with bin/shorebird" >&2; return 1 2>/dev/null || exit 1; }
[ -f "$PROVISIONING_PROFILE" ] || { echo "env.sh: ""PROVISIONING_PROFILE=$PROVISIONING_PROFILE is not a file" >&2; return 1 2>/dev/null || exit 1; }
# up.sh fills the Flutter cache (its bootstrap runs through the recording origin), so it sources this file
# with DEVRUN_BOOTSTRAP=1 and checks the cache itself afterwards.
[ -d "$FLUTTER_DIR" ] || [ "${DEVRUN_BOOTSTRAP:-0}" = 1 ] || { echo "env.sh: ""$FLUTTER_DIR is missing. Run bin/up.sh first (it fills the cache); if it is already up, check FLUTTER_REV" >&2; return 1 2>/dev/null || exit 1; }
case "$BASE" in *:"$SERVER_PORT"|*:"$SERVER_PORT"/*) ;; *) echo "env.sh: BASE=$BASE must carry the port SERVER_PORT=$SERVER_PORT" >&2; return 1 2>/dev/null || exit 1 ;; esac
if [ ! -f "$SECRETS_FILE" ]; then
  echo "env.sh: SECRETS_FILE $SECRETS_FILE not found; it must export API_KEY and URL_SIGNING_SECRET" >&2
  return 1 2>/dev/null || exit 1
fi
# shellcheck disable=SC1090
. "$SECRETS_FILE"
for v in API_KEY URL_SIGNING_SECRET; do
  eval "val=\${$v:-}"
  [ -n "$val" ] || { echo "env.sh: $v missing from $SECRETS_FILE" >&2; return 1 2>/dev/null || exit 1; }
done

[ -n "$EXTRA_PATH" ] && export PATH="$EXTRA_PATH:$PATH"
export HTTPS_PROXY="http://127.0.0.1:$PROXY_PORT" HTTP_PROXY="http://127.0.0.1:$PROXY_PORT"
NO_PROXY_UP="$(echo "$ARTIFACT_UPSTREAM" | sed -E 's#^[a-z]+://##; s#[:/].*##'),$(echo "$BASE" | sed -E 's#^[a-z]+://##; s#[:/].*##')"
export NO_PROXY="${NO_PROXY_HOSTS:+$NO_PROXY_HOSTS,}127.0.0.1,localhost,$NO_PROXY_UP"
export JAVA_TOOL_OPTIONS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=$PROXY_PORT -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=$PROXY_PORT -Dhttp.nonProxyHosts=localhost|127.*"
export SHOREBIRD_ARTIFACT_ORIGIN="http://127.0.0.1:$ORIGIN_PORT" FLUTTER_STORAGE_BASE_URL="http://127.0.0.1:$ORIGIN_PORT"
export CI=true LANG=en_US.UTF-8
export SB="$CLI/bin/shorebird"
export FLUTTER_DIR
export FLUTTER="$FLUTTER_DIR/bin/flutter"
export SHOREBIRD_HOSTED_URL="$BASE" SHOREBIRD_TOKEN="$API_KEY"
mkdir -p "$R/logs" "$R/shots"
