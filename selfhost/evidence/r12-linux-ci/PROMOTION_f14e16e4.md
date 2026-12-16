<!-- cspell:words ARMB -->
# Cell f14e16e4 (engine b3bb1e29, Flutter 3.50.3): the promotion chain, run on ci-build

Dates are 2026-12-16, UTC, unless they say otherwise. The chain is `selfhost/TOOLCHAIN_PROMOTION.md`. It ran in `/srv/ci-cache/shorebird-engine/promo-f14e16e4` on ci-build, once, from step 1 to `CHAIN_DONE`, with no stop and no resume. Arm B ran right after it (`armB_go.log`, `armB.log`).

This is a new engine on the same Flutter line (3.50.3). It widens what an iOS Dart patch may change. The cell supersedes `ce959aa4`. `ce959aa4` is superseded, **not withdrawn**: it stays published and releases cut on it keep working, with the narrower set of iOS patch edits their own tools accept.

- engine `b3bb1e29883b1207e9f7bb619711e988092177e2` (mml555/shorebird-flutter `selfhost/engine-next`, #45, merged 02:53:28Z), was `ba2cd5ea`. The release `engine-b3bb1e29...` was published 05:33:08Z with 7 assets;
- Dart `2167182d3f7576c66b7457305b24a86e147b8d41` (Dart 3.14.3), was `c98d121f` (mml555/dart-sdk-shorebird-lineage #17, merged 02:53:21Z). The engine's `DEPS` says the same (`dart_sdk_revision`, read with `gh api` for this record);
- updater `bfb0b2bb783648a07cf8ee7612686c447e7f00d4`, unchanged (`DEPS` `updater_rev`, read the same way);
- fallback engine `4eedb81e060082317769f309723cf7950b8571a3` (Shorebird `flutter_release/3.50.3`), unchanged;
- helpers `a22bb04ae6da0054879c3fb909acc4a7076b2da2` (the merge of mml555/shorebird #518, the wider iOS edits in the CLI);
- the compiler archive `route-b-compiler-darwin-arm64.zip` is this cell's own.

The descriptor is [`cell_manifests/f14e16e4....v2`](../../engine/route_b/cell_manifests/f14e16e432f8c69d3784bafdf0df4fc682e21a8a.v2): 4141 B, 33 lines, `route-b-cell-v2`, `macos-ios-android`, 30 members. Its sha256 is `f14e16e432f8c69d3784bafdf0df4fc682e21a8abb72d9a6f4def10bc7b6bcf2`, which is also GitHub's digest of the release's `cell_manifest.v2`. The address is its first 40 hex digits. Its compiler line names `3c56ab04801a99f9191e0c7ad9eb8ecf69c918aeab6d4900c000107c6df73534`, and its fallback line names `4eedb81e`.

The selector `54173d77e989dd09b5164f8393a10b88f7002ee4` is on mml555/shorebird-flutter:

- branch `selfhost/3.50.3-cell-f14e16e4`, tag `selfhost-flutter-cell-f14e16e4` (annotated tag object `4627366e2a7a323e666c4af5eb39b2a9de3f1480`, tagger date 06:02:20Z, peeled to `54173d77`);
- commit date 05:37:17Z, tree `93389e632541db050cfeb15b88d19d2f566f0ea8`, parent the engine commit `b3bb1e29`;
- the commit changes `bin/internal/engine.version` alone.

It is selected by PR mml555/shorebird #520 (merged 2026-12-16T07:40:57Z as `19cd4dcc17183e66c04c87b254d921834b072236`, with the same CLI trees as its head), which sets `bin/internal/flutter.version` to `54173d77`, adds the `b3bb1e29` and `f14e16e4` pairings to `DartSdkCompatibility` (both to Dart `2167182d`, and `2167182d` to the snapshot-order list), and carries the Caddyfile, `check_protection_matchers.py`, `experimental_hashes.map` and the cell descriptor. The CLI under test was `980cb875c57b724c2a5160ef09200c7bbd798bbf`, the head of #520 (`armA.log` and `armB.log` lines 63 and 64 show it checked out). Its CLI trees: `packages/shorebird_cli` `2e22280d2c6ac16e6c67f9ba78734f09bf32c21e`, `bin/internal` `487569626ae2e54526fac570cb697cadbd938e20`, `packages/code_push_server` `52dc54917086b185cac2cff01ba04bee4b34a98e`.

## What was minted

The mint's outputs are in `~/Developer/shorebird-wt/mint-wider` on the owner's Mac; they are not in this repository.

- `snapshot_order.log` ends `SNAPSHOT_ORDER_CHECK_PASS`. `audit.log` ends `AUDIT CLEAN — this compiler cell is reconstructible`.
- `publish_cell.sh --run` installed 103 files, all new, and read them back from the mirror as served. The setup package built from the release (`repack.sh --build`) says `CELL HYDRATED FROM THE DURABLE DISTRIBUTION`.

The release is `cell-f14e16e4` on `mml555/shorebird`. From `gh release view cell-f14e16e4`: `createdAt` 05:38:14Z, `publishedAt` 06:13:04Z, target `980cb875`. It holds 10 assets. Every digest below is GitHub's.

| Asset | Bytes | SHA-256 |
|---|---|---|
| `cell_manifest.v2` | 4141 | `f14e16e432f8c69d3784bafdf0df4fc682e21a8abb72d9a6f4def10bc7b6bcf2` |
| `MANIFEST.sha256` | 276 | `9d09992bc58b1d8bf87cd95c052c75064bfeabef26fc791f5dcc7af4bbe10e81` |
| `PARTS.sha256` | 248 | `7cdf31e17fd2a5d72f090876a71d2738c8ce95773c2fef95e971237402039e36` |
| `files.sha256` | 19998 | `9421406f31738832d70b834815bec395abf35007b89d7d1f22ef7cce69d3b88a` |
| `LAYOUT.txt` | 5990 | `4035d2fcc424a90f9a6bda5856d6db20c800e223a1a9f61c911e6daf777d344c` |
| `CELL.txt` | 386 | `f2db5442b6c9b6cd3a66c7425c7e49ed429a09f2649c66dce9f99dcc98489191` |
| `cell-f14e16e4....tar` (the 30 members) | 752141312 | `27dd2b93ae72323652dc31c6c6410075ecd493cf08eea2c618bc9c92a695d8e1` |
| `host-extras-f14e16e4....tar` | 852339200 | `d52692e94db352b82d67d2b84aadc1a0e252041ad02ddb3a42787f566194f9eb` |
| `cell-f14e16e4....tar.part-aa` | 1992294400 | `2b90aab835b2eadd7e8ac3bbf845ecc0551bfef1ae450120bdf153c556b1d213` |
| `cell-f14e16e4....tar.part-ab` | 1270089728 | `ef045c57a3738d945658cde8c3e32957d7d67d97737da4383b9c0205ad0eefc6` |
| the parts joined | 3262384128 (the sum) | `9a4aea3393ced0621d3978e0f6d09179e9d5f1707a0621950e9b7ab616b2bda1` (the mint's notes; not re-hashed here) |

The setup package (the two tars, `LAYOUT.txt` and `CELL.txt`, what `bootstrap_selfhost.sh` downloads) was added after the chain ran. Its digests equal the local build's.

The chain does not download the release: it reads `dart-sdk-linux-x64.zip` and `engine_stamp.json` from the sealed overlay on ci-build.

## Gates

`chain.log` ran from 06:34:55Z to `CHAIN_DONE` 07:07:46Z (line 104). Arm B ran as a fresh container on arm A's control plane (07:08:14Z to 07:20:52Z; `ARMB_DONE` 07:21:25Z, the last line of `armB_go.log`). The evidence is in [`promotion-f14e16e4/`](promotion-f14e16e4/), copied from ci-build: the same file set as `promotion-ce959aa4/` plus `armB_go.log`. No private key, password or API key was found in it.

| # | Gate | Result | Evidence |
|---|---|---|---|
| 1 | candidate exists in the owned Flutter mirror | PASS: `54173d77` served at `refs/heads/selfhost/3.50.3-cell-f14e16e4` | `chain.log` lines 1 to 4, `guard_candidate.log` |
| 2 | exact `engine.version` | PASS: `f14e16e432f8c69d3784bafdf0df4fc682e21a8a` | same |
| 3 | SEALED + COLD bootstrap discovery | PASS: `BOOTSTRAP COMPLETED under seal after 0 additions`, `EXIT=0` (06:35:04Z) | `chain.log` lines 5 to 26, `bootstrap_discovery.log` |
| 4 | bootstrap manifest banked | PASS, 2 rows: `dart-sdk-linux-x64.zip` (227623126 B, sha `b2bb5974...`) and `engine_stamp.json` (246 B, sha `a02490f8...`). Proxy mapping `488466d2...` -> upstream engine `95122026668d749d712dbdb069255e7385e5029f` | `chain.log` lines 27 to 31, `bootstrap_closure.tsv`, `proxy_mapping.tsv` |
| 5 | `bootstrap_closure_guard.sh` | PASS: `CLOSURE OK 54173d77... -> f14e16e4...  (2 artifacts, size + sha256 verified)`, proxy mapping pinned (06:38:21Z) | `chain.log` lines 32 to 35, `guard_candidate.log` |
| 6 | fresh sealed cold bootstrap | PASS: arm BOOT1, exit 0 (started 06:38:23Z). 7 requests, 5 overlay hits, 0 `/gcs/` | `chain.log` lines 36 to 56, `fresh_bootstrap_launch.log`, `arms/arm-BOOT1`, `boot1_access.txt` |
| 7 | sealed release/patch artifact discovery | `check_rp_arms`: ok. Arms 1 and 2 and both self-tests pass; arm 3 is the expected single-release exit 0. The harness's own verdict is FAIL on that one check (`1 check(s) failed`, `EXIT=1`), as for `ce959aa4` (the discovery control plane has one release, so the chooser is never reached). 36 requests, 35 overlay hits, 0 `/gcs/` | `chain.log` lines 57 to 80, `release_patch_discovery.log`, `rp_arms.txt`, `rp_access.txt` |
| 8 | fresh Linux release/patch smoke | PASS: R12 arm A, fresh container, exit 0 (06:55:26Z to 07:07:19Z). 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `chain.log` lines 81 to 104, `armA.log` lines 127 to 144 and 157, `armA_access.txt`, `arms/arm-A` |
| 8b | R12 arm B | PASS: on arm A's control plane, fresh container, exit 0. 39 requests, 37 overlay hits, 0 `/gcs/`. Arm 3 refused the chooser by name, exit 64 | `armB.log` lines 128 to 145 and 158, `armB_go.log`, `armB_access.txt`, `arms/arm-B` |

`chain.log` line 28 has a `grep: ...bootstrap_closure.tsv: No such file or directory`, from a first grep before the file existed; the step went on to pass. `armB_go.log` has one `curl: (7) Failed to connect`, from the first try while the control plane was starting; the next one answered.

`flutter --version` prints `3.50.2-0.0.pre-585`, `channel stable` (`bootstrap.log` line 13 of each arm): mml555/shorebird-flutter has no `3.50.2` or `3.50.3` tag, so it counts from the last tag it has. The line is not a sign that the engine is 3.50.2. The Shorebird version is `1.6.144+selfhost.1`.

## Request counts against `ce959aa4`

Counted from the access logs' `handled request` lines, by `status`. The overlay hits are the 200s.

| Log | `ce959aa4`: requests (200 / 502), `/gcs/` | `f14e16e4`: requests (200 / 502), `/gcs/` |
|---|---|---|
| boot | 7 (5 / 2), 0 | 7 (5 / 2), 0 |
| discovery | 36 (35 / 1), 0 | 36 (35 / 1), 0 |
| arm A | 39 (37 / 2), 0 | 39 (37 / 2), 0 |
| arm B | 39 (37 / 2), 0 | 39 (37 / 2), 0 |

Every count is equal. The per-request URIs were not compared.

The Linux chain does not run the darwin compiler archive. It shows that the new descriptor, its selector and the Dart SDK bootstrap and run as the earlier cells' do; it does not exercise the wider iOS edits or any device. The iPhone run does.

## Engine, Dart and updater

The engine and Dart moved; the updater did not. `updater_revision` stays `bfb0b2bb7836`, so the fixtures, `UPDATER_CONTRACT.md` and the pins checked by `tool/check_updater_pin.sh` are unchanged. `PolicyEpoch.b` still does not count the updater `bfb0b2bb`; that is still the owner's decision.

## Device runs

Both ran on 2026-12-16 with CLI `980cb875`, the CLI under test.

- iPhone 7, iOS 15.8.8: [`ios-cell-f14e16e4`](../../engine/route_b/evidence/ios-cell-f14e16e4/RESULT.md). The releases verified against the published cell. Eleven signed patches applied and showed their changes, among them the wider edits of #518 and `keep_flutter_widgets`; three edits that must be refused were refused before upload; rollbacks to an earlier patch and to the release worked. One set of steps was run again after a fault in the test was fixed.
- OnePlus CPH2551, Android 16: [`android-cell-f14e16e4`](../../engine/route_b/evidence/android-cell-f14e16e4/RESULT.md). A release, signed code and asset patches a1 and a2, and the rollback of a2 to patch 1. A forced SIGSEGV and SIGABRT; the next launch reported each to the server with stack frames (8 and 1). `flutter run --debug` and `--profile` built, installed and ran. The release and both patch builds had Hybrid Composition++ off; the APK was not read back from the phone.

The earlier cells' runs are on different engines and are not evidence for this one.

## Record checks

`tool/check_supported_state_record.sh`, `tool/check_updater_pin.sh` and `tool/check_yaml_parses.py` pass on this record's final text (run on the Mac, 2026-12-16). `verify_supported_state.sh` was not run for this record (it needs a bootstrapped checkout at the recorded selector and the minted overlay; neither is in this worktree).

## Not done

- No iPhone 15 or x86_64 emulator run on this cell. iOS asset patches and the S3 backend were not run.
- `verify_supported_state.sh` was not run; the release parts were not downloaded and hashed.
- The server's `PATCH_ASSET_FLUTTER_REVISIONS` default (server 2.6.0) does not list `54173d77`; until a server that does ships, name it in the variable. The Android asset run set the variable by hand.
- `PolicyEpoch.b` and `epoch_b_progress.sh` do not count updater `bfb0b2bb`.
- `engine_updater_evidence_guard.sh --require-engine` and the engine host test `impeller_gles_without_surface_unittests` were not run for this record.
- The `FlutterMacOS.framework.zip` overrides from upstream flutter#438 are not ported (#506).
