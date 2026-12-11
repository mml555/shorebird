<!-- cspell:words runall -->

# iOS device run, cell 992d30f0, iPhone 7 (2026-12-11)

**Result: PASS.** The iPhone 7 run of cell 96785ad1 ([`ios-cell-96785ad1`](../ios-cell-96785ad1/RESULT.md)) was repeated for the new cell `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a` (Flutter 3.50.2, engine `c15dd1de`) on the same phone (iPhone 7, iOS 15.8.8), with the supported CLI pin `37fc8527`. Every step gave the outcome of the earlier iPhone 7 runs and of this cell's iPhone 15 run ([`ios15-cell-992d30f0`](../ios15-cell-992d30f0/RESULT.md)):
- The release was VERIFIED against the published cell.
- The combo and the `p20` and `p30` patches were refused (exit 70, nothing uploaded).
- A signed 3-target patch published as patch 1, and the phone ran it (`applied 3/3`) on two launches.
- Rolling the patch back returned the phone to the release.

This is the first iPhone 7 (iOS 15.8.8) run on engine `c15dd1de`, and the first device run with the exact CLI pin `37fc8527`. The OnePlus and iPhone 15 runs used `fbba2099`.

Times are the Mac's clock (EST) on 2026-12-11. `up.sh` finished at 12:06:30, the release was installed at 12:08:32, and the launches ran from 12:08:37 to 12:18:26. `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`. No step was retried. An earlier start of the run's driver stopped before `up.sh` did anything, because the driver wrote to `$R/logs` before `env.sh` creates it. The folder was created by hand and the driver started again. That driver (`runall.sh`, which runs `run_up.sh`, `release.sh` and `steps.sh` under `heavy.lock`) is local to the Mac, not part of `device_run/`.

## What ran

| | |
|---|---|
| CLI | `37fc852728d6dc8f928639c4c910216b7fc78243` (fork/main, the merge of #475; `lineage.cli_revision`), in a detached worktree |
| Flutter selector | `273720bac6c184009837cd4376f41b93a76ae7a1` (branch `selfhost/3.50.2-cell-992d30f0`); `bootstrap.log` prints `Shorebird Engine • revision 992d30f00e...` and `Flutter • revision 273720bac6c1...` |
| Cell | `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a`; the patch logs print `resolved compiler for engine 992d30f0...`, `engine revision  : c15dd1de258307af4f5c6523bf9f0b11ea33cc32` and `dart revision    : 52375874b0e4074147b0bdf08f499f2cb5ec51bd`; updater `d19ecdf6` |
| Artifacts | through the recording `origin.py` (`origin.jsonl`, 42 lines) from ci-build's CDN overlay, `10.0.0.41:8085`. which served the cell descriptor `992d30f0....v2`. The 10 4xx lines are the expected `aot-tools.dill` 404s |
| Server | `code_push_server` from the same checkout, on the Mac's LAN address (`<mac-lan-ip>`) port 18290; `server.log` has 133 lines, none with a 4xx or 5xx status. Started and stopped by the harness, without `PRODUCTION=true`, as in the earlier runs |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+92`, `shorebird release ios --no-codesign`, re-signed with the harness's resign step (`resign.log`, wildcard team profile, development certificate) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a \| iOS engine identity: VERIFIED against the published cell`, and `--route_b_untabled_overrides` in `EXTRA_GEN_SNAPSHOT_OPTIONS` |
| Patch signing | a fresh key pair; only `public.pem` is kept (sha256 `aef5debdc11da6924538e033d80460d5701bdd47bb03a83bf57b9b0cc7ab469f`). The phone logged `Patch signature is valid` (`trio_download.txt`) |
| Install | an upgrade install over the same bundle id (`ios-deploy`, no uninstall; `install.txt`). No Local Network tap was needed: the first launch's patch check got a response (`boot_release.txt`) |
| Device | iPhone 7 (`iPhone9,1`, D10AP), iOS 15.8.8, over USB |
| Harness | the canonical `device_run/` at `37fc8527`, unchanged; only `env.sh` and `secrets.sh` (not kept) are local. `harness/steps.sh` is its step list |

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch` |
| `combo` | `Iterable.map`, `toList` | **refused**, exit 70, nothing uploaded (`_HomeState._start` calls `Iterable.map` and `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` | **published as patch 1**, signed, exit 0, `Platform: iOS [arm64 (3.63 KB)]` | below |
| `p20` | `kTitle` constant | **refused**, exit 70 (`package:untab/main.dart#kTitle`, "1 of 2 changed members") | |
| `p30` | `_HomeState` field initializer | **refused**, exit 70 (`package:untab/main.dart#_HomeState.new`, "1 of 1 changed members") | |
| rollback of patch 1 | | exit 0, `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded; release code still running (`count` 1 to 3) |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=656db23ccdf89c3c5854cf1ad672d452`) | `Some(1)` | `count` 10 to 50 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `rolled_back_patch_numbers: Some([1])`; `events` 0: release code |

The outcomes equal those of `ios-cell-96785ad1` and `ios15-cell-992d30f0`, including `built-for=656db23c...`, the 3.6x KB patch (3.63 KB here and on `ios-cell-96785ad1`, 3.64 KB on the iPhone 15), and the three refusals and their named targets.

## Limits

- **One patch set, rollback to the release.** No asset patching was run on iOS (the harness has no assets step), and no older-patch rollback.
- **The CLI printed `Unable to check for updates`** (`git symbolic-ref HEAD` fails in a detached checkout). The release and patches went ahead.
- **Production-only checks were not exercised**, since the server ran without `PRODUCTION=true`.
- **The logs are excerpts.** Each launch `*.txt` keeps the lines the harness filters for. Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. `release_cli.txt` keeps the head, the identity lines and the tail. Home paths are shown as `~`, the Mac's temporary folder as `$TMPDIR`, the phone's name as `the test iPhone`, the Mac's LAN address as `<mac-lan-ip>`, and signed download URLs' `sig` values as `REDACTED`.
- **Engine, Dart and updater hashes are the cell's pins** as the CLI prints them, not read back from the phone.
- **Crash reports and screenshots were not collected.** One CLI, one device, one app, one fresh signing key. Forged patches were not run.
