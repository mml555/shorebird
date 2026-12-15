#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2164,SC2034
# Flutter widgets the app never names, in two patches; then roll back to the release.
# Needs a release made with KEEP_WIDGETS=1 (release.sh), and the same VERSION.
. "$(dirname "$0")/lib.sh"
grep -q '^keep_flutter_widgets: true' "$APP/shorebird.yaml" || { echo "STOP: this release was not made with KEEP_WIDGETS=1"; exit 1; }
for v in widgets1:w1_other_widgets widgets2:w2_other_widgets_built; do
  name=${v%%:*}; var=${v#*:}
  patch "$var" "$name" || echo "PATCH $name FAILED"
  launch "${name}_download"
  launch "${name}_boot" shot
  launch "${name}_boot2"
done
for name in widgets2 widgets1; do
  rollback "$(num "$name")" "rollback_$name" || { echo "ROLLBACK of $name FAILED: the rb4_ launches would show nothing"; exit 1; }
done
launch rb4_learn
launch rb4_boot
launch rb4_boot2
echo STEPS4_DONE
