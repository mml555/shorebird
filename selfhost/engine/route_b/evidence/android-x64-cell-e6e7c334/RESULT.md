# Cell e6e7c334 on an x86_64 Android emulator (2026-12-01, Mac clock): PASS

**Result, for SIGNED patches: on an x86_64 Android emulator, through cell `e6e7c33421330e22480048899a7bb83d2bf7305f` (engine `7db2878e`, Flutter 3.50.1), a release, two patches and a rollback ran as expected.** Patch 1 (`t254`) and patch 2 (the `awaits` set) were each published, verified on the emulator ("Patch signature is valid") and launched ("Launch success for patch N"). After patch 2 was rolled back, the next two boots ran patch 1. This is the x86_64 counterpart of the OnePlus arm64 run in [`android-cell-e6e7c334`](../android-cell-e6e7c334/RESULT.md), with the same harness, app and steps. The engine and Dart revisions come from the cell's promotion record; these logs print the cell address and the Flutter revision.

## What ran

- **Device:** AVD `x64api34` on ci-build.
  - `avd_config.txt` (read from ci-build after the run) gives: target `android-34`, system image `google_apis/x86_64` revision 14, `abi.type=x86_64`, `hw.device.name=pixel_6`, Play Store off. It is the AVD the c9208259 x86_64 run used.
  - From the operator's start command and notes, not from this folder's logs: the emulator was started headless on ci-build (console port 5584, `-no-snapshot-save`, a cold boot) and adb reached it about 105 s later.
  - This Mac's adb reached the emulator's adb port through an ssh tunnel to `localhost:15585` (`harness/env.sh` has `DEV=localhost:15585`; the tunnel itself is not logged here).
  - The logs show an x86_64 process: the updater logs `platform: android, arch: x86_64` in every boot (`logcat_emulator_x86_64_lines.txt`).
- **App:** `dev.selfhost.untab.android`, release `1.0.0+1` (app `a3496f84-e536-ea8d-4441-58781feb9830`, `harness/app.env`).
  - `release.apk`: sha256 `ab9fcfe14ac63a75da8fd3436cca75b684bfc2d371bf60b7468f9e4f4edcda82`, 45072847 B. It was installed over adb (`release.out`). The APK is not committed.
- **Stack:**
  - The CLI is the runtime checkout that `bootstrap_selfhost.sh --ref selfhost-v3.1.0` made at the recorded `cli_revision` `4a1ee69a`. That bootstrap is recorded in `evidence/verify-e6e7c334` ([#371](https://github.com/mml555/shorebird/pull/371)), whose `bootstrap.log` step 4 has `PASS runtime checkout at 4a1ee69a…`.
  - Flutter is `a80b03bc207fdf86848e02bf145295a9e23c2463` and the Shorebird engine is `e6e7c33421330e22480048899a7bb83d2bf7305f` (the same `bootstrap.log`, in #371).
  - `patch_t254.log` and `patch_awaits.log` print `COHERENT platform=android engine=e6e7c334... | iOS Route B capability: NOT EVALUATED`, so this run does not exercise the cell's iOS engine changes.
- **Server and artifacts:**
  - The server was a local `code_push_server` on `:18290`, run from the same checkout (`server.log`). The emulator reached it through `adb reverse tcp:18290` (`up.out`).
  - Engine artifacts came through `harness/bin/origin.py` from ci-build's mirror (`origin.jsonl`; `up.out` has `descriptor 200 4141`).
- **Signing:** a fresh RSA-2048 key pair made for this run. Only `public.pem` is kept here. The private key and `secrets.sh` are not copied.
- **Steps:** they are in `harness/bin/steps.sh`, and their output is `steps.out`. Each boot's capture is `logcat_<step>.txt`, the app process's logcat. No capture has a `FATAL` or `SIGSEGV` line (grep, case-insensitive).

| Step | Logcat | What it shows |
|---|---|---|
| release, 2 boots | `logcat_boot_release*.txt` | `Shorebird updater: no active patch.`, `greeting=G1`, `route=R1 /detail`, `detail=D1` |
| patch 1 download | `logcat_t254_download.txt` | `Patch signature is valid`, `Patch 1 successfully downloaded` |
| patch 1 boots | `logcat_t254_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0`; no `route`/`detail` line (see below) |
| patch 2 download | `logcat_awaits_download.txt` | boot on patch 1 (`greeting=G4`), then `Patch signature is valid`, `Patch 2 successfully downloaded` |
| patch 2 boots | `logcat_awaits_boot.txt`, `..._boot2.txt` | `Launch success for patch 2`, `greeting=G2`, `tally=K1 50`, `events=5` |
| rollback of patch 2 | `rollback1.log` | `Rolled back: yes` |
| learn boot | `logcat_rb1_learn.txt` | still `Launch success for patch 2`, then `Patch signature is valid` and `Patch 1 successfully downloaded` |
| two boots after | `logcat_rb1_boot.txt`, `..._boot2.txt` | `rolled_back_patch_numbers: Some([2])`, `Launch success for patch 1`, `greeting=G4`, `events=0` |

- `go.out` ends `GO_DONE`, after `up exit=0`, `release exit=0`, `steps exit=0` and `DOWN_DONE`. The run took 8 min 41 s.
- The patches were built for arm32, arm64 and x86_64 (the `Platform:` line of `patch_*.log`):
  - patch 1: 313.45 KB, 219.60 KB and 326.19 KB;
  - patch 2: 124.09 KB, 111.72 KB and 114.80 KB.
- The server's patch numbers are in `patch_numbers.txt` (`t254 1`, `awaits 2`).
- The boots on patch 1 (`logcat_t254_boot*.txt`, `logcat_rb1_boot*.txt`) have no `shape:route` line, while the release and patch 2 boots have one. The phone run's logcat captures show the same pattern, so it follows the patch, not the device. The c9208259 x86_64 run's `logcat_t254_boot.txt` did have one; this run does not show why.

## Deviations from the phone run

- **First attempt.** It stopped before building: the server key generated for it lacked the `sb_api_` prefix the CLI requires, so `shorebird release` exited 78. The key was remade, `data/` and `logs/` were cleared, and the run started over. Only the second attempt's logs are here, so this first attempt is the operator's account, not evidenced in this folder.
- **CLI checkout.** The CLI is the clean bootstrap's runtime checkout, not the `devrun/run-e6e7c334/cli` checkout the phone runs used. Both are at `4a1ee69a`.
- **Update-check line.** The detached checkout makes the CLI's update check print `fatal: ref HEAD is not a symbolic ref` / `Unable to check for updates` in `release.out`. This happened in the phone run too. It is logged at detail level and did not stop the run.
- **Screenshots.** Taken at the release, patch 1 and patch 2 boots (`shots/`); they are not committed.

## Limits

- One emulator, one app and one fresh key. An emulator is not a physical x86_64 device.
- Only x86_64 ran here. The arm32 and arm64 artifacts were uploaded, not run; arm64 ran on the phone.
- No negative signing cases were run (wrong key, tampered patch, unsigned patch). The run shows a valid signature accepted, not a bad one refused.
- Each launch waits 25 s (the phone harness's `lib.sh`, unchanged); the c9208259 x86_64 run waited 70 s. Every boot's process was still alive after the wait (`steps.out`).
- `connproxy.jsonl` logs the build's outbound connections. One each went to `console.shorebird.dev`, `auth.shorebird.dev` and `cdn.shorebird.cloud`, at 22:24:49–50, which is `shorebird doctor --fix` (`doctor.log`'s URL reachability lists two of them). The phone run's `connproxy.jsonl` has the same three. No patch, release or app data is involved; it is the doctor's reachability probe. The same file also holds the build's other connections: 54 to `pub.dev`, 2 each to `github.com` and `release-assets.githubusercontent.com`, and 1 to `services.gradle.org`.
- **How the logs were copied:**
  - home paths are redacted to `~`;
  - `patch_*.log` lines are cut at 600 columns;
  - `release_log_excerpt.txt` holds the head, selected identity lines and the tail of `release.log`, not the whole file, cut at 300 columns;
  - `harness/` holds the run's scripts, but `secrets.sh` is not copied.
