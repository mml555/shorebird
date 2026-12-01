# selfhost-v3.1.0

The annotated tag message and the GitHub release text for `selfhost-v3.1.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file, then create `selfhost-v3.1.0` on its merge
   commit (or a later `main` commit). The tag must contain CLI `cli_revision`
   `4a1ee69a`, which `main` has had since #354:

```sh
git tag -a selfhost-v3.1.0 -F selfhost/release_notes/selfhost-v3.1.0.md <merge sha>
```

No `code_push_server-v*` tag is needed: the server pin is `2.1.0`, which is
published (`code_push_server-v2.1.0`). A `selfhost-v*` tag does not create
`:3.1.0` or move `:latest`; the workflow only gives it a traceability image tag
(`:selfhost-v3.1.0`) and `:source-<sha>`. It is the ref `bootstrap_selfhost.sh`
picks as the newest.

The version is 3.1.0, not 4.0.0. The rule followed here is the one
`selfhost-v3.0.0` used (there is no written policy for `selfhost-v*` tags): a
major version when upgrading can make something that worked stop working
without a change on your side. Nothing in this release does that, as far as
the evidence shows:

- Apps already released on `e987fc45` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, so
  they do not gain this release's analysis, and the old cells stay published
  (`e987fc45` is superseded, not withdrawn). **Patching such a release with
  this CLI was not run for this record**, as was the case for `selfhost-v2.1.0`.
  If that turns out not to work, this should have been 4.0.0, and the
  upgrade advice below (keep the old checkout for old apps) is the workaround.
- The server image moved from `2.0.0` to `2.1.0`. It needs no configuration
  change, but it runs three schema migrations that cannot be undone except by
  restoring a backup (upgrade step 1). That is a step to plan, not something that
  stops working.
- A new release now builds with Flutter 3.50.1 instead of 3.50. This is the
  new feature of the release, not a break; the Gradle, AGP and KGP minimums for
  3.50.1 were not checked for this record, so test one app before moving the rest.

## Pins

```
server image        ghcr.io/mml555/code-push-server:2.1.0 (both compose files; was 2.0.0)
supported cell      e6e7c33421330e22480048899a7bb83d2bf7305f  (30 members, macos-ios-android; was e987fc45)
engine              7db2878ee2154266bbf2c9635491c89109c1072e  (Dart f4d110d2, Flutter 3.50.1; was 93adf4fb)
cli_revision        4a1ee69a3885492915b22af98ea4be8edb3fd50d  (1.6.144+selfhost.1, the merge of #354)
flutter_selector    a80b03bc207fdf86848e02bf145295a9e23c2463  (was 38eec048)
cell distribution   release cell-e6e7c334 (was cell-e987fc45)
```

The bootstrap installs the CLI at `cli_revision` above. Its version string is
the same as `selfhost-v3.0.0`'s (1.6.144+selfhost.1), at a later commit: its
`bin/internal` differs (it selects a new Flutter and cell), and it carries the
upstream ports below. `flutter.version` at `4a1ee69a` is the selector `a80b03bc`,
and `engine.version` there is the cell address.

`flutter --version` prints `3.50.2-0.0.pre-534` at this selector. That is how
Flutter names a commit past the 3.50.1 tag; the engine is 3.50.1's.

## Qualification: read this before pinning

What was run on the new cell `e6e7c334`, all on 2026-12-01:

- **Linux promotion chain**, one run on ci-build
  ([`PROMOTION_e6e7c334.md`](../evidence/r12-linux-ci/PROMOTION_e6e7c334.md)): the
  closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed.
  The CLI under test was #354's head `3617271d`; its `packages/shorebird_cli`,
  `bin/internal` and `packages/code_push_server` trees equal the merge
  `4a1ee69a`'s.
- **iPhone 7, iOS 15.8.8**
  ([`ios-cell-e6e7c334`](../engine/route_b/evidence/ios-cell-e6e7c334/RESULT.md)):
  a fresh release took a signed 3-target patch, which ran on the device; the
  combo, a constant change and a field-initializer change were refused as
  expected; rolling the patch back returned the phone to the release.
- **Android, OnePlus CPH2551, Android 16, arm64**
  ([`android-cell-e6e7c334`](../engine/route_b/evidence/android-cell-e6e7c334/RESULT.md)):
  a release, two signed patches and a rollback of patch 2 ran as expected
  (after it, launches ran patch 1).

What was not shown:

- **No x86_64 run.** The Android patch's x86_64 and arm32 artifacts were
  uploaded but not run, and no x86_64 emulator run was made on this engine.
- **`verify_supported_state.sh` and the compiler audit
  (`audit_route_b_compiler.sh`) were not run** for this record.
- One device per platform, one app, one fresh signing key each. No forged
  patch and no wrong-key, tampered or unsigned patch was run on this cell.
- The iOS rollback went back to the release, not to an older patch; the Android
  rollback did go from patch 2 to patch 1. The iOS run did not compare analyses
  26 and 27 against the previous analyzer (unit tests of #337 and #335 cover
  that), and its
  device logs are filtered excerpts.
- Releases on the previous cells were not re-patched with this CLI.
- The CLI ports below (#336, #338, #339, #340, #343, #344, #345) and the server
  2.1.0 features were covered by their own PRs' tests. The device runs did not
  exercise app archiving, symbol upload or `--platforms`.
- The iPhone and Android runs used `code_push_server` from the same checkout,
  run locally, not the `2.1.0` image published on GHCR.

`tool/check_supported_state_record.sh` passes on `main`: CLI `4a1ee69a` selects
selector `a80b03bc`, which selects cell `e6e7c334`.

## What changed for users since selfhost-v3.0.0

- **Flutter 3.50.1 on a new cell (#354).** The supported stack moved to cell
  `e6e7c334` over a new engine `7db2878e` (Flutter 3.50.1, Dart `f4d110d2`).
  The updater (`64a458f0`) is unchanged. The Dart has snapshot reference
  ordering in `gen_snapshot`, which is off unless `SHOREBIRD_SNAPSHOT_ORDER` is
  set. The first `shorebird release` downloads the new cell (about 1.6 GB, from
  `cell-e6e7c334`). Cell `e987fc45` is superseded, not withdrawn.
- **Route B analyses 26 and 27 (#337, #335).** The analyzer reports the `then` call
  the VM makes on what an `async` callback returns when that is not a `Future`
  (`Future.then`, `catchError`, `whenComplete`, `timeout`, `Future.delayed`,
  `doWhile`, `forEach`, `Stream.asyncMap`), and takes class abstractness from
  the release's kernel. A patch that was accepted may now be refused at
  `shorebird patch`, and the message names the call. This applies only to
  releases cut on this cell.
- **Server `code_push_server` 2.1.0 (#348, #349).** App archiving
  (`shorebird apps archive`, `unarchive`, `apps list --include-archived`),
  debug-symbol upload (SBSY), and `--platforms` on rollback, rollout and
  promote. See the package `CHANGELOG.md`. The symbol, archive and `--platforms`
  features need every replica on 2.1.0 first.
- **CLI features ported from upstream 1.6.149 (in `4a1ee69a`):**
  - `shorebird apps archive`, `unarchive` and `apps list --include-archived`
    (#343);
  - debug symbols extracted and uploaded after `release` and `patch`,
    best-effort, only when the app's metadata says `crash_reporting_enabled`
    (#344);
  - `--platforms` on rollback, rollout and promote (#345);
  - small fixes (#340): a flavored add-to-app module builds with its flavor's
    app ID, a patch's upload counts in its build timing, `--no-codesign` is
    refused for macOS release and patch, and preview downloads are staged
    before caching;
  - ELF and Mach-O differ fixes (#336), which change the patch safety
    classification only;
  - launcher scripts (#339): `bin/shorebird.ps1` compares the PowerShell
    version as a version, and the launcher's setup output goes to stderr, so
    stdout is only the command's own output.
  The CLI still reports 1.6.144+selfhost.1.
- **Operators of this repository** (not needed to run the server or CLI):
  the cell tooling gained builder shards, snapshot-order checks and a
  selector-branch option (#350, #351, #353, #355, #359, #360), the agent
  scripts and `verify_cache` took upstream's tooling fixes (#338), and the
  `MIRROR_TTL` timer now ends when `run_native.sh stop` runs (#332).
- Docs: `README.md`, `selfhost/INTEGRATION.md` and the compose files name server
  image `2.1.0` (amd64 and arm64). A publish-durability re-run on 2.0.0 is in
  `selfhost/evidence/publish-durability-2.0.0/` (#334).

## Upgrading from selfhost-v3.0.0

1. **Server: back up the database first, then run `2.1.0`.** The image is
   `ghcr.io/mml555/code-push-server:2.1.0`; no `.env`, compose or Caddyfile
   change is needed. Migrations 23, 24 and 25 run when the first 2.1.0 replica
   boots and cannot be undone except by restoring the backup. After that a
   2.0.0 replica refuses to start, and one that keeps running knows none of the
   new features, so upgrade every replica before archiving an app, uploading
   symbols or sending `platforms`. One answer changes for an older CLI: a
   promote without `platforms` to a channel the patch is not live on is now a
   409 while another channel has that patch rolled back.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-e6e7c334` engine, verifying it
   against `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on Flutter 3.50.1 and keeps the
   signing rule from `selfhost-v3.0.0` (a key, or `--no-patch-signing`). Try
   one app on the new Flutter (Gradle, AGP and KGP versions included) before
   moving the rest.
4. Apps already released on `e987fc45` or an earlier 3.50 cell: they keep that
   cell's analyzer. Patching them with this CLI was not run. If you must, try it
   on a test app first, or keep the previous checkout for them. An app released
   on engine `c9a5421c`, `64abe347` or their cells cannot be patched with this
   CLI (see `selfhost-v2.1.0`); cut a new release.
5. `run_native.sh` and the mirror: unchanged apart from the timer fix above.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.1.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
