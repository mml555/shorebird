#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2164,SC2034
# What analysis version 29 added, in three patches on one release; then roll back to it.
# Run it straight after release.sh, or after the others: patches are looked up by name.
#   add3:    new widgets, painter, classes, enum, page, top-level variable
#   change3: new field, public method and lifecycle override; another constant and starting value
#   drop3:   a deleted getter and class; a map literal; a method as a callback
# p30 (an instance field's own starting value) must still be refused before upload.
. "$(dirname "$0")/lib.sh"
for v in \
  add3:p11_new_widget_class+p12_new_route_page+n1_new_stateful_widget+n5_new_painter+n6_new_class_enum_variable+n3_sdk_other_args \
  change3:p20_const+p25_new_field+n7_new_lifecycle_override+n8_starting_value+n9_new_public_method+n11_new_object_const \
  drop3:n2_map_literal+n4_method_as_callback+n10_deleted; do
  name=${v%%:*}; var=${v#*:}
  patch "$var" "$name" || echo "PATCH $name FAILED"
  launch "${name}_download"
  launch "${name}_boot" shot
  launch "${name}_boot2"
done
patch p30_field_initializer refuse_field3 && echo "UNEXPECTED: p30 published"
for name in drop3 change3 add3; do
  rollback "$(num "$name")" "rollback_$name" || { echo "ROLLBACK of $name FAILED: the rb3_ launches would show nothing"; exit 1; }
done
launch rb3_learn
launch rb3_boot
launch rb3_boot2
echo STEPS3_DONE
