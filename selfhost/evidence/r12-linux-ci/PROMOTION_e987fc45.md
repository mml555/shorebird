<!-- cspell:words ARMB -->
# Cell e987fc45 (engine 93adf4fb, analysis 25): the promotion chain, run once on ci-build

All dates are 2026-11-29, UTC throughout. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-e987fc45` on ci-build, a workspace cloned from `promo-c9208259` (stated by the minting session's `notes.md`; the clone script's log and whether the ledger was emptied were not checked for this record).

This is a compiler-only re-cell over the same engine, and it supersedes cell `c9208259`:

- engine `93adf4fb25a26fe25e07bf953af33c0a48c435f2`, unchanged;
- Dart `e3f6fa90c141db6511844691bb58ca392ddda7da`, unchanged;
- updater `64a458f034c86bca2eff6541a19d73781728b18f` and fallback engine `f0a7d29193ea6e077e02080a3511b405a4401b6f`, unchanged;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is new: it carries analysis 25 (#316), which narrows an await of a provable `_Future` (#289, fix 2).

The descriptor [`cell_manifests/e987fc45....v2`](../../engine/route_b/cell_manifests/e987fc45b94a695ca7033d2957064b5bb0ecb11a.v2) differs from `c9208259`'s in one line, the compiler archive line (checked with `diff` of the two files in this repository).

    cell address       e987fc45b94a695ca7033d2957064b5bb0ecb11a   route-b-cell-v2, macos-ios-android, 30 members
    flutter_revision   38eec0481707dd785befa219edf7fb1141df901e   shorebird-flutter: parent is the engine commit 93adf4fb itself; delta = bin/internal/engine.version only
    engine bytes       93adf4fb25a26fe25e07bf953af33c0a48c435f2   unchanged
    fallback           f0a7d29193ea6e077e02080a3511b405a4401b6f   unchanged
    dart               e3f6fa90c141db6511844691bb58ca392ddda7da   unchanged
    compiler archive   bce907287374284675c092437693c10f67692802f20b800d07fd6b51a95fefd0   19948671 B; route_b_analyze.aot 5fcc335e806c838d03f74a626cc095e55413d3f1b33db3c79012dc66ba6d263d
    updater_revision   64a458f034c86bca2eff6541a19d73781728b18f   unchanged

The selector `38eec048` was read with `git ls-remote` and `gh api` (2026-11-28):

- branch `selfhost/3.50-cell-e987fc45`, tag `selfhost-flutter-cell-e987fc45` (annotated tag object `a2b504d6`, peeled to `38eec048`);
- commit date 2026-11-29T00:11:28Z, tree `e534d9cc`, parent the engine commit `93adf4fb`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #321 (merge `c794c10a3e0b29ec420bc4a12e6cf91463245d9c`, merged 2026-11-29T02:52:51Z), which sets `bin/internal/flutter.version` to `38eec048`. #320 (`6771232b`) is what let the mint scripts re-cell over an installed engine. The analyzer change is #316 (merge `71752de9`, merged 2026-11-27T22:18:56Z).

The CLI under test was `312e26d259cc38788bd61d47688dd2eea4b5a298`, the head of #321 (the discovery log's `cloned at` line). The record's `cli_revision` is the merge, `c794c10a`. Both have the same `packages/shorebird_cli` tree (`edc0ffc36836`), the same `bin/internal` tree (`ddf551082d3d`) and the same `packages/code_push_server` tree (`0c1cb168e9d3`), checked with `git rev-parse <rev>:<path>`. So the pin is the CLI the chain ran. The previous pin's trees were `9b4f836e`, `58bdb1f8` and `afba38b5`.

## What was minted

The cell was minted with helpers `71752de92f3252f2b1d288d4d216667e86a94beb` (`out/helpers.sha` of the mint, which is #316's merge), the `route-b-cell-v2` scope `macos-ios-android`, 30 members. The address is the first 40 hex digits of the descriptor's sha256 (`e987fc45b94a695ca7033d2957064b5bb0ecb11ad5c55892a988c3793e180a0e`, 4141 B; `shasum -a 256` of the file in this repository agrees). The compiler archive is the one in the mint's overlay (`ov-mint/.../e987fc45.../route-b-compiler-darwin-arm64.zip`): 19948671 B, sha256 `bce90728...`, which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`5fcc335e...`). `analysisVersion` in `selfhost/engine/route_b/coverage/analyze_coverage.dart` at the merge is 25; the `.aot` was not run to read its own version.

The overlay's `PROVENANCE.txt` in the mint (`ov-mint`) still lists the compiler archive as `8fc97128...` and was built 2026-11-27T15:41:14Z: it is engine `93adf4fb`'s file, copied byte for byte under the cell path as an extra (as `stage_mint.sh` does for every engine file that is not a cell member). Its hashes are right for the engine-level paths it names (`93adf4fb/route-b-compiler-darwin-arm64.zip` is still `8fc97128...`), but it does not describe the cell's own compiler archive, `bce90728...`, which the descriptor lists. A patch resolves its compiler by the cell address, so it gets `bce90728...`. The mint's `hydrate.log` (2026-11-28) passes the distribution checks on the repacked assets (`MANIFEST.sha256` verifies every file, the descriptor recomputes to `e987fc45`, 30 of 30 members match, `verify_cell_members` 30/30, the 26 host files extract); it does not say whether it read the local `repack/dist` or the published release. `audit_route_b_compiler.sh` was not run for this record (the logs are not in this repository).

The release is `cell-e987fc45` on `mml555/shorebird`. From `gh release view cell-e987fc45`: `createdAt` 2026-11-29T00:13:24Z, `publishedAt` 2026-11-29T00:31:34Z, target `312e26d2` (the head of #321), not a prerelease. `files.sha256` and `PARTS.sha256` were uploaded 00:21Z, the two parts at 00:29Z and 00:31Z. `LAYOUT.txt`, `CELL.txt`, `MANIFEST.sha256` and `cell_manifest.v2` were uploaded at 02:49:46Z to 02:49:47Z, the cell tar at 02:52:52Z and `host-extras` at 02:53:11Z (asset `updatedAt`), after the chain ran. The chain's bootstrap closure does not use the two tars (it reads the overlay's `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build).

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell-e987fc45....tar` (the 30 addressed members) | 750415872 | `ed08861ec3c7fddc98b54641d0584fbc5654907b58d42cd4eab53d778507c22e` |
| `host-extras-e987fc45....tar` (26 unaddressed host files; additive) | 848965120 | `d416c038f18ed6b3dacdc236fefe2ccc463d1b3d8544579c78dc71043920d233` |
| `cell_manifest.v2` | 4141 | `e987fc45b94a695ca7033d2957064b5bb0ecb11ad5c55892a988c3793e180a0e` |
| `LAYOUT.txt` | 5990 | `42fa9635763a39987e8dac29cb9a4d50062c7868e33c49eb8349d922b71dd2ca` |
| `CELL.txt` | 386 | `beb5c3fda2c519e7052e1c89d4da03f7eed817f78504526ed7cbf6aeac59c5ac` |
| `MANIFEST.sha256` | 276 | `5a4d5fff8b8e17f8625a943ede5f6da9c83ada2931c12fcb6f6251e1700d0169` |
| `PARTS.sha256` | 248 | `6a72f0d18d6dcd01e3c4014641a8068145762b64e22da1f1dff723c95045d3a1` |
| `files.sha256` | 19237 | `71c92651847c61d9d555b4c2ae363737a796236ff204931f5579f5f74ac7cd50` |
| the 100-file overlay: `.tar.part-aa` | 1992294400 | `f24f2735179e4791c904e34461a1cfd273f094feadacf8fd77997e035cc391c6` |
| `.tar.part-ab` | 1258710016 | `4342c55fcf5ab108e8c6b8bdf138984d3fca3669997856c001df3fc247247296` |
| the parts joined | | `5ff6999e6ddc4ecf6f261c6a7adb1bd08024e9ac4526ff471354b95621895653`, as the release notes give it (not recomputed) |

Sizes and digests are GitHub's (`gh release view`, 2026-11-28). The cell tar, the host extras, the descriptor and `LAYOUT.txt` digests equal the minting session's `notes.md`; `CELL.txt` and `MANIFEST.sha256` were compared to the mint's `repack/dist` only by size. The tars were not downloaded and hashed here.

## Gates

`chain.log` runs from 00:44:57Z to `CHAIN_DONE` 01:19:15Z. Arm B ran as a fresh container from 02:05:32Z to 02:15:38Z (`ARMB_DONE` 02:16:10Z). The evidence is in [`promotion-e987fc45/`](promotion-e987fc45/) (copied read-only from ci-build, the same file set as `promotion-c9208259/`: the 15 files of `evidence/`, the `arms/` trees, and the three logs `chain.log`, `armA.log` and `armB.log`).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `38eec048` served at `refs/heads/selfhost/3.50-cell-e987fc45` | `chain.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `e987fc45b94a695ca7033d2957064b5bb0ecb11a` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227472064 B, sha `ed82214a...`) and `engine_stamp.json` (246 B, sha `374e3be9...`). Proxy mapping `b47efa22...` -> `371f7720` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 38eec048 -> e987fc45`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 00:49:10Z to 00:52:56Z), `Flutter 3.50.1-0.0.pre-278`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/`, 0 non-overlay 200s | `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `c9208259` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 01:08:33Z to 01:18:50Z). 39 requests, 37 overlay hits, 0 `/gcs/`, 0 non-overlay 200s. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`), fresh container, exit 0. Arm 3 refused the chooser by name (exit 64). 39 requests, 37 overlay hits, 0 `/gcs/`, 0 non-overlay 200s | `armB.log`, `armB_access.txt`, `arms/arm-B` |

The request counts are the access logs' `handled request` lines, counted by `status`, by the `X-Overlay: hit` response header and by the `/gcs/` URI prefix, as `PROMOTION_c9208259.md` counted them (re-counted here with a script over both sets of copied logs). Every count equals `c9208259`'s, file by file: boot 7 (5 x 200, 2 x 502), discovery 36 (35, 1), arm A 39 (37, 2), arm B 39 (37, 2). What the 502s are was not checked for this run; for `c9208259` they were `GET /`, the harness's probe. Bootstrap discovery added 0 closure rows. The discovery log shows the container being recreated because its environment named an older revision of the CLI (`4a3adb1d`, wanted `312e26d2`), then running at `312e26d2`.

The Linux chain does not run the darwin compiler archive, the only thing this cell changes. It shows that the new descriptor and its selector bootstrap and run the same way as `c9208259`'s; it does not exercise analysis 25.

## Engine and updater

Neither moved (`93adf4fb`, updater `64a458f0`), so `engine_updater_evidence_guard.sh` was not re-run. The `f2458551` run applies: [`promotion-f2458551/engine_updater_evidence_guard.txt`](promotion-f2458551/engine_updater_evidence_guard.txt).

## Device run

The iPhone 7 run is [`ios-cell-e987fc45`](../../engine/route_b/evidence/ios-cell-e987fc45/RESULT.md) (2026-11-28, Mac clock): app `dev.selfhost.untab` release `1.0.0+81`, signed patch, CLI `312e26d2`. The trio patch (`p03` + `p16` + `p29` + `p07`, with the await loop) was published as patch 1 and applied 3/3 on all five launches that followed (`current_patch_number: Some(1)`, `count` 10 to 50, `events` `e10` to `e50`). The patch log says `[route-b] resolved compiler for engine e987fc45...`. The combo was refused with exit 70 (the default SDK set does not keep `Iterable.map` and `toList`; an app opts in), and `p20` and `p30` were refused, as expected. The rollback step exited 64 because patch 2 never existed (a harness sequencing artifact). This is a regression check on the new cell; it does not set analysis 25 against `c9208259`'s analyzer, which #316's unit tests do.

No Android run was made for this cell.

## Record checks

`tool/check_supported_state_record.sh` is run on this record's final text; see the PR body for the result. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- Unsigned patches, forged patches and Android were not run on this cell. The `c9208259` runs on the same engine are not repeated here.
- The items still open from `PROMOTION_f2458551.md`:
  - port the post-step-7 failure check into `selfhost/ci`;
  - make shorebird-flutter's `selfhost-engine-mirror` action read an overlay in parts;
  - re-read the updater's #453-#455 behaviour for `64a458f0`.
