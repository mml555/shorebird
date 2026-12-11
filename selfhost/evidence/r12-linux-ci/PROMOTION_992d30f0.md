<!-- cspell:words ARMB -->
# Cell 992d30f0 (engine c15dd1de, Flutter 3.50.2): the promotion chain, run on ci-build

Dates are 2026-12-11, UTC. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-992d30f0` on ci-build, a workspace made from `promo-96785ad1` with `promo_clone.sh`. The clone script's own log was not checked for this record. The chain was started with `bin/chain.sh`; its first run stopped at step 6 and was resumed once with `bin/chain_from.sh 6` (see "The certificate expiry and the resume"). Arm B ran afterwards (`logs/armB.log`).

This is a new engine on a new Flutter line, and the cell supersedes `96785ad1`:

- engine `c15dd1de258307af4f5c6523bf9f0b11ea33cc32` (mml555/shorebird-flutter `selfhost/engine-next`, the merge of #41: Flutter 3.50.2), was `bd6f1282` (Flutter 3.50.1);
- Dart `52375874b0e4074147b0bdf08f499f2cb5ec51bd` (Dart 3.14.2; the DEPS `dart_sdk_revision` of `c15dd1de`, read with `gh api`), was `07733a14`;
- updater `d19ecdf6f01967767f279c0f57bfc60364d8b907`, unchanged (the DEPS `updater_rev` of `c15dd1de`, read with `gh api`);
- fallback engine `c18c60ef2dc00b9cb210c97cb37fb900d38b61e4` (Shorebird's `flutter_release/3.50.2`), was `12266459`;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/992d30f0....v2`](../../engine/route_b/cell_manifests/992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a.v2): 4141 B, `route-b-cell-v2`, `macos-ios-android`, 30 members. `shasum -a 256` of the file in this repository is `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a94517367cb543e9ff8f1e01e`, which is also GitHub's digest of the release's `cell_manifest.v2`. The address is its first 40 hex digits. Its compiler line is `8f2b37bbbdf3e9f4cc0667f11ac68213b75aaf2ee9a6aa6869472c8f27907ffb`.

The selector `273720ba` was read with `gh api` (2026-12-11):

- branch `selfhost/3.50.2-cell-992d30f0`, tag `selfhost-flutter-cell-992d30f0` (annotated tag object `8bf1226ddd8bac00d094755175f4b93fd7fd0fa5`, tagger date 2026-12-11T01:01:02Z, peeled to `273720ba`);
- commit date 2026-12-11T00:46:13Z, tree `6ad9ae27`, parent the engine commit `c15dd1de`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR #471 (head `ba4eef6468d402e68807e56ca1fdae58ddc8f8f9`, merged as `fbba2099fd2b82e20c8f139a31fcff21960796d8`), which sets `bin/internal/flutter.version` to `273720ba`, adds the `c15dd1de` and `992d30f0` pairings to `DartSdkCompatibility`, and turns snapshot ordering on for Dart `52375874`.

The CLI under test was `ba4eef64`, the head of #471 (`R12_REPO_SHA` in the workspace's `env.r12`). #471 merged with a merge commit, so `ba4eef64` is an ancestor of `main`, and the record's `cli_revision` is that same commit. Its trees are `packages/shorebird_cli` `61b365e2`, `bin/internal` `6b09b444` and `packages/code_push_server` `c23b3dc1`; the merge `fbba2099` has the same three trees (`git rev-parse`). Against `be6cec38` (the previous pin) `bin/internal` differs by `flutter.version` alone; `packages/shorebird_cli` differs in `dart_sdk_compatibility.dart` (the new pairings and Dart `52375874`'s snapshot ordering), its test and a doc comment in `release_command.dart`; `packages/code_push_server` differs by #468's server 2.3.0 prep (version, CHANGELOG and compose files).

## What was minted

The mint's own logs are not in this repository, so this section reads the published and local artifacts only.

The overlay on ci-build carries `route-b-compiler-darwin-arm64.zip` at 19955087 B, sha256 `8f2b37bb...` (`sha256sum`, 2026-12-11), which is the digest on the descriptor's compiler line. `route_b_analyze.aot` was unzipped from it and hashed (`e51c2a48...`); the archive's own `PROVENANCE.txt` lists the same digest, engine `c15dd1de`, Dart `52375874`, built 2026-12-10T22:00:00Z, `host_release_arm64_ddm`. The overlay's `PROVENANCE.txt` says the compiler was built with mml555/shorebird `1049682f6` (`selfhost/engine/route_b`), the overlay was built 2026-12-10T22:00:30Z, and it has 107 files. The `.aot` was not run to read its own `analysisVersion`. The mint's audit logs were not read for this record; `audit_route_b_compiler.sh` was not run.

The release is `cell-992d30f0` on `mml555/shorebird`. From `gh release view cell-992d30f0` (2026-12-11): `createdAt` 2026-12-11T00:48:08Z, `publishedAt` 01:09:44Z, target `e35b64d29` (a commit of #471's branch), not a prerelease. The engine release is `engine-c15dd1de258307af4f5c6523bf9f0b11ea33cc32` on `mml555/shorebird-flutter`.

**The release holds 6 of its 10 assets.** The cell tar, the `host-extras` tar, `LAYOUT.txt` and `CELL.txt` are added by `repack.sh --run`, which the owner runs and which has not run yet. `repack.sh --build` passed locally and its hydrate check rebuilt the cell from the repacked files (57 files, `CELL HYDRATED FROM THE DURABLE DISTRIBUTION`). The table has GitHub's digests for the assets already on the release, and the local build's digests for the four to come. **The local build's digests are what `repack.sh --run` uploads, but they are not GitHub's digests: they must be checked against `gh release view cell-992d30f0` after the upload.** The upload also replaces `MANIFEST.sha256` (278 B, `8b9e877f...` on the release now).

| Asset | Bytes | SHA-256 | Source |
|---|---|---|---|
| `cell_manifest.v2` | 4141 | `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a94517367cb543e9ff8f1e01e` | GitHub's, equal to the local build's |
| `MANIFEST.sha256` | 276 | `2205aa9cdb296c46b33322513ab798de5dc038549a785fae941b4c35e5cd1656` | local build (GitHub's current file is 278 B, `8b9e877f966cb4cb12a3932356439ee641b99e295191a04cd7cf2252dc2b9fd9`) |
| `LAYOUT.txt` | 5990 | `64e8b4e21a86233e99e869952f93706ce3a0e0c263747338cb85ed5749b5871d` | local build |
| `CELL.txt` | 386 | `3df9b0d404ca09e492bd508b4ba21790157591b5ad764e4cb3cbcc88f79febc9` | local build |
| `cell-992d30f0....tar` (the 30 members) | 751566336 | `1c2bc996d8445f09b2419b89ed3bda598c5651f75e69deef0ee6ce816dfeeb7e` | local build |
| `host-extras-992d30f0....tar` | 850321408 | `44e3013dc05656ee241bc22643f991f6194abe455d3a46c548d19a618940069f` | local build |
| `PARTS.sha256` | 248 | `e7c00c9cc741af36f4a01f82f8f71c2f9444b18c3d982aea25fbe53fee575381` | GitHub's |
| `files.sha256` | 20395 | `dc00440ab18bd51680967055878605e8985985d01c26b8d5fe82f219c54b173d` | GitHub's |
| `cell-992d30f0....tar.part-aa` | 1992294400 | `3f971b1b52487665d92b5d4caddeca34e5e9ef38bba548d0f4067653a1aebf14` | GitHub's |
| `cell-992d30f0....tar.part-ab` | 1298863616 | `cc1f75b80f273f6d06b8fe5653577677645a48b8ffdf808f4e886eef027eb9bd` | GitHub's |
| the parts joined | 3291158016 (the sum) | `999782fa7eae1af13ca78583085b82f4287b337d650da7b4b145417f8b454cfc` | the mint's notes; not re-hashed here |

Nothing was downloaded and hashed for this record. The chain's bootstrap closure does not download the release: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build. `bootstrap_closure.tsv` names the release's `cell-992d30f0....tar` and `.tar.part-*` as the source URLs.

## Gates

The first run of `chain.sh` (`chain.expired-cert.log`) ran from 2026-12-11T01:33:02Z; steps 1 to 5 passed and step 6 failed at about 01:36:40Z. The resumed run (`chain6.log`, `chain_from.sh 6`) ran step 6 from 01:38:35Z to `CHAIN_DONE` 02:14:54Z. Arm B ran as a fresh container from 02:15:50Z to 02:28:18Z (`ARMB_DONE` 02:28:48Z). The evidence is in [`promotion-992d30f0/`](promotion-992d30f0/) (copied from ci-build: the same file set as `promotion-96785ad1/`, with `chain.log` replaced by the two chain logs above, plus `boot.expired-cert.log`, the failed step 6's own log).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `273720ba` served at `refs/heads/selfhost/3.50.2-cell-992d30f0` | `chain.expired-cert.log`, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions` (01:33:09Z) | `bootstrap_discovery.log`, `chain.expired-cert.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227534536 B, sha `83d974ea...`) and `engine_stamp.json` (246 B, sha `f5fcc0f7...`). Proxy mapping `392e46b5...` -> `243fd893` | `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 273720ba -> 992d30f0`, 2 artifacts with size and sha256 verified, proxy mapping pinned | `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | First run: FAIL, the guard got 000 from the cold mirror (expired certificate; see below). Resumed: PASS, arm BOOT1, exit 0 (container 01:39:01Z to 01:42:19Z), `Flutter 3.50.2-0.0.pre-567`. Sealed mirror: 7 requests, 5 overlay hits, 0 `/gcs/` | `chain.expired-cert.log`, `boot.expired-cert.log`, `chain6.log`, `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`), as for `96785ad1` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (container 02:00:28Z to 02:14:29Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `armA.log`, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (`releases_before.log`), fresh container, exit 0. 39 requests, 37 overlay hits, 0 `/gcs/` | `armB.log`, `armB_access.txt`, `arms/arm-B` |

## The certificate expiry and the resume

The first chain run passed steps 1 to 5 and stopped at step 6 (`CHAIN STOP: fresh bootstrap`). The guard's preflight reported `REFUSE: the CDN returns 000 for this cell's linux-x64 slice; expected 200`. The 000 was curl's `SSL certificate problem: self-signed certificate in certificate chain`: the cold mirror's CA and server certificate had been made on 2026-11-10 with a 30-day life and ended on 2026-12-10 (CA 21:58:50Z, server certificate 21:58:51Z), about four hours before the chain ran. `promo_clone.sh` copied `tls/` unchanged from the donor workspace, so the workspace carried the donor's expired pair. The cause is the certificate, not the cell: step 5's closure guard had just passed on the same artifacts.

What was done, and what is in the evidence:

- The certificate pair was renewed in `promo-992d30f0/tls/` (a new CA, valid 2026-12-11T01:38:26Z for 365 days, and a server certificate for 364 days). The expired pair is kept in `tls/expired-2026-12-10/` on ci-build; no certificate or key is copied into this repository.
- The chain was resumed from step 6 with `bin/chain_from.sh 6` (`chain6.log`). Steps 1 to 5 were not re-run, so their evidence is the first run's. The cell, the selector, the CLI and the artifacts were the same in both runs.
- mml555/shorebird #472 makes `promo_clone.sh` give a new workspace new certificates when the donor's have under 30 days left, so the next clone does not carry this failure.

The first run's logs are kept as evidence: `chain.expired-cert.log` and `boot.expired-cert.log`. There is one resumed run and no other re-run; arm B ran once.

## Request counts against `96785ad1`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_96785ad1.md` counted them, over the copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`). The overlay hits are the 200s.

| Log | `96785ad1`: requests (200 / 502), overlay hits, `/gcs/` | `992d30f0`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. Every non-200 is a 502 on `GET /`, the harness's probe (checked: no non-200 line has another URI). The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `96785ad1`, none of it in the counts:

- the closure rows' digests and the proxy mapping, as a new engine and Dart require. The Dart SDK zip is 227534536 B (was 227535394), sha256 `83d974ea...` (was `cde1efcc...`); `engine_stamp.json` is 246 B in both (`f5fcc0f7...` here, `4b957689...` there); the mapping's manifest digest is `392e46b5...` (was `27158232...`) and it names the upstream engine revision `243fd893` (was `4d357148`);
- the version string printed in the bootstrap: `Flutter 3.50.2-0.0.pre-567` here, `3.50.2-0.0.pre-554` there.

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run the same way as `96785ad1`'s; it does not exercise the compiler, Dart 3.14.2 on a device, or any device.

## Engine and updater

The engine and Dart moved; the updater did not. `updater_revision` stays `d19ecdf6f019` in `compatibility.yaml` and `SUPPORTED_STATE.yaml`, and the fixtures' `shorebird_code_push` `ref:` already names `d19ecdf6f01967767f279c0f57bfc60364d8b907`, so no fixture changes in this record. `PolicyEpoch.b` does not count `d19ecdf6f019` yet; that is still the owner's decision.

## Device runs

Both passed; see [`android-cell-992d30f0`](../../engine/route_b/evidence/android-cell-992d30f0/RESULT.md) (OnePlus CPH2551, asset patching with `PATCH_ASSET_FLUTTER_REVISIONS=273720ba...`) and [`ios15-cell-992d30f0`](../../engine/route_b/evidence/ios15-cell-992d30f0/RESULT.md) (iPhone 15). **There is no iPhone 7 run for this cell**: the iPhone 7 was not connected (not on USB). The earlier cells' runs are on different engines and are not evidence for this one.

## Record checks

`tool/check_supported_state_record.sh` and `tool/check_updater_pin.sh` are run on this record's final text; see the PR body for the results. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- `repack.sh --run` has not run: the cell tar, host-extras tar, `LAYOUT.txt` and `CELL.txt` are not on the release, and their digests here are from the local build, to be checked against GitHub's after the upload.
- No iPhone 7, x86_64 emulator or arm32 run on this cell.
- `audit_route_b_compiler.sh` and `verify_supported_state.sh` were not run; the release parts were not downloaded and hashed; the compiler's own `analysisVersion` was not read.
- `DartSdkCompatibility.supportedCell` still names `96785ad1` on `main`; #473 moves it to `992d30f0` and merges with this PR.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `d19ecdf6f019`.
- The Android run set `PATCH_ASSET_FLUTTER_REVISIONS` to `273720ba` by hand; the server's default lists it only from #475 on.
- `engine_updater_evidence_guard.sh --require-engine` was not run for this record.
- The overlay does not serve `flutter_embedding_{debug,profile,release}-1.0.0-<engine>-sources.jar`, which upstream's `c18c60ef` manifest lists. They matter only to IDEs, not to builds.
