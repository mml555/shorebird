# Android device run through cell e6e7c334 (2026-12-01)

**Result, for SIGNED patches:** on a physical OnePlus CPH2551 (Android 16, arm64 only), through cell `e6e7c33421330e22480048899a7bb83d2bf7305f` (engine `7db2878e`, Flutter 3.50.1, Dart `f4d110d2`; `bootstrap.log` prints the Flutter version as `3.50.2-0.0.pre-534`, Flutter's name for a commit past the 3.50.1 tag, and the Dart revision is from the cell's promotion record), a release, two patches and a rollback all ran as expected:
- Patch 1 is `t254`: `loadGreeting` awaits a `TickerFuture`.
- Patch 2 is the `awaits` set: p06, p07, p08, p03, p16b and p29.
- Each patch was published, verified on the device (`Patch signature is valid`) and launched (`Launch success for patch N`).
- Rolling patch 2 back made the next two launches run patch 1.

This is the first Android run on the Flutter 3.50.1 line. The release and both patches were built with the CLI checkout at `4a1ee69a`, #354's merge and the supported CLI. It is the same checkout the iOS run used. The iOS half of this cell is in [`ios-cell-e6e7c334`](../ios-cell-e6e7c334/RESULT.md). The previous Android run, [`android-cell-c9208259`](../android-cell-c9208259/RESULT.md), was on engine `93adf4fb` (Flutter 3.50). This run uses its harness and step list, changed only to name this cell, this CLI and this run's folder (`harness/app.env` holds this run's app ID).

## What ran

- **App:** `dev.selfhost.untab.android`, release `1.0.0+1`, installed over adb. `release.apk` has sha256 `dad90128a94f5655a1f2b9c44a54a273ea464ff5a58c9f2102ea374dac4d460f` (45072847 B).
- **Revisions:** `bootstrap.log` prints `Flutter • revision a80b03bc207fdf86848e02bf145295a9e23c2463` and `Engine • revision e6e7c33421330e22480048899a7bb83d2bf7305f`. The release and patch logs print `COHERENT platform=android engine=e6e7c33421330e22480048899a7bb83d2bf7305f | iOS Route B capability: NOT EVALUATED`.
- **Signing:** with a fresh RSA-2048 key pair made for this run. `release_log_excerpt.txt` has `🔏 Patch Signing: your key`. Only `public.pem` is kept here (sha256 `40daa11a9ac9c0865ba02b43e32f6bc2cdde7b7a094471be52359f5665b9981f`); the private key and `secrets.sh` are not copied.
- **Server and artifacts:** the server ran locally, and the phone reached it through `adb reverse`. `server.log` has 169 lines, none with a 4xx or 5xx status. Artifacts came through `origin.py` (`origin.jsonl`, 34 lines) from ci-build's cdn-cache; its 4xx lines are the expected `aot-tools.dill` 404s and one `GET /` 400, as in the earlier records.
- **Logs:** the steps are in `harness/bin/steps.sh`, and their output is in `steps.out`. The per-launch logcat captures are `logcat_<step>.txt`, filtered to the `flutter` tag. The full captures hold no `FATAL`, `SIGSEGV`, `Wrong full snapshot` or `AndroidRuntime` exception line. That was checked with grep, case-insensitive, before filtering.

| Step | Logcat | What it shows |
|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | `Shorebird updater: no active patch.`, `greeting=G1`, `route=R1 /detail`, `detail=D1` |
| patch 1 download | `logcat_t254_download.txt` | `Patch signature is valid`, `Patch 1 successfully downloaded` |
| patch 1 launches | `logcat_t254_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0` |
| patch 2 download | `logcat_awaits_download.txt` | a launch on patch 1 (`greeting=G4`), then `Patch signature is valid`, `Patch 2 successfully downloaded` |
| patch 2 launches | `logcat_awaits_boot.txt`, `..._boot2.txt` | `Launch success for patch 2`, `count=10..50`, `greeting=G2`, `events=5`, `route=R1 /detail`, `detail=D1` |
| rollback of patch 2 | `rollback1.log` | `Rolled back: yes` |
| learn launch | `logcat_rb1_learn.txt` | still `Launch success for patch 2` (the app runs the rolled-back patch while it learns of the rollback), then `Patch signature is valid` and `Patch 1 successfully downloaded` |
| two launches after | `logcat_rb1_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0` |

`steps.out` ends `STEPS_DONE`, `steps exit=0`. Each patch has 3 platform artifacts (`patch_*.log`):
- patch 1: arm32 313.45 KB, arm64 219.60 KB, x86_64 326.19 KB;
- patch 2: arm32 124.09 KB, arm64 111.72 KB, x86_64 114.80 KB.

The server's patch numbers are in `patch_numbers.txt` (`t254 1`, `awaits 2`).

## Limits

- **Only the arm64 device was run.** The arm32 and x86_64 artifacts were uploaded but not run. No x86_64 emulator run was made on this engine.
- **Two shapes are missing under patch 1.** The `route=R1` and `detail=D1` shape lines are absent from `logcat_t254_boot*.txt`, because the harness's post-frame callback gets no frame under that patch. This is the same harness limit as on `c9208259` and `83198f59`, not a patch defect: under patch 2 and under the release, both lines are present.
- **The app ID is rewritten.** `release.out` shows the generated Gradle file's `applicationId = "dev.selfhost.untab"`. `harness/bin/release.sh` then rewrites it and checks the result. The installed app and every logcat line use `dev.selfhost.untab.android`.
- **No negative signing cases were run** (wrong key, tampered patch, unsigned patch). The run shows a valid signature being accepted, not a bad one being refused.
- **The CLI printed `Unable to check for updates`** in `release.out`: its update check runs `git symbolic-ref HEAD`, which fails in the detached CLI checkout. The release and patches went ahead.
- **One device, one app, one fresh key.**
- **How the logs were trimmed:**
  - Home paths are redacted to `~`.
  - `patch_*.log` lines are cut at 600 columns.
  - `release_log_excerpt.txt` holds the head, the identity lines and the tail of `release.log`, cut at 300 columns; the whole log is not copied.
