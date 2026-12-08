<!-- cspell:words ADRP -->

# selfhost-v3.2.0

The annotated tag message and the GitHub release text for `selfhost-v3.2.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file, then create `selfhost-v3.2.0` on its merge
   commit (or a later `main` commit). The tag must contain CLI `cli_revision`
   `f4039ac5`, which `main` has had since #446:

```sh
git tag -a selfhost-v3.2.0 -F selfhost/release_notes/selfhost-v3.2.0.md <merge sha>
```

No `code_push_server-v*` tag is needed: the server pin is `2.2.0`, which is
published (`code_push_server-v2.2.0`; the image
`ghcr.io/mml555/code-push-server:2.2.0` answered on GHCR on 2026-12-08). Since that tag the
server package changed only in one line of its `CHANGELOG.md`. A `selfhost-v*`
tag does not create `:3.2.0` or move `:latest`; the workflow only gives it a
traceability image tag (`:selfhost-v3.2.0`) and `:source-<sha>`. It is the ref
`bootstrap_selfhost.sh` picks as the newest.

The version is 3.2.0, not 4.0.0. The rule followed here is the one
`selfhost-v3.0.0` and `selfhost-v3.1.0` used (there is no written policy for
`selfhost-v*` tags): a major version when upgrading can make something that
worked stop working without a change on your side. Nothing in this release does
that, as far as the evidence shows:

- Apps already released on `e6e7c334` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, so
  they do not gain this release's analysis, and the old cells stay published
  (`e6e7c334` and `70f295fa` are superseded, not withdrawn; the withdrawn list
  did not change). **Patching such a release with this CLI was not run for this
  record.** One case needs a word: a release cut on `70f295fa` has the same Dart
  (`07733a14`) as the new cell, so this CLI now turns snapshot ordering on when
  it patches it, but that release was built without ordering and has no object
  order to read; the CLI then builds the patch as it did before (a missing order
  never fails a patch), which was read in the code and not run. If that turns out
  not to work, this should have been 4.0.0, and the upgrade advice below (keep the
  old checkout for old apps) is the workaround.
- The server image moved from `2.1.0` to `2.2.0`. It needs no configuration
  change (its changelog: "No existing setting becomes mandatory or invalid"), but
  it runs three schema migrations (26, 27, 28) that cannot be undone except by
  restoring a backup (upgrade step 1). That is a step to plan, not something that
  stops working, as `2.1.0` was for `selfhost-v3.1.0`.
- Asset patching is on by default on the server, but only for releases built on
  Flutter revision `928dcecd`, which exist only after you cut a release with
  this version. A server on S3 without `S3_PUBLIC_ENDPOINT` still starts, with
  asset patching off and one warning. The cases that refuse to start need a value
  you set yourself (an unusable `S3_PUBLIC_ENDPOINT`, an explicit list without
  one, a zero `PATCH_ASSET_*` limit).
- Snapshot ordering is now on by default for Android builds on the new engine.
  It changes how a new release and its patches are built (and their sizes), not
  whether an existing app keeps working; `SHOREBIRD_SNAPSHOT_ORDER=0` turns it
  off.
- A new release builds on engine `8aaf1a53` (still Flutter 3.50.1). Its
  on-device updater posts crash reports and uses new TLS code on Windows and
  Linux; those were not run on a device (see Qualification).
- Two CLI changes can refuse or change something that worked, but only in
  cases that are new in this range. `shorebird release` now reads
  `flutter_version` from the checked-in `shorebird.yaml` (#417): a file without
  the key builds as before; one that sets it now builds with that Flutter. The
  stricter asset-change check (#431: a patch that bundles assets no longer waives
  asset diffs outside `flutter_assets`, and `--add-to-patch` refuses asset
  changes) applies only to releases that support asset patching, which exist only
  once you release on the new cell.

## Pins

```
server image        ghcr.io/mml555/code-push-server:2.2.0 (both compose files; was 2.1.0)
supported cell      314f80c580a9029cbe0c558eaad58602eca926c1  (30 members, macos-ios-android; was e6e7c334)
engine              8aaf1a53f15eabf8736e02f895f55122b57a472d  (Dart 07733a14, Flutter 3.50.1, updater bbe1111c; was 7db2878e)
cli_revision        f4039ac5bdea8947bcdabbf09be02f905a9484a6  (1.6.144+selfhost.1, the merge of #441)
flutter_selector    928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3  (was a80b03bc)
cell distribution   release cell-314f80c5 (was cell-e6e7c334)
```

The bootstrap installs the CLI at `cli_revision` above. Its version string is
the same as `selfhost-v3.1.0`'s (1.6.144+selfhost.1), at a later commit: it
selects the new Flutter and cell, and it carries the upstream ports below.
`flutter.version` at `f4039ac5` is the selector `928dcecd`, and
`engine.version` there is the cell address.

`flutter --version` prints `3.50.2-0.0.pre-552` at this selector. That is how
Flutter names a commit past the 3.50.1 tag; the engine is 3.50.1's.

## Qualification: read this before pinning

The cells passed through, in order, since `selfhost-v3.1.0`: `e6e7c334` (the
`selfhost-v3.1.0` pin), then `70f295fa` (engine `bbe9ed8e`, the engine side of
asset patching, selected 2026-12-03), then `314f80c5` (selected 2026-12-06). Each
earlier cell is superseded, not withdrawn: it has no defect and stays published.
The records for `70f295fa` are in `selfhost/engine/route_b/evidence/ios-cell-70f295fa`
and `android-cell-70f295fa` and `selfhost/evidence/r12-linux-ci/PROMOTION_70f295fa.md`;
they are not summarized here.

What was run on the new cell `314f80c5`:

- **Linux promotion chain**, 2026-12-06, on ci-build
  ([`PROMOTION_314f80c5.md`](../evidence/r12-linux-ci/PROMOTION_314f80c5.md)): the
  closure guard passed, and R12 arm A and arm B passed. It ran CLI `8b642270`.
- **The same chain re-run with the pinned CLI `f4039ac5`**, 2026-12-08
  ([`PROMOTION_314f80c5_CLI_f4039ac5.md`](../evidence/r12-linux-ci/PROMOTION_314f80c5_CLI_f4039ac5.md)):
  arm A and arm B passed, by the chain log; `armA.log`, `armB.log` and the
  access logs stay on ci-build, so the arms' own verdict lines cannot be checked
  from this repository. Its first run was killed by the stall watchdog during
  step 7; steps 1 to 6 are from that first run and step 7 and the arms are from a
  second run, and the record says so. Step 7's own harness verdict is FAIL by
  design (one release in the discovery control plane); only `check_rp_arms.sh`
  is the gate.
- **Android, OnePlus CPH2551, Android 16, arm64**, CLI `f1b9f8de`
  ([`android-cell-314f80c5`](../engine/route_b/evidence/android-cell-314f80c5/RESULT.md)):
  a release, two signed patches and a rollback of patch 2 ran as expected.
- **Android asset patching**, filesystem backend
  ([`asset-patching-android-314f80c5`](../engine/route_b/evidence/asset-patching-android-314f80c5/RESULT.md)):
  changed text and binary assets reached the app, which they did not on
  `70f295fa`.
- **Android asset patching on the S3 backend**, 2026-12-07, CLI `22ed9b99`
  ([`asset-patching-android-s3-314f80c5`](../engine/route_b/evidence/asset-patching-android-s3-314f80c5/RESULT.md)):
  presigned blob downloads worked and a blob corrupted in transit was refused.
  Its setup was not the production stack: SeaweedFS (MinIO could not be pulled),
  the SQLite database rather than Postgres and `setup.sh --scale`, plain http to
  a private LAN address with no TLS, and faults injected by a recording proxy.
- **Snapshot ordering on Android**, 2026-12-07, CLI `22ed9b99`, the variable set
  by hand
  ([`snapshot-order-device-314f80c5`](../engine/route_b/evidence/snapshot-order-device-314f80c5/RESULT.md)):
  two patches ran and a rollback worked. The new-class patch was 18 percent
  smaller on arm64 (611.95 against 745.11 KB) and the code-change patch the same
  size; that is one app and two edits, and only arm64 ran on the phone. The
  broader size measurement (e5) is still open.
- **Android with the shipped defaults**, 2026-12-08, CLI `f4039ac5`
  ([`android-cli-f4039ac5`](../engine/route_b/evidence/android-cli-f4039ac5/RESULT.md)):
  with no `SHOREBIRD_SNAPSHOT_ORDER` and no `PATCH_ASSET_FLUTTER_REVISIONS`, a
  release and two patches ran, showed their changed code and assets, and
  rolling back patch 2 put the phone on patch 1.
- **iPhone 7, iOS 15.8.8**, 2026-12-06, CLI `22ed9b99`
  ([`ios-cell-314f80c5`](../engine/route_b/evidence/ios-cell-314f80c5/RESULT.md)),
  and again 2026-12-08 with CLI `f4039ac5`
  ([`ios-cli-f4039ac5`](../engine/route_b/evidence/ios-cli-f4039ac5/RESULT.md)):
  a signed 3-target patch ran, the combo, a constant change and a
  field-initializer change were refused as expected, and the rollback returned the
  phone to the release.

What was not shown:

- **No x86_64 run on this cell.** An x86_64 emulator run exists only for the
  earlier cell `e6e7c334`. The arm32 and x86_64 patch artifacts on `314f80c5`
  were uploaded but not run.
- **`verify_supported_state.sh` and the compiler audit
  (`audit_route_b_compiler.sh`) were not run** for this cell, and the release
  parts were not downloaded and hashed.
- **The updater's crash reporting, hybrid post-quantum TLS (Windows and Linux)
  and next-boot assets root:** the chain did not exercise them. The Android runs
  show the next-boot assets root working (assets reached the app); crash reports
  on a device were not checked, and the TLS change was not run.
- **iOS asset patching was not run** (the iPhone harness has no assets step), and
  the iPhone run did not isolate the Mach-O dSYM (#430) and diff-check (#432)
  changes: they ran only inside an ordinary release and patch.
- **The S3 backend was not re-run with the pinned CLI**, and the S3 run had
  ordering off and predates #431 and #432. The 100 MiB asset cap was not
  approached (the largest blob was 384 KiB), and #441's fallback applies only when
  a server states no cap, which this fork's server always does, so no run reached
  it. A Range resume of an asset blob was not run on a device (the updater never
  sends `Range` for an asset blob in the runs made).
- One device per platform, one app, one fresh signing key each. No forged,
  tampered, wrong-key or unsigned patch was run on this cell, and the iOS
  rollback went back to the release, not to an older patch. Device logs are
  filtered excerpts.
- Releases on the previous cells were not re-patched with this CLI.
- The CLI ports below, apart from the asset work, were covered by their own PRs'
  tests; the device runs did not exercise them individually.
- The device runs used `code_push_server` from the same checkout, run locally,
  not the `2.2.0` image published on GHCR.

`tool/check_supported_state_record.sh` passes on `main` at `a0f9f9f3` (after #451): CLI `f4039ac5`
selects selector `928dcecd`, which selects cell `314f80c5`.

## What changed for users since selfhost-v3.1.0

- **A new cell, `314f80c5`, over engine `8aaf1a53` (#396, #400, #423, #426).** The
  supported stack moved from `e6e7c334` through `70f295fa` to `314f80c5` (Flutter
  3.50.1, Dart `07733a14`, updater `bbe1111c`). The first `shorebird release`
  downloads the new cell from `cell-314f80c5`. The updater now carries crash
  reporting from the generated (bundled) `shorebird.yaml`, hybrid post-quantum TLS
  on Windows and Linux and a next-boot assets root; engine `8aaf1a53` also uses an
  SPKI `patch_public_key` and never serves a patched `shorebird.yaml`. Cells
  `70f295fa` and `e6e7c334` are superseded, not withdrawn. The CLI's
  withdrawn-engine message names the current cell.
- **Route B analysis 28 (#370).** The analyzer also reports futures handed to
  `pause`, `onCancel` and `pipe`. A patch that was accepted may now be refused at
  `shorebird patch`, and the message names the call. It applies to releases cut
  on `70f295fa` or later, whose compilers are built from source at analysis 28;
  the shipped compiler's own analysis version was not read.
- **Asset patching: a code patch can carry changed Flutter assets** (the
  spec is `selfhost/ASSET_PATCHING.md`), in upstream's manifest format with
  content-addressed blobs.
  - Protocol and client (#378), CLI (#382) and server (#383), with presigned
    downloads on S3. The CLI's cap fallback is 100 MiB (upstream #4618, #441),
    used only when a server states none; this server states
    `PATCH_ASSET_MAX_BYTES` (default 5 MiB per platform manifest). The CLI also
    bounds the decompressed `flutter_assets` it reads (64 times the stated cap, or
    320 MiB with none), which can bind first (#451).
  - **On by default for the new Flutter (#439).** The server turns it on for
    releases built on `928dcecd`; to keep it off, set
    `PATCH_ASSET_FLUTTER_REVISIONS=` or `PATCH_ASSET_PATCHING=off`. On S3 it needs
    `S3_PUBLIC_ENDPOINT` (see upgrade step 1).
  - Related CLI ports: the changed-asset check and asset flags (#431, upstream
    #4596), no generated (bundled) `shorebird.yaml` in patch assets and a warning
    for short signing keys (#392, #4587 and #4588), and the patch's asset message
    no longer says changed assets are left out when the manifest ships them
    (#409).
- **Snapshot reference ordering is on by default for Android builds (#438).** For
  `flutter build appbundle`, `apk` and `aar`, the CLI sets
  `SHOREBIRD_SNAPSHOT_ORDER=1` when the selected engine's Dart is `07733a14` and
  you have not set the variable; `SHOREBIRD_SNAPSHOT_ORDER=0` opts out. iOS, macOS,
  Linux and Windows builds stay off. A release is built with the order recorded
  (`App.ref.link`) and its patches read it, which on the measured app made a
  new-class patch smaller; the full measurement is `snapshot-order-e5`
  and the device run is above. Android patches on a release without that order
  build as before.
- **Server `code_push_server` 2.2.0 (#412, #402, #415, #439, #445, #448).** Asset
  patching (above); the on-device updater's crash reports are accepted (they got a
  404 and the updater kept retrying); `shorebird releases production` routes;
  `PATCH /apps/{id}/runs/{runId}` to link a build run to its release; a patch's
  `hash_signature` is now kept on a release built without signing; presigned S3
  URLs for an IPv6 host bracket the address; a purge job for stale asset blobs;
  startup notes for a plain-http or private `S3_PUBLIC_ENDPOINT`. See the package
  `CHANGELOG.md`.
- **`shorebird releases production` (upstream #4573, #4580; #402).** Read or set
  whether a release platform is production. It is a status the server records;
  there is no store integration.
- **CLI features and fixes ported from upstream (all in `f4039ac5`):**
  - upstream #4142 (#414), #4143 (#418): each platform describes its release
    artifacts; `shorebird release --no-upload`, `--upload-from` and
    `--export-dir`;
  - #4582 (#415): `updateBuildRun`, which the server now serves;
  - #4606 (#417): `shorebird release` builds with `flutter_version` from the
    checked-in `shorebird.yaml`;
  - #4575 (#401): a `crash_reporting` key is allowed in the checked-in
    `shorebird.yaml`;
  - #4569 (#394): SBSY v1 symbols are uploaded on default builds;
  - #4597 (#408): a macOS patch covers only the slices the release has;
  - #4609 (#430): the crash symbol index reads Mach-O dSYMs;
  - #4615 and #4616 (#432): archive differs leave `flutter_assets` out of the
    native diff, and the Podfile.lock warning prints before the native-change
    prompt;
  - #4561 (#369): Apple layout noise warns without blocking CI;
  - #4612 (#422): the Windows wrapper accepts `--version`'s version-less Flutter
    line;
  - #4512 and #4516 (#366): `shorebird flutter path` and `flutter precache`;
  - #4508, #4507, #4511 and #4526 (#364): the build trace summary;
  - Mach-O diff fixes that change the patch safety classification only: ADRP
    (#362), data-offset diffs and `--verbose` under `--json` (#368, #4559 and
    #4570), `__const` and `__DATA,__data` aligned by content (#393, #4560),
    chained fixups (#399, #4577, #4591 and #4592), and the asset and warning
    seams in `PatchDiffChecker` (#407, #4595);
  - #4547 (#365) was a first, unused piece of asset patching, wired in by #382.
- **Small fixes:** `shorebird doctor` probes a self-hosted server's console, not
  Shorebird's console and CDN (#374); `bootstrap_selfhost.sh` no longer prints
  git's detached-HEAD advice (#372).
- **Operators of this repository** (not needed to run the server or CLI):
  cell tooling and checks (#389, #390, #386, #387, #388, #450), CI changes
  (#380, #384, #434), tests and e2e ports (#375, #413, #416, #421, #433, #443),
  and the records and status documents for the cells and device runs (#371,
  #373, #397, #398, #424, #425, #427, #428, #436, #404, #410, #406, and the
  `STATUS.md` updates).
- Docs: `README.md`, `selfhost/INTEGRATION.md` and the compose files name server
  image `2.2.0` (amd64 and arm64), and `selfhost/GETTING_STARTED.md` explains
  `flutter_version` in the checked-in `shorebird.yaml`.

## Upgrading from selfhost-v3.1.0

1. **Server: back up the database first, then run `2.2.0`, before cutting a
   release on the new cell.** The image is
   `ghcr.io/mml555/code-push-server:2.2.0`. Migrations 26, 27 and 28 run when the
   first 2.2.0 replica boots and cannot be undone except by restoring the backup.
   After that a 2.1.0 replica that restarts refuses to start, and one that keeps
   running knows none of the new routes, so upgrade every replica first. Releases
   built on the new cell run an updater that posts crash reports; a 2.1.0 server
   answers them with a 404. No `.env`, compose or Caddyfile change is needed. If
   you use S3, set `S3_PUBLIC_ENDPOINT` (the object store's URL as a device
   reaches it) or asset patching stays off with a startup warning. To keep asset
   patching off on purpose, set `PATCH_ASSET_FLUTTER_REVISIONS=` or
   `PATCH_ASSET_PATCHING=off`.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-314f80c5` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `8aaf1a53` (still Flutter
   3.50.1) and keeps the signing rule from `selfhost-v3.0.0` (a key, or
   `--no-patch-signing`). On Android it now turns snapshot ordering on; set
   `SHOREBIRD_SNAPSHOT_ORDER=0` to build as before. Try one app first.
4. Apps already released on `e6e7c334` or an earlier cell: they keep that cell's
   analyzer, and they have no asset patching (a release is asset-capable only on
   the new cell). Patching them with this CLI was not run. If you must, try it on
   a test app first (a `70f295fa` release first: it has the new Dart, so this CLI
   turns snapshot ordering on for its Android patches), or keep the previous
   checkout for them. An app released on
   engine `c9a5421c`, `64abe347` or their cells cannot be patched with this CLI
   (see `selfhost-v2.1.0`); cut a new release.
5. `run_native.sh` and the mirror: unchanged.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.2.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
