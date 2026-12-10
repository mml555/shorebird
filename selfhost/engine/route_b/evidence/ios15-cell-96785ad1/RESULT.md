# iOS device run, cell 96785ad1, iPhone 15 (2026-12-10)

**Result: PASS.** The test that passed on an iPhone 7 on 2026-12-09 ([`ios-cell-96785ad1`](../ios-cell-96785ad1/RESULT.md)) was repeated on an iPhone 15 (`iPhone15,4`, iOS 27.2.1) with the CLI the `selfhost-v3.3.0` release pins. Every step gave the same outcome as on the iPhone 7:
- The release was VERIFIED against the published cell `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe`.
- The combo, `p20` and `p30` patches were refused (exit 70, nothing uploaded).
- A signed 3-target patch published, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

Times are the Mac's clock (EST) on 2026-12-10: the release was built and installed about 12:21 to 12:26, the Local Network prompt was answered at 12:26, and the step list ran 12:29:05 to 12:41:26 (`steps.start`, `steps.end`). `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`. No step was retried.

## What ran

| | |
|---|---|
| CLI | `be6cec3862e70afb0b74275e1ad4bc904077e1f7` (fork/main, merge of #467), the revision `selfhost-v3.3.0` pins. This is the first device run on it |
| Flutter selector | `31f6e6c4a296ff8459ef0256289a37c31870c010`; `bootstrap.log` prints `Engine • revision 96785ad1e9` and `Flutter • revision 31f6e6c4a2...` |
| Cell | `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe` (engine `bd6f12820bba9bee0398a3928f4273c006e1a88f`, Dart `07733a14036c1fbafbef5efb7f97c8c128b5b6bc`, as the patch logs print) |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 42 lines, 10 of them the expected 4xx `aot-tools.dill` lines) from ci-build's CDN overlay, `10.0.0.41:8085` |
| Server | `code_push_server` from the same checkout, on the Mac's LAN address (`<mac-lan-ip>`) port 18291; `server.log` has no 4xx or 5xx line. Without `PRODUCTION=true`, as in the earlier runs |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+90`, `shorebird release ios --no-codesign`, re-signed with `ios_resign.sh` (`resign.log`, wildcard team profile, development certificate) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=96785ad1... \| iOS engine identity: VERIFIED against the published cell`, and `--route_b_untabled_overrides` in the gen_snapshot options |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `b267bf983a933848d903da7b1c345621e692b23e9819301f5863823a8b8ce0a3`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Device | iPhone 15, iOS 27.2.1, wired (USB), the owner's own phone, Developer Mode on. Only the test app was installed; it is uninstalled at the end of the run |
| Device tools | `xcrun devicectl` for install, launch (`--terminate-existing`), terminate and uninstall. `ios-deploy`, `idevicedebug` and the developer disk image do not apply to iOS 17+. **Logs: `idevicesyslog` worked on iOS 27.2.1** (lines show as `Runner(Flutter)`); the harness filters them as before |
| Harness | the iPhone 7 harness with only the device-facing functions of `lib.sh` and the install line of `release.sh` changed to `devicectl` (`harness/`). `stage1.sh` runs `up.sh` and `release.sh`; `stage2.sh` runs `steps.sh` under the shared heavy lock. `harness/env.sh` has the secrets, the device id and the signing identity removed, and the Mac's LAN address is `<mac-lan-ip>` in every file here. The team id, the profile's UUID and ci-build's private address (`10.0.0.41`) are kept, as in earlier records. The iPhone 7 records keep no `harness/` copy, so the change from that harness is stated here and cannot be compared in the repository |

## Local Network

The first launch after the install showed iOS's "Allow "Untab" to find devices on local networks?" alert (12:26:41, `local_network_decision.txt`), so the patch check could not reach the server. The owner allowed it (`nehelper ... Draining local network replies ... with allowed: 1`, 12:26:44). The app was relaunched, and its patch check then got a response (`Patch check response: PatchCheckResponse { patch_available: false ... }`). One bundle id, one build, one install, so the grant was not disturbed.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch`; patch check answered, `patch_available: false` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70, nothing uploaded (`_HomeState._start` calls `Iterable.map` and `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0, `Platform: iOS [arm64 (3.63 KB)]` | below |
| `p20` | `kTitle` constant | **refused**, exit 70 (`package:untab/main.dart#kTitle`) | |
| `p30` | `_HomeState` field initializer | **refused**, exit 70 (`package:untab/main.dart#_HomeState.new`) | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded; release code still running (`count` 1 to 3) |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=656db23ccdf89c3c5854cf1ad672d452`) | `Some(1)` | `count` 10 to 50; `events` 5 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])`; `count` 1 to 3, `events` 0: release code |

The outcomes equal the iPhone 7 run line for line, including `built-for=656db23c...`, the 3.63 KB patch, and the three refusals with their named targets.

## Not run, and limits

- **No screenshots.** `idevicescreenshot` needs a mounted developer disk image, which iOS 27 does not use, and `devicectl` has no screenshot command. The evidence is the syslog.
- **No crash reports collected, no forged-patch run** (`forced_partial.sh` is not part of this test and was not adapted).
- **No asset patching, no older-patch rollback**, as on the iPhone 7.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **The logs are excerpts.** Each launch `*.txt` keeps the filtered lines, sorted and de-duplicated, with timestamps removed. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the phone's name as `the test iPhone`, its id as `<udid>`, the Mac's LAN address as `<mac-lan-ip>`, and signed download URLs' `sig` values as `REDACTED`.
- One CLI, one device, one app, one fresh signing key.
