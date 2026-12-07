# iOS regression run through cell 314f80c5 (2026-12-06)

**Result: PASS.** On the iPhone 7 (iOS 15.8.8), through cell `314f80c580a9029cbe0c558eaad58602eca926c1` (Flutter 3.50.1, engine `8aaf1a53f15eabf8736e02f895f55122b57a472d`, Dart `07733a14`, updater `bbe1111c`), a fresh release `1.0.0+83` behaved as it did on `70f295fa`:
- A signed 3-target patch published, and the phone ran it.
- The three patches that must be refused were refused.
- Rolling the patch back returned the phone to the release.

The previous iOS run was [`ios-cell-70f295fa`](../ios-cell-70f295fa/RESULT.md). The Android runs on this cell are [`android-cell-314f80c5`](../android-cell-314f80c5/RESULT.md) and [`asset-patching-android-314f80c5`](../asset-patching-android-314f80c5/RESULT.md).

Times are the Mac's clock (EST, UTC-5) on 2026-12-06: the launches ran from about 19:14 to 19:25. `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`.

## What ran

| | |
|---|---|
| CLI | mml555/shorebird `22ed9b999` (fork/main at #427's merge), checked out detached in `devrun/run-314f80c5/cli`. Its `packages/shorebird_cli` (`36617847`), `bin/internal` (`e69cba2a`) and `packages/code_push_server` (`955df638`) trees equal those of `199f9986` (#426's merge, the supported CLI). The Android runs on this cell used `f1b9f8dee`. |
| Flutter | selector `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3`. `bootstrap.log` prints `Engine • revision 314f80c580a9029cbe0c558eaad58602eca926c1` |
| Engine | the patch logs (`patch_*_cli.txt`) print `engine revision  : 8aaf1a53f15eabf8736e02f895f55122b57a472d` |
| Server | `code_push_server` from the same checkout, locally on `10.0.0.115:18290` (the Mac's LAN address that day). `server.log` has 128 lines, none with a 4xx or 5xx status |
| Artifacts | through `origin.py` (`origin.jsonl`, 16 lines) from ci-build's cdn-cache, `10.0.0.41:8085`. Its 10 4xx lines are the expected `aot-tools.dill` 404s |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+83`, built with `shorebird release ios --no-codesign` and re-signed with `ios_resign.sh` (`resign.log`) |
| Install | an upgrade install over the same bundle id (`ios-deploy` ran without an uninstall). No Local Network tap was needed: the patch checks reached the server |
| Release | `release_cli.txt` shows `COHERENT platform=ios engine=314f80c5... \| iOS engine identity: VERIFIED against the published cell` and the `--route_b_untabled_overrides` flag. The patched launches report `built-for=656db23ccdf89c3c5854cf1ad672d452` |
| Patch signing | a fresh key pair for this run; only `public.pem` is kept (sha256 `376c6c4511687201515ebbcbb1705a108043d1a272b6f990021e03525830891d`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Device | iPhone 7, iOS 15.8.8 (`install.txt`) |

The step list is `harness/steps.sh`, the same as for `70f295fa` (rollback names `--patch-number 1`). The rest of the harness is `selfhost/engine/route_b/device_run`.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch` |
| `combo` | the combo set (`Iterable.map`, `toList`) | **refused**, exit 70, nothing uploaded | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed | below |
| `p20` | `kTitle` constant changed | **refused**, exit 70 (`package:untab/main.dart#kTitle`) | |
| `p30` | `_HomeState` field initializer changed | **refused**, exit 70 (`_HomeState.new`) | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` | below |

The combo is refused because the release kept only the default SDK set, as on `70f295fa`.

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, then patch 1 downloads |
| `trio_boot`, `trio_boot2` | yes | `Some(1)` | `count` 10 to 50; `events` 5 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])` |

Patch 1's iOS artifact is 3.63 KB (`rollback.log`). These equal `70f295fa`'s outcomes line for line.

## Differences from 70f295fa

None in outcome. Two differences in the setup, neither in the result:
- The Mac's LAN address was `10.0.0.115` (it was `10.0.0.242` on 2026-12-03), so `BASE` in the run's `env.sh` was changed to it. A first attempt used the old address and stopped before the release (`UP STOP: server not ready`).
- The phone's developer disk image was no longer mounted (the phone had rebooted), so the first complete attempt's launches captured nothing (`Could not start com.apple.debugserver`; its patch CLI results were already the same). The image was remounted from its local copy and the whole run started again from nothing, with a new app and a clean server data directory. The logs here are from that restarted run, the third attempt counting the one that stopped before the release. The failed attempt's logs are not kept.

## Limits

- **One patch set.** The rollback goes back to the release, not to an older patch.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **The device logs are filtered excerpts.** Each launch `*.txt` keeps the lines the harness filters for. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the phone's name as `the test iPhone`, and the signed download URLs' `sig` values as `REDACTED`.
- **Crash reports on the device were not checked.** Screenshots were not kept.
- **One CLI, one device, one app, one fresh signing key.** Forged patches were not run.
