# iOS regression run through cell 70f295fa (2026-12-03)

**Result: PASS.** On the iPhone 7 (iOS 15.8.8), through cell `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0` (Flutter 3.50.1, engine `bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285`, Dart `07733a14`, updater `ae2b78b3`), a fresh release `1.0.0+83` behaved as expected:
- A signed 3-target patch published, and the phone ran it.
- The three patches that must be refused were refused.
- Rolling the patch back returned the phone to the release.

The previous iOS run was [`ios-cell-e6e7c334`](../ios-cell-e6e7c334/RESULT.md). The Android half of this cell is [`android-cell-70f295fa`](../android-cell-70f295fa/RESULT.md).

Times are the Mac's clock (EST, UTC-5) on 2026-12-03: the steps ran from about 16:09 to 16:22. `run.out` ends `STEPS_DONE`, `RC steps 0`.

## What ran

| | |
|---|---|
| CLI | mml555/shorebird `677f318f0`, #396's merge (the CLI that selects this cell), checked out detached in `devrun/run-70f295fa/cli` |
| Flutter | selector `654a8fe252ccc1e40fc99487d304c752175649bd`. `bootstrap.log` prints `Engine • revision 70f295fa4a87e61d40876bceb5a69e8bf96c1bd0` |
| Engine | the patch logs (`patch_*_cli.txt`) print `engine revision : bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285` |
| Server | `code_push_server` from the same checkout, locally on `10.0.0.242:18290`. `server.log` has 126 lines, none with a 4xx or 5xx status |
| Artifacts | through `origin.py` (`origin.jsonl`, 23 lines) from ci-build's cdn-cache, `10.0.0.41:8085`. Its 4xx lines are the expected `aot-tools.dill` 404s |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+83`, built with `shorebird release ios --no-codesign` and re-signed with `ios_resign.sh` (`resign.log`) |
| Install | an upgrade install over the same bundle id (the phone already had `dev.selfhost.untab`). `ios-deploy` ran without an uninstall. No Local Network tap was needed: the patch checks reached the server |
| Release | `release_cli.txt` shows `COHERENT platform=ios engine=70f295fa... \| iOS engine identity: VERIFIED against the published cell` and the `--route_b_untabled_overrides` flag. The patched launches report `built-for=656db23ccdf89c3c5854cf1ad672d452` |
| Patch signing | a fresh key pair for this run; only `public.pem` is kept. The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Device | iPhone 7, iOS 15.8.8 (`install.txt`) |

The step list is `harness/steps.sh`, the same as for `e6e7c334` (rollback names `--patch-number 1`). The rest of the harness is `selfhost/engine/route_b/device_run` at `677f318f0`.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch` |
| `combo` | the combo set (`Iterable.map`, `toList`) | **refused**, exit 70, nothing uploaded | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed | below |
| `p20` | `kTitle` constant changed | **refused**, exit 70 | |
| `p30` | `_HomeState` field initializer changed | **refused**, exit 70 | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` | below |

The combo is refused because the release kept only the default SDK set (`keep_sdk_collection_methods` is off), as on `e6e7c334`.

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, then patch 1 downloads |
| `trio_boot`, `trio_boot2` | yes | `Some(1)` | `count` 10 to 50; `events` 5 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])` |

Patch 1's iOS artifact is 3.63 KB (`rollback.log`).

## Limits

- **One patch set.** The rollback goes back to the release, not to an older patch.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **The device logs are filtered excerpts.** Each launch `*.txt` keeps the lines the harness filters for. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, and the phone's name as `the test iPhone`.
- **Crash reports on the device were not checked.** Screenshots were not kept.
- **One CLI, one device, one app, one fresh signing key.** Forged patches were not run.
