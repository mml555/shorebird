<!-- cspell:words RUSTSEC -->

# selfhost-v3.3.0

The annotated tag message and the GitHub release text for `selfhost-v3.3.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file (a merge commit, not a squash), then
   `git fetch fork main`. Call the merge commit on `fork/main` `<merge sha>`. The
   tag must contain CLI `cli_revision` `be6cec38`, which `main` has had since #467.
2. Create the server tag on the merge commit and push it. The server pin in this
   release is `2.3.0`, and no `code_push_server-v2.3.0` tag exists yet:

```sh
git tag code_push_server-v2.3.0 <merge sha>
git push fork code_push_server-v2.3.0
```

   (`fork` here is the remote for `mml555/shorebird`; earlier `code_push_server-v*`
   tags are lightweight tags on the merge commit, as above.) The push starts
   `.github/workflows/release_code_push_server.yaml`. For this tag it is the only
   event that may create `:2.3.0` and move `:latest`, and only because the tag
   and `packages/code_push_server/pubspec.yaml` (`version: 2.3.0`) agree. It
   builds amd64 on ci-build and arm64 on `ubuntu-24.04-arm`, then publishes both
   or nothing, and it also gives the image `:source-<full commit>`.
3. Wait for that run to pass, then confirm the image answers on GHCR for both
   architectures. Nothing in the repository can show this before the tag exists:

```sh
docker manifest inspect ghcr.io/mml555/code-push-server:2.3.0
```

4. Create the distribution tag on the same merge commit (or a later `main`
   commit), push it, and publish the GitHub release with the same text:

```sh
git tag -a selfhost-v3.3.0 -F selfhost/release_notes/selfhost-v3.3.0.md <merge sha>
git push fork selfhost-v3.3.0
gh release create selfhost-v3.3.0 -R mml555/shorebird --verify-tag \
  --title "selfhost v3.3.0" --notes-file selfhost/release_notes/selfhost-v3.3.0.md
```

   `selfhost-v3.2.0` has a GitHub release named "selfhost v3.2.0", not a draft,
   and it is the repository's latest release, so the last command follows that
   shape. A `selfhost-v*` tag does not create `:3.3.0` or move `:latest`; the
   workflow only gives it a traceability image tag (`:selfhost-v3.3.0`) and
   `:source-<sha>`. It is the ref `bootstrap_selfhost.sh` picks as the newest.

Do step 4 only after step 3. Until then `main` and the compose files name an
image that is not published yet (STATUS.md, "Server release matches what compose
pins").

The version is 3.3.0, not 4.0.0. The rule followed here is the one
`selfhost-v3.0.0` to `selfhost-v3.2.0` used (there is no written policy for
`selfhost-v*` tags): a major version when upgrading can make something that
worked stop working without a change on your side. Nothing in this release does
that, as far as the evidence shows:

- Apps already released on `314f80c5` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, and
  the old cells stay published (`314f80c5` is superseded, not withdrawn; the
  withdrawn list did not change in this range, #464 only changes which cell the
  refusal message names). **Patching such a release with this CLI was not run
  for this record**: the device runs and the Linux chain all started from a new
  release on the new cell. A release on `314f80c5` has the same Dart (`07733a14`)
  as the new cell, and the CLI already treated it that way in `selfhost-v3.2.0`,
  so no new code path is expected, but that was read, not run. If that turns out
  not to work, this should have been 4.0.0, and the upgrade advice below (keep the
  old checkout for old apps) is the workaround.
- The server image moved from `2.2.0` to `2.3.0`. It needs no configuration
  change (its changelog: "no existing setting becomes mandatory or invalid"), it
  runs no migration, and the schema is unchanged, so replicas can be upgraded one
  at a time (finish before cutting a release on the new cell; see the upgrade
  steps). One default changes, which is why it is `2.3.0` and not `2.2.1`:
  asset patching is now also on by default for the new cell's Flutter revision
  (see "What changed for users"). That affects only releases built on the new
  cell.
- A new release builds on engine `bd6f1282` (still Flutter 3.50.1, still Dart
  `07733a14`). Its on-device updater changed (`d19ecdf6`); the device runs show
  it booting and applying patches, and nothing else about it was exercised (see
  Qualification).
- The CLI port in #458 changes behavior in two cases, both new in this range:
  - A patch whose assets carry executable code is now refused. The check is wired
    into the asset plan and the `--assets` sidecar path, so it applies where asset
    patching applies (releases on `314f80c5` or `96785ad1`). A patch that
    bundled such assets and went through before is now refused at
    `shorebird patch`. It was covered by unit tests only; no device run has seen
    the refusal on a real asset set.
  - **A patch with a native diff no longer fails a non-interactive run on iOS and
    macOS (when `Podfile.lock` did not change) or for an iOS framework: it warns
    and goes on.** Before, only layout-only noise did that. This fork delivers
    patches without store review, so a CI patch with a native change now ships
    with a warning where it used to stop. Android is unchanged. This loosens
    a check; it does not make anything that worked stop working, which is why it
    does not move the major version, but read it before running patches in CI.
    Unit tests only; not run in a CI environment.

## Pins

```
server image        ghcr.io/mml555/code-push-server:2.3.0 (both compose files; was 2.2.0)
supported cell      96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe  (30 members, macos-ios-android; was 314f80c5)
engine              bd6f12820bba9bee0398a3928f4273c006e1a88f  (Dart 07733a14, Flutter 3.50.1, updater d19ecdf6; was 8aaf1a53, updater bbe1111c)
cli_revision        be6cec3862e70afb0b74275e1ad4bc904077e1f7  (1.6.144+selfhost.1, the merge of #467; was f4039ac5)
flutter_selector    31f6e6c4a296ff8459ef0256289a37c31870c010  (was 928dcecd)
cell distribution   release cell-96785ad1 (was cell-314f80c5)
```

The bootstrap installs the CLI at `cli_revision` above. Its version string is
the same as `selfhost-v3.2.0`'s (1.6.144+selfhost.1), at a later commit: it
selects the new Flutter and cell, and it carries the upstream port below.
`flutter.version` at `be6cec38` is the selector `31f6e6c4`, and `engine.version`
there is the cell address.

`flutter --version` prints `3.50.2-0.0.pre-554` at this selector (`pre-552` at the
last one). That is how Flutter names a commit past the 3.50.1 tag; the engine is
3.50.1's.

## Qualification: read this before pinning

The previous cell, `314f80c5`, is superseded by `96785ad1`, not withdrawn: it
has no defect and stays published. Its records are in `selfhost-v3.2.0`'s notes
and are not repeated here.

What was run on the new cell `96785ad1`:

- **Linux promotion chain**, 2026-12-10, on ci-build
  ([`PROMOTION_96785ad1.md`](../evidence/r12-linux-ci/PROMOTION_96785ad1.md)):
  the closure guard passed, a sealed cold bootstrap passed, release and patch
  artifact discovery passed (`check_rp_arms` ok), and R12 arm A and arm B
  passed. Every request count (boot 7, discovery 36, arm A 39, arm B 39, none
  to `/gcs/`) equals `314f80c5`'s, file by file. Its logs are copied into
  `promotion-96785ad1/` (`chain.log`, `armA.log`, `armB.log`). It ran CLI
  `89dd38d9`, the head of #462. Step 7's own harness verdict is FAIL by design
  (one release in the discovery control plane); only `check_rp_arms` is the gate.
  The Linux chain does not run the darwin compiler, the updater's changes or a
  device.
- **Android, OnePlus CPH2551, Android 16, arm64**, 2026-12-09, CLI
  `9f34f78b`
  ([`android-cell-96785ad1`](../engine/route_b/evidence/android-cell-96785ad1/RESULT.md)):
  a release and two signed patches ran and showed their changed code and assets
  (text asset in patch 1, binary asset in patch 2), and rolling patch 2 back put
  the phone on patch 1. Snapshot ordering was on by default (both patches found
  every object in the release's ref-order file). **The server ran with
  `PATCH_ASSET_FLUTTER_REVISIONS=31f6e6c4...` set by hand**, because the default
  then did not list this cell. So the new default from #467 was not exercised on
  a device. Filesystem backend only.
- **iPhone 7, iOS 15.8.8**, 2026-12-09, CLI `9f34f78b`
  ([`ios-cell-96785ad1`](../engine/route_b/evidence/ios-cell-96785ad1/RESULT.md)):
  the release was verified against the published cell, the combo, `p20` and
  `p30` patches were refused as expected (exit 70, nothing uploaded), a signed
  3-target patch applied 3/3 on two launches, and the rollback returned the
  phone to the release. The outcomes match the `314f80c5` runs.
- **iPhone 15, iOS 27.2.1**, 2026-12-10, CLI `be6cec38`, the pin itself
  ([`ios15-cell-96785ad1`](../engine/route_b/evidence/ios15-cell-96785ad1/RESULT.md)):
  the same steps as the iPhone 7, with the same outcomes. This is the first run
  of this cell on a current iOS; the harness used `xcrun devicectl` for the
  phone. No screenshots (no tool for them on iOS 27 here).

Which CLI ran what: the chain ran `89dd38d9`; the Android and iPhone 7 runs ran
`9f34f78b`, the merge of #462; the iPhone 15 run ran the pin `be6cec38`. Their `packages/shorebird_cli` trees are equal (`0e8e49b8`), as are
`bin/internal` (`191f2be8`) and `packages/code_push_server` (`cfd42d50`). The pin
`be6cec38` has `bin/internal` `191f2be8` too, but its `packages/shorebird_cli`
(`1a67c85e`) differs in two files: `dart_sdk_compatibility.dart` (the cell the
withdrawn-engine refusal names, `314f80c5` to `96785ad1`, and a doc comment) and
its test (#464). Its `packages/code_push_server` is `38fad7d2` (#467). The
refusal message is shown only for a withdrawn engine, which no run used.

What was not shown:

- **This exact CLI pin ran only on the iPhone 15**, not in the chain or on
  Android. The difference from what those ran is #464, read above.
- **Asset patching on S3 was not run on the new cell**, and no iOS asset patch
  was run on it (the iPhone harness has no assets step). The S3 backend was last
  run on `314f80c5` (setup there: SeaweedFS, SQLite, plain http to a private
  address; see `selfhost-v3.2.0`'s notes). The 2.3.0 default turns asset patching
  on for the new cell on every backend; the evidence for it is one Android phone
  on the filesystem backend.
- **The server default itself** (an unset `PATCH_ASSET_FLUTTER_REVISIONS`) was
  covered by the package's test (`asset_patching_test.dart`, #467) and not by a
  device run, as above. The `2.3.0` image published on GHCR was not run by
  these records either: the device runs used `code_push_server` from the
  checkout, run locally.
- **No x86_64 emulator or arm32 run on this cell.** The Android phone ran arm64;
  the arm32 and x86_64 patches were built (sizes in the Android record) but not
  run.
- **No negative signing case** (forged, tampered, wrong-key or unsigned patch) on
  this cell, and the iOS rollback went back to the release, not to an older
  patch. One device per platform, one app, one fresh signing key each. Device
  logs are filtered excerpts. Patch 1's download launch on Android left an empty
  logcat capture, so its signature check is not in the logs.
- **The updater's changes** (upstream #482 to #485: a short cached patch is
  downloaded again; serde_json 1.0.157, which clears RUSTSEC-2026-0649, -0650 and
  -0659) were not exercised individually. The devices show the new updater
  boots and applies patches, not that its changes work.
- **`verify_supported_state.sh` and `audit_route_b_compiler.sh` were not run for
  this cell**, the release parts were not downloaded and hashed (the sizes and
  digests in the record are GitHub's), the mint's own logs and the clone
  script's log are not in the repository, and the compiler's own
  `analysisVersion` was not read. `PolicyEpoch.b` does not count the updater
  `d19ecdf6f019` yet (the owner's decision).
- Releases on the previous cells were not re-patched with this CLI.
- The CLI ports below were covered by their own PRs' tests; the device runs did
  not exercise them.

`tool/check_supported_state_record.sh` passes on the PR that adds this file:
CLI `be6cec38` selects selector `31f6e6c4`, which selects cell `96785ad1`.

## What changed for users since selfhost-v3.2.0

- **A new cell, `96785ad1`, over engine `bd6f1282` (#462, #463, #464, #466).** The
  supported stack moved from `314f80c5` to `96785ad1` (Flutter 3.50.1, Dart
  `07733a14`, updater `d19ecdf6`). The first `shorebird release` downloads the new
  cell from `cell-96785ad1`. The updater takes upstream #482 to #485 and
  serde_json 1.0.157. The CLI's withdrawn-engine message names the new cell
  (#464). `314f80c5` is superseded, not withdrawn.
- **Server `code_push_server` 2.3.0 (#467).** Asset patching is also on by
  default for releases built on Flutter revision
  `31f6e6c4a296ff8459ef0256289a37c31870c010` (cell `96785ad1`), as well as
  `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (cell `314f80c5`). An unset
  `PATCH_ASSET_FLUTTER_REVISIONS` now lists both. **A set value still replaces
  the default, so a list that adds a revision must name both.** To keep it off,
  set `PATCH_ASSET_FLUTTER_REVISIONS=` or `PATCH_ASSET_PATCHING=off`. On S3 it
  still needs `S3_PUBLIC_ENDPOINT`, as before. No migrations. See the package
  `CHANGELOG.md`.
- **CLI features and fixes ported from upstream (#458; all in `be6cec38`):**
  - upstream #4639: a patch whose assets carry executable code is refused (see
    the version reasoning above);
  - upstream #4635: `native_diff_summary` (counts and booleans only) is sent in
    the patch metadata to your own server, nothing to a Shorebird-hosted
    service;
  - upstream #4632: native diffs warn instead of failing in a non-interactive
    run (see above);
  - upstream #4641: `cli_util` 0.6.2 and `very_good_analysis` 11.1.0;
  - upstream #4631 and #4619: the 100 MiB asset cap's acceptance tests and a
    protocol doc line; the cap itself was taken in `selfhost-v3.2.0`;
  - upstream #4633 and #4636 are fixes in `packages/macho` (the Mach-O export
    trie offsets and paired `__DATE__`/`__TIME__` strings), outside the CLI
    tree.
- **Operators of this repository** (not needed to run the server or CLI): the
  updater is no longer vendored; the pinned commit of mml555/updater is fetched
  by `tool/fetch_updater.sh` (#454), the updater's CI runner moved (#457), and
  the records for the cell and its device runs (#460, #463, #466).
- Docs: `README.md`, `selfhost/INTEGRATION.md` and the compose files name server
  image `2.3.0` (amd64 and arm64), `selfhost/INTEGRATION.md` has the 2.2.0 to
  2.3.0 note, and `selfhost/GETTING_STARTED.md` names the new tag.

## Upgrading from selfhost-v3.2.0

1. **Server: run `2.3.0`, before cutting a release on the new cell.** The image
   is `ghcr.io/mml555/code-push-server:2.3.0`. It runs no migration, but take a
   backup as for any server upgrade. Replicas can be upgraded one at a time, but
   finish all of them first: a `2.2.0` replica's default does not list the new
   cell, so it would withhold that cell's asset patches from the devices it
   answers. No `.env`, compose or Caddyfile change is needed. If you set
   `PATCH_ASSET_FLUTTER_REVISIONS` yourself, add `31f6e6c4...` to it or the
   new cell's patches with an asset manifest are withheld from devices; if you
   did not set it, nothing to do. If you use S3, `S3_PUBLIC_ENDPOINT` is needed
   as before. The new cell's asset patching was not run on S3 (see
   Qualification): to keep it off on purpose, set
   `PATCH_ASSET_FLUTTER_REVISIONS=928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (the
   old default) or `PATCH_ASSET_PATCHING=off`.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-96785ad1` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `bd6f1282` (still Flutter
   3.50.1) and keeps the signing rule from `selfhost-v3.0.0` (a key, or
   `--no-patch-signing`) and Android snapshot ordering on by default
   (`SHOREBIRD_SNAPSHOT_ORDER=0` to build as before). Try one app first. If you
   patch in CI, read the native-diff change above.
4. Apps already released on `314f80c5` or an earlier cell: they keep that cell's
   analyzer. Patching them with this CLI was not run. If you must, try it on a
   test app first (a `314f80c5` release first: it is the most recent), or keep the
   previous checkout for them. An app released on engine `c9a5421c`, `64abe347` or
   their cells cannot be patched with this CLI (see `selfhost-v2.1.0`); cut a new
   release.
5. `run_native.sh` and the mirror: unchanged.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.3.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
