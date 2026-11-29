# selfhost-v2.1.0

The annotated tag message and the GitHub release text for `selfhost-v2.1.0`.
Order matters, and it is the owner's to run:

1. Merge the CLI re-pin PR (#324) first, with a merge commit, not a squash.
   `7f14e427` is a commit inside #324, and only a merge commit keeps it
   reachable from `main`. The tag's `selfhost/compatibility.yaml` and
   `SUPPORTED_STATE.yaml` are what the bootstrap reads, so the tag must contain
   `cli_revision` `7f14e427`.
2. Merge the PR that adds this file, then create `selfhost-v2.1.0` on its merge
   commit:

```sh
git tag -a selfhost-v2.1.0 -F selfhost/release_notes/selfhost-v2.1.0.md <merge sha>
```

No `code_push_server-v*` tag is needed: the server pin is still `2.0.0`, which
is published. A `selfhost-v*` tag does not create `:2.1.0` or move `:latest`; the
workflow only gives it a traceability image tag (`:selfhost-v2.1.0`) and
`:source-<sha>`. It is the ref `bootstrap_selfhost.sh` picks as the newest.

The version is 2.1.0 because upgrading from `selfhost-v2.0.0` needs no change to
the server, its `.env`, its compose files or its database: the server image pin
is the same `2.0.0`, and the compose files changed only in a comment. What
changes is the toolchain the bootstrap installs: a new CLI, and a new Flutter
(3.50) and engine. That is a minor version for an operator, with one caveat for
app teams (see "Upgrading from selfhost-v2.0.0").

## Pins

```
server image        ghcr.io/mml555/code-push-server:2.0.0 (both compose files; unchanged)
supported cell      e987fc45b94a695ca7033d2957064b5bb0ecb11a  (30 members, macos-ios-android)
engine              93adf4fb25a26fe25e07bf953af33c0a48c435f2  (Dart e3f6fa90, Flutter 3.50)
cli_revision        7f14e427c01368d9307bcbbc9f6ebddaea948f04  (1.6.144+selfhost.1)
flutter_selector    38eec0481707dd785befa219edf7fb1141df901e
cell distribution   release cell-e987fc45, bundle sha256 ed08861e..., host extras d416c038...
```

The bootstrap installs the CLI at `cli_revision` above. It is the same version
(1.6.144+selfhost.1) as v2.0.0's, at a later commit. The server source on `main`
is ahead of the `2.0.0` image (it counts updater revisions `a58774ab8a88` and
`64a458f034c8`, the ones in Flutter 3.50 cells, toward policy epoch B); the
pinned image does not have that change, and no `2.0.x` image has been
published.

## Qualification: read this before pinning

- Linux chain: the promotion of cell `e987fc45` ran once on ci-build, and R12
  arm A and arm B passed (`selfhost/evidence/r12-linux-ci/PROMOTION_e987fc45.md`).
  `verify_supported_state.sh` and the compiler audit were not run for the
  record.
- iOS: an iPhone 7 (iOS 15.8.8) regression run through `e987fc45`: a fresh
  release took a signed 3-target patch, which applied on five launches; the
  steps that must be refused were refused. No rollback ran on this cell
  (`selfhost/engine/route_b/evidence/ios-cell-e987fc45/RESULT.md`). The
  forced-partial run (five forged patches, each refused and rolled back as a
  whole, signed with one fresh key) was on `c9208259`
  (`ios-cell-c9208259-forced-partial`).
- Android: a OnePlus CPH2551 (Android 16, arm64 only) run with signed patches,
  including a rollback to the previous patch, on `c9208259`
  (`android-cell-c9208259`). An x86_64 emulator run on `c9208259` repeated the
  same steps: both signed patches verified and launched, and the rollback fell
  back to patch 1 (`android-x64-cell-c9208259`).
- `c9208259` has the same engine as `e987fc45` (`93adf4fb`) and differs only in
  the compiler archive. The Android runs and the forced-partial iPhone run were
  not repeated on `e987fc45`.
- The supported CLI `7f14e427` was not itself run through the chain or on a
  device. The chain and the iPhone run used `312e26d2`; the two differ only in
  the text of the withdrawn-engine refusal, its test and a doc comment.
- The iPhone run on `e987fc45` is a regression check only. Its patch does not
  use anything that analysis 25 newly accepts. The unit tests of #316 cover
  analysis 25 itself.

## What changed for users since selfhost-v2.0.0

- **Flutter 3.50.** The pinned cell moves from Flutter 3.47 (engine
  `d0714887`) to Flutter 3.50 (engine `93adf4fb`). A project that cuts a new
  release needs Android Gradle 9.3.1 or newer, the Android Gradle Plugin 9.1.1
  or newer and the Kotlin Gradle plugin 2.4.10 or newer (the 3.50 template uses
  Gradle 9.5.0, AGP 9.3.1 and KGP 2.4.20).
- **A patch whose payload does not load is refused, not fatal.** Route B
  activation on engine `93adf4fb` refuses a patch whose payload has an
  unsupported bytecode format version or references something the release
  lacks, and rolls it back, instead of aborting the app before `main`. A
  container stops at its first refused target and rolls back as a whole.
- **The CLI refuses withdrawn and superseded engines (#311).** `shorebird
  release` and `shorebird patch` stop before building when the Flutter
  revision selects engine `c9a5421c`, cell `04e5ef97`, engine `64abe347` or
  cell `97f91aff`. The message names cell `e987fc45` and says to install the
  newest `selfhost-v*`. Cells `c9208259` and `83198f59` are superseded, not
  withdrawn: they are not refused.
- **A patch signed for a different key is refused before building (#279).**
  When the release embeds your own public key, a patch with a different one
  exits with both key fingerprints. `--allow-asset-diffs` does not bypass it.
  A device would have rejected such a patch and marked it bad.
- **Analysis 24 (#254), first shipped in cell `9995f957`.** Before a patch is
  accepted, its `await`s and chained Future calls are checked against what the
  release kept. So a patch that v2.0.0's cell accepted can now be refused at
  `shorebird patch`, and the message names the call. This applies only to
  releases cut on a newer cell. #291, #295 and analysis 25 narrow the check.
- **Analysis 25 (#316).** An `await` of a value the analyzer can prove is a
  `_Future` no longer causes a refusal.
- **iOS releases keep more of the Future API (#291, #295).** A patch may
  `await` a non-`_Future`, and one may call `Future.then`, `catchError`,
  `whenComplete` and `timeout` on a `TickerFuture`.
- **Updater `64a458f0`** (Flutter 3.50 cells): bounded diagnostic logs, and a
  proxy refusing CONNECT is a transport error in the ureq builds (Linux and
  Windows), not on Android or iOS.
- **Operators of this repository:** a daily upstream watch (#318) keeps one
  open issue, "Upstream watch", comparing our pins with upstream Shorebird and
  Flutter releases. It reports only; integration stays manual. Not needed to
  run the server or the CLI.

Not changed: patch signing. With `--public-key-path` a release embeds your key
and every patch must be signed with it. A release on a self-hosted server built
without a key is still built unsigned, with no refusal and no flag needed; this
release does not make signing mandatory. A later release will refuse a
self-hosted release without a key unless `--no-patch-signing` is passed. Scripts
that should stay unsigned can pass that flag now: it already exists. Pass `--public-key-path` to
`shorebird release` and `--private-key-path` with `--public-key-path` to
`shorebird patch`. Signed patches were run on devices on `f2458551`,
`c9208259` and `e987fc45` (iOS only on the last).

## The important limit

A patch is analyzed by the compiler of the cell its release was built on. Apps
already released on an older cell (`54117a2f`, `c9208259`, and the rest) keep
that cell's analyzer, and do not gain analysis 25. Only releases cut on
`e987fc45` do. To get it, cut a new release with this CLI.

## Upgrading from selfhost-v2.0.0

1. Server: nothing to do. Keep `ghcr.io/mml555/code-push-server:2.0.0`. There
   is no `.env`, compose, server Caddyfile or migration change, and `git pull`
   on a checkout changes only the compose comments and `PRODUCTION.md`. The
   download mirror's `selfhost/cdn/Caddyfile` did change: it gained the new
   cells' font-subset hashes and a new `must_be_local_pkgs` pattern. If you run
   the mirror, reload it with the new file.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision`, downloads the `cell-e987fc45` engine (about 1.6 GB) and
   verifies it against `SUPPORTED_STATE.yaml`.
3. Apps: to cut a new release, move the project to the Gradle, AGP and KGP
   versions above, then `shorebird release` with `--public-key-path`.
4. Existing apps released on Flutter 3.47 or on an earlier 3.50 cell: patch them
   with the CLI that matches. Patching a `54117a2f` release with this CLI was
   not run for this record; if you must, keep the old checkout until you have
   tried it on a test app.
5. An app released on engine `c9a5421c`, `64abe347` or their cells cannot be
   patched with this CLI any more (see above); cut a new release.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v2.1.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
