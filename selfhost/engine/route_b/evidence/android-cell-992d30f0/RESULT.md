<!-- cspell:words logcat -->
# Android device run, cell 992d30f0 (2026-12-10)

**Result: PASS.** On a physical OnePlus CPH2551 (Android 16, arm64), a release and two patches built against cell `992d30f0` published, downloaded, booted and showed their changed code and assets. Rolling patch 2 back put the phone on patch 1. Filesystem storage backend, signed patches, snapshot ordering on by default. Same procedure as the previous run, [`../android-cell-96785ad1/RESULT.md`](../android-cell-96785ad1/RESULT.md).

## What ran

| | |
|---|---|
| CLI | fork/main `fbba2099fd2b82e20c8f139a31fcff21960796d8` (merge of #471, which selects this cell), a fresh detached worktree (`cli_revision.txt`); `bootstrap.log`: `Shorebird 1.6.144+selfhost.1` |
| Cell / engine | `bootstrap.log`: `Engine • revision 992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a`; the engine/Dart/updater pins (engine `c15dd1de`, Dart `52375874`, updater `d19ecdf6`) are the cell's as in the compatibility file; the run did not read them back from the device |
| Flutter selector | `273720bac6c184009837cd4376f41b93a76ae7a1` (branch `selfhost/3.50.2-cell-992d30f0`), recorded by the server as the release's `flutter_revision` (`releases.json`; `flutter_version` is `null` there). Unlike the previous run, `bootstrap.log` does not print a Flutter version string (only `Flutter • revision 273720ba...`; the engine was already cached, so no `Updating Flutter` or `Shorebird Engine` line). The tree's own `bin/cache/flutter.version.json` says `3.50.2-0.0.pre-567` (previous run printed `3.50.2-0.0.pre-554`); that file is not in this record |
| Artifact origin | a recording proxy to ci-build's CDN overlay (`http://10.0.0.41:8085`); descriptor `cell-manifests/992d30f0....v2` returned 200, 4141 bytes (`up.out`) |
| Server | `code_push_server` from the same checkout, local, filesystem backend, started with **`PATCH_ASSET_FLUTTER_REVISIONS=273720bac6c184009837cd4376f41b93a76ae7a1`** (`harness/bin/up.sh`), as in the previous run |
| Ordering | `SHOREBIRD_SNAPSHOT_ORDER` not set (the default, now on for Dart 52375874 per #471) |
| App | `dev.selfhost.assets.android`, the two-asset app of the earlier Android records (`greeting.txt`, `blob.bin`); release `1.0.0+1`, `release.apk` sha256 `a910abad72918996a759af3c8f78543ffef739723f404efbfed1e05ce41e00dd` (`release.out`), installed over adb (the test app only; no other app touched) |
| Signing | fresh RSA-2048 key pair; only `public.pem` kept (sha256 `3668a0b1f35f92c60a6cc244517eef9f863fd9ab90606ad33aee748766384e23`); the phone logged `Patch signature is valid` 6 times in the kept logcat: twice in each of `logcat_a1_download.txt`, `logcat_a2_download.txt` and `logcat_rb_learn.txt` |
| Steps | `harness/bin/go.sh` (`steps.out` ends `STEPS_DONE`, `steps exit=0`; `release exit=0`, `up exit=0`) |

## Per step

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | `hello from the release` | 262144 `20d3effb...` | `no active patch` |
| patch 1 (code C2, text asset changed), download launch | `logcat_a1_download.txt` | C1 | release | release | `Patch 1 successfully downloaded`, `Patch signature is valid` |
| patch 1, 2 launches | `logcat_a1_boot.txt`, `logcat_a1_boot2.txt` | **C2** | **`hello from patch a1`** | release 262144 `20d3effb...` | `Launch success for patch 1` |
| patch 2 (code C3, binary asset changed), download launch | `logcat_a2_download.txt` | C2 | patch a1 | release | `Patch 2 successfully downloaded`, `Patch signature is valid` |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | patch a1 | **393216 `55390ba6...`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | 393216 | still on patch 2 while it learns of the rollback (`Launch success for patch 2`; it then fetches patch 1's check response) |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release 262144 `20d3effb...` | `Launch success for patch 1` |

Patch numbers on the server: patch 1 and patch 2 (`patch_numbers.txt`); `rollback_a2.log` exit 0 (`steps.out`).

## Snapshot ordering and assets

- The release build ran gen_snapshot with `--print_ref_order_to=.../App.ref.link` per ABI (`release_ordering_lines.txt`). That file has 24 lines: each ABI (armeabi-v7a, arm64-v8a, x86_64) appears twice, because this release log runs gen_snapshot in the appbundle pass and again in the apk pass (the previous record's excerpt has 12 lines, one set per ABI; why it differs was not investigated).
- Both patch builds logged one `Ref order:` line per ABI: `11715 of 11715`, `11717 of 11717`, `11731 of 11731` objects found in the `--base_ref_order` file (`patch_a1.log`, `patch_a2.log`). These counts are the same as the previous run's.
- Patch sizes (CLI `Platform: Android` line): patch 1 arm32 5.02 KB, arm64 5.03 KB, x86_64 5.04 KB; patch 2 arm32 1.77 KB, arm64 1.73 KB, x86_64 1.81 KB (also the same as the previous run). `patch_a2.log` has `Assets: 2 changed (384.02 KB)`.
- Asset uploads (`POST .../patches/N/assets/uploads` and `/commit`) went through and `server_asset_lines.txt` shows 3 `asset blob verified` lines; the device fetched manifests and blobs from `/api/v1/patch-assets/...` (5 requests, all 200 in `server.log`). `server.log` has no 4xx or 5xx line. `origin.jsonl`: 34 lines, 24 with status 200, 9 `404` (aot-tools.dill probes, as in earlier records), 1 `400` (`GET /`). `connproxy.jsonl`: 63 lines.

## Differences from the previous run

- CLI `fbba2099f` (previous `9f34f78b7`); cell, selector, engine, Dart pins as above; updater unchanged (`d19ecdf6`).
- `bootstrap.log` has no Flutter version line (see above).
- The patch 1 download launch was captured this time (the previous run's was empty).
- gen_snapshot appears twice per ABI in the release log (see above).
- Patch sizes and ref-order counts equal the previous run's.

## Limits

- One arm64 device, one app, filesystem backend only. The S3 backend, truncated blobs and failed boots were not run here.
- Asset patching ran because `PATCH_ASSET_FLUTTER_REVISIONS` named the revision; the default for this revision was not exercised and the run says nothing about it.
- The updater and engine revisions are the cell's pins; this run shows they boot and apply patches, not their hashes directly.
- The ordering size effect was not compared against an ordering-off build.
- `Unable to check for updates` (`fatal: ref HEAD is not a symbolic ref`, detached CLI checkout) appeared in the release log; the release and patches went ahead.
- Screenshots were taken by the harness (`shots/` in the run folder) but are not part of this record.
- Logs are filtered excerpts: home paths shown as `~`, `logcat_*` keep only `flutter`/`shorebird` lines and the app's `shape:` lines, lines cut at 600 columns, terminal escapes removed. The private key and `secrets.sh` are not copied; `harness/env.sh` sources them and they are not included.
