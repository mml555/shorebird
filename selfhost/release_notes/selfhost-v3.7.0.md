# selfhost-v3.7.0

The annotated tag message and the GitHub release text for `selfhost-v3.7.0`.
Order matters, and it is the owner's to run:

1. Merge the PR that adds this file (a merge commit, not a squash), then
   `git fetch fork main`. Call the merge commit on `fork/main` `<merge sha>`. The
   tag must contain CLI `cli_revision` `19cd4dcc`, which `main` has had since #520.
2. Create the server tag on the merge commit and push it. The server pin in this
   release is `2.7.0`, and no `code_push_server-v2.7.0` tag exists yet:

```sh
git tag code_push_server-v2.7.0 <merge sha>
git push fork code_push_server-v2.7.0
```

   (`fork` here is the remote for `mml555/shorebird`; earlier `code_push_server-v*`
   tags are lightweight tags on the merge commit, as above.) The push starts
   `.github/workflows/release_code_push_server.yaml`. For this tag it is the only
   event that may create `:2.7.0` and move `:latest`, and only because the tag
   and `packages/code_push_server/pubspec.yaml` (`version: 2.7.0`) agree. It
   builds amd64 on ci-build and arm64 on `ubuntu-24.04-arm`, then publishes both
   or nothing, and it also gives the image `:source-<full commit>`.
3. Wait for that run to pass, then confirm the image answers on GHCR for both
   architectures. Nothing in the repository can show this before the tag exists:

```sh
docker manifest inspect ghcr.io/mml555/code-push-server:2.7.0
```

4. Create the distribution tag on the same merge commit (or a later `main` commit),
   push it, and publish the GitHub release with the same text:

```sh
git tag -a selfhost-v3.7.0 --cleanup=verbatim -F selfhost/release_notes/selfhost-v3.7.0.md <merge sha>
git push fork selfhost-v3.7.0
gh release create selfhost-v3.7.0 -R mml555/shorebird --verify-tag \
  --title "selfhost v3.7.0" --notes-file selfhost/release_notes/selfhost-v3.7.0.md
```

   A `selfhost-v*` tag does not create `:3.7.0` or move `:latest`; the workflow
   only gives it a traceability image tag (`:selfhost-v3.7.0`) and
   `:source-<sha>`. `--cleanup=verbatim` keeps the notes' `#` headings in the tag
   message.

The version is 3.7.0, not 4.0.0, by the rule `selfhost-v3.0.0` to
`selfhost-v3.6.0` used: a major version when upgrading can make something that
worked stop working without a change on your side. We found nothing in this
release that does, with one cost to weigh, the size of a new iOS release (below):

- Apps already released on `ce959aa4` or an earlier cell keep running as they are.
  Their patches are analyzed by the compiler of the cell the release was built on,
  and the old cells stay published (`ce959aa4` is superseded, not withdrawn). They
  do not gain the wider iOS edits: that takes a new release. This CLI does refuse
  one group of iOS patches for them that earlier CLIs published, the ones that
  stop the app as they load (see "Known faults" below). Those never worked, so the
  refusal takes nothing away, with one exception: a patch with the text
  `_fromLiteral` in a string is refused too, though it would have worked.
  **Patching such a release with this CLI was not run for this record.**
- The server image moved from `2.6.0` to `2.7.0`. It needs no configuration
  change, it runs no migration, and the schema is unchanged, so replicas can be
  upgraded one at a time (finish before cutting a release on the new cell; see
  the upgrade steps). One default changes, which is why it is `2.7.0` and not
  `2.6.1`: asset patching is also on by default for the new cell's Flutter
  revision.
- A new release builds on engine `b3bb1e29` (Dart `2167182d`, was `c98d121f`).
  Flutter 3.50.3, Dart 3.14.3 and the updater are the same versions as before.
- **A new iOS release is bigger.** It keeps more of the app's own names so that a
  patch can use them. The code and data of the Wonderous app's iOS snapshot,
  before compression, went from 16,475,439 to 17,094,287 bytes (+3.8%). One app
  was measured; yours will differ. The change is to iOS releases; the size of an
  Android release was not compared.

# What this release is

iPhone patches can carry many more kinds of change. The supported stack moves to
cell `f14e16e4` (engine `b3bb1e29`, Flutter 3.50.3, Dart `2167182d` (3.14.3),
updater `bfb0b2bb` and fallback engine `4eedb81e` unchanged). `ce959aa4` is
superseded, not withdrawn: it stays published, and releases cut on it keep
working.

## Pins

```
supported cell      f14e16e432f8c69d3784bafdf0df4fc682e21a8a  (30 members, macos-ios-android; was ce959aa4)
engine              b3bb1e29883b1207e9f7bb619711e988092177e2  (Dart 2167182d, Flutter 3.50.3, updater bfb0b2bb; was ba2cd5ea)
cli_revision        19cd4dcc17183e66c04c87b254d921834b072236  (1.6.144+selfhost.1, the merge of #520; was 2c5ded30)
flutter_selector    54173d77e989dd09b5164f8393a10b88f7002ee4  (was 6dd819cb)
updater             bfb0b2bb783648a07cf8ee7612686c447e7f00d4  (unchanged)
fallback engine     4eedb81e060082317769f309723cf7950b8571a3  (unchanged)
cell distribution   release cell-f14e16e4 (was cell-ce959aa4)
server image        ghcr.io/mml555/code-push-server:2.7.0 (both compose files; was 2.6.0)
```

`flutter --version` prints `3.50.2-0.0.pre-585` at this selector.
mml555/shorebird-flutter has no `3.50.2` or `3.50.3` tag, so the version counts
from the last tag it has. The line is not a sign that the engine is 3.50.2.

## What changed for users since selfhost-v3.6.0

- **iPhone patches may change much more (#518).** For an iOS release built on
  this cell, a patch may now:
  - add classes, widgets, enums, functions, variables, constants and whole files;
  - add fields and methods to a class the release has, if only the patch uses
    them, and `initState`, `didChangeDependencies`, `didUpdateWidget` or
    `dispose` to a screen that had none;
  - call most instance methods of `dart:` classes that the release calls anywhere,
    not only those on the device-measured list. The CLI checks that the release
    has the method on every class the value can be, and refuses the patch if not;
  - use `const` widgets, methods as callbacks, `this` as a value, any parameter
    shape, and `super` calls with arguments;
  - change most constants and the starting value of most app-wide variables, and
    delete or rename code, except an override (below).

  Still refused before upload, with a message that names the change and the way
  out. The main ones:
  - an edit inside a dependency, a new dependency, and a package or Flutter API
    the app's own code never used;
  - a changed constructor, header (`class A extends B`) or instance-field starting
    value of a class the release has;
  - a new member that Flutter or unpatched code would have to call (other than the
    four lifecycle methods above), or a new member of an enum, a mixin or a
    generic class;
  - an override taken out: keep it, with only its `super` call in it;
  - a new class that extends a release class the release was not built to extend;
  - an app-wide variable that starts as a plain value (`int tries = 3`), and a
    constant that a constructor, a default or a field's starting value uses.

  The full list, with the limits of each line above, is "What a patch may change"
  in [`ROUTE_B.md`](../ROUTE_B.md).
- **New setting, off by default: `keep_flutter_widgets: true` (#518).** In the
  checked-in `shorebird.yaml`, before the release. Patches of that release may
  then use Flutter widgets that are in the app but that its own code never names.
  It makes the app bigger again: 17,681,919 bytes for Wonderous, +7.3% over
  `selfhost-v3.6.0` and +3.4% over this release without it. It does not add a
  widget that nothing in the release builds.
- **A new cell, `f14e16e4`, over engine `b3bb1e29` (#520).** The first `shorebird
  release` downloads the new cell from `cell-f14e16e4`. `ce959aa4` is superseded,
  not withdrawn.
- **Server `2.7.0`: asset patching is on by default for the new cell (#521).**
  The server's default now also lists `54173d77`, as well as the five revisions
  it listed. A server that does not list it withholds patches that change assets
  from releases on the new cell.

### Known faults of iOS patches on earlier cells

Found while this was built, and fixed for releases built on this cell. A release
on an earlier cell keeps them, because a patch uses its release's own cell.

This CLI now refuses one of them before upload; `selfhost-v3.6.0` and earlier
published it, and the app stopped while the patch loaded:

- a patch whose changed code has a map literal (`{key: value}`), or calls a factory
  constructor of a class the release never makes, such as `Future.value`, `Timer`
  or `RegExp`. The refusal has unit tests; it was not run against a published cell.

The others are not caught. Try a patch for such a release on a test device before
you publish it:

- some edits are ignored without a message;
- a patch that deletes a member of a private class may not build;
- a patch that adds a name used only in debug code may stop the app at launch.
  This one was read from the code, not run on a published cell.

A new release on this cell is the way out of all four.

## Qualification: read this before pinning

What was run on the new cell `f14e16e4`:

- **Linux promotion chain**, 2026-12-16, on ci-build
  ([`PROMOTION_f14e16e4.md`](../evidence/r12-linux-ci/PROMOTION_f14e16e4.md)):
  the closure guard, a sealed cold bootstrap, release and patch artifact
  discovery (`check_rp_arms` ok), R12 arm A and arm B passed, in one run with no
  resume. It does not run the darwin compiler or a device.
- **iPhone 7**, 2026-12-16, iOS 15.8.8
  ([`ios-cell-f14e16e4`](../engine/route_b/evidence/ios-cell-f14e16e4/RESULT.md)):
  three releases verified against the published cell, one of them with
  `keep_flutter_widgets: true`; eleven signed patches with the wider edits each
  showed their change; three edits were refused before upload; rollbacks to an
  earlier patch and to the release worked.
- **Android**, 2026-12-16, OnePlus CPH2551, Android 16
  ([`android-cell-f14e16e4`](../engine/route_b/evidence/android-cell-f14e16e4/RESULT.md)):
  a release, signed code and asset patches a1 and a2, and the rollback of a2 to
  patch 1. Asset patching ran with `PATCH_ASSET_FLUTTER_REVISIONS` set to
  `54173d77`. A forced SIGSEGV and SIGABRT crashed the app, and the next launch
  reported each to the server with stack frames (8 and 1). `flutter run --debug`
  and `--profile` built, installed and ran.
- **Edits on the Mac**, before the cell was minted (#518): 176 edit shapes, of
  which 148 ran correctly and 28 are refused on purpose; none gave a wrong
  result. The last commit re-ran only the 38 that add code. Of 30 real commits of
  the Wonderous app, 9 could be shipped as a patch, 10 with
  `keep_flutter_widgets`; one does not compile on this Flutter, and most of the
  others use a dependency or Flutter API the release never used. That replay ran
  before the last two fixes of #518.

What was not shown:

- The chain and both device runs ran CLI `980cb875`, the head of #520. The pinned
  merge `19cd4dcc` has the same `packages/shorebird_cli`, `bin/internal` and
  `packages/code_push_server` trees.
- The server `2.7.0` image was not run. The Android run ran `code_push_server`
  from the CLI checkout's source, before #521, with
  `PATCH_ASSET_FLUTTER_REVISIONS` set by hand to `54173d77`. The new default has
  only #521's unit tests.
- The wider iOS edits ran on one phone and one small test app. No iPhone 15 and no
  newer iOS, and no x86_64 emulator. iOS asset patches and the S3 backend were
  not run.
- The iPhone 7 run collected no crash reports, ran no forged patches, and ran the
  server without `PRODUCTION=true`, so production-only checks were not exercised
  on iOS.
- The Android run did not read the installed app back from the phone, and did not
  check that the profile `gen_snapshot` is the cell's own.
- The release's two large parts were not downloaded and hashed.
- Releases on the previous cells were not re-patched with this CLI.
- The message shown for a withdrawn engine names an old cell, `992d30f0`, as the
  supported one. The supported cell is `f14e16e4`. Only that text is wrong; the
  fix comes with a later CLI pin.

## Upgrading from selfhost-v3.6.0

1. Server: upgrade to `2.7.0` (it ships #521) before cutting a release on the
   new cell. A server that stays on `2.6.0` must set
   `PATCH_ASSET_FLUTTER_REVISIONS` to name `54173d77` as well as the five
   revisions it lists, or it withholds that release's asset patches.
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-f14e16e4` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `b3bb1e29`. To let iOS patches
   use Flutter widgets your code does not name, set `keep_flutter_widgets: true`
   before that release.
4. Apps already released on an earlier cell keep that cell's analyzer, its
   limits and the faults above. Patching them with this CLI was not run. Try a
   test app first, or keep the previous checkout for them.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.7.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
