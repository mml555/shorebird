# iOS regression run through cell e6e7c334 (2026-12-01)

**Result: PASS.** On the iPhone 7 (iOS 15.8.8), through cell `e6e7c33421330e22480048899a7bb83d2bf7305f` (Flutter 3.50.1, engine `7db2878e`, Dart `f4d110d2`; the Dart revision is from the cell's promotion record, not printed by these logs), a fresh release `1.0.0+82` behaved as expected:
- A signed 3-target patch published, and the phone ran it.
- The three patches that must be refused were refused.
- Rolling the patch back returned the phone to the release.

This is the first device run on the Flutter 3.50.1 line. The previous iOS run, [`ios-cell-e987fc45`](../ios-cell-e987fc45/RESULT.md), was on Flutter 3.50 (engine `93adf4fb`). Unlike that run, this one rolled a patch back.

Times are the Mac's clock (EST, UTC-5) on 2026-12-01: `up` at 01:09, last launch at about 01:22 (06:09Z to 06:22Z). `run.out` ends `RC steps 0`, `GO_DONE`.

## What ran

| | |
|---|---|
| CLI | mml555/shorebird `4a1ee69a3885492915b22af98ea4be8edb3fd50d`, #354's merge (the supported CLI for this cell), checked out detached in `devrun/run-e6e7c334/cli` |
| Flutter | shorebird-flutter `a80b03bc207fdf86848e02bf145295a9e23c2463`. `bootstrap.log` prints `Shorebird Engine • revision e6e7c33421330e22480048899a7bb83d2bf7305f` and `Flutter 3.50.2-0.0.pre-534`. Flutter names a commit past the 3.50.1 tag that way |
| Cell | descriptor served 200, 4141 bytes (`run.out`, `up`) |
| Server | `code_push_server` from the same checkout, running locally on `10.0.0.115:18290`. `server.log` has 120 lines, none with a 4xx or 5xx status |
| Artifacts | fetched through `origin.py` (`origin.jsonl`, 42 lines) from ci-build's cdn-cache, `10.0.0.41:8085`. Its 4xx lines are the expected `aot-tools.dill` 404s (the mirror does not serve it) and one `GET /` 400, as in the earlier records |
| App | the shapes app (`dev.selfhost.untab`), version `1.0.0+82`, built with `shorebird release ios --no-codesign` and re-signed with `ios_resign.sh` (`resign.log`) |
| Release | `release_cli.txt` shows:<br>• `Route B retention: 61 named SDK members kept (default set only ...)`<br>• `verified 7160 patchable call sites`<br>• `[route-b] recorded engine e6e7c334...`<br>• `COHERENT platform=ios engine=e6e7c334... \| iOS engine identity: VERIFIED against the published cell`<br>The patched launches report the Route B release hash as `built-for=ff1d533bf079274f7c94a73456601017` |
| Patch signing | a fresh key pair made for this run; only `public.pem` is kept here. The phone logged `Patch signature is valid` for patch 1 (`trio_download.txt`) |
| Device | iPhone 7, iOS 15.8.8 (`install.txt`) |

The step list is `harness/steps.sh`. It is `selfhost/engine/route_b/device_run/bin/steps.sh` with one change: the rollback names `--patch-number 1` instead of 2. The combo patch is now refused, so the trio becomes patch 1 and there is no patch 2. The harness fix, rolling back by the recorded number, is #357. The rest of the harness is `device_run`'s, unchanged.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch`, `current_patch_number: None` |
| `combo` | the combo set (`_start` calls `Iterable.map` and `toList`) | **refused**, exit 70, nothing uploaded (`patch_combo_cli.txt`) | `combo_download`, `combo_boot`, `combo_boot2`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` (the await loop in `_start`) | **published as patch 1**, signed (`patch_trio_cli.txt`) | see below |
| `p20` | `kTitle` constant changed | **refused**, exit 70 (`patch_refuse_const_cli.txt`) | |
| `p30` | `_HomeState` field initializer changed | **refused**, exit 70 (`patch_refuse_field_cli.txt`) | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` (`rollback.log`) | see below |

The hot-selector policy refuses the combo. The release kept only the default SDK set, which leaves out `Iterable.map` and `toList`. An app opts into them with `keep_sdk_collection_methods: true` in `shorebird.yaml`. The refusal names both members and says the whole patch is refused. That is the expected result, the same as on e987fc45.

## The trio and its rollback on the device

| Launch | `applied 3/3` | `current_patch_number` | Launch success | Shapes |
|---|---|---|---|---|
| `trio_download` | no (download only) | `None` | | `Patch signature is valid`, then patch 1 downloads |
| `trio_boot` | yes | `Some(1)` | patch 1 | `count` 10, 20, 30, 40, 50; `events` 5 |
| `trio_boot2` | yes | `Some(1)` | patch 1 | same |
| *rollback of patch 1* | | | | |
| `rb_learn` | yes | `Some(1)` | patch 1 | same: the app runs the patch while it learns of the rollback |
| `rb_boot` | no | `None`, `no active patch` | | `rolled_back_patch_numbers: Some([1])` |
| `rb_boot2` | no | `None`, `no active patch` | | same |

The patch logs all say `[route-b] resolved compiler for engine e6e7c33421330e22480048899a7bb83d2bf7305f` (`patch_*_cli.txt`). Patch 1's iOS artifact is 3.63 KB (`rollback.log`).

## Limits

- **One patch set.** The run checks that the new cell releases, patches, refuses and rolls back on a device. It does not compare analysis 26 against the previous cell's analyzer; #337's unit tests cover that. The `TickerFuture` shapes of `t254` are not in this step list. The Android run of this cell has them.
- **The rollback goes back to the release, not to an older patch.** Patch 1 was the only patch, so the run shows a rolled-back patch being dropped. It does not show the phone moving from one patch back to another.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout) before the release, and each `*_cli.txt` shows the same `git symbolic-ref HEAD` exiting 128. It is the CLI's update check only. The release and the patches went ahead.
- **The device logs are filtered excerpts.** Each `*.txt` launch log keeps only the lines the harness filters for. The full system log (85 MB) and the build output of each CLI call (about 640 KB) are not kept. Each `*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`.
- **No crash.** Only `patch_combo_cli.txt` contains `NoSuchMethod`, inside the refusal text. No launch log contains `Unhandled` or `NoSuchMethod`. Crash reports on the device were not checked.
- **Screenshots were not kept.** The harness took them (`trio_boot`, `combo_boot`).
- **One CLI, one device, one app, one fresh signing key.** Forged patches were not run on this cell.
