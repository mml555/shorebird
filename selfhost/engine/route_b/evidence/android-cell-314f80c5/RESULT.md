# Android device run through cell 314f80c5 (2026-12-06)

**Result, for SIGNED patches:** on a physical OnePlus CPH2551 (Android 16, arm64 only), through cell `314f80c580a9029cbe0c558eaad58602eca926c1` (engine `8aaf1a53f15eabf8736e02f895f55122b57a472d`, Flutter 3.50.1, Dart `07733a14`, updater `bbe1111c`), a release, two patches and a rollback ran as on `70f295fa`:
- Patch 1 is `t254`: `loadGreeting` awaits a `TickerFuture`.
- Patch 2 is the `awaits` set: p06, p07, p08, p03, p16b and p29.
- Each patch was published, verified on the device (`Patch signature is valid`) and launched (`Launch success for patch N`).
- Rolling patch 2 back made the next two launches run patch 1.

The release and patches were built with the CLI at fork/main `f1b9f8dee`, #423's merge (its `bin/internal/flutter.version` is the selector `928dcecd`). `DartSdkCompatibility.supportedCell` still names `70f295fa` at that commit, as it did for the previous cell's runs, and the run went ahead. The harness, app and step list are those of [`android-cell-70f295fa`](../android-cell-70f295fa/RESULT.md), changed only to name this cell, this CLI and this run's folder (`harness/app.env` holds this run's app ID). The iPhone half is not in this record.

## What ran

- **App:** `dev.selfhost.untab.android`, release `1.0.0+1`, installed over adb. `release.apk` has sha256 `51599629164dd2dd3ed5db013f472c39e47918181806dc7141c9e2351cfa80a0` (43899363 B).
- **Revisions:** `bootstrap.log` prints the engine as `314f80c580a9029cbe0c558eaad58602eca926c1`. The release and patch logs print `COHERENT platform=android engine=314f80c5...`. The cell address is the name the CLI prints; the engine revision `8aaf1a53` is not printed by the Android logs.
- **Signing:** with a fresh RSA-2048 key pair made for this run. `release_log_excerpt.txt` has the `Patch Signing` line. Only `public.pem` is kept (sha256 `fd22a94bbab4f9318a86fed6ee121446692f8c817d29eb6da59408e51675ad1f`); the private key and `secrets.sh` are not copied.
- **Server and artifacts:** the server ran locally, and the phone reached it through `adb reverse`. `server.log` has 218 lines, none with a 4xx or 5xx status. Artifacts came through `origin.py` (`origin.jsonl`, 53 lines) from ci-build's cdn-cache. Its 4xx lines are 9 expected `aot-tools.dill` 404s and one `GET /` 400, as in the earlier records.
- **Logs:** the steps are in `harness/bin/steps.sh`, and their output is in `steps.out`. The per-launch logcat captures are `logcat_<step>.txt`, filtered to the `flutter` and `shorebird` tags. The full captures held no `FATAL`, `SIGSEGV` or `Wrong full snapshot` line (grep before filtering).

| Step | Logcat | What it shows |
|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | `Shorebird updater: no active patch.`, `greeting=G1` |
| patch 1 download | `logcat_t254_download.txt` | `Verifying patch signature...`, a patch check response with patch 1 |
| patch 1 launches | `logcat_t254_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0` |
| patch 2 download | `logcat_awaits_download.txt` | a launch on patch 1, then patch 2 downloaded |
| patch 2 launches | `logcat_awaits_boot.txt`, `..._boot2.txt` | `Launch success for patch 2`, `count=10..50`, `greeting=G2`, `events=5`, `route=R1 /detail`, `detail=D1` |
| rollback of patch 2 | `rollback1.log` | exit 0 |
| learn launch | `logcat_rb1_learn.txt` | still `Launch success for patch 2` (the app runs the rolled-back patch while it learns of the rollback), then `Patch 1 successfully downloaded` with `Patch signature is valid` |
| two launches after | `logcat_rb1_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4` |

`steps.out` ends `STEPS_DONE`, `steps exit=0`. The server's patch numbers are in `patch_numbers.txt` (`t254 1`, `awaits 2`). Patch artifacts:
- patch 1: arm32 240.73 KB, arm64 215.30 KB, x86_64 209.35 KB;
- patch 2: arm32 100.07 KB, arm64 91.76 KB, x86_64 95.09 KB.

## Differences from 70f295fa

None in outcome. The patch sizes equal the `70f295fa` run's. Under patch 1 the shapes `route=R1` and `detail=D1` are absent, as on `70f295fa` and `e6e7c334`.

## Limits

- **Only the arm64 device was run.** The arm32 and x86_64 artifacts were uploaded but not run. No x86_64 emulator run was made on this cell.
- **The app ID is rewritten** by `harness/bin/release.sh` from `dev.selfhost.untab` to `dev.selfhost.untab.android`. That script uninstalls this test package (only it) before the install, so no state of an earlier build survives.
- **No negative signing cases were run.**
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in the detached CLI checkout). The release and patches went ahead.
- **`logcat_boot_release.txt` is empty** (the capture of the first release launch got no lines). `logcat_boot_release2.txt` is the complete release launch.
- **`pubadd.log`** is the output of the harness adding the app's dependencies before the release build.
- **One device, one app, one fresh key.** No screenshots are kept here.
- **How the logs were trimmed:** home paths are shown as `~`; text logs are cut at 600 columns (the `.jsonl` files are whole); `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`.
