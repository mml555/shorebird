#!/bin/bash
# chain_from.sh <step> : run bin/chain.sh from step <step> on (e.g. 7), without hand-making a chain7.sh.
# Installed into every workspace by promo_clone.sh. It keeps chain.sh's header (pins, helpers) and the
# steps from <step> to the end, so the gates are exactly chain.sh's. Steps before it are assumed
# done in this workspace; their containers stay up (r12-flutter-git for steps 7 and 8), and step 4
# is not repeated (it refuses a ledger that already has the cell).
#   bash <workspace>/bin/bg.sh chain7 "<workspace>/bin/chain_from.sh 7"   # background, with the stall watchdog
set -euo pipefail
W=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
n=${1:?usage: chain_from.sh <step number>}
[[ $n =~ ^[0-9]+$ ]] || { echo "step must be a number, got '$n'" >&2; exit 2; }
C=$W/bin/chain.sh
T=$W/logs/chain_from_$n.$$.sh
awk -v n="$n" '/^step / { seen = 1; if ($0 ~ "^step \"" n "[ -]") go = 1 } !seen || go' "$C" > "$T"
grep -q "^step \"${n}[ -]" "$T" || { rm -f "$T"; echo "no step $n in $C" >&2; exit 2; }
bash -n "$T"
exec bash "$T"
