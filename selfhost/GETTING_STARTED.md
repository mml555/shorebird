<!-- cspell:words sdkmanager -->
# Getting started: from nothing to a patched app

This is the one path from a machine that has never seen this project to a Flutter
app released and patched through your own server. It takes four pieces, all run
on your machines:

| Piece | What it is | Started by |
|---|---|---|
| Server | `code_push_server`, which the CLI and your apps talk to instead of `api.shorebird.dev` | `packages/code_push_server/setup.sh` |
| Artifact mirror | Serves this fork's Flutter engine to the CLI. Upstream's `download.shorebird.dev` does not have it, so **it is required**, not optional | `selfhost/scripts/bootstrap_selfhost.sh --start-mirror` |
| CLI | This fork's `shorebird`, pinned to the engine above. Upstream's installer installs upstream's CLI, which does not work here | the same bootstrap |
| Your app | Any Flutter app | you |

What works and what does not, platform by platform, is in
[`UPSTREAM_PARITY.md`](UPSTREAM_PARITY.md). In short: Android is proven in CI on an emulator; iOS
is proven on one iPhone by script and patches a subset of Dart changes; desktop and add-to-app
are not supported yet.

## 1. Prerequisites

- **Linux (x86_64, glibc) or macOS.** Alpine and other musl systems cannot run the Dart
  SDK the CLI downloads. iOS needs a Mac with Apple silicon: the iOS patch compiler is
  built for it only.
- `git`, `curl`, `unzip`, `python3`, `bash`.
- **Docker with the Compose plugin** (`docker compose version` must work). On Ubuntu
  that is the `docker.io` and `docker-compose-v2` packages; Docker Desktop has both. The
  server image (2.6.0) is published for x86_64 and arm64. Older images (1.4.0 and before)
  are x86_64 only: on Apple silicon `setup.sh` runs those under Docker Desktop's
  emulation, which works, more slowly.
- Several GB of disk: the engine download alone is 1.6 GB, kept beside its unpacked copy,
  plus the CLI's Flutter, the mirror's Docker images and its cache.
- For Android: a JDK 17 and the Android SDK (command-line tools, `platform-tools`, a
  platform and build tools, installed with `sdkmanager`), with `ANDROID_HOME` set to it;
  `flutter doctor` names what is missing.
- For iOS: macOS with Xcode, and an Apple developer account to sign the app.

Ports used on the machine: 8080 (server) and 8085 (mirror).

## 2. Install the CLI and start the mirror

Pin a release: pick the newest `selfhost-v*` tag on the
[tags page](https://github.com/mml555/shorebird/tags), `selfhost-v1.2.1` or newer
(older tags cannot install on Linux), and use it for both the script and `--ref`:

```bash
TAG=selfhost-v3.6.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" \
  -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```

It then:

1. clones this repository at the tag into `~/shorebird-selfhost/shorebird`;
2. checks out the CLI revision the tag pins, into `~/shorebird-selfhost/runtime`;
3. downloads the engine from the tag's GitHub release (about 1.6 GB), checks every
   file against the digests committed in
   [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml), and lays it
   out for the mirror;
4. starts the mirror on `http://127.0.0.1:8085` with Docker;
5. runs the CLI once, so it fetches its pinned Flutter and engine through the mirror;
6. verifies the whole stack, and prints three lines to add to your shell profile:

```bash
export PATH="$HOME/shorebird-selfhost/runtime/bin:$HOME/shorebird-selfhost/runtime/bin/cache/flutter/<revision>/bin:$PATH"
export SHOREBIRD_ARTIFACT_ORIGIN=http://127.0.0.1:8085
export FLUTTER_STORAGE_BASE_URL=http://127.0.0.1:8085
```

**Android debug and profile builds.** The default download is enough for release builds,
including `shorebird release android` and `shorebird patch android`. It has no Android debug
or profile Maven modules, so on a mirror set up that way `flutter build apk --debug`,
`--profile` and `flutter run` on Android fail at Gradle with a 404 for
`flutter_embedding_debug` (or `_profile`), and the mirror hands the profile `gen_snapshot` out
from a stock Flutter engine. To have them, add `--android-debug-profile` to the command above.
It downloads the release's full overlay (3.3 GB, in two parts, kept in
`~/shorebird-selfhost/cell-dist/full-overlay-<cell>`), checks it, and places only 39 files
(about 1.6 GB) in the mirror's overlay: the 24 Maven module files and this cell's own
Android debug and profile engine zips. It sets the version inside each Maven `.pom` and
`.maven-metadata.xml` to the cell address, because the release carries them stamped with the
engine build hash and Gradle refuses that. Budget about 5 GB of free disk at its peak; delete
the `full-overlay-<cell>` folder afterwards. Run it again with the flag on an existing root to
add them later; the mirror needs no restart. Checked on a Linux host only: `flutter build apk --debug` and `--profile` built there; neither app was run on a device. On a Mac host, `flutter run --debug` and `--profile` on an Android phone were run on cell `213c9dfe` (2026-12-13) with these files, the poms' version set as the bootstrap sets it; both ran, and the profile build used the cell's own `darwin-x64.zip` `gen_snapshot` ([`android-cell-213c9dfe`](engine/route_b/evidence/android-cell-213c9dfe/RESULT.md)). They were run again on cell `ce959aa4` (2026-12-14): both ran, and the mirror served the cell's debug and profile poms already stamped with the cell address, so nothing was rewritten ([`android-cell-ce959aa4`](engine/route_b/evidence/android-cell-ce959aa4/RESULT.md)). The cell's Android debug engine comes from the
release's own build, so a debug APK made this way is for development only.

How the extra files are trusted: the digests of the release's `files.sha256` and
`PARTS.sha256` are recorded in `engine/route_b/SUPPORTED_STATE.yaml` (`files_sha256`,
`parts_sha256`), at the tag you pin, and the script refuses a copy that does not match. A
tag from before those keys existed has none: the script warns and uses the release's own
copies, which are then only checked against each other.

The second `PATH` entry is the Flutter this CLI pins (`<revision>` is filled in for you).
Use that `flutter`, not another one you have installed: the app must be built with the
same Flutter as its releases.

Every step prints `PASS` or `FAIL`; it ends with `BOOTSTRAP COMPLETE` or the number
of failures. Logs are in `~/shorebird-selfhost/*.log`. Running it again is safe: it
reuses what it already downloaded.

`SHOREBIRD_ARTIFACT_ORIGIN` must be set whenever you run `shorebird`, and
`FLUTTER_STORAGE_BASE_URL` whenever you run that `flutter`. Without them they ask
`download.shorebird.dev` for an engine that is not there: `shorebird` fails with an
`unzip` error, `flutter` with a 404.

The mirror fetches the stock Flutter files it does not hold (the same for every
Flutter app) from Google's public storage the first time, and caches them.

## 3. Start the server

```bash
cd ~/shorebird-selfhost/shorebird/packages/code_push_server
./setup.sh
```

It prints the server URL (your machine's LAN address, port 8080), an API key and the
console URL. The URL must be one your phones can reach, because the app checks it for
patches. For HTTPS on a real domain, see
[`packages/code_push_server/README.md`](../packages/code_push_server/README.md).

```bash
export SHOREBIRD_HOSTED_URL=<the server URL it printed>
export SHOREBIRD_TOKEN=<the API key it printed>
```

## 4. Release and patch an Android app

```bash
shorebird --version            # the first run in a new shell checks the pinned Flutter
flutter create my_app          # or use your own app
cd my_app
shorebird init                 # creates the app on your server and writes shorebird.yaml
```

Open the checked-in `shorebird.yaml` that `init` wrote and add your server's URL, so the
app asks your server, not Shorebird's, for patches:

```yaml
flutter_version: 3.50   # the CLI's own Flutter version, 3.50.1, or its X.Y, picks the pinned build
```

`flutter_version` can be a version, a commit, or an `X.Y` prefix. The version of the Flutter
this CLI is pinned to (`bin/internal/flutter.version`, a suffixed `selfhost/...-cell-...` branch
that `shorebird flutter versions list` does not show), or its `X.Y`, picks that pinned build. Any
other exact `X.Y.Z` resolves to the plain `flutter_release/X.Y.Z` revision, and an `X.Y` that is
not the CLI's own to the newest such `X.Y.Z` the mirror serves; those need a revision the server
has an engine for. An explicit `--flutter-version=X.Y.Z` on the command line still resolves
through `flutter_release/X.Y.Z`. Either way the release goes through the same toolchain
coherence check as an unpinned one.

If your server URL is plain `http://`, Android blocks it in release builds. Add
`android:usesCleartextTraffic="true"` to the `<application>` element of
`android/app/src/main/AndroidManifest.xml`, or put the server behind HTTPS.

```bash
shorebird doctor --fix         # adds the INTERNET permission the updater needs
shorebird release android --no-patch-signing   # builds and uploads the release
```

A self-hosted release needs a signing key or an explicit `--no-patch-signing`: with
neither, `shorebird release` refuses before it builds. `--no-patch-signing` ships a
release whose patches the device does not verify. To sign, pass `--public-key-path` (or
`--public-key-cmd`) to `shorebird release`, and the matching `--private-key-path` (or
`--sign-cmd`) with `--public-key-path` to `shorebird patch`; see [`SIGNING.md`](SIGNING.md).

Install the release on a device (the `.aab` is in `build/app/outputs/bundle/release/`;
`shorebird release android --artifact apk --no-patch-signing` builds an `.apk` to install directly).
Change some Dart code, then:

```bash
shorebird patch android
```

Start the app, close it, and start it again: the patch is downloaded on the first
launch and runs from the second. The console at `<server URL>/console` shows the
release, the patch and the installs.

## 5. iOS

The same steps with `shorebird release ios` (the same signing rule applies) and `shorebird patch ios`, on macOS with
Xcode. What differs:

- iOS patches use this fork's interpreter (Route B, [`ROUTE_B.md`](ROUTE_B.md)), not
  upstream's, and **far fewer changes can be patched than on Android**. A refused patch
  uploads nothing and names what it refused; a release can always be shipped instead.
- **Expect a change inside a widget's `build()` to be refused on iOS.** Route B replaces
  a function at the places the release calls it directly. The framework calls `build()`
  indirectly, through an overridden method, and on the counter app the release had no
  such call left: changing the app bar colour in `build()` was refused with `no surviving
  call site`. A function the compiler inlined, such as the closure passed to `setState`,
  was refused the same way (`_counter++` changed to `_counter += 2`), and a change to the
  text of a `const Text(...)` was refused as "nothing differs" (see below).
- What can be patched is a function the release calls directly. For code you expect to
  change by patch, put it in a top-level function the compiler keeps, and call it from
  `build()`, **before you release**:

  ```dart
  @pragma('vm:never-inline')
  @pragma('vm:entry-point')
  String greeting() => 'Hello';

  // in build(), not inside a const expression:
  Text(greeting()),
  ```

  A later patch that changes only `greeting()`'s body is published (measured on a Mac,
  [`evidence/a5-macos/RESULT.md`](evidence/a5-macos/RESULT.md)). The same shape,
  `marker()` in [`ci/ios_device_e2e.sh`](ci/ios_device_e2e.sh), is what the iPhone run in
  [`UPSTREAM_PARITY.md`](UPSTREAM_PARITY.md) (IOS-E2E) patched, and those patches booted
  and showed the new value.
- The app reaches your server over the local network, so iOS asks the user once per
  install to allow it.
- Native changes are not refused, as upstream: only a changed `Podfile.lock` stops a
  patch, and apps that use Swift Package Manager (Flutter's default) have none. Ship
  a release for native changes.

## When something fails

- `unzip: End-of-central-directory signature not found` on the first `shorebird` run:
  `SHOREBIRD_ARTIFACT_ORIGIN` is not set, or the mirror is not running
  (`docker compose -f ~/shorebird-selfhost/shorebird/selfhost/cdn/docker-compose.cdn.yaml ps`).
- `setup.sh` stops with `no matching manifest for linux/arm64/v8`: an older `setup.sh`
  (`selfhost-v1.2.1` and before) on Apple silicon. Run it as `DOCKER_DEFAULT_PLATFORM=linux/amd64 ./setup.sh`.
- `shorebird patch ios` says `Nothing in this patch differs from the release` when you did
  change something: measured when the only change was the text of a `const Text(...)`.
  A change inside a `const` expression is not seen, and is not patched; ship a release.
- `shorebird patch ios` says `the release contains no surviving call site`: the changed
  function is called through the dispatch table or was inlined (see section 5).
- `setup.sh` stops with `The Docker Compose plugin is required`: install the Compose
  plugin (step 1).
- `Using insecure protocols with repositories, without explicit opt-in, is unsupported` from
  Gradle: `FLUTTER_STORAGE_BASE_URL` is a plain-HTTP URL whose host is not `127.0.0.1`
  (a LAN IP or hostname, even of this machine). Gradle let plain HTTP through to `127.0.0.1`
  only (measured with 9.3.1): use that address for a mirror on this machine, serve a shared
  mirror over HTTPS, or see
  [`cdn/README.md`](cdn/README.md) for the per-app opt-in.
- A `FAIL` line from the bootstrap: the line names the step and its log.

The mirror's internals, and running it without Docker, are in
[`cdn/README.md`](cdn/README.md).
