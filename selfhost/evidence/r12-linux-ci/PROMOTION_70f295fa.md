<!-- cspell:words ARMB -->
# Cell 70f295fa (engine bbe9ed8e, Flutter 3.50.1): the promotion chain, run once on ci-build

All dates are 2026-12-03, UTC throughout. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-70f295fa` on ci-build, a workspace cloned from `promo-e6e7c334`, as the person who ran it states; the clone script's own log was not checked for this record.

This is a new engine, and the cell supersedes `e6e7c334`:

- engine `bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285` (mml555/shorebird-flutter #36 on `selfhost/3.50-up`; Flutter 3.50.1, the same line as before), was `7db2878e`. It carries the engine side of upstream asset patching;
- Dart `07733a14036c1fbafbef5efb7f97c8c128b5b6bc`, was `f4d110d2` (the DEPS of `bbe9ed8e`, read with `gh api`);
- updater `ae2b78b30f1d98ce28bca9099cc15076e147c9f9`, was `64a458f0` (the DEPS of `bbe9ed8e`, read with `gh api`);
- fallback engine `12266459c26067c9772a6e175db6163007032885`, unchanged;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/70f295fa....v2`](../../engine/route_b/cell_manifests/70f295fa4a87e61d40876bceb5a69e8bf96c1bd0.v2):

    cell address       70f295fa4a87e61d40876bceb5a69e8bf96c1bd0   route-b-cell-v2, macos-ios-android, 30 members
    flutter_revision   654a8fe252ccc1e40fc99487d304c752175649bd   shorebird-flutter: parent is the engine commit bbe9ed8e itself; delta = bin/internal/engine.version only
    engine bytes       bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285
    fallback           12266459c26067c9772a6e175db6163007032885
    dart               07733a14036c1fbafbef5efb7f97c8c128b5b6bc
    compiler archive   ba91fd35f318799136a147ae26f7d662ffeff8c75145b8cabab2033b734bdf38   19954993 B; route_b_analyze.aot 8a773468cd6fd491bdf4275b7ac67ee688bd7130ad42d4be307ec8917d97c585
    updater            ae2b78b30f1d98ce28bca9099cc15076e147c9f9

The descriptor is 4141 B and `shasum -a 256` of the file in this repository is `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0d33842ff99cbb9539bd043a6`, the release asset's digest. The address is its first 40 hex digits.

The selector `654a8fe2` was read with `git ls-remote` and `gh api` (2026-12-03):

- branch `selfhost/3.50.1-cell-70f295fa`, tag `selfhost-flutter-cell-70f295fa` (annotated tag object `e5945ea4`, peeled to `654a8fe2`);
- commit date 2026-12-03T18:06:07Z, tree `8d002802`, parent the engine commit `bbe9ed8e`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #396 (merge `677f318f06e5132ab97ef0c6a909738cf2ab6f75`), which sets `bin/internal/flutter.version` to `654a8fe2`.

The CLI under test was `4a4079f3288ff2aebc991cfa8abd5aa69e7624bb`, the head of #396 (the discovery log's `cloned at` line). The record's `cli_revision` is the merge, `677f318f`. Both have the same `packages/shorebird_cli` tree (`71179a1a`), the same `bin/internal` tree (`636e87b1`) and the same `packages/code_push_server` tree (`22689d75`), checked with `git rev-parse <rev>:<path>`. The previous pin (`4a1ee69a`) had `packages/shorebird_cli` `af8f15ce` and `bin/internal` `e364f285`.

## What was minted

The mint's own logs are not in this repository, so this section reads the published and local artifacts only.

The compiler archive was read from the mint's input directory and from the overlay on ci-build: 19954993 B, sha256 `ba91fd35...`, which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`8a773468...`); the archive's `PROVENANCE.txt` lists the same digest, engine `bbe9ed8e`, Dart `07733a14`, built 2026-12-03T05:59:29Z, `host_release_arm64_ddm`. `analysisVersion` in `selfhost/engine/route_b/coverage/analyze_coverage.dart` at the merge is 28; the `.aot` was not run to read its own version. The mint's audit logs (not in this repository) end `AUDIT CLEAN`; `audit_route_b_compiler.sh` was not run for this record.

The release is `cell-70f295fa` on `mml555/shorebird`. From `gh release view cell-70f295fa`: `createdAt` 2026-12-03T18:07:09Z, `publishedAt` 19:44:08Z, target `4a4079f3` (the head of #396), not a prerelease. The engine release is `engine-bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285` on `mml555/shorebird-flutter` (published 17:59:25Z; 7 assets: `engine_stamp`, `experimental_hashes.map`, the overlay in two parts, `overlay-....txt`, `PARTS.sha256`, `SHA256SUMS`).

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0d33842ff99cbb9539bd043a6` |
| `MANIFEST.sha256` | 276 | `2f1257404ba9cc3b0ce0e64e72e09f03c11ad7b38876f260f8a5c155502ca0be` |
| `cell-70f295fa....tar` (the 30 members) | 751453184 | `32949dfe8a856ac3ebed2eeb43a5632ab0d5efa41aed53fb2e135370c25d40b6` |
| `host-extras-70f295fa....tar` | 850277376 | `ff9c13aef4b1928c344f3d9042788c592d3d094e9cdf382f0b293f2a688c70cb` |
| `LAYOUT.txt` | 5990 | `126ec7deec585437e0ab01f69d8713185f0e709e564cebe122496b5bfd75d9eb` |
| `CELL.txt` | 386 | `4869ad10ae30a2fc9989bc48397c1d717521cb32095345b64199c9f77a87b305` |
| `PARTS.sha256` | 248 | `0582209e13d6c4163f3b8a3b2187261970be480195d0a3a03372e9b842481363` |
| `files.sha256` | 19237 | `931b83e6022c853a246d4bc8aa73223cd6d45be4aa5439db59263e2a4fb7eedf` |
| `cell-70f295fa....tar.part-aa` | 1992294400 | `be6acf4fd08314adc2303c3d8c0e5fb9615e0c55bad222fdf927ce6eea7de532` |
| `cell-70f295fa....tar.part-ab` | 1263216128 | `87f1b2e3fb36c76c5dcb40e16a33e17361dfdbdc937254ef5352a2da806e49a4` |
| the parts joined (the full overlay) | 3255510528 (the sum) | `5de88ae06d8dff98df1d001af5247ce925178ffecfae6541d5ae21cec4217a56`, from the local build and the release notes (not recomputed) |

Sizes and digests are GitHub's (`gh release view`, 2026-12-03). Nothing was downloaded and hashed for this record.

While the chain and arm B ran, the release carried only the parts, `files.sha256` and `PARTS.sha256`. `repack.sh --run` added the cell tar, the `host-extras` tar, `LAYOUT.txt`, `CELL.txt`, `cell_manifest.v2` and `MANIFEST.sha256` at 20:54:43Z-20:59:53Z, after `ARMB_DONE` (20:47:50Z). The two tars' GitHub digests equal the local repack build's, whose hydrate check passed (`CELL MEMBERS VERIFIED (30/30)`). `bootstrap_closure.tsv` names `cell-70f295fa....tar` as the source URL of `engine_stamp.json` (and `.tar.part-*` for the Dart SDK zip). The chain's bootstrap closure does not download them: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build.

## Gates

`chain.log` runs from 19:57:28Z to `CHAIN_DONE` 20:28:02Z. Arm B ran as a fresh container from 20:32:58Z to 20:46:38Z (`ARMB_DONE` 20:47:50Z). The evidence is in [`promotion-70f295fa/`](promotion-70f295fa/) (copied from ci-build, the same 50-file set as `promotion-e6e7c334/`: the files of `evidence/`, the `arms/` trees, and the three logs `chain.log`, `armA.log` and `armB.log`).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `654a8fe2` served at `refs/heads/selfhost/3.50.1-cell-70f295fa` | `chain.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `70f295fa4a87e61d40876bceb5a69e8bf96c1bd0` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227535394 B, sha `d46cdfcc...`) and `engine_stamp.json` (246 B, sha `e50eee5b...`). Proxy mapping `8d41c661...` -> `4d357148` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 654a8fe2 -> 70f295fa`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 20:01:28Z to 20:04:37Z), `Flutter 3.50.2-0.0.pre-541`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/` | `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `e6e7c334` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 20:18:03Z to 20:27:34Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`: 0.8.1+1 and 1.0.0+1), fresh container, exit 0. 39 requests, 37 overlay hits, 0 `/gcs/` | `armB.log`, `armB_access.txt`, `arms/arm-B` |

## Request counts against `e6e7c334`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_e6e7c334.md` counted them, over the copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`). The overlay hits are the 200s: the number of 200 responses equals the number of overlay hits in each log.

| Log | `e6e7c334`: requests (200 / 502), overlay hits, `/gcs/` | `70f295fa`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. Every non-200 is a 502 on `GET /`, the harness's probe (the status counts above; the URIs of the 502s were not read one by one for this record). The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `e6e7c334`, none of it in the counts:

- the closure rows' size and digest (the Dart SDK zip is 227535394 B here, 227530558 B there) and the proxy mapping, as a new engine requires;
- the version string printed in the bootstrap: `Flutter 3.50.2-0.0.pre-541` here, `3.50.2-0.0.pre-534` there (the same naming rule: the selector is 541 commits past the `3.50.1` tag).

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the new Dart SDK bootstrap and run the same way as `e6e7c334`'s; it does not exercise the compiler, asset patching, or any device.

## Engine and updater

The updater moved (`64a458f0` to `ae2b78b3`) and so did the engine. This record moves the pin with them: `vendor/updater` is re-vendored at `ae2b78b3` (`VENDOR.md`), and `updater_revision` is `ae2b78b30f1d` in `compatibility.yaml` and `SUPPORTED_STATE.yaml`. `engine_updater_evidence_guard.sh --require-engine` passed against the engine tree at `bbe9ed8e`, after its check 2 learned to follow `verify_sig`, the helper upstream asset patching moved the signature call into. `PolicyEpoch.b` does not count `ae2b78b30f1d` yet; that is the owner's decision.

## Device run

At promotion, none. The `e6e7c334`, `e987fc45` and `c9208259` runs are on different engines and are not evidence for this one. After promotion, on 2026-12-03, an iPhone 7 run and an OnePlus run passed with CLI `677f318f`: [`ios-cell-70f295fa`](../../engine/route_b/evidence/ios-cell-70f295fa/RESULT.md) and [`android-cell-70f295fa`](../../engine/route_b/evidence/android-cell-70f295fa/RESULT.md).

## Record checks

`tool/check_supported_state_record.sh` is run on this record's final text; see the PR body for the result. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No unsigned or forged patch run, no negative signing case on Android and no x86_64 emulator run on this cell. (The iPhone and Android runs came after promotion; see Device run.)
- `DartSdkCompatibility.supportedCell` still names `e6e7c334`. The record pins the CLI tree at `677f318f`; changing the CLI in a records PR would leave main's tree different from the recorded one. The move goes in the next CLI PR, which the next record pins (the #322 and #324 pattern).
- `audit_route_b_compiler.sh` and `verify_supported_state.sh` were not run; the release parts were not downloaded and hashed.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `ae2b78b30f1d` (see Engine and updater).
- Asset patching on the engine side was not exercised by the chain.
