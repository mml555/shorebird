# iOS regression run through cell e987fc45 (2026-11-28)

**Result: PASS as a regression check; no rollback ran (see the rollback row).** On the iPhone 7 (iOS 15.8.8), through cell `e987fc45b94a695ca7033d2957064b5bb0ecb11a` (Flutter 3.50, engine `93adf4fb`, Dart `e3f6fa90`, compiler archive with analysis 25), a fresh release `1.0.0+81` took a signed 3-target patch and ran it, and the steps that must be refused were refused.

This cell is a compiler-only re-cell of `c9208259` over the same engine. Its descriptor differs from `c9208259`'s only in the compiler archive line (`8fc97128...` became `bce90728...`, carrying analysis 25 from #316). This run checks that the new cell still releases, patches and applies on a device. It does not show the analyzer's narrowing side by side with `c9208259`; the unit tests of #316 cover that.

Times are the Mac's clock (EST, UTC-5), 2026-11-28, 21:08 (`up`) to about 21:22 (last launch), which is 02:08Z to 02:22Z on 2026-11-29. `GO_DONE`, `RC steps 0` (`run.out`).

## What ran

| | |
|---|---|
| CLI | mml555/shorebird `312e26d259cc38788bd61d47688dd2eea4b5a298`, the head of #321, in `devrun/run-e987fc45/cli` (`git rev-parse HEAD`). Its `packages/shorebird_cli`, `bin/internal` and `packages/code_push_server` trees equal those of #321's merge `c794c10a`, the supported CLI. |
| Flutter | shorebird-flutter `38eec0481707dd785befa219edf7fb1141df901e`; `bootstrap.log` prints `Shorebird Engine • revision e987fc45b94a695ca7033d2957064b5bb0ecb11a` and `Flutter 3.50.1-0.0.pre-278` |
| Cell | the descriptor was served 200, 4141 bytes (`run.out`, `up`) |
| Server | `code_push_server` from the same checkout, local, `10.0.0.115:18290`. 115 lines in `server.log`, none with a 4xx or 5xx status |
| Artifacts | through `origin.py` (`origin.jsonl`, 42 lines) to ci-build's cdn-cache `10.0.0.41:8085` |
| App | the shapes app (`dev.selfhost.untab`), version `1.0.0+81`, `shorebird release ios --no-codesign`, re-signed with `ios_resign.sh` (`resign.log`) |
| Release | `Route B retention: 61 named SDK members kept (default set only ...)`, `verified 7160 patchable call sites`, `[route-b] recorded engine e987fc45...`, `COHERENT platform=ios engine=e987fc45... | iOS engine identity: VERIFIED against the published cell` (`release_cli.txt`). Route B release hash `ff1d533bf079274f7c94a7349761f3f5` (the `built-for` of the patched boots) |
| Patch signing | a fresh key pair; only `public.pem` is kept here. The device logged `Patch signature is valid` for patch 1 (`trio_download.txt`) |
| Device | iPhone 7, iOS 15.8.8 (`install.txt`) |

"VERIFIED against the published cell" means the copy on ci-build's cdn-cache at run time, where `publish_cell.sh` had installed it. The cell's GitHub release assets were uploaded after this run: the descriptor at about 02:49Z and the tars at about 02:52Z.

The step list is `harness/steps.sh`. The rest of the harness is `selfhost/engine/route_b/device_run`'s, unchanged.

## Per step

| Step | Edit | Result | On the device |
|---|---|---|---|
| `boot_release`, `boot_release2` | none | ran | `no active patch`, `current_patch_number: None` |
| `combo` | the combo set (`_start` calls `Iterable.map` and `toList`) | **refused**, exit 70, nothing uploaded (`patch_combo_cli.txt`) | `combo_download`, `combo_boot`, `combo_boot2`: still no active patch |
| `trio` | `p03` + `p16` + `p29` + `p07` (the await loop in `_start`) | **published, patch 1**, signed (`patch_trio_cli.txt`) | see below |
| `p20` | `kTitle` constant changed | **refused**, exit 70 (`patch_refuse_const_cli.txt`) | |
| `p30` | `_HomeState` field initializer changed | **refused**, exit 70 (`patch_refuse_field_cli.txt`) | |
| rollback of patch 2 | | exit 64: `No patch found with number 2 ... Available patches: 1.` (`rollback.log`) | `rb_learn`, `rb_boot`, `rb_boot2` ran patch 1 |

The combo is refused by the hot-selector policy. The release kept the default SDK set and not `Iterable.map` or `toList`, which an app opts into with `keep_sdk_collection_methods: true` in `shorebird.yaml`. The refusal text names both members and says the whole patch is refused. That is the expected result.

The rollback exited 64 because patch 2 never existed: the trio was published as patch 1, since `combo` published nothing. It is a harness sequencing artifact, not a failure. The step list expects the combo to publish first, so the trio becomes patch 2 (not checked against the harness's history). Nothing was rolled back in this run, so this run does not exercise a rollback.

## The trio on the device

Each of the five launches after the trio was published logs `ROUTEB: applied 3/3 targets, entering main`, `current_patch_number: Some(1)` and `Launch success for patch 1`:

| Launch | `applied 3/3` | `Some(1)` | `count` | `events` |
|---|---|---|---|---|
| `trio_boot` | yes | yes | 10, 20, 30, 40, 50 | 5, `e10,e20,e30,e40,e50` |
| `trio_boot2` | yes | yes | same | same |
| `rb_learn` | yes | yes | same | same |
| `rb_boot` | yes | yes | same | same |
| `rb_boot2` | yes | yes | same | same |

The patch log says `[route-b] resolved compiler for engine e987fc45b94a695ca7033d2957064b5bb0ecb11a` (`patch_trio_cli.txt`, and in the three refused patch logs too).

## Limits

- **A regression check, not a comparison.** One patch set was applied. The run does not show analysis 25's narrowing of an await of a provable `_Future` against `c9208259`'s analyzer; #316's unit tests cover that. The await loop in the trio ran, but the `TickerFuture` shapes of `t254` were not run.
- **No rollback happened** (see above).
- **Device logs are filtered excerpts.** The `*.txt` launch logs are the lines the harness keeps. The full system log (`syslog.txt`, 98 MB) and the 640 KB build output of each CLI call are not kept; the `*_cli.txt` files keep the first lines and everything from the `[route-b] resolved compiler` line. The excerpts contain no `Unhandled` or `NoSuchMethod`. Crash reports on the device were not looked at.
- **No screenshots kept.** The harness took them (`trio_boot` and `combo_boot`); they are not copied here.
- **One CLI, one device, one app, one fresh signing key.** Forged patches were not run on this cell.
- **No Android run** was made on this cell.
