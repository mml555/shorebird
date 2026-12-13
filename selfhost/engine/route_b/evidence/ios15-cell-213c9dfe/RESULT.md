# iOS device run, cell 213c9dfe, iPhone 15 (2026-12-13)

**Result: PASS.** The iPhone 15 run of cell 992d30f0 ([`ios15-cell-992d30f0`](../ios15-cell-992d30f0/RESULT.md)) was repeated for the new cell `213c9dfe0c66a2a78f845686ac85998ec7c9d903` (Flutter 3.50.2, new engine commit) on the same phone (`iPhone15,4`, iOS 27.2.1) with the CLI that selects this cell. Every step gave the outcome expected from the earlier runs:
- The release was VERIFIED against the published cell `213c9dfe0c66a2a78f845686ac85998ec7c9d903`.
- The combo, `p20` and `p30` patches were refused (exit 70, nothing uploaded).
- A signed 3-target patch published as patch 1, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

**The iPhone 7 was not connected for this cell, so this is the only iOS device run for it so far.**

**The run was resumed once.** Stage 1 (servers up, release build, re-sign, install) ran on 2026-12-13 about 03:26 to 03:30 EST (the run folder's `stage1.out`, not copied here, ends `STAGE1_DONE`). The Local Network alert then waited for the owner for hours, and in that time the run's processes were stopped (the server got SIGTERM, and an 8 GB `idevicesyslog` capture was stopped and emptied). Just before 14:29:51 the old origin and connection proxy were killed and `bin/up.sh` was run again on the same `DATA_DIR` (it restarted the origin, the proxy, `idevicesyslog` and the server), then `bin/stage2.sh` ran the step list: 14:29:51 to 14:42:23 (`steps.start`, `steps.end`). `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`. No step was retried. Because of the restart, `server.log`, `origin.jsonl` and the launch excerpts here cover the stage 2 part only; `bootstrap.log` is the second bootstrap; `release_cli.txt`, `resign.log`, `install.txt` and `connproxy.jsonl` are from stage 1. The release and the Flutter cache were not rebuilt.

## What ran

| | |
|---|---|
| CLI | `ca2864b686a183dff34dfa8bd1031daf4afe0a0f` (the head of PR #490, not merged yet, which selects this cell; the checkout is the `env.sh` CLI path and its HEAD is that commit). Detached checkout, first device run on it |
| Flutter selector | `0fcf42b4b1d0b2f010ea016365e0d80e1c57845c` (branch `selfhost/3.50.2-cell-213c9dfe`); `bootstrap.log` prints `Shorebird Engine • revision 213c9dfe0c...` (stage 1: `Flutter 3.50.2-0.0.pre-571`) and `Flutter • revision 0fcf42b4b1d0...` |
| Cell | `213c9dfe0c66a2a78f845686ac85998ec7c9d903` over Flutter 3.50.2, engine `6940024c4aecd33c3818ba7c1880d23ad62f92de` and Dart `52375874b0e4074147b0bdf08f499f2cb5ec51bd`, as the patch logs print (`engine revision`, `dart revision`); updater `bfb0b2bb` (as `selfhost/compatibility.yaml` names it; the device logs do not print it) |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 13 lines from stage 2, 8 of them the expected 404 `aot-tools.dill` lines) from ci-build's CDN overlay, `10.0.0.41:8085` |
| Server | `code_push_server` from the same checkout on the Mac's LAN address (`<mac-lan-ip>`) port 18291; `server.log` (70 lines, stage 2 only) has no 4xx or 5xx line. Without `PRODUCTION=true`, as in the earlier runs |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+91`, `shorebird release ios --no-codesign`, re-signed with `ios_resign.sh` (`resign.log`, wildcard team profile, development certificate) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=213c9dfe0... \| iOS engine identity: VERIFIED against the published cell` |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `4cf6846613b54b597f5b9cdfe22241510288bd43a718d56358aa092f3d80aa4b`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Device | iPhone 15, iOS 27.2.1, wired (USB), the owner's own phone. Only the test app was installed; it was uninstalled at the end of the run (`xcrun devicectl device uninstall app ... dev.selfhost.untab` printed "App uninstalled.", and no selfhost app was left in `devicectl device info apps`; this check was made after the run, so it is not in a log here) |
| Device tools | `xcrun devicectl` for install, launch (`--terminate-existing`), terminate and uninstall; `idevicesyslog` for logs (lines show as `Runner(Flutter)`) |
| Harness | the harness of the iPhone 15 run of cell 992d30f0, with only the cell, revisions, version (`1.0.0+91`) and labels changed (`harness/`). `harness/env.sh` has the secrets, the device id and the signing identity removed; the Mac's LAN address is `<mac-lan-ip>` in every file here |

## Local Network

The app was a fresh install in stage 1 (`install.txt`). In this run the owner's answer to iOS's "Allow "Untab" to find devices on local networks?" alert **is not in the logs kept**: the stage 1 syslog was emptied before stage 2 (see above), and the stage 2 syslog (the run folder's `syslog.txt`, from 14:29:46, 179 MB, not copied here) holds no `nehelper` "Local network preference" or "User responded with local network" line, no alert line from `SpringBoard`, and no `Local network prohibited` line. So this record cannot say when or how the alert was answered, and there is no `local_network_decision.txt` as there is for 992d30f0. What the kept logs do show is the state at the start of stage 2: the first launch after the restart (14:29:56) got an answer to its patch check (`Patch check response: PatchCheckResponse { patch_available: false ... }`, `boot_release.txt`), and every later launch reached the server, so Local Network was allowed for the app by then. One bundle id, one build, one install, so the grant was not disturbed.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch`; patch check answered, `patch_available: false` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70, nothing uploaded (`_HomeState._start` calls `Iterable.map` and `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0, `Platform: iOS [arm64 (3.63 KB)]` | below |
| `p20` | `kTitle` constant | **refused**, exit 70 (`package:untab/main.dart#kTitle`, "1 of 2 changed members") | |
| `p30` | `_HomeState` field initializer | **refused**, exit 70 (`package:untab/main.dart#_HomeState.new`, "1 of 1 changed members") | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded; release code still running |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=656db23ccdf89c3c5854cf1ad672d452`) | `Some(1)` | `count` 10 to 50 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `count` 1 to 3, `events` 0: release code |

## Not run, and limits

- **No screenshots** (`devicectl` has no screenshot command and `idevicescreenshot` needs a developer disk image). The evidence is the syslog.
- **No crash reports collected, no forged-patch run, no asset patching, no older-patch rollback**, as in the earlier runs.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **The logs are excerpts.** Each launch `*.txt` keeps the filtered lines, sorted and de-duplicated, with timestamps removed. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the phone's name as `the test iPhone`, its id as `<udid>`, the Mac's LAN address as `<mac-lan-ip>`, and signed download URLs' `sig` values as `REDACTED`.
- **The run was resumed once** (see the top), so the stage 1 server log and origin log are not kept.
- One CLI, one device (so one iOS version), one app, one fresh signing key.
