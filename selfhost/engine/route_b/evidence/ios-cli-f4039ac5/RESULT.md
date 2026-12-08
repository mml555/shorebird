<!-- cspell:words syslog -->
# iOS device run with CLI f4039ac5, cell 314f80c5 (2026-12-08)

**Result: PASS, but #430 and #432 were not isolated.** On the iPhone 7 (iOS 15.8.8), a fresh release `1.0.0+84` built with CLI `f4039ac5` behaved as the `ios-cell-314f80c5` run did with `22ed9b999`: a signed 3-target patch published and ran, the three patches that must be refused were refused, and the rollback returned the phone to the release. This run covers the iOS-side changes since `199f9986` (#430 DWARF subprograms from dSYMs, #432 diff checks, the asset-flag changes) only as far as a release and patch build go through them; no step was written to exercise them individually.

Times are the Mac's clock (EST) on 2026-12-08, launches about 00:15 to 00:25. `run.out` ends `STEPS_DONE`, `RC steps 0`, `ALL_DONE`.

## What ran

| | |
|---|---|
| CLI | fork/main `f4039ac5bdea8947bcdabbf09be02f905a9484a6` (the merge of #441), detached worktree (`cli_revision.txt`) |
| Cell / engine | `up.out`: `Engine • revision 314f80c580a9029cbe0c558eaad58602eca926c1`; the patch logs print `engine revision  : 8aaf1a53f15eabf8736e02f895f55122b57a472d` |
| Flutter selector | `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (`up.out`) |
| Release | `release_cli.txt`: `COHERENT platform=ios engine=314f80c5... \| iOS engine identity: VERIFIED against the published cell`, and `--route_b_untabled_overrides` in `EXTRA_GEN_SNAPSHOT_OPTIONS` |
| App | the shapes app (`dev.selfhost.untab`), `1.0.0+84`, `shorebird release ios --no-codesign`, re-signed by the harness |
| Server | `code_push_server` from the same checkout, local on `<mac-lan-ip>:18290`, started by the harness, stopped afterwards |
| Harness | the run-local copy used for `ios-cell-314f80c5` (same `steps.sh`: release launches, combo, trio, p20 and p30 refusals, rollback of patch 1); `device_run` is the canonical copy |
| Signing | a fresh key pair; only `public.pem` is kept (sha256 `ae642f3374c199b3243138a109e48d83d4aa5420489d5014e9c3bcc4fabdacb4`); the phone logged `Patch signature is valid` (`trio_download.txt`) |
| Install | an upgrade install over the same bundle id, never an uninstall. No Local Network tap was needed: the patch checks reached the server (`boot_release.txt`) |
| Device | iPhone 7 (`iPhone9,1`), iOS 15.8.8 (`install.txt`), over USB |

## Per step

| Step | Result | On the device |
|---|---|---|
| `boot_release`, `boot_release2` | ran | `no active patch` |
| `combo` (`Iterable.map`, `toList`) | **refused**, exit 70, nothing uploaded (`patch_combo_cli.txt`: `_HomeState._start` calls `Iterable.map`, `Iterable.toList`; "The whole patch is refused ... Nothing was uploaded.") | `combo_*`: still `no active patch` |
| `trio` (`p03` + `p16` + `p29` + `p07`) | **published as patch 1**, exit 0, `Platform: iOS [arm64 (3.64 KB)]` | below |
| `p20` (`kTitle` constant) | **refused**, exit 70 (`package:untab/main.dart#kTitle`) | |
| `p30` (`_HomeState` field initializer) | **refused**, exit 70 (`_HomeState.new`) | |
| rollback of patch 1 | exit 0, `Rolled back: yes` (`rollback.log`) | below |

| Launch | `applied 3/3` | `current_patch_number` | Shapes |
|---|---|---|---|
| `trio_download` | no | `None` | `Patch signature is valid`, patch 1 downloaded and applied; release code still running (`count` 1 to 3) |
| `trio_boot`, `trio_boot2` | yes (`ROUTEB: applied 3/3 targets`, `built-for=656db23c...`) | `Some(1)` | `count` 10, 20, 30...; `events` 5 |
| *rollback of patch 1* | | | |
| `rb_learn` | yes | `Some(1)` | the app runs the patch while it learns of the rollback (`rolled_back_patch_numbers: Some([1])`) |
| `rb_boot`, `rb_boot2` | no | `None`, `no active patch` | `count` 1 to 3, `events` 0: release code |

The outcomes equal those of `ios-cell-314f80c5` line for line, including the trio's `built-for=656db23ccdf89c3c5854cf1ad672d452`, the 3.6x KB patch (3.64 KB here, 3.63 KB there), and the three refusals and their named targets.

## Limits

- **One patch set, rollback to the release.** No asset patching was run on iOS (this harness has no assets step), so #439 and #441 are covered on iOS only by the server and CLI starting and a patch publishing; the Android record is `../android-cli-f4039ac5/RESULT.md`.
- **The #430/#432 changes were not isolated.** Nothing here compares a build with and without them; the run shows that release and patch builds through the new CLI still work end to end.
- **The CLI printed `Unable to check for updates`** in a detached checkout; the release and patches went ahead.
- **The device logs are filtered excerpts** (`shorebird`, `ROUTEB` and `shape:` lines; `assert-pool`, `activated` and `events-list` lines dropped). Each `patch_*_cli.txt` keeps the first 20 lines plus everything from the `[route-b] resolved compiler` line on. Home paths are shown as `~`, the phone's name as `the test iPhone`, signed download URLs' `sig` as `REDACTED`.
- **Crash reports and screenshots were not collected.** One CLI, one device, one app, one fresh signing key.
