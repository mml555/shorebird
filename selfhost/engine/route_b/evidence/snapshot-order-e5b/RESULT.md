# Snapshot reference ordering on Android patches: e5b, the broader measurement (2026-12-11)

**Ordering made one patch LARGER than plain.** In `flutter_gallery`, edit e1 (one function body) the ordered patch is
381,859 bytes against 381,292 plain (ratio 1.001, +567 B) unstripped, and 344,680 against 343,785 stripped (1.003, +895 B).
It is the only cell of 15 that changed code where ordered was larger; it is small, repeatable (same size in both builds) and not a 22x loss like
`f4d110d2` in [e5](../snapshot-order-e5/RESULT.md). Everything else is equal to plain or smaller.

**Result.** On the current engine, with the Dart in cell `992d30f0`, ordered/plain stripped patch size ranged from 0.686
(a new widget class) to 1.003 (above), over 2 apps and 8 edit kinds that change code (plus a no-change rebuild). Of the 15 cells that changed code, ordered and plain are the same size in 9, smaller in 5 and larger in 1. The 3 cells that changed no code (e0 in both apps, and d1 on new_gallery) are 506, 398 and 506 bytes either way and are listed apart. Gains come mostly from
edits that add or move many objects (a new class, a change across three files).
Every cell was built twice from a fresh kernel and the two `.so` files were byte-identical (a determinism check on one machine only, not an independent confirmation of any ratio, the 1.003 included).

## What was measured

Same question and method as [e5](../snapshot-order-e5/RESULT.md) (read its Method first): plain gen_snapshot (no ordering flags)
against ordered (the release is built with `--print_ref_order_to=rel.ref`, the patch with `--base_ref_order=rel.ref`); patch size is
the updater's own `patch` tool (bidiff + zstd, release `.so` against the variant's `.so`), on the `.so` as gen_snapshot writes it and on
the same file stripped with the NDK 28.2 `llvm-strip --strip-unneeded` (AGP's exact flags were not checked). The CLI diffs the stripped
copy from the AAB, so the stripped columns are the ones that match what a patch is built from. "ratio" is ordered / plain; below 1 is a win.

- Engine `c15dd1de258307af4f5c6523bf9f0b11ea33cc32` (Flutter 3.50.2, Dart `52375874b0e4074147b0bdf08f499f2cb5ec51bd`, 3.14.2), cell
  `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a`, shorebird-flutter `273720ba`. The engine tree is `~/shorebird-engine/flutter-350`
  at `c15dd1de`; its `engine_stamp.json` names that revision.
- gen_snapshot: that tree's `out/android_release_arm64/clang_x64/gen_snapshot` (x86_64, run under `arch -x86_64`), sha256
  `b7bbef1a62ce8637c4d4fb3a6dbca27def88fa883d645734b5413786421dd88d`; `--version` prints `3.14.2 (stable) (Thu Dec 10 14:28:19 2026 -0500)`,
  the commit date of `52375874`. Flags as e5: `--deterministic --snapshot_kind=app-aot-elf`.
- Kernel: that tree's `host_release_arm64` frontend server (`--aot --tfa`, product mode) with the engine-built `sky_engine`.
- Diff tool: the `patch` binary of the e5 run (built from the updater's `patch` crate), sha256
  `5aead6824ded5d4561ab827dee38597c4adce8851f60b06c38a4c2e32f1f4038`. It is not rebuilt at the updater revision of this engine (`d19ecdf6`).
- Apps (both copied from the `c15dd1de` tree, `dev/integration_tests/`, with `resolution: workspace` and `dev_dependencies` removed and
  `dart pub get --offline` run against the pub cache):
  - `new_gallery` (Flutter's gallery, 1.2 MB of Dart, 68,768 snapshot objects). The same app as e5.
  - `flutter_gallery` (Flutter's older gallery with the demos, shrine, pesto and so on, 0.67 MB of Dart, 48,971 objects). A different codebase.
- Edit kinds (`edit.py`): e0 none (a rebuild); e1 a `debugPrint` added in one function body; e2 a new top-level function, called; e3 a new
  widget class, used; e4 an unused `const int` at the top of the large `home.dart` (shifts every source position after it);
  **m1 a multi-file change** (a new function inserted before the first class in three other files, called from `main.dart`); **d1 a dependency
  bump** (below); **r1 a renamed class** (`CategoryListItem` to `CategoryTile`, `GalleryHome` to `GalleryLanding`, across all of `lib/`)
  **and a renamed private method** in one file; **s1 a UI string change** (no asset touched; one string in a localization or `Text`).
- The release uses older versions of four packages (`async` 2.13.0, `url_launcher_android` 6.3.28, `video_player` 2.11.0, `google_fonts` 6.3.3),
  by pointing `package_config.json` at the older directories already in the pub cache. d1 is the patch built with the newer ones (the versions
  `pub get` resolved: `async` 2.13.1, `url_launcher_android` 6.3.35, `video_player` 2.11.1; only the ones the app has). d2 (new_gallery only) bumps
  `google_fonts` 6.3.3 to 9.0.0. [`bump_diffs.txt`](bump_diffs.txt) lists how much each pair differs in `lib/`; it was made by hand after the run, with `diff -rq` and `diff -r` over the pub cache directories of each pair, because the loop in the run as executed skipped the last line of `d1.txt` and `d2.txt` (no trailing newline; fixed in the committed script, which has not been run).
- Repeats: every release and every cell (plain and ordered) was built twice, each time from a fresh kernel compile. The two builds gave
  **byte-identical `.so` files in every cell** (the "repeat bytes" column), and both releases and their order files were identical. Times and memory are not reported
  (two apps ran at once, so timings are noisy).

## Results

Ordered / plain bytes of the bidiff patch, build 1 (build 2 is the same in every row; sizes are in `e5b.log`). "match" is gen_snapshot's
`Ref order: X of Y objects found` for the ordered patch.

### new_gallery (release `.so` 15,621,960 B, 10,486,744 B stripped)

| var | edit | plain | ordered | ratio | stripped plain | stripped ordered | stripped ratio | match |
|---|---|---:|---:|---:|---:|---:|---:|---|
| e0 | no change (rebuild) | 506 | 506 | 1.000 | 350 | 350 | 1.000 | 68768/68768 |
| e1 | one function body | 289,020 | 289,020 | 1.000 | 272,350 | 272,350 | 1.000 | 68768/68768 |
| e2 | new function, called | 110,291 | 110,291 | 1.000 | 93,292 | 93,292 | 1.000 | 68768/68768 |
| e3 | new widget class, used | 1,213,252 | 689,083 | 0.568 | 885,300 | 607,092 | 0.686 | 68644/68768 |
| e4 | unused decl atop `pages/home.dart` | 14,970 | 14,970 | 1.000 | 14,055 | 14,055 | 1.000 | 68768/68768 |
| m1 | three files changed | 2,073,241 | 1,892,754 | 0.913 | 1,387,186 | 1,306,525 | 0.942 | 47484/68768 |
| d1 | dependency bump (`async`, `url_launcher_android`) | 506 | 506 | 1.000 | 350 | 350 | 1.000 | 68768/68768 |
| r1 | renamed class and method | 31,956 | 31,956 | 1.000 | 20,982 | 20,982 | 1.000 | 68758/68768 |
| s1 | one UI string | 372,068 | 372,068 | 1.000 | 352,623 | 352,623 | 1.000 | 68768/68768 |
| d2 | `google_fonts` 6.3.3 to 9.0.0 | not built | | | | | | |

### flutter_gallery (release `.so` 12,107,920 B, 8,389,592 B stripped)

| var | edit | plain | ordered | ratio | stripped plain | stripped ordered | stripped ratio | match |
|---|---|---:|---:|---:|---:|---:|---:|---|
| e0 | no change (rebuild) | 398 | 398 | 1.000 | 286 | 286 | 1.000 | 48971/48971 |
| e1 | one function body | 381,292 | 381,859 | **1.001** | 343,785 | 344,680 | **1.003** | 48971/48972 |
| e2 | new function, called | 249,387 | 247,395 | 0.992 | 211,507 | 209,748 | 0.992 | 48971/48972 |
| e3 | new widget class, used | 1,323,326 | 665,409 | 0.503 | 869,987 | 597,629 | 0.687 | 48964/48973 |
| e4 | unused decl atop `gallery/home.dart` | 904 | 904 | 1.000 | 446 | 446 | 1.000 | 48971/48971 |
| m1 | three files changed | 1,727,752 | 1,603,315 | 0.928 | 1,162,490 | 1,106,327 | 0.952 | 32155/48979 |
| d1 | dependency bump (`url_launcher_android`, `video_player`) | 12,506 | 12,506 | 1.000 | 11,876 | 11,876 | 1.000 | 48971/48971 |
| r1 | renamed class and method | 131,991 | 131,991 | 1.000 | 121,403 | 121,403 | 1.000 | 48964/48971 |
| s1 | one UI string | 132,383 | 132,383 | 1.000 | 132,272 | 132,272 | 1.000 | 48971/48971 |

Best stripped ratio 0.686 (new_gallery e3) and 0.687 (flutter_gallery e3, and 0.503 unstripped); worst 1.003 (flutter_gallery e1).
Cells where ordered is not the same size as plain: new_gallery e3, m1; flutter_gallery e1 (larger), e2, e3, m1.

## What this says and does not say

- The loss pattern of `f4d110d2` (3 of 5 edits larger, up to 22.6x) does not appear on this Dart: the one loss is 0.1 to 0.3 percent.
- Gains are largest where an edit adds or moves many objects (a small one, 0.992, also came with one new function): a new class (about 0.5 to 0.7) and edits in three files (about 0.91 to 0.95).
  For a one-body edit, a new function, a rename, a string, an unused declaration and a rebuild ordering changes nothing or by under 1 percent.
- The flutter_gallery e1 loss is small and real (same in both builds). Its cause was not investigated; `match` shows one object unmatched
  (48971 of 48972), but flutter_gallery e2 (a gain, 0.992) shows the same count, so that is not an explanation. Unexplained.
- In `new_gallery` the d1 bump produced a patch the size of the no-change rebuild (506 B): the packages that changed
  (`async`, `url_launcher_android`) contribute no code to this app's compiled snapshot (inferred: the kernel compile of `main.dart` has no plugin
  registrant, and the patch equals the rebuild), so that row says nothing about bumps. In `flutter_gallery` the bump changed the snapshot (12.5 KB), and ordering made no difference to it.
- A dependency bump that reorders or adds many objects (a major version) was not measured: the only one tried, `google_fonts` 9.0.0 (d2), does not compile
  against `new_gallery` (the frontend server reported `Error: Member not found: 'GoogleFonts.robotoCondensed'.` in `lib/studies/rally/app.dart`, `lib/studies/fortnightly/shared.dart` and elsewhere, and `The argument type 'TextTheme' can't be assigned to the parameter type 'TextTheme?'.` in `lib/studies/crane/theme.dart`; the log line in `e5b.log` caught the wrong lines of the compiler output, and these were read from its `fe.log` afterwards), as a real bump would also break the app's source.

## Not measured

- That an ordered patch applies and boots on a device (size only; the 2026-12-07 device run on cell `314f80c5` is a separate record).
- Releases built without ordering and then a patch with it (the real world for releases shipped before ordering was on): the CLI builds such a patch
  without `--base_ref_order`, which is the plain case here by the source reading in STATUS.md; not measured.
- More than two apps, real commit histories, a major-version dependency bump that compiles, arm32/x64 Android, timing and memory (the apps ran two at a time).
- Dart `07733a14` (the first engines that had ordering on) on these apps; only `52375874` was run.
- The diff tool was the e5 `patch` binary, not one rebuilt at `d19ecdf6`.
- AGP's exact strip flags.

## Setup and reproducing

`run_e5b.sh` runs for real by default; it writes only under `$WORK` (default `~/Developer/shorebird-wt/e5b-work`, which must hold `apps/<app>` copies
prepared as above and `bin/patch`) and holds `~/Developer/shorebird-wt/tmp/heavy.lock`. Two apps run at once. After this run one line was
changed: `A` and `D` in `run_app` were `local`, so the EXIT trap that restores `lib/` failed with `A: unbound variable` (visible at the end of `e5b.log`; the
measurement had finished, and `lib/` was restored by hand). The kernel of the d2 cell failed, as above; its rows say `KERNEL_FAILED` in `results.tsv`.

## Files

| file | content |
|---|---|
| `run_e5b.sh` | the measurement script |
| `edit.py` | the per-variant source edits |
| `e5b.log` | its full output, home paths shown as `~` |
| `results.tsv` | one row per cell and build: app, variant, build, plain, ordered, stripped plain, stripped ordered, match, repeat compare (plain, ordered) |
| `bump_diffs.txt` | size of each dependency pair's difference in `lib/` |
