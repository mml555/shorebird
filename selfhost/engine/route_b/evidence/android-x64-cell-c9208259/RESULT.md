# Cell c9208259 on an x86_64 Android emulator (2026-11-27, device clock): PASS

**Result, for SIGNED patches: on an x86_64 Android emulator, through cell `c920825972cdc7e096fa114bbb616b306914c4c7` (engine `93adf4fb`), a release, two patches and a rollback ran as expected.** Patch 1 (`t254`) and patch 2 (the `awaits` set) were each published, verified on the emulator ("Patch signature is valid") and launched ("Launch success for patch N"). Rolling patch 2 back made the next two boots run patch 1. It is the x86_64 counterpart of the OnePlus arm64 run in [`android-cell-c9208259`](../android-cell-c9208259/RESULT.md).

Note: e987fc45 has since superseded c9208259 over the same engine (#322), so this is evidence for the engine and for c9208259; no x86_64 run was made on e987fc45.

## What ran

- Device: AVD `x64api34` on ci-build, target `android-34` (Android 14), system image `google_apis/x86_64` revision 14, `abi.type=x86_64`, Play Store off (`avd_config.txt`, read from ci-build after the run). The operator recorded it as running headless with KVM, reached through a private adb server (emulator port 5584, adb server port 5038) tunnelled to `localhost:15585` (`harness/env.sh` has `DEV=localhost:15585`). The committed logs do not show the AVD name, the Android version or KVM. What they do show is an x86_64 process: `logcat_emulator_x86_64_lines.txt` has `Unexpected CPU variant for x86: x86_64` and the app's native library path `.../lib/x86_64`, and the updater logs `platform: android, arch: x86_64` (for example in `logcat_boot_release.txt`).
- App `dev.selfhost.untab.android`, release `1.0.1+1` (app `57bf8f6b-8752-0f89-206b-127380250d70`), `release.apk` sha256 `69eb652f900fb483833d0dc6c5b7db04681e080d5e49ce122a42ed3d94e87805` (45072851 B), installed over adb (`release.out`). The APK itself is not committed.
- Stack: CLI `4a3adb1df` (a worktree made for this run), Flutter `246fd6f6fc70f2c4a7fb9b563eda5fcdccba2104`, Shorebird engine `c920825972cdc7e096fa114bbb616b306914c4c7` (`up.out`, `bootstrap.log`). The release and patch logs print `COHERENT platform=android engine=c920825972cdc7e096fa114bbb616b306914c4c7 | iOS Route B capability: NOT EVALUATED`, so this run does not exercise the iOS engine changes of the cell.
- The server was a local `code_push_server` on `:18290` (`server.log`); the emulator reached it through `adb reverse tcp:18290` (`up.out`).
- Signed with a fresh RSA-2048 key pair made for this run. `release_log_excerpt.txt` has `Patch Signing: your key`; only `public.pem` is kept here. The private key and `secrets.sh` are not copied.
- Steps are in `harness/bin/steps.sh`; their output is `steps.out`, and the per-boot captures are `logcat_<step>.txt`, filtered to the `flutter` tag. The raw captures in the run dir hold no `FATAL`, `SIGSEGV` or crash line (checked with grep, case-insensitive, before filtering).

| Step | Logcat | What it shows |
|---|---|---|
| release, 2 boots | `logcat_boot_release*.txt` | `Shorebird updater: no active patch.`, `greeting=G1`, `route=R1 /detail`, `detail=D1` |
| patch 1 download | `logcat_t254_download.txt` | `Patch signature is valid`, `Patch 1 successfully downloaded` |
| patch 1 boots | `logcat_t254_boot.txt`, `..._boot2.txt` | `Launch success for patch 1`, `greeting=G4`, `events=0` |
| patch 2 download | `logcat_awaits_download.txt` | boot on patch 1 (`greeting=G4`), then `Patch signature is valid`, `Patch 2 successfully downloaded` |
| patch 2 boots | `logcat_awaits_boot.txt`, `..._boot2.txt` | `Launch success for patch 2`, `greeting=G2`, `tally=K1 50`, `events=5` |
| rollback of patch 2 | `rollback1.log` | `Rolled back: yes` |
| learn boot | `logcat_rb1_learn.txt` | still `Launch success for patch 2`, then `Patch signature is valid` and `Patch 1 successfully downloaded` |
| two boots after | `logcat_rb1_boot.txt`, `..._boot2.txt` | `rolled_back_patch_numbers: Some([2])`, `Launch success for patch 1`, `greeting=G4`, `events=0` |

`steps.out` ends `STEPS_DONE`, `steps exit=0`; `up.out` and `release.out` end `up exit=0` and `release exit=0`. The patches were built for `android-arm, android-arm64, android-x64` (`patch_*.log`). Patch 1 is 3 platform artifacts (arm32 313.42 KB, arm64 219.60 KB, x86_64 326.19 KB, from the `Platform:` line of `patch_t254.log`); patch 2 is 124.13 KB, 111.71 KB and 114.80 KB (`rollback1.log`). The server's patch numbers are in `patch_numbers.txt` (`t254 1`, `awaits 2`).

## Deviations from the phone run

- Each launch waits 70 s (the phone run: 25 s); the screenshot launch waits 35 s + 35 s. The screenshots are not committed.
- The CLI was recreated as a worktree at `4a3adb1df` because the earlier run's CLI directory no longer existed. Its detached HEAD makes the CLI's update check print `fatal: ref HEAD is not a symbolic ref` (`release.out`); this is noise and did not stop the run.
- The uninstall before install printed `DELETE_FAILED_INTERNAL_ERROR` (the app was not on the fresh AVD); the install then printed `Success` (`release.out`).

## Limits

- One emulator, one app, one fresh key. An emulator is not a physical x86_64 device.
- Only x86_64 was run here. The arm32 and arm64 artifacts were uploaded, not run; arm64 ran on the phone.
- The `route=R1 /detail` and `detail=D1` shape lines appear in the release and patch boots checked (`logcat_boot_release.txt`, `logcat_t254_boot.txt`, `logcat_awaits_boot.txt`). The phone run had them absent under patch 1; that harness limit did not show here.
- No negative signing cases were run (wrong key, tampered patch, unsigned patch). The run shows a valid signature accepted, not a bad one refused.
- The AVD name, API level and system image come from `avd_config.txt`, read from ci-build after the run, not from the run's own logs. KVM acceleration, the device model name and the ports rest on the operator's notes.
- Logs are copied with home paths redacted to `~`; `patch_*.log` lines are cut at 600 columns, and `release_log_excerpt.txt` holds the head, selected identity lines and the tail of the 517 KB `release.log` (not copied whole), cut at 300 columns. `harness/` holds the run's scripts; `secrets.sh` is not copied.
