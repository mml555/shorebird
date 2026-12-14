<!-- cspell:words logcat SIGSEGV SIGABRT tombstoned MAPERR -->
# Android device run, cell ce959aa4 (2026-12-14)

**Result: PASS.** On a physical OnePlus CPH2551 (Android 16, SDK 36, arm64), a release and two patches built against cell `ce959aa4a15befaa042051b4ad849cb790004ced` (Flutter 3.50.3, engine `ba2cd5ea`) published, downloaded, booted and showed their changed code and assets. Rolling patch 2 back put the phone on patch 1. Filesystem storage backend, signed patches, snapshot ordering on by default. Same procedure as the previous run, [`../android-cell-213c9dfe/RESULT.md`](../android-cell-213c9dfe/RESULT.md).

- **Release and patches:** PASS (below).
- **Forced native crash (SIGSEGV and SIGABRT):** PASS on the first attempt.
- **Debug and profile builds:** PASS; the mirror now serves the cell's debug and profile poms stamped, so no rewrite was needed.
- **Hybrid Composition++ (HCPP):** off in the release build, in both patch builds and on the phone (see "HCPP").

**The run was not resumed.** `steps.out` runs from `boot_release` to `STEPS_DONE` and `steps exit=0`. One earlier start did not get this far: the first release attempt failed because the CLI now requires API keys to start with `sb_api_` and the harness's key did not. The harness key was fixed and the run was started again from wiped data; the failed attempt's logs are not kept.

## What ran

| | |
|---|---|
| CLI | `2c5ded301045618082437346d23125adf266066e`, the merge of PR #509, a detached checkout (`cli_revision.txt`); `bootstrap.log`: `Shorebird 1.6.144+selfhost.1` |
| Cell / engine | `bootstrap.log`: `Engine • revision ce959aa4a15befaa042051b4ad849cb790004ced`. Engine `ba2cd5ea102580a25144f170e216d4b83d2966d2`, fallback engine `4eedb81e060082317769f309723cf7950b8571a3`, Dart `c98d121f`, updater `bfb0b2bb`: these are the pins in `selfhost/compatibility.yaml`; the run did not read them back from the device. The descriptor `cell-manifests/ce959aa4....v2` returned 200, 4141 bytes (`up.out`) |
| Flutter selector | `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc` (shorebird-flutter branch `selfhost/3.50.3-cell-ce959aa4`); `bootstrap.log`: `Flutter • revision 6dd819cb2e27...`; the server recorded it as the release's `flutter_revision` (`releases.json`; `flutter_version` is `null` there) |
| Artifact origin | a recording proxy to ci-build's CDN overlay (`http://10.0.0.41:8085`) |
| Server | `code_push_server` from the same checkout, local, filesystem backend, started with `PATCH_ASSET_FLUTTER_REVISIONS=6dd819cb...` (`harness/bin/up.sh`); the default of server 2.5.0 does not list it |
| Ordering | `SHOREBIRD_SNAPSHOT_ORDER` not set (the default) |
| App | `dev.selfhost.assets.android`, the two-asset app of the earlier Android records (`greeting.txt`, `blob.bin`); release `1.0.0+1`; `release.apk` sha256 `73c084097e921e272d4813035cc0a9a83fa0206b795335d72cb8ee0a6d993236` (`release.out`) |
| Signing | fresh RSA-2048 key pair; only `public.pem` is kept (sha256 `c4b73c983ffc0eeb7cf04154bd6b2c87338387828ba7612711aadf2f320d4412`); `Patch signature is valid` appears twice in each of `logcat_a1_download.txt`, `logcat_a2_download.txt` and `logcat_rb_learn.txt` |
| Device | OnePlus CPH2551, Android 16 (SDK 36), USB. Only the test app `dev.selfhost.assets.android` was touched. The phone reaches the server through `adb reverse` |

Times are the Mac's clock (EST) on 2026-12-14. The launches in `steps.out` run from 13:17 (`boot_release`) to 13:25 (`crash_after`); the debug and profile run followed at 13:28.

## Per step

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | `hello from the release` | 262144 `20d3effbc34432ed` | `no active patch` |
| patch 1 (code C2, text asset changed), download launch | `logcat_a1_download.txt` | C1 | release | release | `Patch 1 successfully downloaded`, `Patch signature is valid` |
| patch 1, 2 launches | `logcat_a1_boot.txt`, `logcat_a1_boot2.txt` | **C2** | **`hello from patch a1`** | release 262144 `20d3effbc34432ed` | `Launch success for patch 1` |
| patch 2 (code C3, binary asset changed), download launch | `logcat_a2_download.txt` | C2 | patch a1 | release | `Patch 2 successfully downloaded`, `Patch signature is valid` |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | patch a1 | **393216 `55390ba669f6594a`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | 393216 | still on patch 2 while it learns of the rollback (`Launch success for patch 2`, then `Patch 1 successfully downloaded`) |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release 262144 `20d3effbc34432ed` | `Launch success for patch 1` (`current_patch_number: Some(1)`) |

Patch numbers on the server: patch 1 and patch 2 (`patch_numbers.txt`); `rollback_a2.log` ends with the rollback of patch 2 and `steps.out` has `rollback_a2 (patch 2) exit=0`. The code, text and blob values are the app's own `shape:` lines in `steps.out`; the logcat copies here keep only `flutter`/`shorebird` lines and those `shape:` lines. The asset upload lines of the patch steps are in `steps.out` (`Uploading patch assets`, the `assets/uploads` and `assets/commit` posts).

## Snapshot ordering and assets

- The release build ran gen_snapshot with `--print_ref_order_to=.../App.ref.link` per ABI (`release_ordering_lines.txt`, 12 lines).
- Both patch builds logged one `Ref order:` line per ABI: `11802 of 11802`, `11804 of 11804`, `11818 of 11818` objects found in the `--base_ref_order` file (`patch_a1.log`, `patch_a2.log`). The previous cell's run had `11801`, `11803`, `11817`.
- Patch sizes (CLI `Platform: Android` line): patch 1 arm32 5.08 KB, arm64 5.11 KB, x86_64 5.10 KB; patch 2 arm32 1.79 KB, arm64 1.76 KB, x86_64 1.75 KB. `patch_a1.log`: `Assets: 1 changed (20 B)`; `patch_a2.log`: `Assets: 2 changed (384.02 KB)`.

## Forced native crash

This tests the updater's crash stack walking (updater `bfb0b2bb`, unchanged from the previous cell). The test app has a trigger: a file `crash_trigger` in its external files folder makes it raise `segv` or `abort`. This run's harness (`harness/bin/steps.sh`, `crash_run`) sets the trigger folder to 777 and the file to 666 first, the fix `crash2.sh` made for the previous run, so the crash worked on the first try.

| | SIGSEGV | SIGABRT |
|---|---|---|
| Crash | `Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x8` (`crash_segv_logcat.txt`) | `Fatal signal 6 (SIGABRT), code -1 (SI_QUEUE)` (`crash_abort_logcat.txt`) |
| Tombstone | `tombstone_28` written | `tombstone_29` written |
| App after trigger | gone (`steps.out`: `crash segv: pidof after trigger: ''`) | gone (`crash abort: pidof after trigger: ''`) |
| Next launch | `logcat_crash_segv_next.txt`: `current_patch_number: Some(1)`, `Launch success for patch 1` | `logcat_crash_abort_next.txt`: the same |
| Server | `POST /api/v1/patches/crashes -> 200` (`bytes=609`) | `POST /api/v1/patches/crashes -> 200` (`bytes=301`) |
| Stored row (`crash_reports.jsonl`) | signal 11, 8 frames | signal 6, 1 frame |

Both rows are release `1.0.0+1`, patch 1, platform android, arch aarch64. The patch stayed at 1 after each crash and after the final launch (`logcat_crash_after.txt`, `Some(1)`): a crash after a successful launch is reported but does not roll the patch back. The `crash_*_logcat.txt` files keep the app's pid lines plus the `libc` fatal-signal, `DEBUG`, `tombstoned` and `crash_dump64` lines of the full logcat (not kept). The frames' `pc_offset`s were not symbolicated here.

## HCPP

The CLI at `2c5ded30` leaves Hybrid Composition++ off for a stable-channel build (upstream #4644, in the CLI since `c1f5afa0`; [`../android-cli-c1f5afa0-hcpp/RESULT.md`](../android-cli-c1f5afa0-hcpp/RESULT.md) checked a release APK only). This run checks a patch build and the phone, which that record listed as not checked.

- **Gradle property:** `hcpp_gradle_args.txt` counts the HCPP Gradle property each build passed to `gradlew`: `release.log` 2 times `enable-hcpp=false`, `patch_a1.log` 1 and `patch_a2.log` 1.
- **Manifest:** `hcpp_manifest.txt`: `aapt2 dump xmltree` of `release.apk` and of the `base.apk` pulled back from the phone give the same sha256 `73c084097e921e272d4813035cc0a9a83fa0206b795335d72cb8ee0a6d993236`, and both have 0 `EnableHcpp` entries.

So HCPP was off in the release build, in both patch builds, and on the phone. An app that sets `EnableHcpp` in its own manifest was not tried.

## Debug and profile builds

`flutter run --debug` and `flutter run --profile` (`harness/bin/dp.sh`, `dp.out`) were run from the Mac against the phone, after the steps above, through the same ci-build mirror (`harness/bin/dp_origin.py`, a variant of the recording proxy). The app built from the source tree is the one patch 2 was made from, so it shows C3 and `hello from patch a1`; debug and profile builds do not take patches, so this says nothing about patching.

- **Both built, installed and ran.** `dp_debug.log`: `Built build/app/outputs/flutter-apk/app-debug.apk`, `Installing ... (completed in 5.3s)`, exit code 0. `dp_profile.log`: `Built ... app-profile.apk (24.1MB)`, `Installing ... (completed in 9.5s)`, exit code 0. `dp.out`: `=== debug: ready=1`, `=== profile: ready=1`.
- **Screenshots:** `shots/dp_debug.png` and `shots/dp_profile.png` show `C3` and `hello from patch a1` (debug with the DEBUG banner). They are cropped to the app: the phone's status bar and its notification icons are removed.
- **Artifacts came from the cell's address path.** `dp_origin.jsonl` has 8 requests, all 200, all under `io/flutter/.../1.0.0-ce959aa4a15befaa042051b4ad849cb790004ced/`. The mirror serves this cell's debug and profile poms stamped with the cell address (the PR #491 fix, applied when the cell was minted; `poms_served.txt` shows the four poms fetched from the mirror after the run, each `<version>1.0.0-ce959aa4...`), so `dp_origin.py` did not need to rewrite them. A `maven-metadata.xml` request would get a 404; Gradle did not make one.
- **Not checked:** that the profile `gen_snapshot` is the cell's own (it was compared by hash on the `213c9dfe` run, not on this one), and the engine build on the phone.

## Differences from the previous run

- CLI `2c5ded30` (previous `ca2864b6`); cell, selector and engine pins as above; Flutter 3.50.3 and Dart `c98d121f`; the updater is the same (`bfb0b2bb`).
- Ref-order counts are higher by one in each ABI (`11802`, `11804`, `11818`).
- Patch 1 is within 0.01 KB of before; patch 2 within 0.04 KB.
- Not resumed; the crash test passed on the first try; the debug and profile poms needed no rewrite.
- New: the HCPP section.

## Limits

- One arm64 device, one app, filesystem backend only. The S3 backend, truncated blobs and failed boots were not run here.
- Asset patching ran because `PATCH_ASSET_FLUTTER_REVISIONS` named the revision; the default for this revision was not exercised (server 2.5.0 does not list it; PR #510 adds it).
- The updater and engine revisions are the cell's pins; this run shows they boot and apply patches, not their hashes directly.
- The ordering size effect was not compared against an ordering-off build.
- `Unable to check for updates` (`fatal: ref HEAD is not a symbolic ref`, detached CLI checkout) appeared in the release log; the release and patches went ahead.
- Screenshots of the release and patch steps were taken by the harness but are not part of this record; only the two debug/profile screenshots are.
- Logs are filtered excerpts: home paths shown as `~`, `logcat_*` keep only `flutter`/`shorebird` lines and the app's `shape:` lines, terminal escapes removed, signed download URL `sig` values as `REDACTED`, Dart VM Service tokens as `<token>`, the phone's serial as `<serial>`, the owner's other phone's name as `<other-phone>`, the Mac's LAN address as `<mac-lan-ip>`. `release_log_excerpt.txt` is an excerpt of the release log. The private key, `secrets.sh` and the server data folder are not copied; `harness/env.sh` sources them and they are not included.
