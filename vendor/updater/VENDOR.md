# Vendored: shorebirdtech/updater

Pinned snapshot of the Shorebird native updater (Rust), vendored so we build it
ourselves and are insulated from upstream changes.

- Upstream: https://github.com/shorebirdtech/updater
- Upstream base commit: 21e13093030f7a57d6fa35ba7e4692ab9df73155 (upstream main, #474 "chore(deps): bump EmbarkStudios/cargo-deny-action"; the mirror merged it into route-b as 8bcd6ef, "Merge upstream updater 21e130930 (asset patching #465-#467, crash capture #469, #471) into route-b-91dbbdd")
- Source revision: ae2b78b30f1d98ce28bca9099cc15076e147c9f9, mirror PR #16 (`selfhost/port-upstream-21e1309`) merged into the mirror's `route-b-91dbbdd`
  of mml555/shorebird-updater-mirror (the merge of 64a458f0 with upstream 21e13093, plus three fixes: asset-only patches return no code path from
  prepare, a failed boot record leaves no running patch, and the legacy next-boot path resolves the artifact).
  It is the fork's route-b changes ported onto the upstream base; see SELFHOST_PORT_91dbbdd.md in this directory (the port onto 91dbbddb958a,
  still accurate for that merge) and SELFHOST_PORT_ca91f4b3.md for the port it builds on. The 21e13093 merge has no port document of its own; its
  conflicts and fixes are in the mirror PR #16 description.
  The vendored files are the tree of that commit, except `.github/`, which is upstream's at the base commit
  (21e13093): the mirror's own changes to `.github/` are mirror CI only. The new root `pubspec.yaml` (upstream's, read by `shorebird_ci verify`) is vendored as is.
- What came in over 64a458f0: upstream asset patching #465 (asset manifest parse), #466 (asset lifecycle, boot validation, `shorebird_next_boot_patch_assets_dir`)
  and #467 (verified install, local blob reuse), opt-in crash capture #469 and #471, and the mirror PRs merged since 64a458f0 (only #16 on the first-parent line).
- Previous snapshot: 64a458f034c86bca2eff6541a19d73781728b18f (branch `route-b-91dbbdd`, upstream base 91dbbddb958a, mirror PR #14: a merge of a58774ab and 32676dc0
  whose tree equals 32676dc0's; 32676dc0 carries mirror #10 and #11), replaced by this one;
  before it a58774ab8a88a04ae5f96ce4e5a9825561a2f2f3 plus mirror#11, and 87c198d30f875a3da317d70935e1025dc13064dd (branch `route-b-ca91f4b3`, upstream base ca91f4b3).
  Engine 09c6f422 (cell f2458551) and later engines up to 7db2878e consumed 64a458f0; engine bbe9ed8e (cell 70f295fa) consumes this one.
- Engine revision it was matched against: bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285 (shorebird-flutter, Flutter 3.50.1; its DEPS
  `updater_rev` is the source revision above). Checked 2026-12-03 with `diff -rq vendor/updater <engine>/src/flutter/third_party/updater` against the engine checkout
  (~/shorebird-engine/flutter-350, HEAD bbe9ed8e, its third_party/updater at ae2b78b3): the differences are the fork-local edit below, the unvendored
  `shorebird_code_push/coverage_badge.svg`, `.github/` (above: the checkout's is the mirror's), the checkout's `.git`, and this VENDOR.md. No other file differs
  (the CRLF line endings in `library/.cargo/config.toml` that 64a458f0 showed are gone).
  Stamped revision (`updater_revision` in selfhost/compatibility.yaml): ae2b78b30f1d.

The revision the updater reports (`UPDATER_REVISION`, which `PolicyEpoch` keys
on) is read by `library/build.rs` from the checkout's own `.git`. This copy has
none, so anything built from `vendor/updater` stamps `unknown` and its events
count toward no epoch. Shipped engines build the updater from the mirror
checkout that the Flutter fork's DEPS pins, which stamps `ae2b78b30f1d` (engine bbe9ed8e). This
copy is for CI and the Dart-to-Rust signing seam test.

`shorebird_code_push/` is the Dart package. It needs the Flutter SDK, so no CI job runs it. Only the Rust
workspace (library, library_test_hooks, patch) is built and tested in CI.

Fork-local edit on top of that snapshot: `shorebird_test_check_signature` in
`library_test_hooks/src/lib.rs` registers the test engine callbacks before
verifying, because the verifier is the engine's and the Dart-to-Rust seam test
runs without one. Re-apply it when re-vendoring.

To update: re-vendor a new commit, bump compatibility.yaml, and re-run the
compatibility suite before declaring support.
