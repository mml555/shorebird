# Asset patching on Android through cell 314f80c5 (2026-12-06)

**Result: patched assets now reach the app on this cell.** On a physical OnePlus CPH2551 (Android 16, arm64), through cell `314f80c580a9029cbe0c558eaad58602eca926c1` (Flutter `928dcecd`, engine `8aaf1a53`, updater `bbe1111c`), a release and two patches that each changed code and an asset were published. The code changes ran, and so did the asset changes:
- Patch 1 changed the text asset: the app logged `shape:code=C2` and `shape:asset=hello from patch a1`; the binary asset stayed the release's (`262144 20d3effbc34432ed`).
- Patch 2 kept that text and changed the binary asset to 384 KiB: `shape:code=C3`, `shape:asset=hello from patch a1`, `shape:blob=393216 55390ba669f6594a`.
- Rolling patch 2 back put the next two launches on patch 1: `C2`, the patch text, and the release's binary asset again.

This differs from [`asset-patching-android-70f295fa`](../asset-patching-android-70f295fa/RESULT.md), where every launch read the release's asset bytes. That record traced it to updater `ae2b78b3` returning `patches/N/assets/files` where the engine expects `patches/N/assets`. This cell's updater `bbe1111c` has the next-boot assets root, which is the fix that record asked for, and the device now shows the expected effect. This run does not show the engine-side change by itself: neither the engine nor the updater logs the directory it resolves.

**Not decided here:** whether `928dcecd` goes into `PATCH_ASSET_FLUTTER_REVISIONS` (this run set it for the local server only). The run covers the filesystem backend on one arm64 device. See Limits.

## What ran

- **App:** `dev.selfhost.assets.android`, a `flutter create` app with two assets: `assets/greeting.txt` (text) and `assets/blob.bin` (random bytes from a seed), as in the `70f295fa` record (`harness/app/write.py` writes both and `main.dart`, which logs `shape:code`, `shape:asset` and `shape:blob`). Release `1.0.0+1`, installed over adb. `release.apk` (not kept here) sha256 `3b39d395032a8647d11bf3b0b7bb5e27a9e4dd55d48f6d1a147f091616b13332`.
- **Revisions:** `bootstrap.log` prints the engine as `314f80c5...`. The server recorded the release's `flutter_revision` as `928dcecd...` (`releases.json`). The CLI was fork/main `f1b9f8dee`, #423's merge. `supportedCell` still names `70f295fa` there, as for the previous cell's runs.
- **Server:** run locally with `PATCH_ASSET_FLUTTER_REVISIONS=928dcecd...` and the filesystem backend (`harness/bin/up.sh`). The phone reached it through `adb reverse`. `server.log` has 241 lines, none with a 4xx or 5xx status, and 3 `asset blob verified` lines. `origin.jsonl` has 11 lines: 9 expected `aot-tools.dill` 404s and one `GET /` 400.
- **Signing:** a fresh RSA-2048 key pair for this run. Only `public.pem` is kept (sha256 `cdac901732e78c4aa422049cb775cc9b7afb9c14e1917a336de2e4d22a4827bd`).
- **Steps:** `harness/bin/steps.sh`, output in `steps.out`, which ends `STEPS_DONE`, `steps exit=0`. Server patch numbers are in `patch_numbers.txt` (`a1 1`, `a2 2`). Patch artifacts: patch 1 arm32 5.02 KB, arm64 5.03 KB, x86_64 5.04 KB; patch 2 arm32 1.77 KB, arm64 1.73 KB, x86_64 1.81 KB.

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | release | 262144 `20d3effb...` | no active patch |
| patch 1 download | `logcat_a1_download.txt` | C1 | release | release | `Patch 1 successfully downloaded` |
| patch 1, 2nd launch | `logcat_a1_boot2.txt` | **C2** | `hello from patch a1` | release | `Launch success for patch 1` |
| patch 2 download | `logcat_a2_download.txt` | C2 | patch a1 | release | patch 2 downloaded |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | patch a1 | **393216 `55390ba6...`** | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | patch a1 | patch 2's | patch 1 downloaded again and its asset manifest fetched again (no blob GET in `server.log`) |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | patch a1 | release (`262144 20d3effb...`) | `Launch success for patch 1` |

`a2_boot.png` is the app on patch 2 (`C3`, `hello from patch a1`). `boot_release.png` is the release. Both are cropped to the app, with the status bar removed.

## Other observations

- **The false CLI warning is gone.** `[WARN] Your app contains asset changes, which will not be included in the patch.` (in the `70f295fa` patch logs) does not appear in `patch_a1.log` or `patch_a2.log`. The CLI here includes #409.
- **The rollback re-download remains.** After patch 2 was rolled back, the learn launch downloaded patch 1 again and fetched its asset manifest again (`server.log` shows no blob GET), rather than reselecting the installed copy. The end state was right. The `70f295fa` record has the same observation.
- **`Unable to check for updates`** in the release log: the CLI's update check runs `git symbolic-ref HEAD`, which fails in the detached CLI checkout. The release and patches went ahead.

## Limits

- **Filesystem backend only.** The S3 backend's presigned redirect, Range requests, a truncated blob and a failed boot were **not run**, so they are untested.
- **One arm64 device, one app.** No iPhone run (the iPhone was unreachable on this date, and the iOS engine's behaviour is not shown here).
- **`logcat_a1_boot.txt` captured no shape lines** (its launch's log was empty of the app's output). `logcat_a1_boot2.txt` is the complete patch 1 launch.
- No device directory listing was taken, so the move from `assets.staging` to `assets` is not shown.
- **How the logs were trimmed:** home paths are redacted to `~`; `logcat_*.txt` keep only the `flutter` and `shorebird` tags; text logs are cut at 600 columns with terminal escapes removed (the `.jsonl` files are whole); `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`. The private key and `secrets.sh` are not copied; `harness/env.sh` sources them.
