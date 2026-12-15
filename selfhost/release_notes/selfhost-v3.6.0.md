<!-- cspell:words riscv -->

# selfhost-v3.6.0

The annotated tag message and the GitHub release text for `selfhost-v3.6.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file (a merge commit, not a squash), then
   `git fetch fork main`. Call the merge commit on `fork/main` `<merge sha>`. The
   tag must contain CLI `cli_revision` `2c5ded30`, which `main` has had since #509.
2. Create the server tag on the merge commit and push it. The server pin in this
   release is `2.6.0`, and no `code_push_server-v2.6.0` tag exists yet:

```sh
git tag code_push_server-v2.6.0 <merge sha>
git push fork code_push_server-v2.6.0
```

   (`fork` here is the remote for `mml555/shorebird`; earlier `code_push_server-v*`
   tags are lightweight tags on the merge commit, as above.) The push starts
   `.github/workflows/release_code_push_server.yaml`. For this tag it is the only
   event that may create `:2.6.0` and move `:latest`, and only because the tag
   and `packages/code_push_server/pubspec.yaml` (`version: 2.6.0`) agree. It
   builds amd64 on ci-build and arm64 on `ubuntu-24.04-arm`, then publishes both
   or nothing, and it also gives the image `:source-<full commit>`.
3. Wait for that run to pass, then confirm the image answers on GHCR for both
   architectures. Nothing in the repository can show this before the tag exists:

```sh
docker manifest inspect ghcr.io/mml555/code-push-server:2.6.0
```

4. Create the distribution tag on the same merge commit (or a later `main` commit),
   push it, and publish the GitHub release with the same text:

```sh
git tag -a selfhost-v3.6.0 --cleanup=verbatim -F selfhost/release_notes/selfhost-v3.6.0.md <merge sha>
git push fork selfhost-v3.6.0
gh release create selfhost-v3.6.0 -R mml555/shorebird --verify-tag \
  --title "selfhost v3.6.0" --notes-file selfhost/release_notes/selfhost-v3.6.0.md
```

   A `selfhost-v*` tag does not create `:3.6.0` or move `:latest`; the workflow
   only gives it a traceability image tag (`:selfhost-v3.6.0`) and
   `:source-<sha>`. `--cleanup=verbatim` keeps the notes' `#` headings in the tag
   message.

The version is 3.6.0, not 4.0.0, by the rule `selfhost-v3.0.0` to
`selfhost-v3.5.0` used: a major version when upgrading can make something that
worked stop working without a change on your side. We found nothing in this
release that does, with one change to weigh, the Android HCPP default (below):

- Apps already released on `213c9dfe` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, and
  the old cells stay published (`213c9dfe` is superseded, not withdrawn).
  **Patching such a release with this CLI was not run for this record.**
- The server image moved from `2.5.0` to `2.6.0`. It needs no configuration
  change, it runs no migration, and the schema is unchanged, so replicas can be
  upgraded one at a time (finish before cutting a release on the new cell; see
  the upgrade steps). One default changes, which is why it is `2.6.0` and not
  `2.5.1`: asset patching is also on by default for the new cell's Flutter
  revision.
- A new release builds on engine `ba2cd5ea` (Flutter 3.50.3, Dart 3.14.3
  `c98d121f`, was 3.14.2 `52375874`). The updater is unchanged.
- **Flutter's feature defaults move from master's to stable's.** The CLI now
  checks Flutter out on a local `stable` branch (upstream #4644). Under
  `selfhost-v3.5.0` the checkout was detached, so `flutter_tools` reported
  channel `[user-branch]` and used master's feature defaults. In
  `packages/flutter_tools/lib/src/features.dart` at selector `6dd819cb`, six
  flags differ between master and stable:
  - **`hcpp` (Hybrid Composition++):** on for master, off for stable. A new
    Android release built with this CLI has HCPP off; one built with
    `selfhost-v3.5.0`'s CLI had it on. Off is what upstream Shorebird and stock
    stable Flutter build, so this is treated as a fix, not a break. It changes
    how a new release composites Android platform views (maps, web views,
    ads). No app was found that HCPP off breaks, but none that shows platform
    views was tried: check one release of such an app before rolling it out.
    An app that sets `EnableHcpp` in its own manifest was not tried.
  - **`riscv64`:** on by default for master, available but off for stable. It
    concerns the riscv64 architecture, which no iOS or Android build uses.
  - **Fuchsia, Dart data assets, desktop windowing and tool extensions:**
    available on master only. They were off by default before too; an install
    that turned one on with `flutter config` loses it. None is used by an iOS
    or Android Shorebird build.

  Apps already released keep the HCPP setting they were built with. It is an
  entry in the release's Android manifest, and a patch carries Dart code and
  assets, not the manifest, so a patch should leave it alone. **Patching a
  release built with HCPP on was not run** (the HCPP record,
  `android-cli-c1f5afa0-hcpp`, checked release builds only; the `ce959aa4`
  Android run patched a release built with HCPP off).

# What this release is

The supported stack moves to cell `ce959aa4` (engine `ba2cd5ea`, Flutter 3.50.3,
Dart `c98d121f` (3.14.3), updater `bfb0b2bb` unchanged, fallback engine
`4eedb81e`, Shorebird `flutter_release/3.50.3`). `213c9dfe` is superseded, not
withdrawn: it has no defect and stays published, and releases cut on it keep
working.

## Pins

```
supported cell      ce959aa4a15befaa042051b4ad849cb790004ced  (30 members, macos-ios-android; was 213c9dfe)
engine              ba2cd5ea102580a25144f170e216d4b83d2966d2  (Dart c98d121f, Flutter 3.50.3, updater bfb0b2bb; was 6940024c)
cli_revision        2c5ded301045618082437346d23125adf266066e  (1.6.144+selfhost.1, the merge of #509; was c5d1d1d0)
flutter_selector    6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc  (was 0fcf42b4)
updater             bfb0b2bb783648a07cf8ee7612686c447e7f00d4  (unchanged)
fallback engine     4eedb81e060082317769f309723cf7950b8571a3  (was c18c60ef)
cell distribution   release cell-ce959aa4 (was cell-213c9dfe)
server image        ghcr.io/mml555/code-push-server:2.6.0 (both compose files; was 2.5.0)
```

`flutter --version` prints `3.50.2-0.0.pre-584` at this selector.
mml555/shorebird-flutter has no `3.50.2` or `3.50.3` tag, so the version counts
from the last tag it has (`git describe` gives `3.50.3-562-g6dd819cb`). The line
is not a sign that the engine is 3.50.2.

## Qualification: read this before pinning

What was run on the new cell `ce959aa4`:

- **Linux promotion chain**, 2026-12-14, on ci-build
  ([`PROMOTION_ce959aa4.md`](../evidence/r12-linux-ci/PROMOTION_ce959aa4.md)):
  the closure guard, a sealed cold bootstrap, release and patch artifact
  discovery (`check_rp_arms` ok), R12 arm A and arm B passed, in one run with no
  resume. Every request count (boot 7, discovery 36, arm A 39, arm B 39, none to
  `/gcs/`) equals `213c9dfe`'s (the record's "Request counts against
  `213c9dfe`" table; counts only, not the URIs). The chain ran CLI `7e11e2c7`,
  the head of #509. It does not run the darwin compiler or a device.
- **Android**, 2026-12-14, OnePlus CPH2551, Android 16
  ([`android-cell-ce959aa4`](../engine/route_b/evidence/android-cell-ce959aa4/RESULT.md)):
  a release, signed code and asset patches a1 and a2, and the rollback of a2 to
  patch 1. Asset patching ran with `PATCH_ASSET_FLUTTER_REVISIONS` set to
  `6dd819cb`. A forced SIGSEGV and SIGABRT crashed the app, and the next launch
  reported each to the server with stack frames (8 and 1). `flutter run
  --debug` and `--profile` built, installed and ran, with the mirror's debug and
  profile Maven poms served as minted (stamped by #491), with no rewrite. HCPP
  was off in the release build, both patch builds and the installed app.
- **iPhone 7**, 2026-12-14, iOS 15.8.8
  ([`ios-cell-ce959aa4`](../engine/route_b/evidence/ios-cell-ce959aa4/RESULT.md)):
  the release verified against the published cell, a signed 3-target patch
  applied, three patches refused, and a rollback to the release.

What was not shown:

- The chain ran CLI `7e11e2c7`, the head of #509; both device runs ran the
  pinned merge `2c5ded30`, which has the same `packages/shorebird_cli`,
  `bin/internal` and `packages/code_push_server` trees.
- The server `2.6.0` image was not run. The Android run ran `code_push_server`
  from the CLI checkout's source, before #510, with
  `PATCH_ASSET_FLUTTER_REVISIONS` set by hand to `6dd819cb`. Only #510's default
  and the version bump were not run: the default has only #510's unit tests.
- No iPhone 15 run (`213c9dfe` had one), and no x86_64 emulator run. iOS asset
  patches and the S3 backend were not run.
- The iPhone 7 run collected no crash reports, ran no forged patches, and ran
  the server without `PRODUCTION=true`, so production-only checks were not
  exercised on iOS. The Android run did not check that the profile
  `gen_snapshot` is the cell's own.
- The engine host test `impeller_gles_without_surface_unittests` was not run for
  this engine. The review of mml555/shorebird-flutter #44 named it as the test
  most likely to notice an interaction with the merge.
- Upstream flutter#438's `FlutterMacOS.framework.zip` overrides are not ported
  (#506). Nothing downloads those three files.
- `verify_supported_state.sh` and `engine_updater_evidence_guard.sh
  --require-engine` were not run, the release parts were not
  downloaded and hashed, and the compiler's own `analysisVersion` was not read.
  `PolicyEpoch.b` does not count the updater `bfb0b2bb` yet (the owner's
  decision).
- Releases on the previous cells were not re-patched with this CLI.

## What changed for users since selfhost-v3.5.0

- **A new cell, `ce959aa4`, over engine `ba2cd5ea` (#509).** Flutter 3.50.3 and
  Dart 3.14.3. The first `shorebird release` downloads the new cell from
  `cell-ce959aa4`. `213c9dfe` is superseded, not withdrawn.
- **Flutter is checked out on a local `stable` branch (upstream #4644, #497).**
  New installs check out with `git checkout -B stable <rev>`; existing installs
  move to `stable` on next use and drop a stale `bin/cache/flutter.version.json`.
  The CLI's own checkout does the same (`bin/internal/shared.sh`,
  `bin/shorebird.ps1`). `flutter_tools` now reports channel `stable`, not
  `[user-branch]`, and uses stable's feature defaults; see the note on them
  above.
- **Patches that ship executable files as assets are no longer refused
  (upstream #4652, #497).** Upstream removed this check, and so does this fork,
  for both the asset manifest and the `--assets` sidecar.
- **Better iOS crash symbol names (upstream #4623, #497).** Mach-O dSYM
  subprograms are named through `DW_AT_abstract_origin` and
  `DW_AT_specification`.
- **Patch builds clean up after themselves (upstream #4646, #498).** A patch
  build now restores the app's `pubspec.lock` if the build changed it (also
  after a failed build), and removes stale Apple supplement files from an
  earlier build. This fork publishes one patch for every platform, so
  upstream's per-target dry-run changes do not apply; `--dry-run` output is
  unchanged.
- **Debug and profile Android builds need no pom rewrite on this cell.** The
  mirror serves its debug and profile Maven poms stamped with the cell's
  version, since the cell was minted after #491.
- **Server `2.6.0`: asset patching is on by default for the new cell (#510).**
  The server's default now also lists `6dd819cb`, as well as `928dcecd`,
  `31f6e6c4`, `273720ba` and `0fcf42b4`. A server that does not list it
  withholds patches that change assets from releases on the new cell.

## Upgrading from selfhost-v3.5.0

1. Server: upgrade to `2.6.0` (it ships #510) before cutting a release on the
   new cell. A server that stays on `2.5.0` must set
   `PATCH_ASSET_FLUTTER_REVISIONS` to name `6dd819cb` as well as the four
   revisions it lists, or it withholds that release's asset patches.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-ce959aa4` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `ba2cd5ea`, with HCPP off on
   Android. Try one app first, above all one that shows platform views.
4. Apps already released on an earlier cell keep that cell's analyzer. Patching
   them with this CLI was not run. Try a test app first, or keep the previous
   checkout for them.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.6.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
