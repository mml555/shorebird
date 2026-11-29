# shellcheck shell=bash
# Shared by run.sh, kill.sh and pause.sh. Source it; do not run it.
# 2.0.0 copy of ../publish-durability-1.4.0/lib.sh (changes: port guard uses ss or lsof and
# fails if neither exists; port published on 127.0.0.1 only; HOST_IP 127.0.0.1; image tag
# 2.0.0; work directory is this directory; read_back and log_summary save their output).
# Sets N, P, C (container), V (volume) from the first two arguments, refusing anything
# that could name another project's container, volume or port.
set -euo pipefail
N=${1:?name}; P=${2:?port}
[[ $N =~ ^[a-z0-9-]+$ ]] || { echo "name must match ^[a-z0-9-]+$" >&2; exit 2; }
[[ $P =~ ^[0-9]+$ ]] || { echo "port must be a number" >&2; exit 2; }
[[ $P != 8090 ]] || { echo "8090 is cps-ios" >&2; exit 2; }
if command -v ss >/dev/null 2>&1; then
  if ss -ltn "sport = :$P" | grep -q LISTEN; then echo "port $P is already in use" >&2; exit 2; fi
elif command -v lsof >/dev/null 2>&1; then
  if lsof -nP -iTCP:"$P" -sTCP:LISTEN >/dev/null 2>&1; then echo "port $P is already in use" >&2; exit 2; fi
else
  echo "neither ss nor lsof found: cannot check that port $P is free" >&2; exit 2
fi
C=vanish-repro-$N
V=vanish-repro-$N-data
HOST_IP=${HOST_IP:-127.0.0.1}
DIR=${REPRO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
[[ -f $DIR/drive.py && -f $DIR/verify.py ]] || { echo "drive.py and verify.py must be in $DIR" >&2; exit 2; }
cd "$DIR"
# Fresh start: remove this run's own container and named volume, by exact name.
docker rm -f "$C" >/dev/null 2>&1 || true
docker volume rm "$V" >/dev/null 2>&1 || true

# start_server CPU_AND_MEMORY_ARGS... ; MOUNT is a volume name or a directory under $DIR.
start_server() {
  local mount=${MOUNT:-$V}
  docker run -d --name "$C" -p "127.0.0.1:$P:8080" "$@" -v "$mount:/data" -e DATA_DIR=/data \
    -e "API_KEY=sb_api_repro_$N" -e "URL_SIGNING_SECRET=$(openssl rand -hex 32)" \
    -e "PUBLIC_BASE_URL=http://$HOST_IP:$P" -e "SHOREBIRD_JWT_ISSUER=http://$HOST_IP:$P" \
    -e RATE_LIMIT_PER_MINUTE=1000000 -e RATE_LIMIT_IP_PER_MINUTE=1000000 \
    -e TRUSTED_PROXIES=127.0.0.1 -e "UPLOAD_METHOD=${UPLOAD_METHOD:-multipart}" \
    "ghcr.io/mml555/code-push-server:${IMAGE_TAG:-2.0.0}" >/dev/null
  # Wait on this container's own state and port, not on whatever answers on the port.
  wait_healthy
}

wait_healthy() {
  for _ in $(seq 1 60); do
    [[ $(docker inspect -f '{{.State.Running}}' "$C") == true ]] || { docker logs "$C" >&2; return 1; }
    curl -sf "localhost:$P/healthz" >/dev/null && return 0
    sleep 1
  done
  return 1
}

# Counts 5xx and unhandled errors in the server log. The text log format is
# "METHOD /path -> STATUS (Nms) [id]" (observability.dart); "request lines" is the
# positive control: it counts all lines of that format, so a 5xx count of 0 is not
# vacuous. Saved to log-NAME.txt together with the first request lines.
log_summary() {
  {
    echo "request lines: $(docker logs "$C" 2>&1 | grep -c -E -- ' -> [1-5][0-9][0-9] ' || true)  5xx in log: $(docker logs "$C" 2>&1 | grep -c -E -- ' -> 5[0-9][0-9] ' || true)  unhandled: $(docker logs "$C" 2>&1 | grep -ci 'unhandled request error' || true)"
    echo "sample:"; docker logs "$C" 2>&1 | grep -E -- ' -> [1-5][0-9][0-9] ' | sed -n '1,2p'
  } | tee "log-$N.txt"
}

# read_back: copy /data out of the container and verify it (output saved to verify-NAME.txt).
read_back() {
  rm -rf "db-$N"; mkdir "db-$N"
  docker cp "$C:/data/." "db-$N/"
  python3 verify.py "out-$N.json" "db-$N" 2>&1 | tee "verify-$N.txt"
  return "${PIPESTATUS[0]}"
}
