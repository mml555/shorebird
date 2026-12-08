<!-- cspell:words logcat -->
# Android device run with CLI f4039ac5, cell 314f80c5 (2026-12-08)

**Result: PASS.** On a physical OnePlus CPH2551 (Android 16, arm64), a release and two patches built with the new CLI defaults (no `SHOREBIRD_SNAPSHOT_ORDER`, no `PATCH_ASSET_FLUTTER_REVISIONS`) published, downloaded, booted and showed their changed code and assets. Rolling patch 2 back put the phone on patch 1. The asset-patching default (#439) was confirmed on the filesystem storage backend only; the S3 backend was not re-run with this CLI.

## What ran

| | |
|---|---|
| CLI | fork/main `f4039ac5bdea8947bcdabbf09be02f905a9484a6` (the merge of #441), a fresh detached worktree, `scripts/bootstrap.sh` run (`cli_revision.txt`) |
| Cell / engine | `bootstrap_revisions.txt`: `Shorebird Engine • revision 314f80c580a9029cbe0c558eaad58602eca926c1` |
| Flutter selector | `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3`; the server recorded it as the release's `flutter_revision` (`releases.json`) |
| Server | `code_push_server` from the same checkout, local, filesystem backend, started by `up.sh` with no `PATCH_ASSET_FLUTTER_REVISIONS` (the harness of `asset-patching-android-314f80c5` with that one variable removed) |
| Ordering | `SHOREBIRD_SNAPSHOT_ORDER` not set in the environment |
| App | `dev.selfhost.assets.android`, the two-asset app of `asset-patching-android-314f80c5` (text asset `greeting.txt`, binary `blob.bin`); release `1.0.0+1`, `release.apk` sha256 `8c9d29cca06c851a5417b3e81193aa3ba1c6bce3e121b691ba190d680fb48af1`, installed over adb (the test app only) |
| Signing | a fresh RSA-2048 key pair; only `public.pem` is kept (sha256 `8739f058bf4360519ca0389b508353b2e340ab79b9c5d750d9fc578b5ad54109`); the phone logged `Patch signature is valid` |
| Steps | `harness/bin/go.sh` from `asset-patching-android-314f80c5` (`steps.out` ends `STEPS_DONE`, `steps exit=0`) |

## Per step

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release.txt` | C1 | `hello from the release` | 262144 `20d3effb...` | `no active patch` |
| patch 1 (code C2, text asset changed), download launch | `logcat_a1_download.txt` | C1 | release | release | `Patch 1 successfully downloaded`; manifest and `greeting.txt` (20 bytes) fetched |
| patch 1, 2 launches | `logcat_a1_boot.txt` | **C2** | **`hello from patch a1`** | release | `Launch success for patch 1` |
| patch 2 (code C3, binary asset changed), download launch | `logcat_a2_download.txt` | C2 | patch a1 | release | patch 2 downloaded, blob of 393,216 bytes fetched |
| patch 2, 2 launches | `logcat_a2_boot.txt` | **C3** | patch a1 | **393216 `55390ba6...`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | 393216 | still on patch 2 while it learns of the rollback |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release 262144 `20d3effb...` | `Launch success for patch 1` |

## Snapshot ordering (the new default)

- The release build log shows gen_snapshot run with `--print_ref_order_to=.../App.ref.link` for `armeabi-v7a`, `arm64-v8a` and `x86_64` (`release_ordering_lines.txt`), with the variable unset.
- Both patch builds fetched the `android_supplement` release artifact and ran gen_snapshot with `--base_ref_order` (`patch_a1_excerpt.txt`, `patch_a2_excerpt.txt`). Each logged one `Ref order:` line per ABI: `11715 of 11715`, `11717 of 11717`, `11731 of 11731` objects found, for both patches.
- Patch sizes (the CLI's `Platform: Android` line): patch 1 arm32 5.02 KB, arm64 5.03 KB, x86_64 5.04 KB; patch 2 arm32 1.77 KB, arm64 1.73 KB, x86_64 1.81 KB.

## Asset patching (the new defaults)

With `PATCH_ASSET_FLUTTER_REVISIONS` unset, the server accepted asset uploads for the `928dcecd` release: `POST .../patches/1/assets/uploads` and `.../commit` returned 200, then `asset blob verified` (`server_asset_lines.txt`). The device fetched the manifest and blobs from `/api/v1/patch-assets/...` (200) and the changed text asset and the binary asset showed in the shape lines above. The CLI printed no asset-cap complaint; the 100 MiB cap was not approached (largest blob 384 KiB), so the cap itself was not exercised. `server_asset_lines.txt` has no 4xx or 5xx line.

## Limits

- One arm64 device, one app, two edits. The ordering size effect was not compared against an ordering-off build in this run (that is in `snapshot-order-device-314f80c5`).
- The CLI printed `Unable to check for updates` in a detached checkout; the release and patches went ahead.
- Logs are filtered excerpts (home paths shown as `~`, `logcat_*` keep only `flutter`/`shorebird` lines, `<sig>` replaces signature values). The private key and `secrets.sh` are not copied.
