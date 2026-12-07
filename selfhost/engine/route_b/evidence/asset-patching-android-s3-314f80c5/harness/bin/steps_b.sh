# Fault runs on the S3 backend, after steps.sh (patches 1 and 2 published, 2 rolled back):
#   a3: the first download of the patch artifact is cut after 1000 bytes (server-side proxy): the updater must resume with Range.
#   a4: its binary asset blob is corrupted (one byte flipped), then cut short, as served from the object store by the presigned URL:
#       the updater must refuse it and keep running patch 3; with the faults removed it must take patch 4.
. "$(dirname "$0")/lib.sh"
rules() { python3 -I -c 'import json,sys;json.dump(json.loads(sys.argv[2]),open(sys.argv[1],"w"))' "$1" "$2"; }
echo '--- a3: truncated patch artifact, then resumed'
rules $R/srv_rules.json '[{"id":"cut_a3","match":"/download/","mode":"truncate","at":1000,"times":1}]'
if patch a3 C4 'hello from patch a3' 2 384; then
  for n in a3_dl1 a3_dl2 a3_dl3; do launch $n; done; launch a3_boot shot; launch a3_boot2
fi
rules $R/srv_rules.json '[]'
echo '--- a4: corrupted blob'
rules $R/s3_rules.json '[{"id":"corrupt_a4","match":"/blobs/","mode":"corrupt","at":100,"times":99}]'
if patch a4 C5 'hello from patch a4' 5 128; then
  launch a4_corrupt1; launch a4_corrupt2
  echo '--- a4: truncated blob'
  rules $R/s3_rules.json '[{"id":"cut_a4","match":"/blobs/","mode":"truncate","at":20000,"times":99}]'
  launch a4_trunc1; launch a4_trunc2
  echo '--- a4: faults removed'
  rules $R/s3_rules.json '[]'
  launch a4_ok1; launch a4_ok2 shot; launch a4_ok3
fi
echo STEPS_B_DONE
