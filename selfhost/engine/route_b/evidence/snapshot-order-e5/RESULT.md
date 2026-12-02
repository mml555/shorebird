# Snapshot reference ordering on Android patches: e5 (2026-12-01)

**Result.** With the Dart in the supported engine (`f4d110d2`) ordering made 3 of 5 patches
larger, one of them 22.6 times larger. With Dart `94e55234` (lineage #14, merged as `07733a14`) it is
never larger than no ordering and shrinks the one edit that adds a class to 0.425 of it. Decision for
"e8" (the next engine): see [Recommendation](#recommendation).

## What was measured

`SHOREBIRD_SNAPSHOT_ORDER` makes the Flutter tool pass `--print_ref_order_to` on an Android release and
`--base_ref_order=<the release's file>` on a patch. `gen_snapshot` then numbers the patch's snapshot
objects in the release's order, to make the patch's `libapp.so` closer to the release's and so shrink the
bidiff the updater applies. The updater applies the bidiff and does not read the order, so Android is the only
consumer (iOS Route B patches do not use it). It is off by default today.

Question (step e5): does it shrink Android patches, and what does it cost?

## Method (`run_e5.sh`, copied here with home paths shown as `~`)

- App: Flutter's `dev/integration_tests/new_gallery` (about 1.2 MB of Dart, 67,763 snapshot objects).
- gen_snapshot: the Mac-built `android_release_arm64` one, run under `arch -x86_64`. Flags are what
  `build.dart` passes for a default Android release: `--deterministic --snapshot_kind=app-aot-elf`
  (AGP strips later). Kernel from the same engine's frontend server (`--aot --tfa`, product mode) with the
  engine-built `sky_engine`.
- Release: one build with `--print_ref_order_to=rel.ref`, giving `a.so` and the order file.
- Patch variants, each recompiled from the edited source, then built twice with the same
  gen_snapshot: plain (no flags) and ordered (`--base_ref_order=rel.ref`):
  - e0 no change (a rebuild)
  - e1 one function body (a `debugPrint` added in `main.dart`)
  - e2 a new top-level function, called
  - e3 a new widget class, used
  - e4 an unused `const int` declaration at the top of `pages/home.dart` (shifts every source position after it)
- Patch size: the updater's own `patch` tool (bidiff + zstd, built from `vendor/updater/patch`), release
  `a.so` against the variant's `.so`. Reported in bytes. "ratio" is ordered / plain, so below 1 is a win.
- The measured gen_snapshot was run twice, once per Dart revision, with the other inputs fixed
  (the engine's frontend server and patched SDK stay `7db2878e`'s). The release `a.so` is made by the
  same gen_snapshot as the patches in each run.

## Results

Dart `f4d110d2` (`e5_f4d110d2.log`; the engine `7db2878e` / cell `e6e7c334` as supported today):

| var | edit | plain diff | ordered diff | ratio | match | time plain/ord (s) | RSS plain/ord (MiB) |
|---|---|---:|---:|---:|---|---|---|
| e0 | no change (rebuild) | 498 | 498 | 1.000 | 67763/67763 | 19.49/21.57 | 492/539 |
| e1 | one function body | 268,926 | 365,996 | **1.361** | 67757/67763 | 20.11/22.52 | 493/532 |
| e2 | new function, called | 105,252 | 191,842 | **1.823** | 67757/67763 | 29.77/23.74 | 417/554 |
| e3 | new widget class, used | 1,510,770 | 815,699 | 0.540 | 67751/67763 | 20.62/21.03 | 478/554 |
| e4 | unused decl atop `pages/home.dart` | 14,628 | 330,416 | **22.588** | 67717/67763 | 21.26/21.78 | 474/537 |

Dart `94e55234` (`e5_94e55234.log`; per-run gen_snapshot logs in `logs_94e55234/`):

| var | edit | plain diff | ordered diff | ratio | match | time plain/ord (s) | RSS plain/ord (MiB) |
|---|---|---:|---:|---:|---|---|---|
| e0 | no change (rebuild) | 498 | 498 | 1.000 | 67763/67763 | 21.18/21.91 | 460/557 |
| e1 | one function body | 268,925 | 268,925 | 1.000 | 67763/67763 | 20.62/22.13 | 453/540 |
| e2 | new function, called | 105,251 | 105,251 | 1.000 | 67763/67763 | 22.71/21.95 | 464/563 |
| e3 | new widget class, used | 1,510,366 | 642,019 | **0.425** | 67757/67763 | 22.55/24.09 | 472/534 |
| e4 | unused decl atop `pages/home.dart` | 14,628 | 14,628 | 1.000 | 67763/67763 | 21.51/21.42 | 473/536 |

(The release `libapp.so` is 15,362,288 bytes in both runs; its order file has 67,766 lines, which is the
67,763 objects plus three header and trailer lines. Release build: 21.98 s / 544 MiB at `f4d110d2`,
22.69 s / 528 MiB at `94e55234`.)

Ratios were recomputed from the byte columns and agree with the logs.

### The columns

- **match** is the line gen_snapshot prints for the ordered run, `Ref order: X of Y objects found in the
  --base_ref_order file`: X patch objects whose key was found in the release's order file, over Y objects
  in the patch snapshot. Unmatched objects are the ones the release had no key for: new or renamed ones.
  e0 matches all 67,763. At `f4d110d2` each edit left only 6 to 46 objects unmatched and still lost, because of
  what it did with them (below). At `94e55234` e1, e2 and e4 match every object; e3 has 6 unmatched (the new
  class and its members).
- **Why `f4d110d2` loses.** It moved every unmatched object to the end of its cluster, so one renamed object
  shifted everything after its old place and moved its code away from its callers. And a closure's key held
  its token position, so an edit earlier in a file renamed every closure after it (in e4, all 46 unmatched
  were closures in `home.dart`, moved by 24 positions). Matching a few objects fewer cost more than not ordering.
- **What `94e55234` changes** (lineage #14): an unmatched object stays right after the matched object it followed
  in natural order, and a closure is keyed by its enclosing functions, not its position. The ordered file
  header becomes `v2`; a `v1` file is rejected with a warning and natural order. Hence ordered == plain
  byte for byte in e1, e2, e4 (the natural order was already close to the release's there) and a real
  gain only in e3, where the new class used to push 1.5 MB of diff by shifting objects.
- **Time and memory.** Ordering costs about +1 to 2 s (about +5 to
  10 percent of a 20 to 22 s run) and about +40 to 90 MiB of peak RSS (+8 to 20 percent of 450 to 550 MiB), with both
  revisions alike. One outlier, e2 plain at `f4d110d2` (29.77 s), is slower than its ordered run, so a timing is noise of
  that size; each cell is one sample. The key building and sort are the likely source of the extra time and memory (not profiled).
- Plain sizes differ by at most 404 bytes between the two runs (e3: 1,510,770 against 1,510,366): the release
  and patch snapshots were each built by a different gen_snapshot, and the release `a.so` differs with it.
  Compare ratios inside a run, not diffs across runs.

## What each Dart revision is

Repository `mml555/dart-sdk-shorebird-lineage`, branch `selfhost/dart-3.14`.

| revision | what it is |
|---|---|
| `f4d110d2` | merge of #13 (`ref-order-tts-key`); includes #12. The Dart in engine `7db2878e` (Flutter 3.50.1, cell `e6e7c334`). Ref ordering exists and is off unless `SHOREBIRD_SNAPSHOT_ORDER`. |
| `94e55234` | child of `f4d110d2`: the head of lineage #14's branch (two commits: `f630ce45` "keep unmatched objects in place; name closures without positions", then `94e55234` "test that a v1 file is rejected; wrap two long lines"). Changes 4 files under `runtime/vm` (+133/-17). |
| `07733a14` | the merge of #14 (2026-12-01). Its parents are `f4d110d2` and `94e55234`, and its tree is identical to `94e55234`'s (checked with `git rev-parse <rev>^{tree}`). So the measured revision is the same code as `07733a14`, the DEPS bump planned for the next engine promotion. |

So: `94e55234` is `f4d110d2` plus #14, and it is what `07733a14` contains.

## Caveats

- One app (`new_gallery`), one machine (the owner's Mac), one run per cell. Sizes are deterministic
  (`--deterministic`, and e0 matches to the byte); times and RSS are single samples.
- Five synthetic edits, not a sample of real histories. A patch that touches many files or bumps a
  dependency (the "wide" case in the design) was not measured. The one case with a gain, e3, is the case
  that already had the largest diff.
- The kernel is produced by `frontend_server_aot` from the engine's `7db2878e` build in both runs; only
  `gen_snapshot` changes between them. gen_snapshot for `94e55234` is a Mac build of that Dart in the same
  engine tree (`gs/gen_snapshot.94e55234`, not committed here). It is x86_64 under Rosetta, as the Android arm64
  gen_snapshot is on this host.
- Releases here were built with `--print_ref_order_to` only (as the tool does) and patches were built by
  hand-editing source and calling gen_snapshot directly, not through `shorebird release/patch android`. The
  tool-level wiring (supplement artifact upload, `SHOREBIRD_RELEASE_SUPPLEMENT_DIR`, server storage of
  `android_supplement`) is not exercised.
- Not measured: that a patch built with ordering applies and boots on a device. Size only.
- Only the root loading unit is ordered; closures nested more than 32 deep, and the other known key limits in
  `tmp/ref_order_design.md`, lower the match rate only.
- `e5.log` in the source directory was a copy of the `f4d110d2` log and is not duplicated here.
- `check_snapshot_order.sh` (in `selfhost/engine/route_b/mint/`) checks correctness (idempotent, deterministic,
  bad base files fall back); it does not measure size, which is what this record is for.

## Recommendation

Keep `SHOREBIRD_SNAPSHOT_ORDER` off on the current engine (`7db2878e`, Dart `f4d110d2`): turning it on makes most
edits' patches larger, up to 22.6 times. Enable it only in an engine whose Dart has `07733a14` (`94e55234`) or
later, after the e8 engine promotion, a rerun of `check_snapshot_order.sh --run` against that engine's gen_snapshot, and a
device run of an ordered Android patch; the measured gain is real but narrow (no loss, 0.425x on a new-class edit,
neutral elsewhere), so the CLI setting it is the owner's call and can follow the engine without rush.

## Files

| file | content |
|---|---|
| `run_e5.sh` | the measurement script; `GS=<gen_snapshot>` selects the build |
| `e5_f4d110d2.log` | its output with gen_snapshot at `f4d110d2` |
| `e5_94e55234.log` | its output with gen_snapshot at `94e55234` |
| `logs_94e55234/` | per-run `/usr/bin/time -l` and ref-order lines of the second run (plain, ordered, release). The `f4d110d2` per-run logs were overwritten by the second run |
