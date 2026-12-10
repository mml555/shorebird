# iOS device run, cell 96785ad1 (2026-12-09)

**Result: PASS.** On the iPhone 7 (iOS 15.8.8), through the new supported cell `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe` (Flutter 3.50.1, engine `bd6f12820bba9bee0398a3928f4273c006e1a88f`, Dart `07733a14`, updater `d19ecdf6`), a fresh release `1.0.0+85` behaved as it did on `314f80c5`:
- The release was VERIFIED against the published cell.
- The combo and the `p20` and `p30` patches were refused (exit 70, nothing uploaded).
- A signed 3-target patch published, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

The previous iOS run is [`ios-cli-f4039ac5`](../ios-cli-f4039ac5/RESULT.md) (cell `314f80c5`). The Android run on this cell is `android-cell-96785ad1`.

Times are the Mac's clock (EST) on 2026-12-09: the launches ran from about 23:49 to 23:59. `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`. The run needed no retry, but it waited for the Android run on this cell to release the shared ports.

## What ran

| | |
|---|---|
| CLI | fork/main `9f34f78b7c593c46230e83af184ed1b043788779` (the merge of #462), in a detached worktree |
| Flutter selector | `31f6e6c4a296ff8459ef0256289a37c31870c010` (branch `selfhost/3.50.1-cell-96785ad1`); `bootstrap.log` prints `Engine • revision 96785ad1e9` and `Flutter • revision 31f6e6c4a2...` |
| Cell | `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe`; the patch logs print `resolved compiler for engine 96785ad1...` and `engine revision  : bd6f12820bba9bee0398a3928f4273c006e1a88f`, `dart revision : 07733a14036c1fbafbef5efb7f97c8c128b5b6bc` |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 42 lines) from ci-build's CDN overlay, `10.0.0.41:8085`, which served the cell descriptor `96785ad1....v2`. The 10 4xx lines are the expected `aot-tools.dill` 404s |
| Server | `code_push_server` from the same checkout, local on the Mac's LAN address (`10.0.0.115`, shown as `<mac-lan-ip>`) port 18290; `server.log` has 133 lines, none with a 4xx or 5xx status. Started and stopped by the harness |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+85`, `shorebird release ios --no-codesign`, re-signed with the harness's resign step (`resign.log`), wildcard team profile and dev certificate |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe \| iOS engine identity: VERIFIED against the published cell`, and `--route_b_untabled_overrides` in `EXTRA_GEN_SNAPSHOT_OPTIONS` |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `ff39ea906c470f913cb81dc40c63c79a949a1d69d2690b3648d1ed2a71f1bc9d`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Install | an upgrade install over the same bundle id (`ios-deploy`, no uninstall; `install.txt`). No Local Network tap was needed: the patch checks reached the server |
| Device | iPhone 7 (`iPhone9,1`, D10AP), iOS 15.8.8, over USB; the developer disk image was already mounted |
| Harness | the canonical `device_run/` at `9f34f78b7`, run unchanged except an `env.sh` for this run; `harness/steps.sh` is its step list (release launches, combo, trio, p20 and p30 refusals, rollback of the trio, which was patch 1) |

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70, nothing uploaded (`_HomeState._start` calls `Iterable.map` and `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0, `Platform: iOS [arm64 (3.63 KB)]` | below |
| `p20` | `kTitle` constant | **refused**, exit 70 (`package:untab/main.dart#kTitle`) | |
| `p30` | `_HomeState` field initializer | **refused**, exit 70 (`package:untab/main.dart#_HomeState.new`) | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded and applied to disk; release code still running (`count` 1 to 3) |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=656db23ccdf89c3c5854cf1ad672d452`) | `Some(1)` | `count` 10 to 50; `events` 5 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])`; `count` 1 to 3, `events` 0: release code |

The outcomes equal those of `ios-cli-f4039ac5` and `ios-cell-314f80c5` line for line, including `built-for=656db23c...`, the 3.6x KB patch (3.63 KB), and the three refusals and their named targets.

## Limits

- **One patch set, rollback to the release.** No asset patching was run on iOS (the harness has no assets step), and no older-patch rollback.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **The server ran without `PRODUCTION=true`** (its startup warning is in `server.log`), as in the earlier runs; production-only checks were not exercised.
- **The logs are excerpts.** Each launch `*.txt` keeps the lines the harness filters for. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the phone's name as `the test iPhone`, the Mac's LAN address as `<mac-lan-ip>`, and signed download URLs' `sig` values as `REDACTED`.
- **Crash reports and screenshots were not collected.** One CLI, one device, one app, one fresh signing key. Forged patches were not run.
