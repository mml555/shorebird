# Asset patching on Android through cell 70f295fa (2026-12-04)

**Result: patched assets never reach the app on this cell.** On a physical OnePlus CPH2551 (Android 16, arm64), through cell `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0` (Flutter `654a8fe2`, engine `bbe9ed8e`, updater `ae2b78b3`), a release and two patches that each changed code and an asset were published, and the device downloaded both the code and the asset manifest and blobs. The code changes ran. Every launch still read the release's asset bytes:
- The server side works. Each patch's `assets/uploads` and `assets/commit` answered 200. The device fetched each `manifest.json` and only the blobs it lacked: patch 2 reused patch 1's text blob and fetched only the new binary one.
- The updater fetched the assets. It downloaded each manifest into `patches/N/assets.staging/` (`logcat_rb_learn.txt`), and the server served each blob once (`asset blob verified` lines in `server.log`). No device listing was taken, so the move from `assets.staging` to `assets` is not shown.
- The engine side does not serve them. On every launch, including on patch 1 and patch 2, the app logged `shape:asset=hello from the release` and `shape:blob=262144 20d3effbc34432ed`, the release's bytes.

So `654a8fe2` must **not** be added to `PATCH_ASSET_FLUTTER_REVISIONS`. Asset patching stays off.

## Why

This comes from reading the source, not from a device log: neither the engine nor the updater logs the directory it resolves. The engine and the updater disagree on which directory holds a patch's assets:
- The engine's `ShorebirdAssetResolver` (`engine/src/flutter/assets/shorebird_asset_resolver.cc`, the same at the cell's engine `bbe9ed8e`) is given the directory from `Updater::NextBootPatchAssetsDir()` and opens `<dir>/manifest.json` and `<dir>/files/<key>`.
- Updater `ae2b78b3` answers `next_boot_patch_assets_dir` with `installed_assets_files_dir(n)`, which is `patches/N/assets/files`. The resolver then looks for `patches/N/assets/files/manifest.json`, finds none, and falls back to the release's assets.

Upstream fixed this in updater #481 (`e223ff5e0`, 2026-12-03): it returns the assets root, `patches/N/assets`. The port is [mml555/shorebird-updater-mirror#19](https://github.com/mml555/shorebird-updater-mirror/pull/19). Upstream's flutter #403 and #407 add the engine-side refusal of a patched shorebird.yaml and a test that runs the resolver against the real updater, which would have caught this; their port is [mml555/shorebird-flutter#37](https://github.com/mml555/shorebird-flutter/pull/37).

Before asset patching can be turned on:
1. Merge mirror #19, and the rollback-reselect port of upstream #435 (mirror #20).
2. Move the engine's `DEPS` `updater_rev` to the result, with flutter #37.
3. Mint a new engine and cell, then rerun this record's steps on it. Then run the S3 presigned-redirect variant and iOS.
4. Only then add that cell's Flutter revision to `PATCH_ASSET_FLUTTER_REVISIONS`.

## What ran

- **App:** `dev.selfhost.assets.android`, a `flutter create` app with two assets: `assets/greeting.txt` (text) and `assets/blob.bin` (random bytes from a seed). `harness/app/write.py` writes both and a `main.dart` that logs `shape:code`, `shape:asset` (the text, loaded with `cache: false`) and `shape:blob` (the binary asset's size and sha256 prefix). Release `1.0.0+1`, installed over adb. `release.apk` (not kept here) sha256 `5a84313c4bc6a9a3741b2206afeb8c6e61fd1051d54dfad2184a52c9c3aa7d7e`.
- **Revisions:** `bootstrap.log` prints `Flutter • revision 654a8fe252ccc1e40fc99487d304c752175649bd` and `Engine • revision 70f295fa4a87e61d40876bceb5a69e8bf96c1bd0`. The release log prints `COHERENT platform=android engine=70f295fa…`. The server recorded the release's `flutter_revision` as `654a8fe2…` (`releases.json`). The CLI was the cell's promotion checkout, `677f318f` (#396's merge).
- **Server:** run locally with `PATCH_ASSET_FLUTTER_REVISIONS=654a8fe2…` and the filesystem backend (`harness/bin/up.sh`). The phone reached it through `adb reverse`. `server.log` has no 4xx or 5xx line.
- **Signing:** a fresh RSA-2048 key pair for this run. Only `public.pem` is kept (sha256 `96196f7fc197655b8f37ada1124a09a82a127ec9eb971092dfd5f16ab9c520e3`).
- **Steps:** `harness/bin/steps.sh`, output in `steps.out`, which ends `STEPS_DONE`, `steps exit=0`. Server patch numbers are in `patch_numbers.txt` (`a1 1`, `a2 2`).

| Step | Logcat | Code | Text asset | Binary asset | Updater |
|---|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | release | 262144 `20d3effb…` | no active patch |
| patch 1 download | `logcat_a1_download.txt` | C1 | release | release | patch 1 downloaded, signature valid, manifest fetched |
| patch 1, 2 launches | `logcat_a1_boot*.txt` | **C2** | release (patch: `hello from patch a1`) | release | `Launch success for patch 1` |
| patch 2 download | `logcat_a2_download.txt` | C2 | release | release | patch 2 downloaded, signature valid |
| patch 2, 2 launches | `logcat_a2_boot*.txt` | **C3** | release | release (patch: 393216 B) | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | release | release | patch 1 downloaded again, its manifest fetched again |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | release | release | `Launch success for patch 1` |

Patch 1 changed the text asset to `hello from patch a1` (20 B). Patch 2 kept that text and changed the binary asset to 384 KiB. Patch 2's manifest lists both, `whole` encoding:
`{"version":1,"assets":{"assets/blob.bin":{"hash":"55390ba6…","size":393216,…},"assets/greeting.txt":{"hash":"c2d1707f…","size":20,…}}}`.

`a2_boot.png` is the app on patch 2: `C3` over `hello from the release`. `boot_release.png` is the release. Both are cropped to the app.

## Other findings

- **A false CLI warning.** Both patch logs print `[WARN] Your app contains asset changes, which will not be included in the patch.` (`patch_a1.log` line 1425, `patch_a2.log` line 1420), then upload those changes in the asset manifest. The patcher did not pass `--asset-manifest` through to the diff checker. Fixed in [#409](https://github.com/mml555/shorebird/pull/409).
- **The rollback re-download.** After patch 2 was rolled back, the learn launch downloaded patch 1 again rather than reselecting the copy already installed. Upstream updater #435 makes it reselect; its port is mirror #20. The end state was right either way.
- **`Unable to check for updates`** in the release log: the CLI's update check runs `git symbolic-ref HEAD`, which fails in the detached CLI checkout. The release and patches went ahead.

## Limits

- `harness/env.sh`'s first line still reads `run (2026-12-03)`: the harness was copied from the cell's 2026-12-03 Android run. This run was on 2026-12-04.
- One arm64 device, one app, the filesystem backend only. The S3 backend's presigned redirect, Range requests, a truncated blob and a failed boot were not run.
- No iOS run: it would show the same thing, since the iOS engine takes the directory from the same updater call.
- **How the logs were trimmed:** home paths are redacted to `~`; `steps.out` drops the device's own logcat lines other than the `flutter` tag (the step summaries and shape lines stay); `logcat_*.txt` keep only the `flutter` and `shorebird` tags; `patch_*.log` lines are cut at 600 columns, with terminal escapes removed; `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`. The private key and `secrets.sh` are not copied; `harness/env.sh` sources them.
