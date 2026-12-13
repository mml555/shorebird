<!-- cspell:words logcat SIGSEGV SIGABRT tombstoned MAPERR -->
# Android device run, cell 213c9dfe (2026-12-13)

**Result: PASS.** On a physical OnePlus CPH2551 (Android 16, SDK 36, arm64), a release and two patches built against cell `213c9dfe0c66a2a78f845686ac85998ec7c9d903` published, downloaded, booted and showed their changed code and assets. Rolling patch 2 back put the phone on patch 1. Filesystem storage backend, signed patches, snapshot ordering on by default. Same procedure as the previous run, [`../android-cell-992d30f0/RESULT.md`](../android-cell-992d30f0/RESULT.md). This record adds two things the previous one did not have: a forced native crash that the updater reports, and `flutter run --debug` and `--profile` on the phone.

- **Release and patches:** PASS (below).
- **Forced native crash (SIGSEGV and SIGABRT):** PASS on the third attempt; the first two did not crash the app (see "Forced native crash").
- **Debug and profile builds:** PASS, with one caveat about unstamped Maven metadata on the ci-build mirror (see "Debug and profile builds").

**The run was resumed.** The first part ran on 2026-12-13 about 03:26 to 03:32: servers up (`up.out`), release built and installed (`release.out`: `release exit=0`, `RELEASE_DONE`). The session was then torn down, and the run later stopped on the phone's keyguard (`KEYGUARD_STOP`, exit 99, as the harness reports it). The owner unlocked the phone and the run was resumed at about 14:29 (`harness/bin/resume.sh`: servers up again on the same data folder, then the step list). `steps.out` (14:29:54 to 14:50:28) ends `STEPS_DONE` and `steps exit=0`. **The keyguard stop itself is not in any kept log:** the first step list's output was overwritten by the resumed run, and `steps.out` has no `KEYGUARD` line. The release was not rebuilt on resume. The server log, origin log and connection log kept here are from the last server start (the crash run), so the asset upload lines of the patch steps are not kept (no `server_asset_lines.txt`).

## What ran

| | |
|---|---|
| CLI | `ca2864b686a183dff34dfa8bd1031daf4afe0a0f`, the head of PR #490 (not merged when this ran), a detached checkout (`cli_revision.txt`; HEAD checked with `git rev-parse HEAD`); `bootstrap.log`: `Shorebird 1.6.144+selfhost.1` |
| Cell / engine | `bootstrap.log`: `Engine • revision 213c9dfe0c66a2a78f845686ac85998ec7c9d903`. Engine `6940024c4aecd33c3818ba7c1880d23ad62f92de`, fallback engine `c18c60ef2dc00b9cb210c97cb37fb900d38b61e4`, Dart `52375874`, updater `bfb0b2bb`: these are the pins in `selfhost/compatibility.yaml`; the run did not read them back from the device. The descriptor `cell-manifests/213c9dfe....v2` returned 200, 4141 bytes (`up.out`, `origin.jsonl`; `x_overlay: hit`) |
| Flutter selector | `0fcf42b4b1d0b2f010ea016365e0d80e1c57845c` (shorebird-flutter branch `selfhost/3.50.2-cell-213c9dfe`); `bootstrap.log`: `Flutter • revision 0fcf42b4...`; the server recorded it as the release's `flutter_revision` (`releases.json`; `flutter_version` is `null` there) |
| Artifact origin | a recording proxy to ci-build's CDN overlay (`http://10.0.0.41:8085`) |
| Server | `code_push_server` from the same checkout, local, filesystem backend, started with `PATCH_ASSET_FLUTTER_REVISIONS=0fcf42b4...` (`harness/bin/up.sh`) |
| Ordering | `SHOREBIRD_SNAPSHOT_ORDER` not set (the default) |
| App | `dev.selfhost.assets.android`, the two-asset app of the earlier Android records (`greeting.txt`, `blob.bin`); release `1.0.0+1`; `release.apk` sha256 `a1d412e543028661584297f997c9a6c05bd80f95498675211bb60ac53f08cc2b` (computed on the run's copy; `release.out` has no digest line) |
| Signing | fresh RSA-2048 key pair; only `public.pem` is kept (sha256 `6f5a8634fb122c05db590ee441303cad77c36d1d97ba95ada171ac2937cca2a3`); `Patch signature is valid` appears twice in each of `logcat_a1_download.txt`, `logcat_a2_download.txt` and `logcat_rb_learn.txt` |
| Device | OnePlus CPH2551, Android 16 (SDK 36), USB, the owner's own phone. Only the test app `dev.selfhost.assets.android` was touched. The phone reaches the server through `adb reverse` |

## Per step

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | `hello from the release` | 262144 `20d3effb...` | `no active patch` |
| patch 1 (code C2, text asset changed), download launch | `logcat_a1_download.txt` | C1 | release | release | `Patch 1 successfully downloaded`, `Patch signature is valid` |
| patch 1, 2 launches | `logcat_a1_boot.txt`, `logcat_a1_boot2.txt` | **C2** | **`hello from patch a1`** | release 262144 `20d3effb...` | `Launch success for patch 1` |
| patch 2 (code C3, binary asset changed), download launch | `logcat_a2_download.txt` | C2 | patch a1 | release | `Patch 2 successfully downloaded`, `Patch signature is valid` |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | patch a1 | **393216 `55390ba669f6594a`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | 393216 | still on patch 2 while it learns of the rollback (`Launch success for patch 2`, then `Patch 1 successfully downloaded`) |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release 262144 `20d3effb...` | `Launch success for patch 1` |

Patch numbers on the server: patch 1 and patch 2 (`patch_numbers.txt`); `rollback_a2.log`: `Rolled back: yes`, exit 0 (`steps.out`: `rollback_a2 (patch 2) exit=0`). The code, text and blob values are the app's own `shape:` lines in `steps.out`; the logcat copies here keep only `flutter`/`shorebird` lines and those `shape:` lines.

## Snapshot ordering and assets

- The release build ran gen_snapshot with `--print_ref_order_to=.../App.ref.link` per ABI (`release_ordering_lines.txt`, 24 lines: each ABI twice, as in the 992d30f0 record).
- Both patch builds logged one `Ref order:` line per ABI: `11801 of 11801`, `11803 of 11803`, `11817 of 11817` objects found in the `--base_ref_order` file (`patch_a1.log`, `patch_a2.log`). The previous run had `11715`, `11717`, `11731`.
- Patch sizes (CLI `Platform: Android` line): patch 1 arm32 5.09 KB, arm64 5.10 KB, x86_64 5.09 KB; patch 2 arm32 1.78 KB, arm64 1.77 KB, x86_64 1.79 KB. `patch_a1.log`: `Assets: 1 changed (20 B)`; `patch_a2.log`: `Assets: 2 changed (384.02 KB)`.
- The server's asset upload lines are not kept (see the resume note), so this record cannot show them. The phone showed the changed assets after each patch (table above).

## Forced native crash

This tests the updater's crash stack walking (the ports of upstream #488, #492 and #490 in updater `bfb0b2bb`). The test app has a trigger: a file `crash_trigger` in its external files folder makes it raise `segv` or `abort`.

- **Attempt 1** (`steps.out`, `--- crash segv` and `--- crash abort`): the app did not crash; `pidof` still answered after the trigger. **Attempt 2:** it did not crash either; its output was overwritten and is not kept. The cause, from the run: the trigger file written by `adb` under `/sdcard/Android/data/<pkg>/files` is shell-owned, mode 660 in a 2770 folder, so the app could not read it.
- **Attempt 3** (`harness/bin/crash2.sh`, `crash2.out`): `release.apk` was reinstalled first, the files folder and its parent were set to 777 and the trigger file to 666. This is the evidence kept.

| | SIGSEGV | SIGABRT |
|---|---|---|
| App log | `shape:crash=triggering segv` | `shape:crash=triggering abort` |
| Crash | `Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x8`, pid 16756 | `Fatal signal 6 (SIGABRT), code -1 (SI_QUEUE)`, pid 17303 |
| Tombstone | `tombstone_26` written (`crash2_segv_logcat.txt`) | `tombstone_27` written (`crash2_abort_logcat.txt`) |
| App after trigger | gone (`pidof` empty) | gone (`pidof` empty) |
| Next launch | `crash2_segv_next.txt`: patch check sent, `current_patch_number: Some(1)` | `crash2_abort_next.txt`: the same |
| Server | `POST /api/v1/patches/crashes -> 200` (609 bytes) | `POST /api/v1/patches/crashes -> 200` (301 bytes) |
| Stored row (`crash_reports.jsonl`) | signal 11, 8 frames (7 `vmcode`, 1 `engine`) | signal 6, 1 frame (`vmcode`) |

Both rows are release `1.0.0+1`, patch 1, platform android, arch aarch64. `crash_reports.jsonl` was read from the run server's sqlite `crash_reports` table after the run. The device logs do not print the report itself; the proof of sending is the server's `patches/crashes` lines in `server.log`. The patch stayed at 1 after each crash and after the final launch (`crash2_after.txt`: `Some(1)`), as expected: a crash after a successful launch is reported but does not roll the patch back. The `crash2_*_logcat.txt` files keep the app's pid lines plus the `libc` fatal-signal, `DEBUG`, `tombstoned` and `crash_dump64` lines of the full logcat (3 MB each, not kept).

## Debug and profile builds

`flutter run --debug` and `flutter run --profile` (`harness/bin/dp.sh`, `dp.out`) were run from the Mac against the phone, after the steps above, through the same ci-build mirror (`harness/bin/dp_origin.py`, a variant of the recording proxy). The app built from the source tree is the one patch 2 was made from, so it shows C3 and `hello from patch a1`; debug and profile builds do not take patches, so this says nothing about patching.

- **Both built, installed and ran.** `dp_debug.log`: `Built build/app/outputs/flutter-apk/app-debug.apk`, `Installing ... (completed in 5.2s)`, `Flutter run key commands.`, `A Dart VM Service on CPH2551 is available at ...`, `exiting with code 0`. `dp_profile.log`: `Built ... app-profile.apk (24.1MB)`, `Installing ... (completed in 2,798ms)`, `Flutter run key commands.`, `A Dart VM Service on CPH2551 is available at ...`, `exiting with code 0`. `dp.out`: `=== debug: ready=1`, `=== profile: ready=1`, `DP_DONE`.
- **Screenshots:** `shots/dp_debug.png` (with the DEBUG banner) and `shots/dp_profile.png`, both downscaled to 700 px: `C3` and `hello from patch a1`.
- **Artifacts came from the cell's address path.** `dp_origin.jsonl` has 8 requests, all 200 with `x_overlay: hit`, all under `io/flutter/.../1.0.0-213c9dfe0c66a2a78f845686ac85998ec7c9d903/`: the `arm64_v8a_debug` and `arm64_v8a_profile` poms and jars and the `flutter_embedding_debug` and `flutter_embedding_profile` poms and jars. No `maven-metadata.xml` request is in that log. Both screens ran the cell's engine (`dp_*_logcat.txt` show it loading `libflutter.so`), but the engine build was not read back from the device.
- **gen_snapshot:** the profile `gen_snapshot` in the CLI's cache (`.../artifacts/engine/android-arm64-profile/darwin-x64/gen_snapshot`) has sha256 prefix `d7fe572819f49d59`. On the run's machine, `unzip -p` of `gen_snapshot` from the cell's own `flutter_infra_release/flutter/213c9dfe…/android-arm64-profile/darwin-x64.zip` (the mint's output) hashed to the same value, and so did the zip's `LICENSE.gen_snapshot.md`; the cache's `android-arm64-profile/flutter.jar` equals the cell's `artifacts.zip` member. That comparison is not in a log here.
- **Caveat, stated plainly.** The ci-build mirror serves this cell's debug and profile Maven poms and `maven-metadata.xml` **unstamped**: they name `1.0.0-<engine 6940024c...>` instead of the cell address, so Gradle refused them (`inconsistent module metadata ... bad version`). That refusal is not in the kept logs (it happened before these runs, and the stale Gradle cache entries were cleared before them). `dp_origin.py` rewrites every `1.0.0-<40 hex>` token in the `io/flutter` poms and metadata to `1.0.0-213c9dfe0c66a2a78f845686ac85998ec7c9d903` in flight, the same rewrite `bootstrap_selfhost.sh --android-debug-profile` does for its own copies. The `sha256` fields in `dp_origin.jsonl` are of the rewritten bodies. `stage_mint.sh` now stamps these files at mint time (PR #491, merged), so cells minted after it are served stamped. Cell `213c9dfe` was minted before it and **stays unstamped on the mirror**. So this run shows debug and profile builds work with the stamped bytes, not that the mirror serves them correctly for this cell.

## Differences from the previous run

- CLI `ca2864b68` (previous `fbba2099f`); cell, selector, engine pins as above; updater `bfb0b2bb` (previous `d19ecdf6`).
- Ref-order counts are higher (`11801`, `11803`, `11817`); patch 1 is 0.05 to 0.07 KB larger than before and patch 2 is within 0.04 KB of before.
- The run was resumed (above), and the server's asset upload lines are not kept.
- New: forced native crash and debug/profile sections, and two screenshots.

## Limits

- One arm64 device, one app, filesystem backend only. The S3 backend, truncated blobs and failed boots were not run here.
- Asset patching ran because `PATCH_ASSET_FLUTTER_REVISIONS` named the revision; the default for this revision was not exercised.
- The updater and engine revisions are the cell's pins; this run shows they boot and apply patches, not their hashes directly.
- The ordering size effect was not compared against an ordering-off build.
- The crash run shows the stored frames (`pc_offset`s) but they were not symbolicated here.
- `Unable to check for updates` (`fatal: ref HEAD is not a symbolic ref`, detached CLI checkout) appeared in the release log; the release and patches went ahead.
- Screenshots of the release and patch steps were taken by the harness but are not part of this record; only the two debug/profile screenshots are.
- Logs are filtered excerpts: home paths shown as `~`, `logcat_*` keep only `flutter`/`shorebird` lines and the app's `shape:` lines, lines cut at 600 columns, terminal escapes removed, signed download URL `sig` values as `REDACTED`, Dart VM Service tokens as `<token>`, the phone's serial as `<serial>`, the owner's other phone's name as `<other-phone>`, the Mac's LAN address as `<mac-lan-ip>`. `release_log_excerpt.txt` is the first 45 and last 26 lines of the release log. The private key, `secrets.sh` and the server data folder are not copied; `harness/env.sh` sources them and they are not included.
