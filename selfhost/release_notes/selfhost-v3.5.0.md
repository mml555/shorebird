<!-- cspell:words RUSTSEC -->

# selfhost-v3.5.0

The annotated tag message and the GitHub release text for `selfhost-v3.5.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file (a merge commit, not a squash), then
   `git fetch fork main`. Call the merge commit on `fork/main` `<merge sha>`. The
   tag must contain CLI `cli_revision` `c5d1d1d0`, which `main` has had since #490.
2. Create the server tag on the merge commit and push it. The server pin in this
   release is `2.5.0`, and no `code_push_server-v2.5.0` tag exists yet:

```sh
git tag code_push_server-v2.5.0 <merge sha>
git push fork code_push_server-v2.5.0
```

   (`fork` here is the remote for `mml555/shorebird`; earlier `code_push_server-v*`
   tags are lightweight tags on the merge commit, as above.) The push starts
   `.github/workflows/release_code_push_server.yaml`. For this tag it is the only
   event that may create `:2.5.0` and move `:latest`, and only because the tag
   and `packages/code_push_server/pubspec.yaml` (`version: 2.5.0`) agree. It
   builds amd64 on ci-build and arm64 on `ubuntu-24.04-arm`, then publishes both
   or nothing, and it also gives the image `:source-<full commit>`.
3. Wait for that run to pass, then confirm the image answers on GHCR for both
   architectures. Nothing in the repository can show this before the tag exists:

```sh
docker manifest inspect ghcr.io/mml555/code-push-server:2.5.0
```

4. Create the distribution tag on the same merge commit (or a later `main` commit),
   push it, and publish the GitHub release with the same text:

```sh
git tag -a selfhost-v3.5.0 --cleanup=verbatim -F selfhost/release_notes/selfhost-v3.5.0.md <merge sha>
git push fork selfhost-v3.5.0
gh release create selfhost-v3.5.0 -R mml555/shorebird --verify-tag \
  --title "selfhost v3.5.0" --notes-file selfhost/release_notes/selfhost-v3.5.0.md
```

   A `selfhost-v*` tag does not create `:3.5.0` or move `:latest`; the workflow
   only gives it a traceability image tag (`:selfhost-v3.5.0`) and
   `:source-<sha>`. `--cleanup=verbatim` keeps the notes' `#` headings in the tag
   message.

The version is 3.5.0, not 4.0.0, by the rule `selfhost-v3.0.0` to
`selfhost-v3.4.0` used: a major version when upgrading can make something that
worked stop working without a change on your side. Nothing in this release does
that, as far as the evidence shows:

- Apps already released on `992d30f0` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, and
  the old cells stay published (`992d30f0` is superseded, not withdrawn). Dart is
  the same `52375874`. **Patching such a release with this CLI was not run for
  this record.**
- The server image moved from `2.4.0` to `2.5.0`. It needs no configuration
  change (its changelog: "no setting becomes mandatory or invalid"), it runs no
  migration, and the schema is unchanged, so replicas can be upgraded one at a
  time (finish before cutting a release on the new cell; see the upgrade
  steps). Three defaults change, which is why it is `2.5.0` and not `2.4.1`:
  asset patching is also on by default for the new cell's Flutter revision; the
  per-patch asset limit (`PATCH_ASSET_MAX_BYTES`) defaults to 100 MiB, was
  5 MiB; and a blob upload that stalls for two minutes fails with `408`. A
  bigger limit lets through an upload that 2.4.0 refused. Asset blob uploads now
  need free disk in the server's staging directory (on its data volume) instead
  of memory, so a server whose data volume is nearly full can refuse an asset
  upload that 2.4.0 took.
- A new release builds on engine `6940024c` (Flutter 3.50.2, Dart `52375874`).
  The updater moves from `d19ecdf6` to `bfb0b2bb`.

# What this release is

The supported stack moves to cell `213c9dfe` (engine `6940024c`, Flutter 3.50.2,
Dart `52375874` unchanged, updater `bfb0b2bb`, fallback engine `c18c60ef`
unchanged). `992d30f0` is superseded, not withdrawn: it has no defect and stays
published, and releases cut on it keep working.

## Pins

```
supported cell      213c9dfe0c66a2a78f845686ac85998ec7c9d903  (30 members, macos-ios-android; was 992d30f0)
engine              6940024c4aecd33c3818ba7c1880d23ad62f92de  (Dart 52375874, Flutter 3.50.2, updater bfb0b2bb; was c15dd1de)
cli_revision        c5d1d1d03b72f632ae5a181cd1b9bc8305811214  (1.6.144+selfhost.1, the merge of #490; was 37fc8527)
flutter_selector    0fcf42b4b1d0b2f010ea016365e0d80e1c57845c  (was 273720ba)
updater             bfb0b2bb783648a07cf8ee7612686c447e7f00d4  (was d19ecdf6)
cell distribution   release cell-213c9dfe (was cell-992d30f0)
server image        ghcr.io/mml555/code-push-server:2.5.0 (both compose files; was 2.4.0)
```

`flutter --version` prints `3.50.2-0.0.pre-571` at this selector.

## Qualification: read this before pinning

What was run on the new cell `213c9dfe`:

- **Linux promotion chain**, 2026-12-13, on ci-build
  ([`PROMOTION_213c9dfe.md`](../evidence/r12-linux-ci/PROMOTION_213c9dfe.md)):
  the closure guard, a sealed cold bootstrap, release and patch artifact
  discovery (`check_rp_arms` ok), R12 arm A and arm B passed, in one run with no
  resume. Every request count (boot 7, discovery 36, arm A 39, arm B 39, none to
  `/gcs/`) equals `992d30f0`'s, file by file (the record's "Request counts
  against `992d30f0`" table; counts only, not the URIs). The chain ran CLI `ca2864b6`, the head of #490. It does not run the
  darwin compiler or a device.
- **Android**, 2026-12-13, OnePlus CPH2551, Android 16
  ([`android-cell-213c9dfe`](../engine/route_b/evidence/android-cell-213c9dfe/RESULT.md)):
  a release, signed code and asset patches a1 and a2, and the rollback of a2 to
  patch 1. Asset patching ran with `PATCH_ASSET_FLUTTER_REVISIONS` set to
  `0fcf42b4`. A forced SIGSEGV and SIGABRT crashed the app, and the next launch
  reported each to the server with stack frames (8 and 1). `flutter run
  --debug` and `--profile` built, installed and ran.
- **iPhone 15**, 2026-12-13, iOS 27.2.1
  ([`ios15-cell-213c9dfe`](../engine/route_b/evidence/ios15-cell-213c9dfe/RESULT.md)):
  a signed 3-target patch applied, three patches refused, and a rollback to the
  release.

What was not shown:

- Both device runs used CLI `ca2864b6`, the head of #490, as the chain did. The
  pinned merge `c5d1d1d0` has the same `packages/shorebird_cli`, `bin/internal`
  and `packages/code_push_server` trees (`git rev-parse`), so nothing was re-run
  at the merge.
- The server `2.5.0` image was not run. The Android run ran `code_push_server`
  from the CLI checkout's source, which already has #483's streamed uploads
  and 100 MiB default (`SUPPORTED_STATE.yaml`, `lineage.cli_revision`), with
  `PATCH_ASSET_FLUTTER_REVISIONS` set by hand to `0fcf42b4`. Only #492's default
  and the version bump were not run. The record does not keep the server's
  asset upload lines.
- Debug and profile builds: the mirror serves this cell's debug and profile
  Maven poms with the engine's version in them, not the cell's, so Gradle
  refuses them. The Android run rewrote them in flight, as
  `bootstrap_selfhost.sh --android-debug-profile` does for its own copy. Since
  #491, `stage_mint.sh` stamps the cell's version into those poms when it
  mints a cell; `213c9dfe` was minted before #491 and is not stamped.
- No iPhone 7 or x86_64 emulator run. iOS asset patches and the S3 backend were
  not run.
- `verify_supported_state.sh` was not run, the release parts were not
  downloaded and hashed, and the compiler's own `analysisVersion` was not read.
  `PolicyEpoch.b` does not count the updater `bfb0b2bb` yet (the owner's
  decision).
- Releases on the previous cells were not re-patched with this CLI.

## What changed for users since selfhost-v3.4.0

- **A new cell, `213c9dfe`, over engine `6940024c` (#490).** Flutter 3.50.2 and
  Dart 3.14.2 as before. The first `shorebird release` downloads the new cell
  from `cell-213c9dfe`. `992d30f0` is superseded, not withdrawn.
- **A new updater, `bfb0b2bb`.** It carries upstream crash stack walking, the
  ports of upstream #488, #492 and #490, and #486.
- **The Android embedding sources jars now ship.** IDEs can attach source to the
  Flutter embedding.
- **Server `2.5.0`: asset patching is on by default for the new cell (#492).**
  The server's default now also lists `0fcf42b4`, as well as `928dcecd`,
  `31f6e6c4` and `273720ba`. A server that does not list it withholds patches
  that change assets from releases on the new cell.
- **Server `2.5.0`: bigger asset patches (#483).** Asset blob uploads and the
  commit-time hash check stream instead of buffering, and the per-patch asset
  limit defaults to 100 MiB (was 5 MiB). Each upload needs disk instead of
  memory; see the 2.5.0 section of `packages/code_push_server/CHANGELOG.md`.

## Upgrading from selfhost-v3.4.0

1. Server: upgrade to `2.5.0` (it ships #492 and #483) before cutting a release
   on the new cell. A server that stays on `2.4.0` must set
   `PATCH_ASSET_FLUTTER_REVISIONS` to name `0fcf42b4` as well as the three
   revisions it lists, or it withholds that release's asset patches.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-213c9dfe` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `6940024c`. Try one app first.
4. Apps already released on an earlier cell keep that cell's analyzer. Patching
   them with this CLI was not run. Try a test app first, or keep the previous
   checkout for them.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.5.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
