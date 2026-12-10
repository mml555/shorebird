<!-- cspell:words ARMB -->
# Cell 96785ad1 (engine bd6f1282, Flutter 3.50.1): the promotion chain, run once on ci-build

Dates are 2026-12-09 and 2026-12-10, UTC. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-96785ad1` on ci-build, a workspace made by `promo_clone.sh --from promo-314f80c5-cli-f4039ac5 ... --repo-sha 89dd38d9`, as the person who ran it states; the clone script's own log was not checked for this record. The chain was started with `bin/bg.sh chain bin/chain.sh` (one run, no watchdog kill); arm B with `bin/bg.sh armB bin/armB_go.sh`.

This is a new engine, and the cell supersedes `314f80c5`:

- engine `bd6f12820bba9bee0398a3928f4273c006e1a88f` (mml555/shorebird-flutter #40, merged into `selfhost/engine-next` on 2026-12-09T05:18:39Z; Flutter 3.50.1, the same line as before), was `8aaf1a53`;
- Dart `07733a14036c1fbafbef5efb7f97c8c128b5b6bc`, unchanged (the DEPS `dart_sdk_revision` of `bd6f1282`, read with `gh api`);
- updater `d19ecdf6f01967767f279c0f57bfc60364d8b907`, was `bbe1111c` (the DEPS `updater_rev` of `bd6f1282`, read with `gh api`; `updater_git` is `https://github.com/mml555/updater.git`; the commit is the merge of mml555/updater's PR #23, 2026-12-08): upstream #482 to #485 (a short cached patch is downloaded again), and serde_json 1.0.157, which clears RUSTSEC-2026-0649, -0650 and -0659;
- fallback engine `12266459c26067c9772a6e175db6163007032885`, unchanged;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/96785ad1....v2`](../../engine/route_b/cell_manifests/96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe.v2): 4141 B, `route-b-cell-v2`, `macos-ios-android`, 30 members. `shasum -a 256` of the file in this repository is `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe79a2bf7d05e2a15ddbb6c65f`, which is also GitHub's digest of the release's `cell_manifest.v2`. The address is its first 40 hex digits. Its compiler line is `5db6c3b5b0d138722b274e4a6429976b130813c4b854bbf94a5376ded268c013`.

The selector `31f6e6c4` was read with `git ls-remote` and `gh api` (2026-12-10):

- branch `selfhost/3.50.1-cell-96785ad1`, tag `selfhost-flutter-cell-96785ad1` (annotated tag object `314314015c574cbf1353a2d971172454de968f84`, tagger date 2026-12-09T22:55:26Z, peeled to `31f6e6c4`);
- commit date 2026-12-09T21:48:30Z, tree `fd881efe`, parent the engine commit `bd6f1282`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #462 (head `89dd38d938434f4ae0a224705b017454c2d28542`), which sets `bin/internal/flutter.version` to `31f6e6c4` and adds the `bd6f1282` and `96785ad1` pairings to `DartSdkCompatibility`.

The CLI under test was `89dd38d9`, the head of #462 (`R12_REPO_SHA` in the workspace's `env.r12`). The record's `cli_revision` is that same commit, not a merge: #462 had not merged when this record was written. Its trees are `packages/shorebird_cli` `0e8e49b8`, `bin/internal` `191f2be8` and `packages/code_push_server` `cfd42d50`. Against `49ec24c8` (the previous pin) the diff is `bin/internal/flutter.version` and three lines in `dart_sdk_compatibility.dart` (`git diff --stat`); `packages/code_push_server` is equal. **If #462 is squash-merged, `89dd38d9` is not an ancestor of main and `tool/check_supported_state_record.sh` fails until the record is re-pinned to the merge commit, whose trees are the same.**

## What was minted

The mint's own logs are not in this repository, so this section reads the published and local artifacts only.

The overlay on ci-build carries `route-b-compiler-darwin-arm64.zip` at 19954849 B, sha256 `5db6c3b5...` (`sha256sum`, 2026-12-10), which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`2761374c...`); the archive's own `PROVENANCE.txt` lists the same digest, engine `bd6f1282`, Dart `07733a14`, built 2026-12-09T18:34:23Z, `host_release_arm64_ddm`. The overlay's `PROVENANCE.txt` says the compiler was built with mml555/shorebird `49ec24c8` (`selfhost/engine/route_b`) and the overlay was built 2026-12-09T18:34:55Z. The `.aot` was not run to read its own `analysisVersion`. The mint's audit logs were not read for this record; `audit_route_b_compiler.sh` was not run.

The release is `cell-96785ad1` on `mml555/shorebird`. From `gh release view cell-96785ad1` (2026-12-10): `createdAt` 2026-12-09T21:49:23Z, `publishedAt` 23:05:58Z, target `89dd38d9` (the head of #462), not a prerelease. The engine release is `engine-bd6f12820bba9bee0398a3928f4273c006e1a88f` on `mml555/shorebird-flutter` (published 2026-12-09T21:27:17Z; 7 assets).

**The release carries all 10 assets.** `repack.sh --run` added the cell tar, the `host-extras` tar, `LAYOUT.txt` and `CELL.txt` on 2026-12-10 (assets created 04:24:54Z-04:24:55Z), after arm B, and replaced `cell_manifest.v2` (same digest) and `MANIFEST.sha256` (was 278 B, `7e7cdda7...`). The digests it printed equal GitHub's below. Nothing was downloaded and hashed for this record.

| Asset | Bytes | SHA-256 (GitHub's) |
|---|---|---|
| `cell_manifest.v2` | 4141 | `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe79a2bf7d05e2a15ddbb6c65f` |
| `MANIFEST.sha256` | 276 | `7316601f6ea86b04722b60e7c0d9206c57f9b6b04c0cd7e81a8af658cd8a1f80` |
| `LAYOUT.txt` | 5990 | `77d2e93863167132f0fe701b80c595112a3c1eb83114dda7bfcb5b0731348979` |
| `CELL.txt` | 386 | `fe86804a67247f71f3629161ce895fafacf114f36ecc837116884f0a38fc0526` |
| `cell-96785ad1....tar` (the 30 members) | 751580160 | `d7b520a97400d118dfe5aa2a65b52b5627928f34f9ae91ede321eff99c072dd4` |
| `host-extras-96785ad1....tar` | 850349056 | `cc3f8cd65e115406f83b4fc283541c60b7f5562e0cd95352d1568ecffd0c2968` |
| `PARTS.sha256` | 248 | `c2f1ed78fb179098b46391445291ab270e700dd08063e87d87317d631d248230` |
| `files.sha256` | 19237 | `6954769635777a1aad3f5b89f66fa6bcc0b7c9a24f6bad43e3902ebc139e42c2` |
| `cell-96785ad1....tar.part-aa` | 1992294400 | `7da06b7706702cc7811d67a68a4022eb9ba9ad4bc98f4dcb494202a1074a9a3e` |
| `cell-96785ad1....tar.part-ab` | 1263792128 | `3316d84c12df299dae223d72e97fb3024db099927a0ff931adadaf3c6cf538ae` |
| the parts joined | 3256086528 (the sum) | not recorded |

Sizes and digests are GitHub's (`gh release view`, 2026-12-10). Nothing was downloaded and hashed for this record. The chain's bootstrap closure does not download the release: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build (installed there: engine and cell, 100 files each served from the overlay, audits clean, the cell manifest served, as the person who ran the chain states; those audit logs were not read for this record). `bootstrap_closure.tsv` names the release's `cell-96785ad1....tar` and `.tar.part-*` as the source URLs.

## Gates

`chain.log` runs from 2026-12-10T02:15:38Z to `CHAIN_DONE` 02:51:50Z. Arm B ran as a fresh container from 02:53:40Z to 03:06:07Z (`ARMB_DONE` 03:06:35Z). The evidence is in [`promotion-96785ad1/`](promotion-96785ad1/) (copied from ci-build, the same 50-file set as `promotion-314f80c5/`: the files of `evidence/`, the `arms/` trees, and the three logs `chain.log`, `armA.log` and `armB.log`).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `31f6e6c4` served at `refs/heads/selfhost/3.50.1-cell-96785ad1` | `chain.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` | `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227535394 B, sha `cde1efcc...`) and `engine_stamp.json` (246 B, sha `4b957689...`). Proxy mapping `27158232...` -> `4d357148` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 31f6e6c4 -> 96785ad1`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 02:19:11Z to 02:22:13Z), `Flutter 3.50.2-0.0.pre-554`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/` | `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `314f80c5` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 02:38:44Z to 02:51:25Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`: 0.8.1+1 and 1.0.0+1), fresh container, exit 0. 39 requests, 37 overlay hits, 0 `/gcs/` | `armB.log`, `armB_access.txt`, `arms/arm-B` |

## Request counts against `314f80c5`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_314f80c5.md` counted them, over the copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`). I re-counted `314f80c5`'s copied logs with the same command. The overlay hits are the 200s.

| Log | `314f80c5`: requests (200 / 502), overlay hits, `/gcs/` | `96785ad1`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. Every non-200 is a 502 on `GET /`, the harness's probe (checked: no non-200 line has another URI). The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `314f80c5`, none of it in the counts:

- the closure rows' digests and the proxy mapping, as a new engine requires. The Dart SDK zip is 227535394 B in both, but its sha256 differs (`cde1efcc...` here, `f61f8010...` there) although the Dart revision is the same; `engine_stamp.json` is 246 B in both (`4b957689...` here, `969c1515...` there); the mapping's manifest digest is `27158232...` (was `18a512b2...`) and it names the same upstream engine revision `4d357148`;
- the version string printed in the bootstrap: `Flutter 3.50.2-0.0.pre-554` here, `3.50.2-0.0.pre-552` there (the same naming rule).

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run the same way as `314f80c5`'s; it does not exercise the compiler, the updater's changes, or any device.

## Engine and updater

The updater moved (`bbe1111c` to `d19ecdf6`) and so did the engine. The updater is not vendored (PR #454 removed `vendor/updater`): `tool/fetch_updater.sh` fetches the pin from mml555/updater. This record moves the pin: `updater_revision` is `d19ecdf6f019` in `compatibility.yaml` and `SUPPORTED_STATE.yaml`, and the `shorebird_code_push` `ref:` of the `manual_api_app` and `trackprobe_app` fixtures (and the `manual_api_app` lockfile) names `d19ecdf6f01967767f279c0f57bfc60364d8b907`. `PolicyEpoch.b` does not count `d19ecdf6f019` yet; that is the owner's decision.

## Device run

None. The `314f80c5`, `70f295fa`, `e6e7c334`, `e987fc45` and `c9208259` runs are on different engines and are not evidence for this one. The iPhone and Android runs on this cell come next.

## Record checks

`tool/check_supported_state_record.sh` and `tool/check_updater_pin.sh` are run on this record's final text; see the PR body for the results. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No iPhone, Android or x86_64 emulator run on this cell. (Since done: the OnePlus and iPhone 7 runs of #466, `engine/route_b/evidence/android-cell-96785ad1/` and `ios-cell-96785ad1/`; still no x86_64 emulator run.)
- `DartSdkCompatibility.supportedCell` still names `314f80c5`. A separate CLI PR changes it; the record pins #462's head, which does not. (Since done: #464; `cli_revision` now pins be6cec38, which contains it.)
- `cli_revision` is #462's head, not a merge (see above). (Since re-pinned to the merge be6cec38.)
- `audit_route_b_compiler.sh` and `verify_supported_state.sh` were not run; the release parts were not downloaded and hashed; the cell tar, host-extras tar, `LAYOUT.txt` and `CELL.txt` are not on the release yet, so `cell_distribution` has no bundle digests. (Since done for the release parts: the repack put all 10 assets on the release, and `cell_distribution` carries GitHub's digests for them; the two scripts were still not run.)
- `engine_updater_evidence_guard.sh --require-engine` was not run for this record.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `d19ecdf6f019`.
- The updater's changes were not exercised by the chain.
