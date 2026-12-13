<!-- cspell:words ARMB -->
# Cell 213c9dfe (engine 6940024c, Flutter 3.50.2): the promotion chain, run on ci-build

Dates are 2026-12-13, UTC. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-213c9dfe` on ci-build. The clone script's own log was not checked for this record. The chain ran once, from step 1 to `CHAIN_DONE`, with no stop and no resume. Arm B ran afterwards (`armB_go.log`).

This is a new engine on the same Flutter line as `992d30f0`, and the cell supersedes it. `992d30f0` is superseded, **not withdrawn**: it has no defect and stays published.

- engine `6940024c4aecd33c3818ba7c1880d23ad62f92de` (mml555/shorebird-flutter `selfhost/engine-next`, #43), was `c15dd1de` (Flutter 3.50.2 in both);
- Dart `52375874b0e4074147b0bdf08f499f2cb5ec51bd`, unchanged (the DEPS `dart_sdk_revision` of `6940024c`, read with `gh api`; the Dart SDK zips in the mint logs all say `52375874`);
- updater `bfb0b2bb783648a07cf8ee7612686c447e7f00d4`, was `d19ecdf6` (the DEPS `updater_rev` of `6940024c`, read with `gh api`). It carries upstream crash stack walking, the ports of upstream #488, #492 and #490, and #486;
- fallback engine `c18c60ef2dc00b9cb210c97cb37fb900d38b61e4`, unchanged;
- helpers `fe131bad031739bd4bbfd2cc844fa0ff522fcebe`;
- the Android embedding sources jars now ship with the cell (owner decision 2026-12-11);
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/213c9dfe....v2`](../../engine/route_b/cell_manifests/213c9dfe0c66a2a78f845686ac85998ec7c9d903.v2): 4141 B, `route-b-cell-v2`, `macos-ios-android`, 30 members. `shasum -a 256` of the file is `213c9dfe0c66a2a78f845686ac85998ec7c9d903befe5aff51d56a6bea0bb752`, which is also GitHub's digest of the release's `cell_manifest.v2`. The address is its first 40 hex digits. Its compiler line is `99bdad2e758bb9f58dc17cf4d69a841243e0791ea05c690f51829bf49ed79c44`.

The selector `0fcf42b4` was read with `gh api` (2026-12-13):

- branch `selfhost/3.50.2-cell-213c9dfe`, tag `selfhost-flutter-cell-213c9dfe` (annotated tag object `4ce16e856974767a848bc97cd174f2bad34dd08c`, tagger date 2026-12-13T08:09:45Z, peeled to `0fcf42b4`);
- commit date 2026-12-13T07:43:19Z, tree `9e18b132563775d5b88297b345efe658529534f2`, parent the engine commit `6940024c`;
- the commit's file list is `bin/internal/engine.version` alone.

It is selected by PR mml555/shorebird #490 (head `ca2864b686a183dff34dfa8bd1031daf4afe0a0f`), which sets `bin/internal/flutter.version` to `0fcf42b4`, adds the `6940024c` and `213c9dfe` pairings to `DartSdkCompatibility`, and carries the Caddyfile, `check_protection_matchers.py`, `experimental_hashes.map` and the cell descriptor. **#490 is not merged when this is written.** The CLI under test was `ca2864b6`, the head of #490 (`R12_REPO_SHA` in the workspace's `env.r12`; `armA.log` lines 63 and 64 show it checked out). Its trees are `packages/shorebird_cli` `48826d90`, `bin/internal` `b7e3013f` and `packages/code_push_server` `d2623c3a`. The record's `cli_revision` names this commit; once #490 merges, re-pin it to the merge commit (same CLI trees).

## What was minted

The mint's outputs were read from `~/Developer/shorebird-wt/mint-6940024c`. They are not in this repository.

- The compiler archive is 19955016 B, sha256 `99bdad2e...`, built 2026-12-13T06:51:05Z, `host_release_arm64_ddm`, Dart `52375874`. `route_b_analyze.aot` in it is `049ade17...`.
- `snapshot_order.log` ends `SNAPSHOT_ORDER_CHECK_PASS`. `audit.log` ends `AUDIT CLEAN — this compiler cell is reconstructible`. `publish_build.log` says `BUILT 103 files` (the overlay was 107 files for `992d30f0`; the host-extras tar has 27 files). The repack's `hydrate.log` says `CELL HYDRATED FROM THE DURABLE DISTRIBUTION`, 30 of 30 members.
- The engine's DEPS at `6940024c` name Dart `52375874` and updater `bfb0b2bb`.

The release is `cell-213c9dfe` on `mml555/shorebird`. From `gh release view cell-213c9dfe` (2026-12-13): `createdAt` 2026-12-13T07:45:22Z, `publishedAt` 08:18:57Z, target `ca2864b6`, not a prerelease. It holds 10 assets. Every digest below is GitHub's.

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `213c9dfe0c66a2a78f845686ac85998ec7c9d903befe5aff51d56a6bea0bb752` |
| `MANIFEST.sha256` | 276 | `e257d9dc...` |
| `LAYOUT.txt` | 5990 | `8e4986d0...` |
| `CELL.txt` | 386 | `b00c70e7...` |
| `cell-213c9dfe....tar` (the 30 members) | 751568384 | `1d0a8dc26e89e9a6659a24e5ac9a95e0660a1f039f365bdd41c67c3f31430393` |
| `host-extras-213c9dfe....tar` | 852122624 | `9711cd70...` |
| `PARTS.sha256` | 248 | `57043cd6b444a377cb794b22691399d6b5e054d98143add25a46932efa066e5d` |
| `files.sha256` | 19998 | `088fd0903aadff7a58550bbc3b30f7c650ef568f325cbbc232bb56058166dc9c` |
| `cell-213c9dfe....tar.part-aa` | 1992294400 | `bd7fe1e6fadc0e8382661ec176c1713102552aef5211ac302f582e3d76d081b2` |
| `cell-213c9dfe....tar.part-ab` | 1269174272 | `53c37afc333e00326d2610234e072757c1d87efb46dd5411943e70a59eb10ba4` |
| the parts joined | 3261468672 (the sum) | `78cd3530ea38797468562512f148b79470d9e7af99eef3af2038659800cd78eb` (the mint's notes; not re-hashed here) |

The local `part-aa` file was hashed with `shasum` and equals GitHub's digest. The other assets were not downloaded and hashed for this record. The chain's bootstrap closure does not download the release: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build. `bootstrap_closure.tsv` names the release's `cell-213c9dfe....tar` and `.tar.part-*` as the source URLs.

## Gates

`chain.log` (104 lines) ran from 2026-12-13T08:23:55Z to `CHAIN_DONE` 08:57:24Z (line 104). Arm B ran as a fresh container on arm A's control plane, from 08:57:37Z to `ARMB_DONE` 09:10:37Z (`armB_go.log` line 29). The evidence is in [`promotion-213c9dfe/`](promotion-213c9dfe/) (copied from ci-build: the same file set as `promotion-992d30f0/`, without the expired-certificate logs, plus `armB_go.log`; no private key or password was found in it).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `0fcf42b4` served at `refs/heads/selfhost/3.50.2-cell-213c9dfe` (08:23:55Z) | `chain.log` lines 2 to 4, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `213c9dfe0c66a2a78f845686ac85998ec7c9d903` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions`, `EXIT=0` (08:24:02Z) | `chain.log` lines 5 to 26, `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227534536 B, sha `03426660...`) and `engine_stamp.json` (246 B, sha `c325b722...`). Proxy mapping `45ececb2...` -> upstream engine `243fd893` | `chain.log` lines 27 to 31, `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 0fcf42b4... -> 213c9dfe...  (2 artifacts, size + sha256 verified)`, proxy mapping pinned (08:27:08Z) | `chain.log` lines 32 to 35, `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 08:27:32Z to 08:30:35Z), `Flutter 3.50.2-0.0.pre-571`. 7 requests, 5 overlay hits, 0 `/gcs/` | `chain.log` lines 36 to 56, `fresh_bootstrap_launch.log`, `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`, `EXIT=1`), as for `992d30f0` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `chain.log` lines 57 to 80, `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (08:44:48Z to 08:57:01Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `chain.log` lines 81 to 103, `armA.log` lines 138 to 141, 154 and 160, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: fixture on arm A's control plane (a release `1.0.0+1`, `latest_patch_number` 3), fresh container, exit 0 (08:57:46Z to 09:10:07Z). 39 requests, 37 overlay hits, 0 `/gcs/` | `armB_go.log` lines 27 to 29, `armB.log`, `armB_access.txt`, `arms/arm-B` |

There was no certificate expiry this time: the workspace's TLS pair had been renewed on 2026-12-11 (valid 365 days from 01:38:26Z), so the chain ran straight through.

The bootstrap printed `Framework • revision 0fcf42b4b1`, `Dart 3.14.2` and Engine revision `213c9dfe` (`fresh_bootstrap_launch.log` lines 71 to 73), and the Shorebird version `1.6.144+selfhost.1`.

## Request counts against `992d30f0`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_992d30f0.md` counted them, over the copied logs (`boot1_access.txt`, `rp_access.txt`, `armA_access.txt`, `armB_access.txt`). The overlay hits are the 200s.

| Log | `992d30f0`: requests (200 / 502), overlay hits, `/gcs/` | `213c9dfe`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal, file by file. Every non-200 is a 502 on `GET /`, the harness's probe. The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `992d30f0`, none of it in the counts: the closure rows' digests and the proxy mapping (the Dart SDK zip is 227534536 B in both, with sha256 `03426660...` here and `83d974ea...` there; `engine_stamp.json` is 246 B in both, `c325b722...` here and `f5fcc0f7...` there; the mapping's manifest digest is `45ececb2...`, was `392e46b5...`, and it names the same upstream engine `243fd893`), and the version string (`3.50.2-0.0.pre-571` here, `pre-567` there).

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run the same way as `992d30f0`'s; it does not exercise the compiler or any device.

## Engine and updater

The engine and the updater moved; Dart did not. `updater_revision` is `bfb0b2bb7836` in `compatibility.yaml` and `SUPPORTED_STATE.yaml` (12 digits, as `fetch_updater.sh` requires; was `d19ecdf6f019`), and the fixtures' `shorebird_code_push` `ref:` names the full commit `bfb0b2bb783648a07cf8ee7612686c447e7f00d4` (`manual_api_app` `pubspec.yaml` and `pubspec.lock`, `trackprobe_app` `pubspec.yaml`). The package `shorebird_code_push` is version 2.0.7 at both commits. `PolicyEpoch.b` does not count the updater `bfb0b2bb` yet; that is still the owner's decision.

## Device runs

Both ran on 2026-12-13 with CLI `ca2864b6`, the CLI of this chain.

- OnePlus CPH2551, Android 16: [`android-cell-213c9dfe`](../../engine/route_b/evidence/android-cell-213c9dfe/RESULT.md). A release, signed code and asset patches a1 and a2, and the rollback of a2 to patch 1. A forced SIGSEGV and SIGABRT; the next launch reported each to the server with stack frames (8 and 1). `flutter run --debug` and `--profile` built, installed and ran. The mirror serves this cell's debug and profile Maven poms unstamped (they name engine `6940024c`), so that run rewrote them in flight; #491 stamps them at mint time for later cells.
- iPhone 15, iOS 27.2.1: [`ios15-cell-213c9dfe`](../../engine/route_b/evidence/ios15-cell-213c9dfe/RESULT.md). A signed 3-target patch applied, three patches refused, rollback to the release.

The earlier cells' runs are on different engines and are not evidence for this one.

## Record checks

`tool/check_supported_state_record.sh` and `tool/check_updater_pin.sh` are run on this record's final text; see the PR body for the results. `check_supported_state_record.sh` checks that `cli_revision` is an ancestor of `HEAD`, which fails until #490 merges and the record is re-pinned. `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No iPhone 7 or x86_64 emulator run on this cell. iOS asset patches and the S3 backend were not run.
- `verify_supported_state.sh` was not run; the release parts (other than a local `part-aa`) were not downloaded and hashed; the compiler's own `analysisVersion` was not read here (the mint's `audit.log` was read).
- The server's `PATCH_ASSET_FLUTTER_REVISIONS` default does not list `0fcf42b4`. Adding it is a server change, made after an Android asset run on this cell.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `bfb0b2bb`.
- `engine_updater_evidence_guard.sh --require-engine` was not run for this record.
- #490 is not merged: `cli_revision` is not yet an ancestor of `main`.
