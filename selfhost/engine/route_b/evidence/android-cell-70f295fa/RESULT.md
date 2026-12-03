# Android device run through cell 70f295fa (2026-12-03)

**Result, for SIGNED patches:** on a physical OnePlus CPH2551 (Android 16, arm64 only), through cell `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0` (engine `bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285`, Flutter 3.50.1, Dart `07733a14`, updater `ae2b78b3`), a release, two patches and a rollback all ran as expected:
- Patch 1 is `t254`: `loadGreeting` awaits a `TickerFuture`.
- Patch 2 is the `awaits` set: p06, p07, p08, p03, p16b and p29.
- Each patch was published, verified on the device (`Patch signature is valid`) and launched (`Launch success for patch N`).
- Rolling patch 2 back made the next two launches run patch 1.

The release and both patches were built with the CLI checkout at `677f318f0`, #396's merge (its `bin/internal/flutter.version` is the selector `654a8fe2`). The harness, app and step list are those of [`android-cell-e6e7c334`](../android-cell-e6e7c334/RESULT.md), changed only to name this cell, this CLI and this run's folder (`harness/app.env` holds this run's app ID). The iOS half is in [`ios-cell-70f295fa`](../ios-cell-70f295fa/RESULT.md).

## What ran

- **App:** `dev.selfhost.untab.android`, release `1.0.0+1`, installed over adb. `release.apk` has sha256 `47166f16adab94d27a352b78d1d7d77bd7a334c898176701b31d181f28d89bcb` (43896035 B).
- **Revisions:** `bootstrap.log` prints `Flutter • revision 654a8fe252ccc1e40fc99487d304c752175649bd` and `Engine • revision 70f295fa4a87e61d40876bceb5a69e8bf96c1bd0`. The release and patch logs print `COHERENT platform=android engine=70f295fa4a87e61d40876bceb5a69e8bf96c1bd0`. The cell address is the name the CLI prints. The engine revision `bbe9ed8e` is not printed by the Android logs. It is printed in the iOS patch logs (`engine revision : bbe9ed8e...`) and comes from the cell's promotion record.
- **Signing:** with a fresh RSA-2048 key pair made for this run. `release_log_excerpt.txt` has the `Patch Signing` line. Only `public.pem` is kept here (sha256 `96196f7fc197655b8f37ada1124a09a82a127ec9eb971092dfd5f16ab9c520e3`); the private key and `secrets.sh` are not copied.
- **Server and artifacts:** the server ran locally, and the phone reached it through `adb reverse`. `server.log` has 216 lines, none with a 4xx or 5xx status. Artifacts came through `origin.py` (`origin.jsonl`, 37 lines) from ci-build's cdn-cache. Its 4xx lines are the expected `aot-tools.dill` 404s and one `GET /` 400, as in the earlier records.
- **Logs:** the steps are in `harness/bin/steps.sh`, and their output is in `steps.out`. The per-launch logcat captures are `logcat_<step>.txt`, filtered to the `flutter` tag. The full captures held no `FATAL`, `SIGSEGV` or `Wrong full snapshot` line (grep before filtering).

| Step | Logcat | What it shows |
|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | `Shorebird updater: no active patch.`, `greeting=G1` |
| patch 1 download | `logcat_t254_download.txt` | `Patch signature is valid`, `Patch 1 successfully downloaded` |
| patch 1 launches | `logcat_t254_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0` |
| patch 2 download | `logcat_awaits_download.txt` | a launch on patch 1, then `Patch signature is valid`, `Patch 2 successfully downloaded` |
| patch 2 launches | `logcat_awaits_boot.txt`, `..._boot2.txt` | `Launch success for patch 2`, `count=10..50`, `greeting=G2`, `events=5`, `route=R1 /detail`, `detail=D1` |
| rollback of patch 2 | `rollback1.log` | `Rolled back: yes` |
| learn launch | `logcat_rb1_learn.txt` | still `Launch success for patch 2` (the app runs the rolled-back patch while it learns of the rollback), then `Patch 1 successfully downloaded` |
| two launches after | `logcat_rb1_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4` |

`steps.out` ends `STEPS_DONE`, `steps exit=0`. The server's patch numbers are in `patch_numbers.txt` (`t254 1`, `awaits 2`). Patch artifacts:
- patch 1: arm32 240.73 KB, arm64 215.30 KB, x86_64 209.35 KB;
- patch 2: arm32 100.07 KB, arm64 91.76 KB, x86_64 95.09 KB.

## Limits

- **Only the arm64 device was run.** The arm32 and x86_64 artifacts were uploaded but not run. No x86_64 emulator run was made on this cell.
- **Two shapes are missing under patch 1.** `route=R1` and `detail=D1` are absent from `logcat_t254_boot*.txt`, the same harness limit as on `e6e7c334` (the post-frame callback gets no frame under that patch). Under patch 2 and the release both are present.
- **The app ID is rewritten** by `harness/bin/release.sh` from `dev.selfhost.untab` to `dev.selfhost.untab.android`.
- **No negative signing cases were run.**
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in the detached CLI checkout). The release and patches went ahead.
- **A first attempt stopped before building.** The run's API key did not start with `sb_api_`, and the CLI refused it (`SHOREBIRD_TOKEN is not a Shorebird API key`). The key was remade with the prefix and the run started again from nothing. The logs here are from the second run.
- **One device, one app, one fresh key.**
- **How the logs were trimmed:** home paths are shown as `~`; text logs are cut at 600 columns (the `.jsonl` files are whole); `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`.
