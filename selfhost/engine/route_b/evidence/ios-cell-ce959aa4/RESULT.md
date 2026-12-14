<!-- cspell:words runall -->

# iOS device run, cell ce959aa4, iPhone 7 (2026-12-14)

**Result: PASS.** The iPhone 7 run of cell 992d30f0 ([`ios-cell-992d30f0`](../ios-cell-992d30f0/RESULT.md)) was repeated for the new cell `ce959aa4a15befaa042051b4ad849cb790004ced` (Flutter 3.50.3, engine `ba2cd5ea`, Dart `c98d121f`) on the same phone (iPhone 7, iOS 15.8.8), with the supported CLI pin `2c5ded30`. Every step gave the outcome of the earlier iPhone 7 runs:
- The release was VERIFIED against the published cell.
- The combo, `refuse_const` and `refuse_field` patches were refused (exit 70, nothing uploaded; `steps.out` lines 65, 303 and 311).
- A signed 3-target patch published as patch 1, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

iOS was checked on the iPhone 7 only. There was no iPhone 15 run for this cell (`213c9dfe` had one: [`ios15-cell-213c9dfe`](../ios15-cell-213c9dfe/RESULT.md)).

Times are the Mac's clock (EST) on 2026-12-14. `up.sh` finished at 13:37:54, the release was installed at 13:39:46, the first launch was at 13:39:51 (`boot_release.txt`), and the steps finished at 13:51:24 (the first, second and fourth are the modification times of `up.out`, `release.out` and `steps.out`, in `file_times.txt`). `run.out`: `RC up 0`, `RC release 0`, `RC steps 0`, `ALL_DONE`. No step was retried.

**One earlier attempt failed before the build finished.** The Mac's disk filled (`FileSystemException ... No space left on device`, errno 28). After space was freed, the run was started again and passed with no retries. The failed attempt's logs are not kept in this folder.

## What ran

| | |
|---|---|
| CLI | `2c5ded301045618082437346d23125adf266066e` (fork/main, the merge of #509; `lineage.cli_revision`), in a detached worktree |
| Flutter selector | `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc` (branch `selfhost/3.50.3-cell-ce959aa4`); `bootstrap.log` prints `Engine • revision ce959aa4a15befaa042051b4ad849cb790004ced` and `Flutter • revision 6dd819cb2e27...` |
| Cell | `ce959aa4a15befaa042051b4ad849cb790004ced`; the patch logs print `resolved compiler for engine ce959aa4...`, `engine revision  : ba2cd5ea102580a25144f170e216d4b83d2966d2` and `dart revision    : c98d121f5b75b355939f4d761f4da6d77a21cd68`; updater `bfb0b2bb` (the cell's pin, not printed) |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 16 lines) from ci-build's CDN overlay, `10.0.0.41:8085`. It served the cell descriptor `ce959aa4....v2` (200, 4141 bytes). The 10 404 lines are the expected `aot-tools.dill` requests |
| Server | `code_push_server` from the same checkout, on the Mac's LAN address (`<mac-lan-ip>`); `server.log` has 105 lines, none with a 4xx or 5xx status. Started and stopped by the harness, without `PRODUCTION=true`, as in the earlier runs |
| App | the shapes app (`dev.selfhost.untab`), release `1.0.0+93` (`boot_release.txt`: `release_version changed 1.0.0+92 -> 1.0.0+93`), `shorebird release ios --no-codesign`, re-signed with the harness's resign step (`resign.log`, wildcard team profile, development certificate) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=ce959aa4a15befaa042051b4ad849cb790004ced \| iOS engine identity: VERIFIED against the published cell`, and `--route_b_untabled_overrides` in `EXTRA_GEN_SNAPSHOT_OPTIONS` (4 occurrences in the kept excerpt) |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `5316824cb06cc123f052bea20ee262ed6fe8d693aa2ff33f94855f0ae6826d03`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Install | an upgrade install over the same bundle id (`ios-deploy`, no uninstall; `install.txt`, the phone's UDID shown as `<udid>`). No Local Network tap was needed: the first launch's patch check got a response (`boot_release.txt`) |
| Device | iPhone 7 (`iPhone9,1`, D10AP), iOS 15.8.8 (19H422), over USB |
| Harness | the `device_run/` harness; only `env.sh` and `secrets.sh` (not kept) are local. `harness/steps.sh` is its step list and `harness/drive.sh` the driver |

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70 (`steps.out:65`), nothing uploaded (`_HomeState._start` calls `Iterable.map`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0 (`steps.out:171`), `Platform: iOS [arm64 (3.63 KB)]` | below |
| `refuse_const` | `kTitle` constant | **refused**, exit 70 (`steps.out:303`; `kTitle`, "1 of 2 changed members") | |
| `refuse_field` | `_HomeState` field initializer | **refused**, exit 70 (`steps.out:311`; `_HomeState.new`, "1 of 1 changed members") | |
| rollback of patch 1 | | exit 0 (`steps.out:319`), `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded; release code still running (`count` 1 to 3) |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=2437050471d06b729289f368282eb90d`) | `Some(1)` | `count` 10 to 50 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])`; `count` 1 to 3: release code |

The outcomes equal those of `ios-cell-992d30f0`: the 3.63 KB patch, the three refusals and their named targets. The `built-for` value (`2437050471d06b729289f368282eb90d`) differs from the previous cell's (`656db23c...`), as the engine is different.

## Limits

- **One patch set, rollback to the release.** No asset patching was run on iOS (the harness has no assets step), and no older-patch rollback.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **Production-only checks were not exercised**, since the server ran without `PRODUCTION=true`.
- **The logs are excerpts.** Each launch `*.txt` keeps the lines the harness filters for. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the phone's name as `the test iPhone`, the phone's UDID as `<udid>`, the Mac's LAN address as `<mac-lan-ip>`, and signed download URLs' `sig` values as `REDACTED`.
- **Engine, Dart and updater hashes are the cell's pins** as the CLI prints them, not read back from the phone.
- **Crash reports and screenshots were not collected.** One CLI, one device, one app, one fresh signing key. Forged patches were not run.
