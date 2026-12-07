# After steps_b: patch 4 (corrupted blob) was refused and is known bad. a5: its blob is cut short in transit (presigned GET from the
# object store through the proxy). a6: no faults: the next good patch must install after two refused ones.
. "$(dirname "$0")/lib.sh"
rules() { python3 -I -c 'import json,sys;json.dump(json.loads(sys.argv[2]),open(sys.argv[1],"w"))' "$1" "$2"; }
echo '--- a5: truncated blob'
rules $R/s3_rules.json '[{"id":"cut_a5","match":"/blobs/","mode":"truncate","at":20000,"times":99}]'
if patch a5 C6 'hello from patch a5' 6 128; then launch a5_trunc1; launch a5_trunc2; fi
rules $R/s3_rules.json '[]'
echo '--- a6: no faults'
if patch a6 C7 'hello from patch a6' 7 128; then launch a6_dl; launch a6_boot shot; launch a6_boot2; fi
echo STEPS_C_DONE
