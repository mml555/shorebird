#!/usr/bin/env bash
# cspell:words COPYFILE xattr xattrs Acreateserial addext checkend enddate extfile fullchain keyout newkey noout
# promo_clone.sh -- set up the promotion workspace for a new cell on ci-build by
# cloning the last one that passed (or re-checking a cell with a new --repo-sha), so the chain and arm B run exactly as they
# did for it (selfhost/TOOLCHAIN_PROMOTION.md).
#
# Run from the Mac. It reads the old workspace's env.r12 for the cell, selector
# and selector branch it was pinned to, copies its scripts, TLS and Flutter
# mirror into /srv/ci-cache/shorebird-engine/promo-<8hex of the new cell>, and
# swaps every pin for the new one. When the donor's cold-mirror CA or server
# cert has under 30 days left, the new workspace gets a new pair instead
# (TLS_DAYS below); retired pairs (tls/expired-*, tls/old) are not copied. The old workspace is only read. evidence/
# and logs/ start empty, so chain step 4 banks fresh ledger rows for this cell.
# selfhost/ci comes from --repo-sha, the head of the PR that selects the cell:
# the chain proves that PR, which merges only after the chain and arm B pass.
#
# Step 7's gate in the cloned bin/chain.sh is selfhost/ci/r12/check_rp_arms.sh
# on the discovery log: the seal refused nothing, both detector self-tests
# fired, arms 1 and 2 passed, and arm 3's single-release exit 0 is the only
# failed check. Chains up to 9995f957 gated on "NOTHING refused by the seal"
# alone and read the arms from the log by hand; a donor with that gate has it
# replaced, and a donor whose gate is neither is refused.
#
# Preconditions it checks before writing anything: --repo-sha pins --selector
# (bin/internal/flutter.version), the live mirror (port 8085) serves the new
# cell's descriptor, the selector branch on shorebird-flutter points at
# --selector, and no workspace for the new cell exists yet. After fetching the
# selector it checks that its bin/internal/engine.version names --cell. The
# workspace is built as promo-<8hex>.partial and renamed only when complete;
# a failure removes it.
#
#   promo_clone.sh --from promo-<old> --cell <40 hex> --selector <40 hex> \
#                  --repo-sha <40 hex> [--name promo-<8hex>[-suffix]] [--selector-branch <name>]
#                  [--host ci-build] [--run]
#
# --name is the new workspace's folder, default promo-<8hex of the cell>. To re-certify a new CLI (a new
# --repo-sha) against a cell that is already promoted, name a second workspace beside the first, e.g.
#   promo_clone.sh --from promo-314f80c5 --cell <314f80c5...> --selector <...> --repo-sha <f4039ac5...> \
#                  --name promo-314f80c5-cli-f4039ac5 --run
# The name must start with promo-<8hex of --cell>. The donor may be the workspace of the same cell.
#
# Every workspace gets bin/watch.sh (stall watchdog: kills a step after WATCH_STALL_MIN minutes without
# log growth, default 90 so a loaded host survives; set it in front of bg.sh) and bin/chain_from.sh <step>
# (runs chain.sh from that step on, e.g. 7). Both are copied from selfhost/engine/route_b/promo_bin/.
#
# The new selector branch is the old one with the cell's 8 hex swapped (selfhost/3.50-cell-e987fc45 ->
# selfhost/3.50-cell-<8hex>). When the Flutter line moves, the mint names it after the new line
# (SELECTOR_BRANCH_PREFIX, e.g. selfhost/3.50.1-cell-<8hex>): pass that name as --selector-branch. It must
# end in -cell-<8hex of --cell>.
#
# Without --run it checks the preconditions, prints what it would pin and changes nothing on ci-build,
# like the mint scripts. --run writes the workspace. --dry-run is still accepted, is the default, and wins over --run.
set -euo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"
ROOT=/srv/ci-cache/shorebird-engine
HOST=ci-build
FROM="" CELL="" SEL="" RS="" NBR_ARG="" NBR_SET=0 RUN=0 PLAN=0 NAME_ARG=""

usage() { sed -n '3,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit "${1:-2}"; }
while (($#)); do
  case "$1" in
    --from) FROM=${2:-}; shift 2 ;;
    --cell) CELL=${2:-}; shift 2 ;;
    --selector) SEL=${2:-}; shift 2 ;;
    --repo-sha) RS=${2:-}; shift 2 ;;
    --selector-branch) NBR_ARG=${2:-}; NBR_SET=1; shift 2 ;;
    --name) NAME_ARG=${2:-}; shift 2 ;;
    --host) HOST=${2:-}; shift 2 ;;
    --dry-run) PLAN=1; shift ;;
    --run) RUN=1; shift ;;
    -h | --help) usage 0 ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
done
DRY=1; ((RUN && !PLAN)) && DRY=0
hex40() { [[ "$2" =~ ^[0-9a-f]{40}$ ]] || { echo "$1 must be a full 40-hex sha, got '$2'" >&2; exit 2; }; }
hex40 --cell "$CELL"; hex40 --selector "$SEL"; hex40 --repo-sha "$RS"
[[ "$FROM" =~ ^promo-[0-9a-z]+(-[0-9a-z]+)*$ ]] || { echo "--from must name a workspace like promo-f2458551 or promo-f2458551-cli-1a2b3c4d" >&2; exit 2; }
[[ $NBR_SET == 0 || ( $NBR_ARG =~ ^[A-Za-z0-9._/-]+$ && $NBR_ARG == *-cell-${CELL:0:8} && $NBR_ARG != refs/* ) ]] &&
  { [[ $NBR_SET == 0 ]] || git check-ref-format "refs/heads/$NBR_ARG"; } ||
  { echo "--selector-branch must be a bare branch name ending in -cell-${CELL:0:8}, got '$NBR_ARG'" >&2; exit 2; }

git -C "$REPO" cat-file -e "$RS^{commit}" 2>/dev/null || { echo "$RS is not in $REPO: fetch it first" >&2; exit 1; }
pin=$(git -C "$REPO" show "$RS:bin/internal/flutter.version" | tr -d '[:space:]')
[[ $pin == "$SEL" ]] || { echo "$RS pins selector '$pin' in bin/internal/flutter.version, not $SEL" >&2; exit 1; }
N8=${CELL:0:8}
NAME=${NAME_ARG:-promo-$N8}
[[ $NAME =~ ^promo-$N8(-[0-9a-z]+)*$ ]] || { echo "--name must look like promo-$N8 or promo-$N8-<suffix>, got '$NAME'" >&2; exit 2; }

remote() {
  # NBR_ARG goes last: ssh drops an empty trailing argument, and the remote reads it as ${9:-}.
  ssh "$HOST" bash -s -- "$1" "$ROOT" "$FROM" "$CELL" "$SEL" "$RS" "$HOST" "$NAME" "$NBR_ARG" <<'REMOTE'
set -euo pipefail
MODE=$1 ROOT=$2 FROM=$3 NA=$4 NS=$5 RS=$6 HOST=$7 NAME=$8 NBR_ARG=${9:-}
N8=${NA:0:8} O=$ROOT/$FROM N=$ROOT/$NAME
P=$N.partial TAR=$ROOT/tmp/$NAME-ci.tar XB=$ROOT/tmp/$NAME-bin
[[ -f $O/env.r12 ]] || { echo "no $O/env.r12"; exit 1; }
[[ ! -e $N ]] || { echo "$N exists; it is never overwritten"; exit 1; }
[[ ! -e $P ]] || { echo "$P is left from an interrupted run; remove it first"; exit 1; }
val() { sed -n "s/^export $1=//p" "$O/env.r12"; }
OA=$(val R12_PRODUCER_REVISION) OS=$(val R12_FLUTTER_REVISION) OLD_REF=$(val R12_FLUTTER_REF) ORS=$(val R12_REPO_SHA)
[[ $OA =~ ^[0-9a-f]{40}$ && $OS =~ ^[0-9a-f]{40}$ && $ORS =~ ^[0-9a-f]{40}$ && $OLD_REF == refs/heads/*-cell-${OA:0:8} ]] ||
  { echo "cannot read the old pins from $O/env.r12 (cell '$OA', selector '$OS', ref '$OLD_REF', repo '$ORS')"; exit 1; }
NEW_REF=${OLD_REF%"${OA:0:8}"}$N8
[[ -z $NBR_ARG ]] || NEW_REF=refs/heads/$NBR_ARG
OBR=${OLD_REF#refs/heads/} NBR=${NEW_REF#refs/heads/}
# The cold mirror's CA and server cert are copied from donor to donor. Ones that lapse
# mid-promotion stop step 6 with "the CDN returns 000" (curl: self-signed certificate in
# chain), so a pair with under TLS_DAYS left is replaced in the new workspace.
TLS_DAYS=30
tls_fresh() {
  local f
  for f in ca.crt server.crt; do openssl x509 -in "$1/$f" -noout -checkend $((TLS_DAYS * 86400)) >/dev/null || return 1; done
}

if [[ $MODE == check ]]; then
  echo "from   $FROM: cell $OA, selector $OS, $OBR, repo $ORS"
  echo "to     $NAME: cell $NA, selector $NS, $NBR, repo $RS"
  if tls_fresh "$O/tls"; then echo "tls    the donor's cold-mirror certs have over $TLS_DAYS days left"
  else
    end=$(openssl x509 -in "$O/tls/server.crt" -noout -enddate 2>/dev/null | cut -d= -f2) || true
    echo "tls    the donor's cold-mirror certs end ${end:-(unreadable: $O/tls/server.crt or ca.crt)}: the new workspace gets new ones"
  fi
  curl -fsS -o /dev/null -D - "http://localhost:8085/download.shorebird.dev/shorebird/cell-manifests/$NA.v2" |
    tr -d '\r' | grep -qi '^x-overlay: hit' || { echo "the live mirror does not serve cell $NA's descriptor"; exit 1; }
  up=$(git -C "$O/mirrors/flutter.git" ls-remote origin "$NEW_REF" | awk '{print $1}')
  [[ $up == "$NS" ]] || { echo "shorebird-flutter $NBR is '$up', expected $NS"; exit 1; }
  echo "preconditions OK"
  exit 0
fi

trap 'rc=$?; rm -rf "$TAR" "$XB"; if ((rc)); then rm -rf "$P"; echo "FAILED: $P removed"; fi' EXIT
mkdir -p "$P/logs" "$P/evidence" "$P/secrets" "$P/ci"
cp -a "$O/bin" "$O/tls" "$O/compose.cold.yaml" "$O/env.r12" "$O/rename.sh" "$O/mirrors" "$P/"
rm -f "$P"/bin/*.orig "$P"/bin/*.bak*
# Retired pairs stay in the donor only: they hold old keys and would pile up down the chain.
rm -rf "$P"/tls/expired-* "$P/tls/old"
if ! tls_fresh "$P/tls"; then
  # Only this workspace trusts this CA (env.r12's R12_CA_FILE and CURL_CA_BUNDLE, and
  # R12_CA_PEM for the containers), so a new one changes nothing outside it.
  old=$P/tls/expired-$(date -u +%F); mkdir -p "$old"
  mv "$P/tls/ca.crt" "$P/tls/ca.key" "$P/tls/server.crt" "$P/tls/server.key" "$P/tls/fullchain.crt" "$old/"
  [[ ! -f $P/tls/ca.srl ]] || mv "$P/tls/ca.srl" "$old/"
  # Chained with &&: set -e does not apply inside a subshell that is the left side of ||.
  # openssl's messages go to $err and are printed, less key-generation progress, if a step fails.
  err=$ROOT/tmp/$NAME-tls.err
  (
    cd "$P/tls" && umask 077 &&
    openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 365 -subj "/CN=r12 promo cold mirror CA" \
      -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" &&
    openssl req -new -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/CN=selfhost-cdn-mirror r12" &&
    printf '%s\n' basicConstraints=CA:FALSE keyUsage=critical,digitalSignature,keyEncipherment extendedKeyUsage=serverAuth \
      subjectAltName=DNS:host.docker.internal,DNS:localhost,IP:127.0.0.1 > server.ext &&
    openssl x509 -req -in server.csr -days 364 -CA ca.crt -CAkey ca.key -CAcreateserial -extfile server.ext -out server.crt &&
    rm -f server.csr server.ext &&
    cat server.crt ca.crt > fullchain.crt &&
    chmod 644 ca.crt server.crt fullchain.crt &&
    openssl verify -CAfile ca.crt server.crt
  ) > "$err" 2>&1 || { echo "making the new cold-mirror certs failed:"; grep -v '^[-.+*]*$' "$err"; rm -f "$err"; exit 1; }
  rm -f "$err"
  tls_fresh "$P/tls" || { echo "the new cold-mirror certs do not verify"; exit 1; }
  echo "tls: new cold-mirror CA and server cert, to $(openssl x509 -in "$P/tls/server.crt" -noout -enddate | cut -d= -f2) (the old pair is in $old)"
fi
# The donor's watch.sh may carry a hand-set limit (15 or 90 min): every workspace gets the shared one.
cp "$XB/watch.sh" "$XB/chain_from.sh" "$P/bin/"
chmod +x "$P/bin/watch.sh" "$P/bin/chain_from.sh"
tar -xf "$TAR" -C "$P/ci"
git -C "$P/mirrors/flutter.git" fetch -q origin "+$NEW_REF:$NEW_REF"
[[ $(git -C "$P/mirrors/flutter.git" rev-parse "$NEW_REF") == "$NS" ]] || { echo "mirror $NBR is not $NS"; exit 1; }
ev=$(git -C "$P/mirrors/flutter.git" show "$NS:bin/internal/engine.version" | tr -d '[:space:]')
[[ $ev == "$NA" ]] || { echo "selector $NS selects '$ev', not cell $NA"; exit 1; }
files=("$P/env.r12" "$P/compose.cold.yaml" "$P"/bin/*.sh)
# Workspace paths are rewritten to the FINAL name; the rename below makes them true.
sed -i "s#$FROM#$NAME#g; s/$OA/$NA/g; s/$OS/$NS/g; s/$ORS/$RS/g; s#$OBR#$NBR#g" "${files[@]}"
sed -i "s/${OA:0:8}/$N8/g" "${files[@]}"
# A re-check keeps the cell (or the selector), and the new name contains the old one: skip what the new values hold.
left=(); for t in "${OA:0:8}" "${OS:0:8}" "${ORS:0:8}" "$FROM"; do [[ " $NAME $NA $NS $RS " == *"$t"* ]] || left+=(-e "$t"); done
if ((${#left[@]})) && grep -n "${left[@]}" "${files[@]}"; then echo "old pins left above"; exit 1; fi
# With --selector-branch the prefix changes too; the 8-hex swap above would leave an old-prefix mention unseen.
OLD_PREFIX=${OBR%"${OA:0:8}"} NEW_PREFIX=${NBR%"$N8"}
if [[ $OLD_PREFIX != "$NEW_PREFIX" ]] && grep -nF -e "$OLD_PREFIX" "${files[@]}"; then echo "old branch prefix $OLD_PREFIX left above"; exit 1; fi
# Step 7 gates on the arms block, not on the seal alone (check_rp_arms.sh).
C=$P/bin/chain.sh
OLD_GATE='tail -4 $L/rp.log; grep -q "NOTHING refused by the seal" $L/rp.log || die "release/patch discovery: closure not reached"'
NEW_GATE='tail -4 $L/rp.log; bash $P/ci/r12/check_rp_arms.sh $L/rp.log > $L/rp_arms.txt 2>&1; rc=$?; cp $L/rp_arms.txt $E/rp_arms.txt; cat $L/rp_arms.txt; [ $rc = 0 ] || die "release/patch discovery: check_rp_arms.sh exit $rc (logs/rp_arms.txt)"'
OLD_NOTE='# PROMOTION_d12e29ec.md). The gate is the closure: the last iteration refused nothing.'
NEW_NOTE='# PROMOTION_d12e29ec.md). The gate is check_rp_arms.sh: the seal refused nothing, the self-tests fired, arms 1 and 2 passed, and arm 3 is the only failed check.'
[[ -f $P/ci/r12/check_rp_arms.sh ]] || { echo "selfhost/ci at $RS has no r12/check_rp_arms.sh"; exit 1; }
if [[ $(grep -cxF "$NEW_GATE" "$C") != 1 ]]; then
  [[ $(grep -cxF "$OLD_GATE" "$C") == 1 ]] || { echo "$C: step 7's gate is not the known line, so check_rp_arms.sh cannot be put in"; exit 1; }
  awk -v og="$OLD_GATE" -v ng="$NEW_GATE" -v on="$OLD_NOTE" -v nn="$NEW_NOTE" \
    '$0 == og { print ng; next } $0 == on { print nn; next } { print }' "$C" > "$C.new"
  cat "$C.new" > "$C"; rm -f "$C.new"
fi
[[ $(grep -cxF "$NEW_GATE" "$C") == 1 ]] || { echo "$C: step 7 does not gate on check_rp_arms.sh"; exit 1; }
if grep -n 'NOTHING refused by the seal' "$C"; then echo "$C: the line above still gates on the seal alone"; exit 1; fi
bash -n "$C"
grep -qx "export R12_REPO_SHA=$RS" "$P/env.r12" || { echo "env.r12 has no R12_REPO_SHA=$RS"; exit 1; }
mv "$P" "$N"
grep -E 'R12_(FLUTTER_REVISION|FLUTTER_REF|PRODUCER_REVISION|REPO_SHA)=' "$N/env.r12"
echo "$NAME READY"
echo "chain:  ssh $HOST 'bash $N/bin/bg.sh chain $N/bin/chain.sh'"
echo "arm B:  ssh $HOST 'bash $N/bin/bg.sh armB $N/bin/armB_go.sh'   (after the chain prints CHAIN_DONE)"
REMOTE
}

remote check
if ((DRY)); then echo "PLAN ONLY: nothing written. Add --run to write the workspace."; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
git -C "$REPO" archive "$RS" selfhost/ci | tar -x -C "$T"
# Mac tar adds AppleDouble (._*) entries that GNU tar on ci-build extracts as
# files, and xattr headers (com.apple.provenance) it warns about once per file.
COPYFILE_DISABLE=1 tar --no-xattrs -cf "$T/ci.tar" -C "$T/selfhost/ci" .
scp -q "$T/ci.tar" "$HOST:$ROOT/tmp/$NAME-ci.tar"
ssh "$HOST" "rm -rf $ROOT/tmp/$NAME-bin && mkdir -p $ROOT/tmp/$NAME-bin"
scp -q "$HERE"/promo_bin/watch.sh "$HERE"/promo_bin/chain_from.sh "$HOST:$ROOT/tmp/$NAME-bin/"
remote build
