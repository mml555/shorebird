# iOS device run, cell 992d30f0, iPhone 15 (2026-12-10)

**Result: PASS.** The iPhone 15 run of cell 96785ad1 ([`ios15-cell-96785ad1`](../ios15-cell-96785ad1/RESULT.md), which repeated the iPhone 7 run [`ios-cell-96785ad1`](../ios-cell-96785ad1/RESULT.md)) was repeated for the new cell `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a` (Flutter 3.50.2) on the same phone (`iPhone15,4`, iOS 27.2.1) with the CLI that selects this cell. Every step gave the outcome expected from the earlier runs:
- The release was VERIFIED against the published cell `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a`.
- The combo, `p20` and `p30` patches were refused (exit 70, nothing uploaded).
- A signed 3-target patch published as patch 1, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

**The iPhone 7 was not connected for this cell, so this is the only iOS device run for it so far.**

Times are the Mac's clock (EST) on 2026-12-10: the release was built and installed by 21:35:38, the Local Network alert appeared at 21:36:13 and was answered at 22:15:33, and the step list ran 22:16:11 to 22:27:26 (`steps.start`, `steps.end`). `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`. No step was retried.

## What ran

| | |
|---|---|
| CLI | `fbba2099fd2b82e20c8f139a31fcff21960796d8` (fork/main, the merge of #471, which selects this cell). Detached worktree, first device run on it |
| Flutter selector | `273720bac6c184009837cd4376f41b93a76ae7a1` (branch `selfhost/3.50.2-cell-992d30f0`); `bootstrap.log` prints `Shorebird Engine • revision 992d30f00e...` and `Flutter • revision 273720bac6c1...` |
| Cell | `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a` over Flutter 3.50.2, engine `c15dd1de258307af4f5c6523bf9f0b11ea33cc32` and Dart `52375874b0e4074147b0bdf08f499f2cb5ec51bd`, as the patch logs print (`engine revision`, `dart revision`); updater `d19ecdf6` |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 42 lines, 10 of them the expected 4xx `aot-tools.dill` lines) from ci-build's CDN overlay, `10.0.0.41:8085` |
| Server | `code_push_server` from the same checkout on the Mac's LAN address (`<mac-lan-ip>`) port 18291; `server.log` (133 lines) has no 4xx or 5xx line. Without `PRODUCTION=true`, as in the earlier runs |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+91`, `shorebird release ios --no-codesign`, re-signed with `ios_resign.sh` (`resign.log`, wildcard team profile, development certificate) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=992d30f0... \| iOS engine identity: VERIFIED against the published cell` |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `02a7ac46afa88f58a10dbaf6439dd320948f774aee409004e99eb46232feb615`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Device | iPhone 15, iOS 27.2.1, wired (USB), the owner's own phone. Only the test app was installed; it was uninstalled at the end of the run |
| Device tools | `xcrun devicectl` for install, launch (`--terminate-existing`), terminate and uninstall; `idevicesyslog` for logs (lines show as `Runner(Flutter)`) |
| Harness | the harness of the iPhone 15 run of cell 96785ad1, with only the cell, revisions, version (`1.0.0+91`) and labels changed (`harness/`). `harness/env.sh` has the secrets, the device id and the signing identity removed; the Mac's LAN address is `<mac-lan-ip>` in every file here |

## Local Network

The app was a fresh install (the earlier run uninstalled it). The first launch after the install showed iOS's "Allow "Untab" to find devices on local networks?" alert (`SpringBoard ... Received request to activate alertItem` 21:36:13; `nehelper ... Local network preference not yet set, prompting for Untab`), and the patch check could not reach the server (`Local network prohibited` on port 18291). The owner allowed it about 39 minutes later (`nehelper ... User responded with local network: 1`, `Draining local network replies for SK85S6YZP9.dev.selfhost.untab with allowed: 1`, 22:15:33; `local_network_decision.txt`). The app was relaunched once, and its patch check then got a response (`Patch check response: PatchCheckResponse { patch_available: false ... }`). One bundle id, one build, one install, so the grant was not disturbed.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch`; patch check answered, `patch_available: false` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70, nothing uploaded (`_HomeState._start` calls `Iterable.map` and `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0, `Platform: iOS [arm64 (3.64 KB)]` | below |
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
- One CLI, one device (so one iOS version), one app, one fresh signing key.
