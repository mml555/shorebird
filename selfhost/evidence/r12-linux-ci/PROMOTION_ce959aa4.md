<!-- cspell:words ARMB -->
# Cell ce959aa4 (engine ba2cd5ea, Flutter 3.50.3): the promotion chain, run on ci-build

Dates are 2026-12-14, UTC. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-ce959aa4` on ci-build. The clone script's own log was not checked for this record. The chain ran once, from step 1 to `CHAIN_DONE`, with no stop and no resume. Arm B ran afterwards (`armB.log`).

This is a new engine on the next Flutter line (3.50.3), and the cell supersedes `213c9dfe`. `213c9dfe` is superseded, **not withdrawn**: it has no defect and stays published; releases cut on it keep working.

- engine `ba2cd5ea102580a25144f170e216d4b83d2966d2` (mml555/shorebird-flutter `selfhost/engine-next`, #44, merged 2026-12-14T05:20:08Z), was `6940024c` (Flutter 3.50.3, was 3.50.2). The release `engine-ba2cd5ea...` was published 2026-12-14T16:48:06Z with 7 assets;
- Dart `c98d121f5b75b355939f4d761f4da6d77a21cd68` (Dart 3.14.3), was `52375874`. It is stock Dart 3.14.3 merged into `52375874` (mml555/dart-sdk-shorebird-lineage #16, which adds upstream commit `f1cd837b`). The mint's Dart SDK zips all say `c98d121f`. The engine's `DEPS` says the same: `dart_sdk_revision` `c98d121f…` (read with `gh api` 2026-12-14). The value rests on PR #509, `mint.env` and the mint notes;
- updater `bfb0b2bb783648a07cf8ee7612686c447e7f00d4`, unchanged (per PR #509 and the mint's `mint.env`; the engine's `DEPS` `updater_rev`, read with `gh api` 2026-12-14);
- fallback engine `4eedb81e060082317769f309723cf7950b8571a3` (Shorebird `flutter_release/3.50.3`), was `c18c60ef`;
- helpers `e232864b21fabf3f559b034318ce1e70638fa172`;
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/ce959aa4....v2`](../../engine/route_b/cell_manifests/ce959aa4a15befaa042051b4ad849cb790004ced.v2): 4141 B, 33 lines, `route-b-cell-v2`, `macos-ios-android`, 30 members. `shasum -a 256` of the file is `ce959aa4a15befaa042051b4ad849cb790004cedadded64e9cfd1c09153d9b51`, which is also GitHub's digest of the release's `cell_manifest.v2`. The address is its first 40 hex digits. Its compiler line is `download.shorebird.dev/shorebird/%H/route-b-compiler-darwin-arm64.zip 29fa16059bfbc79500a445865e5168bab7503bc188863c9e421c6e32355f9093`, and its fallback line names `4eedb81e`.

The selector `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc` is on mml555/shorebird-flutter:

- branch `selfhost/3.50.3-cell-ce959aa4`, tag `selfhost-flutter-cell-ce959aa4` (annotated tag object `f2889d489de671793b147c7a1269eb4711436369`, tagger date 2026-12-14T16:57:34Z, peeled to `6dd819cb`);
- commit date 2026-12-14T16:51:51Z, tree `3aaa29646c04e4255511a10de6fe20c5cd83aabf`, parent the engine commit `ba2cd5ea`;
- the commit's file list is `bin/internal/engine.version` alone. (The tag, dates, tree and file list were given to this record by the minting run; they were not read again here.)

It is selected by PR mml555/shorebird #509, which sets `bin/internal/flutter.version` to `6dd819cb`, adds the `ba2cd5ea` and `ce959aa4` pairings to `DartSdkCompatibility` (both to Dart `c98d121f`, and `c98d121f` to the snapshot-order list), and carries the Caddyfile, `check_protection_matchers.py`, `experimental_hashes.map` (fallback `4eedb81e`), the cell descriptor and the `mint/README.md` change. The CLI under test was `7e11e2c7e6bf9d30d20622a05927c981fefaba8c`, the head of #509 (`R12_REPO_SHA` in the workspace's `env.r12`; `armA.log` lines 63 and 64 show it checked out). #509 merged on 2026-12-14T18:11:28Z as `2c5ded301045618082437346d23125adf266066e`. The CLI trees are equal at the head and at the merge: `packages/shorebird_cli` `49e16d79478fa68b55cb8fe6c5cb915664ed0860`, `bin/internal` `211b0ef7d11d6b8cfb9eaa7719d1511b9a78a1f3`, `packages/code_push_server` `8385fb8371b2b0b947b4d7db0921e4fb1618a095` (`git diff --stat` between the two over these paths is empty). The record's `cli_revision` names the merge commit; the device runs used a detached checkout of it.

## What was minted

The mint's outputs were read from `~/Developer/shorebird-wt/mint-3503`. Its output directories were deleted afterwards to free disk, so only its logs and notes remain; they are not in this repository.

- The compiler archive is 19954975 B, sha256 `29fa1605...`, built 2026-12-14T07:46:37Z, `host_release_arm64_ddm`, Dart `c98d121f`. `route_b_analyze.aot` in it is `0bacca06...` (the archive's `PROVENANCE.txt` lists the same; the mint's input zip was re-hashed on 2026-12-14 and equals `29fa1605...`).
- `snapshot_order.log` ends `SNAPSHOT_ORDER_CHECK_PASS`. `audit.log` ends `AUDIT CLEAN — this compiler cell is reconstructible`. `publish_engine.sh --run` installed 103 files, all new, and the overlay build says `BUILT 103 files` (the host-extras tar has 27 host files). `stage_mint.sh --run` staged 30 members, none missing, no AppleDouble entries, 103 files plus 73 extras. The repack's `hydrate.log` says `CELL HYDRATED FROM THE DURABLE DISTRIBUTION`.
- `artifacts_manifest.yaml` equals `6940024c`'s apart from the hashes and comments, and three `darwin-x64*/FlutterMacOS.framework.zip` overrides from upstream shorebirdtech/flutter#438. That change is not ported: nothing downloads those three files, and issue mml555/shorebird #506 tracks the port.

The release is `cell-ce959aa4` on `mml555/shorebird`. From `gh release view cell-ce959aa4` (2026-12-14): `createdAt` 2026-12-14T16:53:42Z, `publishedAt` 17:09:45Z, target `7e11e2c7`, not a prerelease, not a draft. It holds 10 assets. Every digest below is GitHub's.

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `ce959aa4a15befaa042051b4ad849cb790004cedadded64e9cfd1c09153d9b51` |
| `MANIFEST.sha256` | 276 | `0414b135e6edad0ec803dc6f7432f48b3df4d37113c12bacc2407e3fa025de65` |
| `LAYOUT.txt` | 5990 | `e25843c034a79f4596d1b50fb90ac93b528090a840adbbed277f174882e69ddb` |
| `CELL.txt` | 386 | `8b9a5bbfded79e224584b4bb487ca9d6439cff48c2ce7cc8d7a8de40cf6c7f9b` |
| `cell-ce959aa4....tar` (the 30 members) | 751604224 | `0e9896ad6bf23fbe22a8c101ca8fc5ec686446d1d6dbe2f58012c341340c9036` |
| `host-extras-ce959aa4....tar` | 852145664 | `bad250b63c8f795163d97623f7ad48e22a5513ecce3256e17122dbbbd8a707bc` |
| `PARTS.sha256` | 248 | `3f6a6697336f477c3cdc47109fc12f05b83530d4c96a1897bf5fc4fed5aa39d9` |
| `files.sha256` | 19998 | `99939005dd6946abc2f369f7b5a64fbf453c581279a4b11e00a14ff2ac9f7c01` |
| `cell-ce959aa4....tar.part-aa` | 1992294400 | `eaa9ea8a11964b1a0b54eb77e90938de824f83ea13016ea5d40af922d9606c30` |
| `cell-ce959aa4....tar.part-ab` | 1269341184 | `ec6938429f2c2a50d2ba1250368fee87902db53e2029ad78f03fe9f5348be001` |
| the parts joined | 3261635584 (the sum) | `9e18d436783e11a54941597b4edd783cab1e3f861a46ebcba99a3d787aa8ea3e` (the mint's notes; not re-hashed here) |

None of the release assets was downloaded and hashed for this record. The chain's bootstrap closure does not download the release: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build.

## Gates

`chain.log` (104 lines) ran from 2026-12-14T17:13:49Z to `CHAIN_DONE` 17:43:58Z (line 104). Arm B ran as a fresh container on arm A's control plane, from 17:47:14Z to 17:57:59Z (`ARMB_DONE` 17:58:23Z, `armB.log` line 167). The evidence is in [`promotion-ce959aa4/`](promotion-ce959aa4/) (copied from ci-build: the same file set as `promotion-213c9dfe/` except `armB_go.log`, which this run did not write; no private key or password was found in it).

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `6dd819cb` served at `refs/heads/selfhost/3.50.3-cell-ce959aa4` (17:13:49Z precondition) | `chain.log` lines 1 to 4, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `ce959aa4a15befaa042051b4ad849cb790004ced` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions`, `EXIT=0` (17:13:58Z) | `chain.log` lines 5 to 26, `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227535541 B, sha `bae39003...`) and `engine_stamp.json` (246 B, sha `d23ae46e...`). Proxy mapping `e49f3908...` -> upstream engine `95122026668d749d712dbdb069255e7385e5029f` | `chain.log` lines 27 to 31, `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 6dd819cb... -> ce959aa4...  (2 artifacts, size + sha256 verified)`, proxy mapping pinned (17:16:57Z) | `chain.log` lines 32 to 35, `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (container 17:17:22Z to 17:20:34Z). 7 requests, 5 overlay hits, 0 `/gcs/` | `chain.log` lines 36 to 56, `fresh_bootstrap_launch.log`, `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`, `EXIT=1`), as for `213c9dfe` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `chain.log` lines 57 to 80, `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (17:33:37Z to 17:43:36Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `chain.log` lines 81 to 104, `armA.log` lines 127 to 141, 154 and 160, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: on arm A's control plane (releases `1 0.8.1+1` and `2 1.0.0+1`, both android, active), fresh container, exit 0 (17:47:14Z to 17:57:59Z). 39 requests, 37 overlay hits, 0 `/gcs/` | `armB.log` lines 95 to 100, 155 to 167, `armB_access.txt`, `arms/arm-B` |

`chain.log` line 28 has a `grep: ...bootstrap_closure.tsv: No such file or directory`, from a first grep before the file existed; the step went on to pass. No certificate expiry was seen in the logs; the expiry date of the workspace's TLS pair was not checked for this run.

The bootstrap printed `Framework • revision 6dd819cb2e`, `Dart 3.14.3 • DevTools 2.61.0`, Engine revision `ce959aa4a1` and the Shorebird version `1.6.144+selfhost.1` (`fresh_bootstrap_launch.log` lines 71 to 76). `flutter --version` prints `3.50.2-0.0.pre-584`: mml555/shorebird-flutter has no `3.50.2` or `3.50.3` tag, so it counts from the last tag it has (`git describe` gives `3.50.3-562-g6dd819cb`). The line is not a sign that the engine is 3.50.2.

## Request counts against `213c9dfe`

The request counts are the access logs' `handled request` lines, counted by `status`, as `PROMOTION_213c9dfe.md` counted them. The overlay hits are the 200s.

| Log | `213c9dfe`: requests (200 / 502), overlay hits, `/gcs/` | `ce959aa4`: requests (200 / 502), overlay hits, `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 5, 0 | 7 (5 / 2), 5, 0 |
| discovery | 36 (35 / 1), 35, 0 | 36 (35 / 1), 35, 0 |
| arm A | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |
| arm B | 39 (37 / 2), 37, 0 | 39 (37 / 2), 37, 0 |

Every count is equal. Every non-200 is a 502 on `GET /`, the harness's probe. The per-request URIs were not compared between the two sets, only the counts. Bootstrap discovery added 0 closure rows.

What does differ from `213c9dfe`, none of it in the counts: the closure rows' digests and the proxy mapping (the Dart SDK zip is 227535541 B here and 227534536 B there; `engine_stamp.json` is 246 B in both; the mapping's manifest digest is `e49f3908...`, was `45ececb2...`, and it names upstream engine `95122026`, was `243fd893`), the version string (`3.50.2-0.0.pre-584` here, `pre-571` there), and the channel: each arm's `bootstrap.log` line 13 says `channel stable` here and `channel [user-branch]` there. The CLI now checks Flutter out on branch `stable` (the upstream #4644 port, #497), which is also why release builds pass HCPP off.

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run the same way as the earlier cells'; it does not exercise the compiler or any device.

## Engine, Dart and updater

The engine and Dart moved; the updater did not. `updater_revision` stays `bfb0b2bb7836` in `compatibility.yaml` and `SUPPORTED_STATE.yaml`, and the fixtures' `shorebird_code_push` `ref:` still names `bfb0b2bb783648a07cf8ee7612686c447e7f00d4`, so the fixtures, `UPDATER_CONTRACT.md` and the pins checked by `tool/check_updater_pin.sh` are unchanged. `PolicyEpoch.b` still does not count the updater `bfb0b2bb`; that is still the owner's decision.

## Device runs

Both ran on 2026-12-14 with CLI `2c5ded30`, the merge of the CLI under test (same CLI trees as `7e11e2c7`).

- OnePlus CPH2551, Android 16: [`android-cell-ce959aa4`](../../engine/route_b/evidence/android-cell-ce959aa4/RESULT.md). A release, signed code and asset patches a1 and a2, and the rollback of a2 to patch 1. A forced SIGSEGV and SIGABRT; the next launch reported each to the server with stack frames (8 and 1). `flutter run --debug` and `--profile` built, installed and ran; the mirror served the cell's poms stamped (#491), so nothing was rewritten. The release, both patch builds and the phone's installed APK had Hybrid Composition++ off.
- iPhone 7, iOS 15.8.8: [`ios-cell-ce959aa4`](../../engine/route_b/evidence/ios-cell-ce959aa4/RESULT.md). The release verified against the published cell; a signed 3-target patch applied (`applied 3/3`), three patches were refused, rollback to the release.

The earlier cells' runs are on different engines and are not evidence for this one.

## Record checks

`tool/check_supported_state_record.sh` (`ok (cli 2c5ded30 -> selector 6dd819cb -> cell ce959aa4)`), `tool/check_updater_pin.sh` and `tool/check_yaml_parses.py` pass on this record's final text (run on the Mac, 2026-12-14). `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No iPhone 15 or x86_64 emulator run on this cell. iOS asset patches and the S3 backend were not run.
- `verify_supported_state.sh` was not run; the release parts were not downloaded and hashed; the compiler's own `analysisVersion` was not read here (the mint's `audit.log` was read).
- The server's `PATCH_ASSET_FLUTTER_REVISIONS` default (server 2.5.0) does not list `6dd819cb`. PR #510 adds it; until a server with it ships, name it in the variable. The Android asset run set the variable by hand.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `bfb0b2bb`.
- `engine_updater_evidence_guard.sh --require-engine` was not run for this record.
- The engine host test `impeller_gles_without_surface_unittests` was not run for engine `ba2cd5ea`. The review of mml555/shorebird-flutter #44 (comment 7688209584) named it as the test most likely to notice an interaction with the 3.50.3 merge. Not checked.
- The `FlutterMacOS.framework.zip` overrides from upstream flutter#438 are not ported (#506).
