#!/bin/bash
# all.sh PORT: the six runs of this evidence, in order, each cleaned up after. Run from anywhere.
set -u
cd "$(dirname "$0")"
P=${1:?port}
bash run.sh a "$P" plain 3 2;                 bash cleanup.sh a
bash run.sh b1 "$P" plain 10 16;              bash cleanup.sh b1
bash run.sh c1 "$P" interrupt 10 8 bind-c1;   bash cleanup.sh c1
bash run.sh d1 "$P" resumable 10 8;           bash cleanup.sh d1
bash kill.sh e2 "$P" 3 3;                     bash cleanup.sh e2
bash pause.sh f1 "$P";                        bash cleanup.sh f1
