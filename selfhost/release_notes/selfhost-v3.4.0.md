<!-- cspell:words RUSTSEC -->

# selfhost-v3.4.0

The annotated tag message and the GitHub release text for `selfhost-v3.4.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file (a merge commit, not a squash), then
   `git fetch fork main`. Call the merge commit on `fork/main` `<merge sha>`. The
   tag must contain CLI `cli_revision` `37fc8527`, which `main` has had since #475.
2. Create the server tag on the merge commit and push it. The server pin in this
   release is `2.4.0`, and no `code_push_server-v2.4.0` tag exists yet:

```sh
git tag code_push_server-v2.4.0 <merge sha>
git push fork code_push_server-v2.4.0
```

   (`fork` here is the remote for `mml555/shorebird`; earlier `code_push_server-v*`
   tags are lightweight tags on the merge commit, as above.) The push starts
   `.github/workflows/release_code_push_server.yaml`. For this tag it is the only
   event that may create `:2.4.0` and move `:latest`, and only because the tag
   and `packages/code_push_server/pubspec.yaml` (`version: 2.4.0`) agree. It
   builds amd64 on ci-build and arm64 on `ubuntu-24.04-arm`, then publishes both
   or nothing, and it also gives the image `:source-<full commit>`.
3. Wait for that run to pass, then confirm the image answers on GHCR for both
   architectures. Nothing in the repository can show this before the tag exists:

```sh
docker manifest inspect ghcr.io/mml555/code-push-server:2.4.0
```

4. Create the distribution tag on the same merge commit (or a later `main`
   commit), push it, and publish the GitHub release with the same text:

```sh
git tag -a selfhost-v3.4.0 --cleanup=verbatim -F selfhost/release_notes/selfhost-v3.4.0.md <merge sha>
git push fork selfhost-v3.4.0
gh release create selfhost-v3.4.0 -R mml555/shorebird --verify-tag \
  --title "selfhost v3.4.0" --notes-file selfhost/release_notes/selfhost-v3.4.0.md
```

   `selfhost-v3.3.0` has a GitHub release named "selfhost v3.3.0" (the
   repository's latest release before this one), so the last command follows that
   shape. A `selfhost-v*` tag does not create `:3.4.0` or move `:latest`; the
   workflow only gives it a traceability image tag (`:selfhost-v3.4.0`) and
   `:source-<sha>`. It is the ref `bootstrap_selfhost.sh` picks as the newest.
   `--cleanup=verbatim` keeps the notes' `#` headings in the tag message: by
   default `git tag` reads them as comments and drops them, which is how the
   `selfhost-v3.3.0` tag message lost its headings.

Do step 4 only after step 3. Until then `main` and the compose files name an
image that is not published yet (STATUS.md, "Server release matches what compose
pins").

The version is 3.4.0, not 4.0.0. The rule followed here is the one
`selfhost-v3.0.0` to `selfhost-v3.3.0` used (there is no written policy for
`selfhost-v*` tags): a major version when upgrading can make something that
worked stop working without a change on your side. Nothing in this release does
that, as far as the evidence shows:

- Apps already released on `96785ad1` or an earlier cell are not touched. Their
  patches are analyzed by the compiler of the cell the release was built on, and
  the old cells stay published (`96785ad1` is superseded, not withdrawn; the
  withdrawn list did not change in this range, #473 only changes which cell the
  refusal message names). **Patching such a release with this CLI was not run
  for this record**: the device runs and the Linux chain all started from a new
  release on the new cell. Unlike the last move, the new cell has a new Dart
  (`52375874`, Dart 3.14.2), so the CLI's handling of an older release's Dart is
  read, not run. If that turns out not to work, this should have been 4.0.0, and
  the upgrade advice below (keep the old checkout for old apps) is the
  workaround.
- The server image moved from `2.3.0` to `2.4.0`. It needs no configuration
  change (its changelog: "no existing setting becomes mandatory or invalid"), it
  runs no migration, and the schema is unchanged, so replicas can be upgraded one
  at a time (finish before cutting a release on the new cell; see the upgrade
  steps). One default changes, which is why it is `2.4.0` and not `2.3.1`:
  asset patching is now also on by default for the new cell's Flutter revision
  (see "What changed for users"). That affects only releases built on the new
  cell.
- A new release builds on engine `c15dd1de` (Flutter 3.50.2, Dart `52375874`).
  The updater is unchanged (`d19ecdf6`).

# What this release is

The supported stack moves to Flutter 3.50.2 and Dart 3.14.2 on cell
`992d30f0` (engine `c15dd1de`, Dart `52375874`, updater `d19ecdf6` unchanged,
fallback engine `c18c60ef`). `96785ad1` is superseded, not withdrawn: it has no
defect and stays published, and releases cut on it keep working.

## Pins

```
supported cell      992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a  (30 members, macos-ios-android; was 96785ad1)
engine              c15dd1de258307af4f5c6523bf9f0b11ea33cc32  (Dart 52375874, Flutter 3.50.2, updater d19ecdf6, unchanged; was bd6f1282)
cli_revision        37fc852728d6dc8f928639c4c910216b7fc78243  (1.6.144+selfhost.1, the merge of #475, which contains #473; was be6cec38)
flutter_selector    273720bac6c184009837cd4376f41b93a76ae7a1  (was 31f6e6c4)
cell distribution   release cell-992d30f0 (was cell-96785ad1)
server image        ghcr.io/mml555/code-push-server:2.4.0 (both compose files; was 2.3.0)
```

The bootstrap installs the CLI at `cli_revision` above. Its version string is
the same as `selfhost-v3.3.0`'s (1.6.144+selfhost.1), at a later commit: it
selects the new Flutter and cell (#471). `flutter.version` at `37fc8527` is the
selector `273720ba`, and `engine.version` there is the cell address.

`flutter --version` prints `3.50.2-0.0.pre-567` at this selector.

## Qualification: read this before pinning

What was run on the new cell `992d30f0`:

- **Linux promotion chain**, 2026-12-11, on ci-build
  ([`PROMOTION_992d30f0.md`](../evidence/r12-linux-ci/PROMOTION_992d30f0.md)):
  the closure guard, a sealed cold bootstrap, release and patch artifact
  discovery (`check_rp_arms` ok), R12 arm A and arm B passed. Every request count
  (boot 7, discovery 36, arm A 39, arm B 39, none to `/gcs/`) equals `96785ad1`'s.
  **The chain was resumed once**: the first run stopped at step 6 because the cold
  mirror's TLS pair, copied from the donor workspace, had expired on 2026-12-10;
  the pair was renewed and the chain resumed from step 6. Both logs are kept.
  The chain ran CLI `ba4eef64`. It does not run the darwin compiler or a device.
- **Android, OnePlus CPH2551, Android 16, arm64**, evening of 2026-12-10 EST (2026-12-11 UTC, after the chain), CLI
  `fbba2099` (the merge of #471; same CLI trees as `ba4eef64`)
  ([`android-cell-992d30f0`](../engine/route_b/evidence/android-cell-992d30f0/RESULT.md)):
  a release and two signed patches ran, and rolling patch 2 back put the phone on
  patch 1. Snapshot ordering was on by default for Dart `52375874`.
  The server ran with `PATCH_ASSET_FLUTTER_REVISIONS=273720ba...` set by hand
  (#475 then added it to the default). Filesystem backend only.
- **iPhone 15, iOS 27.2.1**, evening of 2026-12-10 EST (2026-12-11 UTC, after the chain), CLI `fbba2099`
  ([`ios15-cell-992d30f0`](../engine/route_b/evidence/ios15-cell-992d30f0/RESULT.md)):
  the release was verified against cell `992d30f0` as ci-build's overlay served it (not downloaded from the GitHub release), the combo, `p20` and `p30`
  patches were refused (exit 70), a signed 3-target patch applied 3/3, and the
  rollback returned the phone to the release. No screenshots.

What was not shown:

- **No iPhone 7 run exists for this cell**: the iPhone 7 was not connected.
- Asset patching on this cell was run on one Android phone only. No S3 backend,
  no iOS asset patch.
- No x86_64 emulator or arm32 run, and no negative signing case, on this cell.
- **No run used the exact pinned CLI `37fc8527`.** The chain ran `ba4eef64` and
  the device runs ran `fbba2099` (same CLI trees as `ba4eef64`). `37fc8527`
  differs from both only in `dart_sdk_compatibility.dart` and its test (#473:
  the withdrawn-engine refusal names `992d30f0`); its `bin/internal` tree equals
  theirs.
- `verify_supported_state.sh` and `audit_route_b_compiler.sh` were not run, the
  release parts were not downloaded and hashed, and the compiler's own
  `analysisVersion` was not read. `PolicyEpoch.b` does not count the updater
  `d19ecdf6f019` yet (the owner's decision).
- Releases on the previous cells were not re-patched with this CLI.
- **The IDE source jars**: upstream's `c18c60ef` manifest lists
  `flutter_embedding_{debug,profile,release}-1.0.0-<engine>-sources.jar`. The
  overlay does not serve them. They matter only to IDEs (source attachment), not
  to builds; a follow-up will add them.

## What changed for users since selfhost-v3.3.0

- **A new cell, `992d30f0`, over engine `c15dd1de` (#471).** Flutter 3.50.2 and
  Dart 3.14.2 (Dart `52375874`); the updater is unchanged. The first
  `shorebird release` downloads the new cell from `cell-992d30f0`. The CLI knows
  the new Dart's pairing and keeps snapshot ordering on for it. `96785ad1` is
  superseded, not withdrawn.
- **Asset patching is on by default for the new cell (#475).** The server's
  unset `PATCH_ASSET_FLUTTER_REVISIONS` lists `273720ba...` as well as
  `928dcecd` and `31f6e6c4`. A server that does not list it withholds patches
  with an asset manifest from devices on releases built on this cell, so
  upgrade the server first. Server `2.4.0` ships it.
- **Operators only:** `promo_clone.sh` renews the cold mirror's certificates when
  the donor's have under 30 days left (#472). `DartSdkCompatibility`'s
  withdrawn-engine refusal names `992d30f0` (#473; it named `96785ad1`).

## Upgrading from selfhost-v3.3.0

1. Server: upgrade to `2.4.0` (it ships #475) before cutting a release on the
   new cell, so its asset patches reach devices. It runs no migration; replicas
   can be upgraded one at a time.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-992d30f0` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `c15dd1de` (Flutter 3.50.2).
   Try one app first.
4. Apps already released on `96785ad1` or an earlier cell keep that cell's
   analyzer. Patching them with this CLI was not run. Try a test app first, or
   keep the previous checkout for them.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.4.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
