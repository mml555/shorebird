# cspell:words faultproxy srvproxy
# Origin proxy to ci-build's production mirror, outbound-connect logger, CLI bootstrap, local server, adb reverse.
set -uo pipefail
. "$(dirname "$0")/../env.sh"
trap unlock EXIT
die(){ echo "UP STOP: $*"; exit 1; }
cd $R
for p in 18185 18188 18290 18291 19000 9001; do
  holder=$(lsof -nP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null | awk 'NR==2{print $1" (pid "$2")"}')
  [[ -z "$holder" ]] || die "port $p is already in use by $holder; stop it first"
done
$ADB -s $DEV get-state | grep -q device || die "no adb device"
# object store: SeaweedFS, loopback only; its credentials are throwaway local ones from s3secrets.sh
docker run -d --name cps-s3-asset-run -p 127.0.0.1:$S3_PORT:9000 -e AWS_ACCESS_KEY_ID=$S3_ACCESS_KEY -e AWS_SECRET_ACCESS_KEY=$S3_SECRET_KEY \
  chrislusf/seaweedfs:4.52@sha256:57877e32bb90073b37dc109b438ba66e84fd5ed9ced5f5c04f56444ef243ce59 \
  server -s3 -s3.port=9000 -dir=/data -ip=127.0.0.1 -ip.bind=127.0.0.1 -s3.ip.bind=0.0.0.0 -master.volumeSizeLimitMB=1024 -volume.max=0 > container.id || die "docker run"
echo '[]' > s3_rules.json; echo '[]' > srv_rules.json
nohup python3 -I bin/faultproxy.py 0.0.0.0 $S3_PROXY_PORT 127.0.0.1:$S3_PORT $R/logs/s3proxy.jsonl $R/s3_rules.json > logs/s3proxy.out 2>&1 & echo $! > s3proxy.pid
nohup python3 -I bin/faultproxy.py 127.0.0.1 $SRV_PROXY_PORT 127.0.0.1:$PORT $R/logs/srvproxy.jsonl $R/srv_rules.json > logs/srvproxy.out 2>&1 & echo $! > srvproxy.pid
nohup python3 -I bin/origin.py 18185 http://<ci-build-ip>:8085 $R/logs/origin.jsonl > logs/origin.out 2>&1 & echo $! > origin.pid
nohup python3 -I bin/connproxy.py 18188 $R/logs/connproxy.jsonl > logs/connproxy.out 2>&1 & echo $! > connproxy.pid
for p in 18185 18188; do for i in $(seq 1 60); do nc -z -w 1 127.0.0.1 $p 2>/dev/null && break; sleep 1; done; nc -z -w 1 127.0.0.1 $p || die "nothing listens on $p after 60 s"; done
curl -fsS -o /dev/null -w 'descriptor %{http_code} %{size_download}\n' http://127.0.0.1:18185/download.shorebird.dev/shorebird/cell-manifests/$CELL.v2 || die "descriptor not served"
lock "bootstrap"
$SB --version -v > logs/bootstrap.log 2>&1; rc=$?; echo "bootstrap exit=$rc"
unlock
grep -E "Engine .*revision|Flutter .*revision|Flutter [0-9]" logs/bootstrap.log | head -4
grep -q "revision $CELL" logs/bootstrap.log || die "bootstrap did not resolve engine $CELL"
DART=$CLI/bin/cache/flutter/$FLUTTER_REV/bin/cache/dart-sdk/bin/dart
(cd $CLI/packages/code_push_server && $DART pub get > $R/logs/server_pubget.log 2>&1) || die "server pub get"
nohup env S3_ENDPOINT="http://127.0.0.1:$S3_PORT" S3_PUBLIC_ENDPOINT="$S3_PUBLIC_ENDPOINT" S3_ACCESS_KEY="$S3_ACCESS_KEY" S3_SECRET_KEY="$S3_SECRET_KEY" API_KEY="$API_KEY" URL_SIGNING_SECRET="$URL_SIGNING_SECRET" PORT=$PORT PUBLIC_BASE_URL="$BASE" DATA_DIR="$R/data" PATCH_ASSET_FLUTTER_REVISIONS="$FLUTTER_REV" \
  bash -c 'cd "$1" && exec "$2" run bin/server.dart' _ "$CLI/packages/code_push_server" "$DART" > logs/server.log 2>&1 &
echo $! > server.pid
for i in $(seq 1 90); do curl -fsS --max-time 2 "$BASE/readyz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS --max-time 2 "$BASE/readyz" >/dev/null || { tail -20 logs/server.log; die "server not ready"; }
holder=$(lsof -nP -t -iTCP:$PORT -sTCP:LISTEN 2>/dev/null | head -1)
[[ "$holder" == "$(cat server.pid)" ]] || die "port $PORT is held by pid ${holder:-none}, not this run's server"
$ADB -s $DEV reverse tcp:$PORT tcp:$SRV_PROXY_PORT && echo "adb reverse tcp:$PORT -> proxy $SRV_PROXY_PORT -> server ok"
echo UP_DONE
