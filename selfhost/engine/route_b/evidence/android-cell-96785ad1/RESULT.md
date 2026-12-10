<!-- cspell:words logcat -->
# Android device run, cell 96785ad1 (2026-12-09)

**Result: PASS.** On a physical OnePlus CPH2551 (Android 16, arm64), a release and two patches built against cell `96785ad1` published, downloaded, booted and showed their changed code and assets. Rolling patch 2 back put the phone on patch 1. Filesystem storage backend, signed patches, snapshot ordering on by default.

## What ran

| | |
|---|---|
| CLI | fork/main `9f34f78b7c593c46230e83af184ed1b043788779` (merge of #462), a fresh detached worktree (`cli_revision.txt`) |
| Cell / engine | `bootstrap.log`: `Shorebird Engine revision 96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe`; the engine/Dart/updater pins are the cell's (engine `bd6f1282`, Dart `07733a14`, updater `d19ecdf6`) as in the compatibility file; the run did not read them back from the device |
| Flutter selector | `31f6e6c4a296ff8459ef0256289a37c31870c010`, recorded by the server as the release's `flutter_revision` (`releases.json`). `bootstrap.log` prints the Flutter version as `3.50.2-0.0.pre-554` (the fork's version string for this tree), not `3.50.1` |
| Artifact origin | a recording proxy to ci-build's CDN overlay (`http://10.0.0.41:8085`); descriptor `cell-manifests/96785ad1....v2` returned 200 |
| Server | `code_push_server` from the same checkout, local, filesystem backend, started with **`PATCH_ASSET_FLUTTER_REVISIONS=31f6e6c4a296ff8459ef0256289a37c31870c010`**. Asset patching is not on by default for this Flutter revision, so it was enabled explicitly for this run (`harness/bin/up.sh`) |
| Ordering | `SHOREBIRD_SNAPSHOT_ORDER` not set (the default) |
| App | `dev.selfhost.assets.android`, the two-asset app of the earlier Android records (`greeting.txt`, `blob.bin`); release `1.0.0+1`, `release.apk` sha256 `0b730dab1068061ff3e6a9fe5efb257ec1e86d8c104be626738aa5158e886d56`, installed over adb (the test app only; no other app touched) |
| Signing | fresh RSA-2048 key pair; only `public.pem` kept (sha256 `bf63648c7092ce2edc03c99fcff786e74f996a57e5f47fc74c902baa7c09e157`); the phone logged `Patch signature is valid` (4 times in the kept logcat, in `logcat_a2_download.txt` and `logcat_rb_learn.txt`; patch 1's check was not captured, see below) |
| Steps | `harness/bin/go.sh` (`steps.out` ends `STEPS_DONE`, `steps exit=0`; `release exit=0`, `up exit=0`) |

## Per step

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | `hello from the release` | 262144 `20d3effb...` | `no active patch` |
| patch 1 (code C2, text asset changed), download launch | `logcat_a1_download.txt` (empty: the capture caught no lines for this launch) | not captured | not captured | not captured | not captured; the next launch reports `current_patch_number: Some(1)` (`steps.out`), so this launch downloaded patch 1. Its signature check was not captured; patch 2's download launch logs `Patch signature is valid` |
| patch 1, 2 launches | `logcat_a1_boot.txt`, `logcat_a1_boot2.txt` | **C2** | **`hello from patch a1`** | release | `Launch success for patch 1` |
| patch 2 (code C3, binary asset changed), download launch | `logcat_a2_download.txt` | C2 | patch a1 | release | `Patch 2 successfully downloaded` |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | patch a1 | **393216 `55390ba6...`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | 393216 | still on patch 2 while it learns of the rollback |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release 262144 `20d3effb...` | `Launch success for patch 1` |

Patch numbers on the server: patch 1 and patch 2 (`patch_numbers.txt`); `rollback_a2.log` exit 0.

## Snapshot ordering and assets

- The release build ran gen_snapshot with `--print_ref_order_to=.../App.ref.link` per ABI (`release_ordering_lines.txt`).
- Both patch builds logged one `Ref order:` line per ABI: `11715 of 11715`, `11717 of 11717`, `11731 of 11731` objects found in the `--base_ref_order` file (`patch_a1.log`, `patch_a2.log`).
- Patch sizes (CLI `Platform: Android` line): patch 1 arm32 5.02 KB, arm64 5.03 KB, x86_64 5.04 KB; patch 2 arm32 1.77 KB, arm64 1.73 KB, x86_64 1.81 KB.
- Asset uploads (`POST .../patches/N/assets/uploads` and `/commit`) went through and `server_asset_lines.txt` shows 3 `asset blob verified` lines; the device fetched manifests and blobs from `/api/v1/patch-assets/...` with 200. `server.log` has no 4xx or 5xx line. `origin.jsonl`: 53 lines, 43 with status 200, 9 `404` (aot-tools.dill probes, as in earlier records), 1 `400` (`GET /`).

## Limits

- One arm64 device, one app, filesystem backend only. The S3 backend, truncated blobs and failed boots were not run here.
- Asset patching ran because `PATCH_ASSET_FLUTTER_REVISIONS` named the revision; the default for this revision (off) was not exercised and the run says nothing about it.
- The updater and engine revisions are the cell's pins; this run shows they boot and apply patches, not their hashes directly.
- The ordering size effect was not compared against an ordering-off build.
- `Unable to check for updates` appeared in the release log (detached CLI checkout); the release and patches went ahead.
- No screenshots were taken.
- Logs are filtered excerpts: home paths shown as `~`, `logcat_*` keep only `flutter`/`shorebird` lines and the app's `shape:` lines, lines cut at 600 columns, terminal escapes removed. The private key and `secrets.sh` are not copied; `harness/env.sh` sources them and has them redacted.
