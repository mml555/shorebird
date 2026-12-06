<!-- cspell:words ARMB -->
# Cell 314f80c5 (engine 8aaf1a53, Flutter 3.50.1): the promotion chain, run once on ci-build

All dates are 2026-12-06, UTC throughout. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-314f80c5` on ci-build, a workspace cloned from `promo-70f295fa`, as the person who ran it states; the clone script's own log was not checked for this record.

This is a new engine, and the cell supersedes `70f295fa`:

- engine `8aaf1a53f15eabf8736e02f895f55122b57a472d` (mml555/shorebird-flutter #37 to #39, merged into `selfhost/engine-next`; Flutter 3.50.1, the same line as before), was `bbe9ed8e`. It carries the updater below, an SPKI `patch_public_key`, and a patched shorebird.yaml that is never served;
- Dart `07733a14036c1fbafbef5efb7f97c8c128b5b6bc`, unchanged (the DEPS of `8aaf1a53`, read with `gh api`);
- updater `bbe1111c9febfb7cf2724089da30f4402d0ba0bc`, was `ae2b78b3` (the DEPS of `8aaf1a53`, read with `gh api`): crash reporting from shorebird.yaml, hybrid post-quantum TLS on Windows and Linux, and the next-boot assets root;
- fallback engine `12266459c26067c9772a6e175db6163007032885`, unchanged;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/314f80c5....v2`](../../engine/route_b/cell_manifests/314f80c580a9029cbe0c558eaad58602eca926c1.v2): 4141 B, `route-b-cell-v2`, `macos-ios-android`, 30 members. `shasum -a 256` of the file in this repository is `314f80c580a9029cbe0c558eaad58602eca926c10ed8451257dde7c578ab55c6`, the release asset's digest. The address is its first 40 hex digits. Its compiler line is `c1fc8f439b3d1c181bd4b4428f40c41dcded10111bbbbb22338422e29354adda`.

The selector `928dcecd` was read with `git ls-remote` and `gh api` (2026-12-06):

- branch `selfhost/3.50.1-cell-314f80c5`, tag `selfhost-flutter-cell-314f80c5` (annotated tag object `878bb4de`, peeled to `928dcecd`);
- commit date 2026-12-06T20:10:59Z, tree `c82f0220`, parent the engine commit `8aaf1a53`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #423 (merge `f1b9f8dee774e57afeb0e95f64db5cb52d952a3d`), which sets `bin/internal/flutter.version` to `928dcecd`.

The CLI under test was `8b642270084f1a63387aca816964d64073f51043`, the head of #423 (the discovery log's `cloned at` line). The record's `cli_revision` is the merge, `f1b9f8de`. Both have the same `packages/shorebird_cli` tree (`4125aade`), the same `bin/internal` tree (`e69cba2a`) and the same `packages/code_push_server` tree (`955df638`), checked with `git rev-parse <rev>:<path>`. The previous pin (`193bb83c`) had `packages/shorebird_cli` `cd2a75ca`, `bin/internal` `636e87b1` and `packages/code_push_server` `5a59ea38`: every PR merged between #402 and #423 is in the difference, not only the cell selection.

## What was minted

The mint's own logs are not in this repository, so this section reads the published and local artifacts only.

The compiler archive was read from the mint's input directory: 19954987 B, sha256 `c1fc8f43...`, which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`4b0197ff...`); the archive's `PROVENANCE.txt` lists the same digest, engine `8aaf1a53`, Dart `07733a14`, built 2026-12-06T19:49:18Z, `host_release_arm64_ddm`. The `.aot` was not run to read its own `analysisVersion`. The mint's audit logs were not read for this record; `audit_route_b_compiler.sh` was not run.

The release is `cell-314f80c5` on `mml555/shorebird`. From `gh release view cell-314f80c5`: `createdAt` 2026-12-06T20:11:55Z, `publishedAt` 20:24:53Z, target `8b642270` (the head of #423), not a prerelease. The engine release is `engine-8aaf1a53f15eabf8736e02f895f55122b57a472d` on `mml555/shorebird-flutter` (published 20:04:08Z; 7 assets).

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `314f80c580a9029cbe0c558eaad58602eca926c10ed8451257dde7c578ab55c6` |
| `MANIFEST.sha256` | 276 | `39efa013277f87be7bd7ab1067f688cc0ada2806906a19beae892e83932f601f` |
| `cell-314f80c5....tar` (the 30 members) | 751576064 | `abac760a864b36d1aed2f37cdbca992254c1a82d4121bb9e4f2462f8730d7154` |
| `host-extras-314f80c5....tar` | 850344960 | `c347065e8378d8cc1859d774c83d3801f304315c7d1e6fddc3a160b9981df2ad` |
| `LAYOUT.txt` | 5990 | `b019636f6afebb96fb8d5162bc9458790a10144951e047b4f99974fc42af955e` |
| `CELL.txt` | 386 | `c56a012e162f0310ebdd6a31ae46e6b64d2ea7344ee9dd5f73807de87f394cb4` |
| `PARTS.sha256` | 248 | `29e186d0dbf172978ada2180a1f2d512646814533f219e15203e706cc3edc997` |
| `files.sha256` | 19237 | `4fbd4eaa3131556cf6171ca5372d2c84e1eff13d50904604e27a272ef7484c34` |
| `cell-314f80c5....tar.part-aa` | 1992294400 | `02abc6c09ccbb2df4dc81a6fc456d10e4713293ae00aaef38eaaf6bfe54733ed` |
| `cell-314f80c5....tar.part-ab` | 1263773696 | `333e8f6c7ffdf292b98da0bf12b31f804351e94c804ceb110c37088c16013b81` |
| the parts joined (the full overlay) | 3256068096 (the sum) | `8f5240e586f3b9e66fe76e2dceac7023fdb08cc18a5e6f1b21cd60a66a76a764`, from the release notes (not recomputed) |

Sizes and digests are GitHub's (`gh release view`, 2026-12-06). The five digests the upload printed (part-ab, host-extras, `cell_manifest.v2`, `MANIFEST.sha256`, `PARTS.sha256`) equal GitHub's. Nothing was downloaded and hashed for this record.

While the chain and arm B ran, the release carried only the parts, `files.sha256` and `PARTS.sha256` (uploaded 20:15:11Z, before the chain's first step at 21:24:05Z). `repack.sh --run` added the cell tar, the `host-extras` tar, `LAYOUT.txt`, `CELL.txt`, `cell_manifest.v2` and `MANIFEST.sha256` at 22:06:53Z-22:06:54Z, after `ARMB_DONE` (22:05:24Z). `bootstrap_closure.tsv` names `cell-314f80c5....tar` as the source URL of `engine_stamp.json` (and `.tar.part-*` for the Dart SDK zip). The chain's bootstrap closure does not download them: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build.

## Gates

`chain.log` runs from 21:24:05Z to `CHAIN_DONE` 21:53:33Z. Arm B ran as a fresh container from 21:55:02Z to 22:04:27Z (`ARMB_DONE` 22:05:24Z). The evidence is in [`promotion-314f80c5/`](promotion-314f80c5/) (copied from ci-build, the same 50-file set as `promotion-70f295fa/`: the files of `evidence/`, the `arms/` trees, and the three logs `chain.log`, `armA.log` and `armB.log`).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `928dcecd` served at `refs/heads/selfhost/3.50.1-cell-314f80c5` | `chain.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `314f80c580a9029cbe0c558eaad58602eca926c1` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227535394 B, sha `f61f8010...`) and `engine_stamp.json` (246 B, sha `969c1515...`). Proxy mapping `18a512b2...` -> `4d357148` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 928dcecd -> 314f80c5`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 21:28:17Z to 21:31:15Z), `Flutter 3.50.2-0.0.pre-552`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/` | `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `70f295fa` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 21:43:23Z to 21:52:58Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`: 0.8.1+1 and 1.0.0+1), fresh container, exit 0. 39 requests, 37 overlay hits, 0 `/gcs/` | `armB.log`, `armB_access.txt`, `arms/arm-B` |

## Request counts against `70f295fa`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_70f295fa.md` counted them, over the copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`). I re-counted `70f295fa`'s copied logs with the same command. The overlay hits are the 200s.

| Log | `70f295fa`: requests (200 / 502), overlay hits, `/gcs/` | `314f80c5`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. Every non-200 is a 502 (the status counts above); the URIs of the 502s were not read one by one for this record. The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `70f295fa`, none of it in the counts:

- the closure rows' digests and the proxy mapping, as a new engine requires. The Dart SDK zip is 227535394 B in both, but its sha256 differs (`f61f8010...` here, `d46cdfcc...` there) although the Dart revision is the same;
- the version string printed in the bootstrap: `Flutter 3.50.2-0.0.pre-552` here, `3.50.2-0.0.pre-541` there (the same naming rule: the selector is 552 commits past the `3.50.1` tag).

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run the same way as `70f295fa`'s; it does not exercise the compiler, the updater's crash reporting or post-quantum TLS, asset patching, or any device.

## Engine and updater

The updater moved (`ae2b78b3` to `bbe1111c`) and so did the engine. This record moves the pin with them: `vendor/updater` is re-vendored at `bbe1111c` (`VENDOR.md`), and `updater_revision` is `bbe1111c9feb` in `compatibility.yaml` and `SUPPORTED_STATE.yaml`. `engine_updater_evidence_guard.sh --require-engine` passed against the engine tree at `8aaf1a53` and `tool/check_updater_pin.sh` passed, both without a change to the guard. `PolicyEpoch.b` does not count `bbe1111c9feb` yet; that is the owner's decision.

## Device run

None. The `70f295fa`, `e6e7c334`, `e987fc45` and `c9208259` runs are on different engines and are not evidence for this one.

## Record checks

`tool/check_supported_state_record.sh` is run on this record's final text; see the PR body for the result. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No iPhone, Android or x86_64 emulator run on this cell.
- `DartSdkCompatibility.supportedCell` still names `70f295fa`. The record pins the CLI tree at `f1b9f8de`; changing the CLI in a records PR would leave main's tree different from the recorded one. The move goes in the next CLI PR, which the next record pins.
- `audit_route_b_compiler.sh` and `verify_supported_state.sh` were not run; the release parts were not downloaded and hashed.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `bbe1111c9feb`.
- The updater's crash reporting, post-quantum TLS and next-boot assets root were not exercised by the chain.
