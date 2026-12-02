<!-- cspell:words ARMB -->
# Cell e6e7c334 (engine 7db2878e, Flutter 3.50.1): the promotion chain, run once on ci-build

All dates are 2026-12-01, UTC throughout. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-e6e7c334` on ci-build, a workspace cloned from `promo-e987fc45` with `promo_clone.sh --selector-branch` (#355), as the person who ran it states; the clone script's own log was not checked for this record.

This is a new engine, and the cell supersedes `e987fc45`:

- engine `7db2878ee2154266bbf2c9635491c89109c1072e` (Flutter 3.50.1; the Flutter line moves from 3.50 to 3.50.1), was `93adf4fb`;
- Dart `f4d110d28f2515468b6d0a3fa9bc0eeb9c48edc8`, was `e3f6fa90`. It has snapshot reference ordering in `gen_snapshot` (dart-sdk-shorebird-lineage #12 and #13), off unless `SHOREBIRD_SNAPSHOT_ORDER` is set;
- updater `64a458f034c86bca2eff6541a19d73781728b18f`, unchanged (the DEPS of `7db2878e`, read with `gh api`);
- fallback engine `12266459c26067c9772a6e175db6163007032885`, was `f0a7d291`;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/e6e7c334....v2`](../../engine/route_b/cell_manifests/e6e7c33421330e22480048899a7bb83d2bf7305f.v2):

    cell address       e6e7c33421330e22480048899a7bb83d2bf7305f   route-b-cell-v2, macos-ios-android, 30 members
    flutter_revision   a80b03bc207fdf86848e02bf145295a9e23c2463   shorebird-flutter: parent is the engine commit 7db2878e itself; delta = bin/internal/engine.version only
    engine bytes       7db2878ee2154266bbf2c9635491c89109c1072e
    fallback           12266459c26067c9772a6e175db6163007032885
    dart               f4d110d28f2515468b6d0a3fa9bc0eeb9c48edc8
    compiler archive   724e007d6c81b158005d2864dee9a9b9921096a78efaa68cff6387cc2b281b47   19952555 B; route_b_analyze.aot ac2a201d9097803cece18e5bd055002dff497e5cf9608b68ecdc2f4d72250d83
    updater_revision   64a458f034c86bca2eff6541a19d73781728b18f

The descriptor is 4141 B and `shasum -a 256` of the file in this repository is `e6e7c33421330e22480048899a7bb83d2bf7305fc3956070a12b3fc900ddbdde`, the release asset's digest. The address is its first 40 hex digits.

The selector `a80b03bc` was read with `git ls-remote` and `gh api` (2026-12-01):

- branch `selfhost/3.50.1-cell-e6e7c334`, tag `selfhost-flutter-cell-e6e7c334` (annotated tag object `5a0fb29d`, peeled to `a80b03bc`);
- commit date 2026-12-01T03:10:10Z, tree `b359fb0b`, parent the engine commit `7db2878e`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #354 (merge `4a1ee69a3885492915b22af98ea4be8edb3fd50d`), which sets `bin/internal/flutter.version` to `a80b03bc`. #355 (`eb9aee4d`) is what let `promo_clone.sh` take a selector branch with a new prefix.

The CLI under test was `3617271d24b4b352b4e6828f9aa58f27994263ff`, the head of #354 (the discovery log's `cloned at` line). The record's `cli_revision` is the merge, `4a1ee69a`. Both have the same `packages/shorebird_cli` tree (`af8f15ce`), the same `bin/internal` tree (`e364f285`) and the same `packages/code_push_server` tree (`1865a189`), checked with `git rev-parse <rev>:<path>`. `origin/main` at the time of writing (`4a1ee69a`) is that merge. The previous pin (`20187589`) had `packages/shorebird_cli` `b4db409c` and `bin/internal` `ddf55108`.

## What was minted

The mint's own logs are not in this repository, so this section reads the published and overlay artifacts only.

The compiler archive was read from the overlay on ci-build (`/srv/ci-cache/shorebird-engine/cdn/selfhost/cdn/overlay/download.shorebird.dev/shorebird/e6e7c334.../route-b-compiler-darwin-arm64.zip`, read-only): 19952555 B, sha256 `724e007d...`, which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`ac2a201d...`); the archive's `PROVENANCE.txt` lists the same digest, engine `7db2878e`, Dart `f4d110d2`, built 2026-12-01T02:08:08Z, `host_release_arm64_ddm`. `analysisVersion` in `selfhost/engine/route_b/coverage/analyze_coverage.dart` at the merge is 27; the `.aot` was not run to read its own version. `audit_route_b_compiler.sh` was not run for this record.

The release is `cell-e6e7c334` on `mml555/shorebird`. From `gh release view cell-e6e7c334`: `createdAt` 2026-12-01T03:11:11Z, `publishedAt` 03:25:20Z, target `3617271d` (the head of #354), not a prerelease. The engine release is `engine-7db2878ee2154266bbf2c9635491c89109c1072e` on `mml555/shorebird-flutter` (published 02:53:09Z; 7 assets: `engine_stamp`, `experimental_hashes.map`, the overlay in two parts, `overlay-....txt`, `PARTS.sha256`, `SHA256SUMS`).

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `e6e7c33421330e22480048899a7bb83d2bf7305fc3956070a12b3fc900ddbdde` |
| `MANIFEST.sha256` | 276 | `05184b58d3b03763ef2642563ec627a6098c043188b940f3cb69ad12aa35b2e9` (repack's; was 278 B `d4a9aa21...`) |
| `cell-e6e7c334....tar` (the 30 members) | 750882816 | `64b2e04f93c992516f956c8119c22eed64b81a67391ed6be778e286cb78a5c13` |
| `host-extras-e6e7c334....tar` | 849729536 | `fbcd90be6d8ec0d339c5c9aaee591ada7edd2a2e90848ecc68399aca5df6a196` |
| `LAYOUT.txt` | 5990 | `0ae9692aa2a6b6949d198d7f9361f1a2151a71be59a89ecf0048783f2efdb319` |
| `CELL.txt` | 386 | `38cdef93db678c9705604ba963fa850018faba0ac9afc203b06a530dfd3bdebe` |
| `PARTS.sha256` | 248 | `7b5301f30cea5a91f556b243ab907ddc1993067ce8ed96edc0ae95e027feb4c0` |
| `files.sha256` | 19237 | `f6dc536164e635196aeb4e2fc1e34d6930b5df68a4ed4e9424adde6622886067` |
| `cell-e6e7c334....tar.part-aa` | 1992294400 | `76aaa32757b2db25cf4e860a9eca2a4914fd75bcc9648e0935c6d1b09abb076b` |
| `cell-e6e7c334....tar.part-ab` | 1260937728 | `2242a1173b7c0eb5c8e17baee0cad81b2590d6a91e224a6671f721d1be215246` |
| the parts joined (the full overlay) | 3253232128 (the sum) | `ecc48e14c183e7a9c9b81ceee08745f8c8f77ac807bbd47611b60a87eaae0469`, from the parts-era `MANIFEST.sha256` and the release notes (not recomputed) |

Sizes and digests are GitHub's (`gh release view`, 2026-12-01). `PARTS.sha256`, `MANIFEST.sha256` and `files.sha256` were downloaded and read; the parts were not downloaded or hashed.

While the chain and arm B ran, the release carried only the parts. `repack.sh --run` added the cell tar, the `host-extras` tar, `LAYOUT.txt`, `CELL.txt`, `cell_manifest.v2` and `MANIFEST.sha256` at 05:46:04Z-05:49:54Z, after `ARMB_DONE`. That matches `cell-e987fc45`'s asset set. The two tars' GitHub digests equal the local repack build's, whose hydrate check passed (30 of 30 members, address recomputed). `bootstrap_closure.tsv` names `cell-e6e7c334....tar` as the source URL of `engine_stamp.json` (and `.tar.part-*` for the Dart SDK zip), the same form as `e987fc45`'s ledger. The chain's bootstrap closure does not download them: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build.

## Gates

`chain.log` runs from 04:13:01Z to `CHAIN_DONE` 04:53:01Z. Arm B ran as a fresh container from 05:02:36Z to 05:12:46Z (`ARMB_DONE` 05:13:20Z). The evidence is in [`promotion-e6e7c334/`](promotion-e6e7c334/) (copied read-only from ci-build, the same 50-file set as `promotion-e987fc45/`: the 15 files of `evidence/`, the `arms/` trees, and the three logs `chain.log`, `armA.log` and `armB.log`).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `a80b03bc` served at `refs/heads/selfhost/3.50.1-cell-e6e7c334` | `chain.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `e6e7c33421330e22480048899a7bb83d2bf7305f` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227530558 B, sha `130703af...`) and `engine_stamp.json` (246 B, sha `b5094d16...`). Proxy mapping `542b95ee...` -> `4d357148` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK a80b03bc -> e6e7c334`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 04:19:19Z to 04:22:48Z), `Flutter 3.50.2-0.0.pre-534`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/`, 0 non-overlay 200s | `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `e987fc45` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 04:41:50Z to 04:52:25Z). 39 requests, 37 overlay hits, 0 `/gcs/`, 0 non-overlay 200s. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`: 0.8.1+1 and 1.0.0+1), fresh container, exit 0. Arm 3 refused the chooser by name (exit 64). 39 requests, 37 overlay hits, 0 `/gcs/`, 0 non-overlay 200s | `armB.log`, `armB_access.txt`, `arms/arm-B` |

## Request counts against `e987fc45`

The request counts are the access logs' `handled request` lines, counted by `status`, by the `X-Overlay: hit` response header and by the `/gcs/` URI prefix, as `PROMOTION_e987fc45.md` counted them, with one script over both sets of copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`):

| Log | `e987fc45`: requests (200 / 502), overlay hits, `/gcs/` | `e6e7c334`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. No count differs. Every non-200 in both sets is `GET /` (status 502, 5 per set; sampled responses show `curl` as the client, the harness's probe). The per-request URIs were not compared between the two sets, only the counts, so a different set of URIs with the same counts would not show here. Bootstrap discovery added 0 closure rows.

What does differ from `e987fc45`, none of it in the counts:

- the closure rows' size and digest (the Dart SDK zip is 227530558 B here, 227472064 B there) and the proxy mapping, as a new engine requires;
- the version string printed in the bootstrap: `Flutter 3.50.2-0.0.pre-534` here, `Flutter 3.50.1-0.0.pre-278` for `e987fc45`. The selector's branch is named `3.50.1`, the string is `3.50.2-0.0.pre-534` because `git describe --tags --match '*.*.*'` at `a80b03bc` is `3.50.1-534-g…`: Flutter names a commit past its newest tag after the next patch version, and the fork gained the `3.50.1` tag after `e987fc45`'s selector (whose newest tag was `3.50.0`);
- `chain.log` is 104 lines, `e987fc45`'s was 113: this run has no container-recreation step in discovery (`e987fc45`'s discovery log recreated the container because its environment named an older CLI; here the workspace was cloned at `3617271d` already);
- the release carries fewer assets (see above).

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the new Dart SDK bootstrap and run the same way as `e987fc45`'s; it does not exercise the compiler, `SHOREBIRD_SNAPSHOT_ORDER`, or any device.

## Engine and updater

The updater did not move (`64a458f0`). The engine did, so `engine_updater_evidence_guard.sh` has not been run for `7db2878e`; the `f2458551` run does not apply to this engine ([`promotion-f2458551/engine_updater_evidence_guard.txt`](promotion-f2458551/engine_updater_evidence_guard.txt) is for `09c6f422`).

## Device run

At promotion, none. The `e987fc45` and `c9208259` runs are on different engines and are not evidence for this one.

Added after promotion, on 2026-12-01: an iPhone 7 regression run ([`ios-cell-e6e7c334`](../../engine/route_b/evidence/ios-cell-e6e7c334/RESULT.md)) and an Android run on the OnePlus ([`android-cell-e6e7c334`](../../engine/route_b/evidence/android-cell-e6e7c334/RESULT.md)) passed on this cell, each with signed patches and a rollback.

## Record checks

`tool/check_supported_state_record.sh` is run on this record's final text; see the PR body for the result. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree). Both it and the compiler audit were run afterwards, on 2026-12-01, and pass: [`verify-e6e7c334`](../../engine/route_b/evidence/verify-e6e7c334/RESULT.md).

## Not done

- Unsigned and forged patches were not run on this cell. The iPhone and Android runs, with rollbacks, came after promotion (see Device run).
- `DartSdkCompatibility.supportedCell` still names `e987fc45`. The record pins the CLI tree at `4a1ee69a`; changing the CLI in a records PR would leave main's tree different from the recorded one. The move goes in the next CLI PR, which the next record pins (the #322 and #324 pattern).
- `audit_route_b_compiler.sh` and `verify_supported_state.sh` were not run; the release parts were not downloaded and hashed.
- The items still open from `PROMOTION_f2458551.md`:
  - port the post-step-7 failure check into `selfhost/ci`;
  - make shorebird-flutter's `selfhost-engine-mirror` action read an overlay in parts;
  - re-read the updater's #453-#455 behaviour for `64a458f0`.
