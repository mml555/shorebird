<!-- cspell:words offoff reflog -->
# Snapshot reference ordering on an Android device, cell 314f80c5 (2026-12-07)

**Result: patches built with `SHOREBIRD_SNAPSHOT_ORDER=1` download, boot and run their new code on a physical OnePlus CPH2551 (Android 16, arm64), and rolling one back works.** Through cell `314f80c580a9029cbe0c558eaad58602eca926c1` (Flutter `928dcecd`, engine `8aaf1a53`, Dart `07733a14`, updater `bbe1111c`), a release and two patches were built with the variable set, published to a local server and run:
- Patch 1 (a code change inside one function body) ran: `shape:code=C2` and `shape:p1=build-ran`, `Launch success for patch 1`.
- Patch 2 (a new widget class, the case that shrank most in [`snapshot-order-e5`](../snapshot-order-e5/RESULT.md)) ran: `shape:code=C3` and `shape:badge=OrderBadge(new)`, a line only the new class can print, `Launch success for patch 2`.
- Rolling patch 2 back put the next two launches on patch 1 (`C2`, `build-ran`, no badge).

**Patch sizes** (the CLI's own `Platform: Android` line, so the diff of the stripped `libapp.so` the CLI builds from the AAB; ordering on against an ordered release, and the same edits with ordering off against a release that was also built with ordering off, `2.0.0+1`):

| patch | edit | ordering on, against an ordered release (arm32 / arm64 / x86_64) | ordering off, against an ordering-off release (arm32 / arm64 / x86_64) | ratio, on / off (arm32, arm64, x86_64) |
|---|---|---|---|---|
| 1 | one function body | 190.61 / **178.07** / 193.89 KB | 190.56 / **178.01** / 193.87 KB | 1.000, 1.000, 1.000 |
| 2 | new widget class, used | 610.38 / **611.95** / 626.94 KB | 768.26 / **745.11** / 767.57 KB | 0.795, **0.82**, 0.817 |

The "off" column is plain against plain, like e5. An earlier pass in this same run built the off patches against the *ordered* release (patches 3 and 4 on release `1.0.0+1`: 190.61 / 178.07 / 193.89 KB and 768.21 / 744.95 / 767.62 KB). Those figures are almost the same as the fair ones, so the baseline did not inflate the ratio; they are kept in `patch_off_p1_excerpt.txt` and `patch_off_p2_excerpt.txt` and are not the comparison.

So ordering did not make either patch larger, left the code-change patch the same size (178.07 against 178.01 KB, 0.06 KB apart), and cut the new-class patch by 18 percent (arm64, 611.95 against 745.11 KB). That agrees in kind with the stripped e5 figures (equal for a body edit, smaller for a new class) but is a smaller gain than e5's stripped 0.607: this is a different app build (see What ran) and a different edit.

**What this does not decide:** whether the CLI sets `SHOREBIRD_SNAPSHOT_ORDER` by default. It was not changed; the variable was exported in the shell for this run only. See Limits for what one app and two edits do and do not show.

## What ran

- **App:** Flutter's `dev/integration_tests/new_gallery` from the `928dcecd` tree (the app of the e5 measurement), made an Android app with `flutter create`, applicationId `dev.selfhost.order`. Outside the Flutter workspace its pubspec needed three edits (`harness/bin/release.sh`): `resolution: workspace` removed; the `packages/...` asset and font entries removed (their asset packages are not dependencies here, so the app's images and its icon font are missing; nothing in the run reads them); `google_fonts` pinned to `6.3.3`, because a first build with `any` resolved `google_fonts 9.0.0`, which needs `material_ui`, which this Flutter does not ship (the build failed with `GoogleFonts.robotoCondensed` and `TextTheme` type errors; that log is not kept). Release `1.0.0+1`, installed over adb. `release.apk` (not kept here) sha256 `c00a51bb575d9a27ce8a835783bac665bdd19347f315ee84ac242320f558959c`.
- **How the variable reaches the build:** `env.sh` exports `SHOREBIRD_SNAPSHOT_ORDER=1`; the CLI passes its environment to `flutter build`, and the Flutter tool (`build_system/targets/android.dart`, `shorebird_defines.dart`) adds `--print_ref_order_to=<build>/android/shorebird/<abi>/App.ref.link` to gen_snapshot, and `--base_ref_order=<release supplement>/<abi>/App.ref.link` on a patch. `release_ordering_lines.txt` shows the ordered release's gen_snapshot run with `--print_ref_order_to=.../App.ref.link` for each of the three ABIs and the ordering-off release with none; the supplement upload is `server.log:85` (`artifact verified ... arch=android_supplement bytes=1655533`); the patch builds then fetch `android_supplement` (the Fetching lines in `patch_p1_excerpt.txt`). `patch_p1_excerpt.txt` and `patch_p2_excerpt.txt` show `--base_ref_order=` in gen_snapshot's options and one `Ref order: X of Y objects found in the --base_ref_order file` line per ABI. The CLI was not modified.
- **Ref order match:** patch 1 matched every object in all three ABI builds (43,969 of 43,969; 44,056 of 44,056; 43,966 of 43,966). Patch 2 matched 43,637 of 43,969, 43,897 of 44,056 and 43,804 of 43,966 (the new class and its members are unmatched). The log does not name the ABI on each line.
- **Ordering off for the comparison:** a second release, `2.0.0+1` of the same app and commit (a new app id on the same local server, built by `harness/bin/release_off.sh` with `SHOREBIRD_SNAPSHOT_ORDER` unset; `release_ordering_lines.txt` shows no `--print_ref_order_to`; `release_off.out`, `releases_off.json`), then the same two edits as patches 1 and 2 of it (`harness/bin/steps_offoff.sh`, `steps_offoff.out`; `patch_offoff_p1_excerpt.txt`, `patch_offoff_p2_excerpt.txt` have no `--base_ref_order`). Nothing was installed or launched for this release. An earlier off pass against the ordered release is kept only as described above.
- **Revisions:** `bootstrap.log` prints the engine as `314f80c5...`. The server recorded the release's `flutter_revision` as `928dcecd...` (`releases.json`). The CLI was fork/main `22ed9b999` (the merge of #427): `cli_revision.txt` has `git rev-parse HEAD` and the reflog entry (the checkout moved to it on 2026-12-06, before the run; the first line of `harness/env.sh` named `f1b9f8dee` by a stale copy and is corrected). The server was local, with the filesystem backend and no `PATCH_ASSET_FLUTTER_REVISIONS` (no asset patching in this run); the phone reached it through `adb reverse tcp:18290`.
- **Signing:** a fresh RSA-2048 key pair for this run. Only `public.pem` is kept (sha256 `7330cc3a9fe8bd6e19291e955d4b562388fd85589f9e822bb41422035afec8b3`).
- **Steps:** `harness/bin/steps.sh` (output `steps.out`, ends `steps exit=0`) and `harness/bin/steps_off.sh` (`steps_off.out`). `harness/app/variants.py` writes the app's `main.dart` for each variant: `C1` the release; `C2` adds a `debugPrint` inside `GalleryApp.build`; `C3` adds the `OrderBadge` widget class and prints its description from `main`. Every variant logs `shape:code=<tag>` first.

| Step | Logcat | Code | Other shape lines | Updater |
|---|---|---|---|---|
| release, 2 launches | `logcat_boot_release*.txt` | C1 | none | no active patch |
| patch 1 download | `logcat_p1_download.txt` | C1 | none | patch 1 downloaded |
| patch 1, 2 launches | `logcat_p1_boot*.txt` | **C2** | `shape:p1=build-ran` | `Launch success for patch 1` |
| patch 2 download | `logcat_p2_download.txt` | C2 | `build-ran` | patch 2 downloaded |
| patch 2, 2 launches | `logcat_p2_boot*.txt` | **C3** | `shape:badge=OrderBadge(new)` | `Launch success for patch 2` |
| rollback of patch 2, learn launch | `logcat_rb_learn.txt` | C3 | badge | patch 1 chosen for the next boot |
| 2 launches after | `logcat_rb_boot*.txt` | **C2** | `build-ran`, no badge | `Launch success for patch 1` |

`app_on_patch_boot.png` is the app while running with a patch applied, cropped to the app with the status bar removed. It was taken on patch 1; the two patches draw the same screen, so it does not tell them apart (an earlier `p2_boot.png` was byte-identical and was removed). With the app's images missing the screen may look bare; the shape lines are the evidence.

## Other observations

- **`Unable to check for updates`** in the release log: the CLI's update check runs `git symbolic-ref HEAD`, which fails in the detached CLI checkout. The release and patches went ahead.

## Limits

- **One app, one machine, two edits.** The size ratios come from one build of one app and one sample per edit; sizes were not repeated (the build is deterministic, but that was not re-checked here). The edit that gained, a new class, is one of the two e5 predicted; no multi-file change, dependency bump or rename was run. This does not replace the broader measurement [`snapshot-order-e5`](../snapshot-order-e5/RESULT.md) asked for before enabling ordering.
- **The device checks that the patched code runs, not that it is faster or smaller in memory.** Nothing was measured on the device beyond the shape lines and the updater's launch result. No crash or fallback was seen; none was provoked.
- **Only the arm64 build ran on the phone;** arm32 and x86_64 patches were built and sized but not run.
- **The e5 default for the other cells is unchanged:** this run is the supported cell `314f80c5` (Dart `07733a14`) only.
- **The app is not a clean `new_gallery`:** its images and icon font are missing (above), and `google_fonts` is `6.3.3`. That changes the code size against e5's `new_gallery` (here about 44,000 snapshot objects against 67,763), so sizes here are not comparable to e5's byte counts, only the ratios in kind.
- **The ordering-off patches exist on the local server only (patches 3 and 4 of release `1.0.0+1`, patches 1 and 2 of release `2.0.0+1`);** the server and its data were removed after the run.
- **How the logs were trimmed:** home paths are redacted to `~`; `logcat_*.txt` keep only the `flutter` and `shorebird` tags; text logs are cut at 600 columns with terminal escapes removed; `patch_*_excerpt.txt` keep only the size, ref-order, supplement and warning lines; `release_log_excerpt.txt` holds the head, the identity and ordering lines and the tail of `release.log`. The private key and `secrets.sh` are not copied; `harness/env.sh` sources them.
