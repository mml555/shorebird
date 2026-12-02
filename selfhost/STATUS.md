<!-- cspell:words ADRP dartdev nehelper nutsfix sbrel uiautomator ureq -->
# Fork status

As of 2026-12-02 (Pacific; `mml555/shorebird` `main` after #374) for the supported-stack
paragraphs, In flight and the open items; the other sections are as of the date they give.
This is the starting point for picking the work back up: what state the four repositories are in, what is proven, what is open, and what to do next. Update it
when an item here changes; history of how things got here lives in the PRs and in
[`STATE_OF_THE_SYSTEM.md`](STATE_OF_THE_SYSTEM.md).

Feature-by-feature comparison with upstream Shorebird: [`UPSTREAM_PARITY.md`](UPSTREAM_PARITY.md).

**Supported stack since 2026-12-01** (newer than the sections below): CLI `4a1ee69a` (the merge of #354, which selects the cell; the chain used #354's head `3617271d`, whose product trees equal the merge's), shorebird-flutter `a80b03bc` (branch `selfhost/3.50.1-cell-e6e7c334`, tag `selfhost-flutter-cell-e6e7c334`), cell `e6e7c334` over a NEW engine, `7db2878e` (Flutter 3.50.1; Dart `f4d110d2`, which has snapshot reference ordering in `gen_snapshot`, dart-sdk-shorebird-lineage #12 and #13, off unless `SHOREBIRD_SNAPSHOT_ORDER` is set; updater `64a458f0` unchanged; fallback engine `12266459`). The cell is `route-b-cell-v2`, `macos-ios-android`, 30 members, compiler archive `724e007d...` (19952555 B). The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux promotion chain is in [`PROMOTION_e6e7c334.md`](evidence/r12-linux-ci/PROMOTION_e6e7c334.md): one run; the closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed, with the same request counts as `e987fc45`'s. On 2026-12-01 an iPhone 7 regression run ([`ios-cell-e6e7c334`](engine/route_b/evidence/ios-cell-e6e7c334/RESULT.md)) and an Android run on the OnePlus ([`android-cell-e6e7c334`](engine/route_b/evidence/android-cell-e6e7c334/RESULT.md)) passed on this cell, each with signed patches and a rollback. An x86_64 emulator run ([`android-x64-cell-e6e7c334`](engine/route_b/evidence/android-x64-cell-e6e7c334/RESULT.md), AVD `x64api34` on ci-build) passed the same Android steps the same day. On 2026-12-01 a clean `bootstrap_selfhost.sh` run from the `selfhost-v3.1.0` tag ended `SUPPORTED STATE VERIFIED` (35 checks `ok`, 0 failed, one optional check skipped), and the compiler audit printed `AUDIT CLEAN` ([`verify-e6e7c334`](engine/route_b/evidence/verify-e6e7c334/RESULT.md)). Since [#363](https://github.com/mml555/shorebird/pull/363) (2026-12-01) the CLI's refusal for a withdrawn engine names `e6e7c334` (`WithdrawnEngineException.supportedCell`); the supported CLI pin stays `4a1ee69a`, because the record pins that CLI tree, so that CLI (and `selfhost-v3.1.0`, released minutes before #363 merged) still names `e987fc45` in that refusal. This stack is released as `selfhost-v3.1.0` (2026-12-01).
Cell `e987fc45` is superseded by `e6e7c334`, **not withdrawn**: it has no defect, stays published, and releases cut on it keep working. Its text follows, as written when it was the supported cell.

**Supported stack since 2026-11-29, `e987fc45`, superseded** (newer than the sections below): CLI `20187589` (#327), which refuses a self-hosted release with no patch signing key unless `--no-patch-signing` is given; before that CLI `7f14e427`, whose only change from `c794c10a` is that the refusal for a withdrawn engine names `e987fc45`; before that CLI `c794c10a` (the merge of #321, which selects the cell; the chain and the iPhone run used #321's head `312e26d2`, whose product trees equal the merge's), shorebird-flutter `38eec048`, cell `e987fc45` over the SAME engine as before, `93adf4fb` (Dart `e3f6fa90`; updater `64a458f0` and the fallback engine `f0a7d291` unchanged). Only the compiler archive changed: `bce90728...` (19948671 B) carries analysis 25 (#316), which narrows an await of a provable `_Future`. The cell is `route-b-cell-v2`, `macos-ios-android`, 30 members, and its descriptor differs from `c9208259`'s in the compiler archive line alone. A patch is analyzed by the compiler of the cell its release was built on, so only releases cut on `e987fc45` gain analysis 25; releases cut on `c9208259` keep working and keep its analyzer.
The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux promotion chain is in [`PROMOTION_e987fc45.md`](evidence/r12-linux-ci/PROMOTION_e987fc45.md): one run; the closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed, with the same request counts as `c9208259`'s. `verify_supported_state.sh` and the compiler audit were not run for this record.
**iPhone-run, a regression check** ([`ios-cell-e987fc45`](engine/route_b/evidence/ios-cell-e987fc45/RESULT.md), 2026-11-28): a fresh release `1.0.0+81` took a signed 3-target patch (`p03` + `p16` + `p29` + `p07`, with the await loop) as patch 1, and it applied 3/3 on five launches; the combo (`Iterable.map`, `toList`), `p20` and `p30` were refused as expected. It does not show analysis 25 against `c9208259`'s analyzer (#316's unit tests do), no rollback happened, and no Android or forged-patch run was made on this cell; the `c9208259` runs of the same engine ([iPhone](engine/route_b/evidence/ios-cell-c9208259-forced-partial/RESULT.md), [Android](engine/route_b/evidence/android-cell-c9208259/RESULT.md)) are not repeated.
**Withdrawn and superseded cells**: engine `c9a5421c` and cell `04e5ef97` are withdrawn (a stale revision label in their Dart SDK zips, fixed by #301 and lineage #9). Cell `97f91aff` (engine `64abe347`, #303; Linux promotion passed 2026-11-26) is superseded: on the iPhone a forged patch crashed it in pre-main activation (SIGSEGV), see [`ios-cell-97f91aff-activation-crash`](engine/route_b/evidence/ios-cell-97f91aff-activation-crash/RESULT.md). The exact shape that crashed it (its patch 4: a 1-target `loadGreeting` patch with a missing selector appended, so 2 targets) was rerun on `83198f59` on 2026-11-26: `REFUSED (target-missing)`, `rolled back 1/1 attached targets`, marked known bad, no crash ([crash shape](engine/route_b/evidence/ios-cell-83198f59-forced-partial/RESULT.md#the-97f91aff-crash-shape-rerun)). Since #311 (decided by the owner 2026-11-27) the CLI refuses these four engines and cells: release and patch stop before building. None was overwritten, and all four hashes stay in the protection groups and the hash map. Cells `c9208259` and `83198f59` are superseded, **not withdrawn**: neither is in `DartSdkCompatibility.withdrawnRevisions` or any refusal list, and releases cut on them keep working. `c9208259` has no defect; it only lacks analysis 25. On `83198f59`'s engine (`88a7bf8c`) a patch whose payload did not load aborted the app before `main` instead of rolling back; it is not refused because that would block patching apps already released on it, and its defect needs a patch whose payload fails to load, which the matching compiler does not produce (its section is below). An app on either should move to `e987fc45` when it next releases.
Cell `c9208259` is superseded; its text follows, as written when it was the supported cell.

**Previous supported stack, 2026-11-27, second move that day (cell `c9208259`, superseded not withdrawn)** (newer than the sections below): CLI `4a7b75ee` (the merge of #313, which selects the cell; the chain and both device runs used #313's head `4a3adb1d`, whose product trees equal the merge's), shorebird-flutter `246fd6f6`, cell `c9208259` over a NEW engine, `93adf4fb` (the merge of shorebird-flutter #24; Dart `e3f6fa90`, the merge of lineage #11; updater `64a458f0` and the fallback engine `f0a7d291` unchanged). A patch whose payload does not load (an unsupported bytecode format version, or a reference the release lacks) is now refused and rolled back; on `88a7bf8c` it aborted the app before `main`. The cell is `route-b-cell-v2`, `macos-ios-android`, 30 members, compiler archive `8fc97128...` (19947858 B).
The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux promotion chain is in [`PROMOTION_c9208259.md`](evidence/r12-linux-ci/PROMOTION_c9208259.md): one run; the closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed. `verify_supported_state.sh` and the compiler audit were not run for this record.
**iPhone-run with limits** ([`ios-cell-c9208259-forced-partial`](engine/route_b/evidence/ios-cell-c9208259-forced-partial/RESULT.md), 2026-11-27): five forged partial patches (retarget-last, reuse-first-payload, append, and the new bad-format-last and unresolve-last, whose payload does not load) were each refused and rolled back as a whole, the next boot skipped the bad patch and kept patch 1 at 3/3, and nothing crashed. Forged patches only, one fresh signing key, one device. **Android-run too** ([`android-cell-c9208259`](engine/route_b/evidence/android-cell-c9208259/RESULT.md), 2026-11-27, OnePlus CPH2551, arm64 only): signed patches 1 (`t254`) and 2 (the `awaits` set) each verified and launched, and a rollback of patch 2 fell back to patch 1. No negative signing cases were run. An **x86_64 emulator run** ([`android-x64-cell-c9208259`](engine/route_b/evidence/android-x64-cell-c9208259/RESULT.md), 2026-11-27) repeated the same steps: both signed patches verified and launched, and the rollback fell back to patch 1 (its Limits list where it differs from the phone run); e987fc45 has since superseded c9208259 over the same engine, and no x86_64 run was made on e987fc45.
Cell `83198f59` is superseded; its text follows, as written when it was the supported cell.

**Previous supported stack, 2026-11-27 (cell `83198f59`, superseded not withdrawn)** (newer than the sections below): CLI `910ff250` (the merge of #307, which selects the cell, and #308, a `device_run` harness fix), shorebird-flutter `b259cf54`, cell `83198f59` over a NEW engine, `88a7bf8c` (the merge of shorebird-flutter #23; Dart `a42323e3`; updater `64a458f0` and the fallback engine `f0a7d291` unchanged). Since `09c6f422` the engine has the all-or-nothing container rollback and the Dart revision-label fix, and refuses an already-loaded payload library instead of crashing. The cell is `route-b-cell-v2`, `macos-ios-android`, 30 members, compiler archive `36e59039...` (analysis version 24, unchanged).
The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux promotion chain is in [`PROMOTION_83198f59.md`](evidence/r12-linux-ci/PROMOTION_83198f59.md): one run; the closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed.
**iPhone-run with limits** ([`ios-cell-83198f59-forced-partial`](engine/route_b/evidence/ios-cell-83198f59-forced-partial/RESULT.md), 2026-11-26): forged partial patches (retarget-last, reuse-first-payload, append) were each refused and rolled back as a whole, the next boot skipped the bad patch and kept patch 1 at 3/3, and nothing crashed. Forged patches only, one fresh signing key, one device. **Android-run too** ([`android-cell-83198f59`](engine/route_b/evidence/android-cell-83198f59/RESULT.md), 2026-11-26, OnePlus CPH2551, arm64 only): signed patches 1 (`t254`) and 2 (the `awaits` set) each verified and launched, and a rollback of patch 2 fell back to patch 1. No negative signing cases were run.
Cell `9995f957` is superseded; its text follows, as written when it was the supported cell.

**Previous supported stack, 2026-11-23 (cell `9995f957`, superseded)** (newer than the sections below, which still describe 2026-11-11): CLI
`bd050aea` (the merge of #295, which keeps `catchError`, `whenComplete` and `timeout` as #291, merge `668ce3f0`, keeps `then` for #289's `await` case; the cell was selected by #285, merge `2f0b38a6`), shorebird-flutter `8e996cae`, cell `9995f957` over the same engine `09c6f422` (Flutter 3.50, Dart `0cd04a77`, updater `64a458f0`).
Cell `9995f957` is `f2458551` with one member changed, the compiler archive, which carries the Route B analyzer of #277 (analysis 24: an await is reported as `Future.then`, the #254 case). It was minted by `mint_cell_v2.sh` (#283), and its host extras were carried by `carry_cell_extras.py` (#284).
The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux
promotion chain is in [`PROMOTION_9995f957.md`](evidence/r12-linux-ci/PROMOTION_9995f957.md): one run, no resume; the closure guard verified 2 of 2 ledger rows, and R12 arm A and arm B passed.
**This cell is iPhone-run with limits, with CLI `668ce3f0`** ([`ios-cell-9995f957-future-then`](engine/route_b/evidence/ios-cell-9995f957-future-then/RESULT.md), 2026-11-23): an iOS release now keeps `Future.then` (#291), so `p06`, `p07`, `p08` and the trio carrying the `async` `_start` published and showed their change, and `p05` ran and rolled back. The #254 patch is still refused before upload, now only because it calls the constructor `TickerFuture.complete`, which the release never uses. `catchError`, `whenComplete` and `timeout` on a `TickerFuture` are still refused for releases cut with `668ce3f0`. The supported CLI is now #295's merge `bd050aea`, which keeps them: with #295's first head `a4f84392` (two comments apart from the merge), patches calling each published and ran on the iPhone ([`ios-cell-9995f957-future-members`](engine/route_b/evidence/ios-cell-9995f957-future-members/RESULT.md), 2026-11-24). Unsigned, one device.
The first iPhone run, with CLI `2f0b38a6` ([`ios-cell-9995f957`](engine/route_b/evidence/ios-cell-9995f957/RESULT.md), 2026-11-23): the #254 patch is refused before upload, but so were all four patches tried that change or carry a function with an `await` on a `Future`; the check refuses such a patch in any app that allocates `TickerFuture` (#289); `p06`, `p07` and `p08` published under `f2458551` and are refused here. A patch with no `await` published, ran and rolled back. Android is not run by that run (see the next paragraph). The tag `selfhost-flutter-cell-9995f957` and the release `cell-9995f957` were created on 2026-11-23 (UTC).
**This cell is also Android-device-run, unsigned, with limits** ([`android-cell-9995f957-future-then`](engine/route_b/evidence/android-cell-9995f957-future-then/RESULT.md), 2026-11-24, OnePlus CPH2551, Android 16, release `1.0.0+2`): the #254 patch (`await TickerFuture.complete()`) and a patch carrying the `await` edits the iPhone refused (`p06`, `p07`, `p08` and three more) both published and ran, and a rollback of the second fell back to the first. No launch failed. The run used CLI `2f0b38a6`; the supported CLI `bd050aea` differs from it by #291 and #295, which change the iOS release and patch path only, so Android behaviour is the same, but that was not run. One limit is in the test app: under the #254 patch the `/detail` route lines are missing until a frame is drawn (the app should call `scheduleFrame()`); a forced frame logged them. arm64 only, one device.
Cell `f2458551` is superseded; its text follows, as written when it was the supported cell.

**Previous supported stack, 2026-11-22, second move that day (cell `f2458551`, superseded)** (newer than the sections below, which still describe 2026-11-11): CLI
`c212f715` (the merge of #270), shorebird-flutter `8f54cc7b`, cell `f2458551` over engine `09c6f422` (Flutter 3.50, Dart `0cd04a77`, updater `64a458f0`).
Engine `09c6f422` is `e737ede3`'s source with one change, the updater in `DEPS` (mirror #10 and #11: bounded diag logs, and a proxy refusing CONNECT is a transport error in the ureq builds).
The values are in [`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux
promotion chain is in [`PROMOTION_f2458551.md`](evidence/r12-linux-ci/PROMOTION_f2458551.md): one run, no resume; the closure guard verified 2 of 2 ledger rows, R12 arm A and arm B passed.
**The previous supported cell `f2458551` is device-qualified on iOS, with limits:** an iPhone 7 (iOS 15.8.8) run on 2026-11-22 through CLI `c212f715` and updater `64a458f0`: release `1.0.0+73` upgrade-installed over `+72`, 12 patches published and shown, 9 refused as expected, 3 rollbacks, no launch failed, no device refusal, no `--allow-unchecked-sdk-calls`; per-step values identical to the a377ecb7 run ([`ios-cell-f2458551`](engine/route_b/evidence/ios-cell-f2458551/RESULT.md)). No syslog line separates updater `64a458f0` from `a58774ab`; the installed binary does (`updater_identity.txt`). That run was unsigned. A second iPhone run the same day covered signing: a release built with `--public-key-path` took 3 signed Route B patches, each verified on the phone; the CLI refused an unsigned and a mismatched-key patch; a wrong-key patch forced through with `--allow-asset-diffs` was rejected on the phone (`Patch signature is invalid`, then marked bad) and the same code signed with the right key applied ([`ios-signed-f2458551`](engine/route_b/evidence/ios-signed-f2458551/RESULT.md)). **Android:** a OnePlus CPH2551 (Android 16, arm64) run on 2026-11-22 through the same CLI: release `1.0.0+1` (all three ABIs, the APK's engine is `09c6f422`), 9 patches published and each shown after one download launch, 2 rollbacks fell back, no launch failed; the Android CLI refuses none of the variants iOS refuses, since Android patches are bidiff patches, not Route B ([`android-cell-f2458551`](engine/route_b/evidence/android-cell-f2458551/RESULT.md)). That run was unsigned and arm64 only. A second run on the same phone the same day covered signing and arm32: a release built with `--public-key-path` took 4 signed patches, each verified on the phone; the CLI refused an unsigned and a mismatched-key patch; a wrong-key patch forced through with `--allow-asset-diffs` was rejected on the phone, then on its arm32 install (`Patch signature is invalid`, then marked bad), and the next good patch applied; the APK reinstalled as `armeabi-v7a` applied patches 2, 3 and 5 and a rollback ([`android-signed-f2458551`](engine/route_b/evidence/android-signed-f2458551/RESULT.md)). x86_64 has not run on a device.
The previous device-qualified cell is `a377ecb7` (iPhone 7, unsigned patches only, with limits). The tag `selfhost-flutter-cell-f2458551` and the release `cell-f2458551` were created on 2026-11-22 (UTC).
Cell `a377ecb7` is superseded; its text follows, as written when it was the supported cell.

**Previous supported stack, 2026-11-22 (cell `a377ecb7`, superseded)** (newer than the sections below, which still describe 2026-11-11): CLI
`64a64473` (the merge of #263), shorebird-flutter `52347b61`, cell `a377ecb7` over engine `e737ede3` (Flutter 3.50, Dart
`0cd04a77`). This is a new engine, not a re-cell: it replaces cell `54117a2f` (engine `d0714887`, Flutter 3.47, Dart `b4671ab7`). The values are in
[`compatibility.yaml`](compatibility.yaml) and [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). The Linux
promotion chain is in [`PROMOTION_a377ecb7.md`](evidence/r12-linux-ci/PROMOTION_a377ecb7.md): R12 arm A and arm B passed, on the resumed run (the chain ran in two parts; see the record). No Android device applied a patch on this cell. The
first run stopped at the discovery and arm A steps because the fixture's Gradle (9.1.0) was below Flutter 3.50's minimum; #263 bumped the fixture and the resume passed.
**The supported cell `a377ecb7` is device-qualified on iOS for unsigned patches only (signing was not exercised), with limits:** an iPhone 7 (iOS 15.8.8) run on 2026-11-22 through CLI `64a64473`: release `1.0.0+72` and 12 published patches each showed their values (combo, trio, h1, m1, m2, s1b, s1, i1, i2b, i2, e1b, p16), 9 patch attempts were refused before upload for the expected reasons, and three rollbacks fell back as expected (the last one ended on patch 11, e1b, which published and passed on the first try); no launch failed and no patch was refused by the device. Limits: the patches were unsigned, #254 (await on a `TickerFuture`) was not exercised, and it is one CLI, one device and one app version. Record: [`ios-cell-a377ecb7`](engine/route_b/evidence/ios-cell-a377ecb7/RESULT.md). Nothing a device showed through `54117a2f` carries over to a new engine;
this run is the evidence for this one (`54117a2f`'s record: [`PROMOTION_54117a2f.md`](evidence/r12-linux-ci/PROMOTION_54117a2f.md)). The tag
`selfhost-flutter-cell-a377ecb7` and the release `cell-a377ecb7` were created on 2026-11-22 (UTC). Cell `54117a2f` (2026-11-19) is superseded.
**Upgrading an app to this stack:** Flutter 3.50 requires Android Gradle 9.3.1 or newer, the Android Gradle Plugin 9.1.1 or newer and the Kotlin Gradle
plugin 2.4.10 or newer (the 3.50 template uses Gradle 9.5.0, AGP 9.3.1 and KGP 2.4.20; AGP 9.3.x needs Gradle 9.5.0 and AGP 9.2.x needs 9.4.1, `GradleForAgp` in `gradle_utils.dart` at `52347b61`); a project on older versions fails to build a release. Known gap:
the `selfhost-engine-mirror` action in shorebird-flutter downloads a single `overlay-<engine>.tar`, but engine `e737ede3`'s overlay is released in parts, so
shorebird-flutter CI on a commit whose `engine.version` is `e737ede3` cannot fetch it until that action is fixed (a push to shorebird-flutter, not done here).

## The four repositories

| Repository | Active branch | State |
|---|---|---|
| `mml555/shorebird` | `main` | As of 2026-12-01 the CLI pins shorebird-flutter `a80b03bc` (cell `e6e7c334`, engine `7db2878e`, Flutter 3.50.1), CLI `4a1ee69a` (the merge of #354). From 2026-11-29 it pinned `38eec048` (cell `e987fc45`, engine `93adf4fb`), CLI `20187589`. History: upstream v1.6.138 merged in (#79). The CLI pinned Flutter `d12e29ec` (3.47, engine `2c4b0718`) since #134 (2026-11-12). That move left the qualified Route B v2 cell `f85251f3` for an engine with no v2 manifest, so the CLI falls back to the v1 compiler lookup on the 404. `experimental` and `selfhost/cli-backport-1.6.123` are ancestors of `main`: nothing on them is missing from it. |
| `mml555/shorebird-updater-mirror` | `route-b-ca91f4b3` (now the default) | Source port of the updater; vendored here under `vendor/updater/` (see its `VENDOR.md`). Old `route-b` is history only. |
| `mml555/shorebird-flutter` | `shorebird/dev` | As of 2026-12-01 the pin is `a80b03bc` (branch `selfhost/3.50.1-cell-e6e7c334`, cell `e6e7c334`, engine `7db2878e`, Flutter 3.50.1). From 2026-11-29 it was `38eec048` (cell `e987fc45`, engine `93adf4fb`, Flutter 3.50). History: PR #1 (the port onto Flutter 3.47.9 / Dart 3.13.7) merged 2026-11-09 as `bb7b68ab`. Its head `3a565f27` was built for android arm, arm64 and x64 plus the linux-x64 host toolchain, and published to the CDN mirror on ci-build (see below). PR #2 (merged 2026-11-09 as `c240f515`) pins `engine.version` to `3a565f27`. Its CI downloads the engine from the GitHub release `engine-3a565f27…` and serves it through `selfhost/cdn` on the runner ([`selfhost-engine-mirror`](https://github.com/mml555/shorebird-flutter/blob/shorebird/dev/.github/actions/selfhost-engine-mirror/action.yml)). Linux and Android jobs pass. Since 2026-11-10 the release also holds the macOS host side of `3a565f27` (built on the owner's Mac, [`selfhost/engine/macos/`](engine/macos/README.md)): darwin arm64 and x64 toolchains and Dart SDKs, the macOS framework, and `patch-darwin-*.zip`. PR #3 (merged 2026-11-10 as `eff7759c`) runs the mirror on macOS runners with `selfhost/cdn/run_native.sh`. PR #4 (merged 2026-11-10 as `206b4fd1`) adds the iOS engine and pins `engine.version` to `255fd850` (see [iOS on `255fd850`](#ios-on-255fd850)). PR #5 (`8b6a30d0`) skips the two jobs that need upstream's paid Namespace runners unless the repository opts in with `vars.NSCLOUD_RUNNERS`. PR #6 (`1ba9785e`) makes the runner-side mirror also install each release's `overlay-extra-<hash>.tar` when its `release_sums` line pins `SHA256SUMS.extra`. PR #8 (merged 2026-11-10) brings in upstream's newer shorebird-flutter commits and #7, and pins `engine.version` to `7806e0fb`, built and published the same way (iOS still without code patches; see [iOS engines](#ios-on-255fd850)). PRs #9 to #11 (merged 2026-11-11) port the Route B engine half behind the gn knob `shorebird_route_b` and build the iOS release engine with it on. PR #12 (merged 2026-11-11 as `d12e29ec`) pins `engine.version` to `2c4b0718`, the first 3.47 engine whose iOS release engine runs Dart patches (see [iOS code push on `2c4b0718`](#ios-code-push-on-2c4b0718-route-b)). |
| `mml555/dart-sdk-shorebird-lineage` | `selfhost/3.13.7/route-b` | Pushed. The `maot/3.13.7/*` branches are the mutable-AOT research line and are not part of the shipped toolchain. |

## Housekeeping done on 2026-11-08

- Closed 28 superseded PRs on `mml555/shorebird` (the August Route B stacks, cw01-cw05,
  rb01-rb10 and the original feature PRs). Every file they touch is on `main` in a later
  form, except `ios_framework_patcher.dart` from cw05, dropped on 2026-11-11 (see below).
- Deleted 44 merged or superseded branches. Each tip is kept as an `archive/<branch>` tag,
  so any of them can be restored with
  `git push <remote> archive/<b>:refs/heads/<b>`, where `<remote>` points at `mml555/shorebird`.
- Updater mirror: default branch switched to `route-b-ca91f4b3`, branch protection
  requires the `ci` and `required` checks, stale dependabot PRs against `route-b` closed.
- CI runs only on the home CI host (the GitHub Actions billing limit is reached). The
  host already runs ephemeral runners with an egress allowlist and a registration backoff;
  the scripts that set it up are in the repo since #85 (`selfhost/ci-host/`).
- Commit `a97f0130e` scrubbed infrastructure details from the tree; older history still
  holds them. They belong to a cloud build host the owner has since deleted (confirmed
  2026-11-08), and the TLS key in history was trusted only by that host, so none of it is
  live.

## In flight

As of 2026-12-02: no PR is open on `mml555/shorebird-flutter`; on `mml555/shorebird` the only open PR is this STATUS update. The current release is `selfhost-v3.1.0` (2026-12-01; tag on `f6f6e2bb`, the merge of #361, GitHub's Latest): cell `e6e7c334` (Flutter 3.50.1) with CLI `4a1ee69a`, and server `code_push_server-v2.1.0` (2026-11-30: app archiving, debug symbols, `--platforms`; migrations 23–25 can't be undone, so back up first; once they run, a restarted 2.0.0 replica refuses to boot, so finish upgrading every replica before using the new features). Since 2.0.0 the server requires `IDP_ISSUER` in production when an IdP is configured (#93); set it before deploying. The supported cell and its evidence are in the paragraphs at the top.

**Merged on `main` since the release, none of it changing the supported pins:** [#363](https://github.com/mml555/shorebird/pull/363) (the withdrawn-engine refusal names `e6e7c334`), the upstream ports #362 and #364–#369 (Mach-O ADRP and data-offset fixes, build trace, the asset planner (inert), `shorebird flutter path` and `precache`, `--verbose` under `--json`, Apple layout warnings that do not block CI), [#370](https://github.com/mml555/shorebird/pull/370) (analysis 28, in the compiler source only: no cell carries it yet), [#371](https://github.com/mml555/shorebird/pull/371) (`verify_supported_state.sh` and the compiler audit pass on `e6e7c334`, from a clean bootstrap of the tag), [#372](https://github.com/mml555/shorebird/pull/372) (`bootstrap_selfhost.sh` step 4 gives no detached-HEAD advice), [#373](https://github.com/mml555/shorebird/pull/373) (x86_64 emulator run on `e6e7c334`) and [#374](https://github.com/mml555/shorebird/pull/374) (`shorebird doctor` probes a self-hosted server's console and skips Shorebird's console and CDN). The CLI changes in #362–#369 and #374 reach users only when the CLI pin moves past `4a1ee69a`.

**Open issues:** #323 (`gha-watch` re-alerts every few hours on two runs queued since 2026-11-29, 46218809593 and 46218809485, which no runner will take; GitHub will neither cancel nor delete them, so there is nothing to do but wait), #319 (upstream watch), #278 (Route B kept-check gap; see open item 14).

**Owner decisions and work waiting on the next engine promotion:** (1) upstream asset patching (#4555, #4556) needs server routes and an engine promotion; (2) patch linking (#4484); (3) the prebuilt CLI and lazy Flutter install (#4527, #4540–#4542); (4) pub.dev publish (open item 9). Riding the next engine promotion: a `DEPS` bump to Dart `07733a14` (see below), Apple TFA (#4514, #4521), the Dart-defines env default (#4416), analysis 28 in a new cell, and the `SHOREBIRD_SNAPSHOT_ORDER` decision, whose record is being written up.

**Snapshot reference ordering (Android patch size):** measured on 2026-12-01 on Flutter's `new_gallery` with the Mac-built Android gen_snapshot and the updater's bidiff. As shipped in Dart `f4d110d2` it made 3 of 5 edit kinds' patches bigger (one function body 1.36x, a new function 1.82x, one unused declaration at the top of a file 22.6x); a rebuild was unchanged and a new widget class shrank to 0.54x: unmatched objects went to the end of their cluster, and a closure's key held its source position. [dart-sdk-shorebird-lineage#14](https://github.com/mml555/dart-sdk-shorebird-lineage/pull/14) (merged 2026-12-01 as `07733a14`) fixes both; rebuilt with it, ordering is never bigger than plain and cuts the new-class patch to 0.43x (1,510,366 to 642,019 bytes). It is in no engine yet: it lands with the next engine promotion, then an on-device run, then the CLI setting `SHOREBIRD_SNAPSHOT_ORDER` (the owner's call). Ordering stays off until then.

The 2026-11-12 gap about Android debug/profile `flutter run` using stock engine bytes was written for the retired 3.47 pin `d12e29ec` and has not been rechecked on the 3.50 cell.

## The CDN mirror on ci-build

Our engines (`3a565f27`, `255fd850`, `7806e0fb`, and `2c4b0718`, which shorebird-flutter now pins) are not on `download.shorebird.dev`. On the LAN they are served by the mirror, the
`selfhost/cdn` compose stack on ci-build (`shorebird-cdn-*` containers, restart
`unless-stopped`), on port 8085.

- **Plain HTTP.** Gradle refuses plain-HTTP Maven repositories on any address but
  `127.0.0.1` (measured with 9.3.1), so a build whose `FLUTTER_STORAGE_BASE_URL` names any other
  host, this machine's LAN IP included, needs `isAllowInsecureProtocol` until the HTTPS listener is on. That is
  `selfhost/cdn/tls/trust.sh`, which needs root on the host: the owner's to run.
- **Off-host copy.** The overlay bytes and the `3a565f27 -> 38855c84` map line are also
  on the GitHub release `engine-3a565f273d871d1ef004faf1a87bf45637df8ad0` in
  shorebird-flutter, with a `SHA256SUMS`. The repo's `experimental_hashes.map` still does
  not have that line; it gets it with the promotion.
- **`255fd850` is installed** in the ci-build mirror too (2026-11-10). The Caddyfile has
  `admin off`, so apply a config change with `docker restart shorebird-cdn-cdn-cache-1`.
- **`2c4b0718` is installed** (2026-11-11): all 64 files serve with `X-Overlay: hit`, and the
  Caddyfile from #118 protects its per-hash files. `audit_overlay.sh` is clean for `7806e0fb`
  and `2c4b0718` in each cell it was run on: `linux-android`, `macos-ios` and
  `macos-ios-android`.
- **`7806e0fb` is installed** too (2026-11-10): all 63 files serve with `X-Overlay: hit`.
  Its first `sky_engine.zip` was a 4-file stub packaged from `out/host_debug`; the release was
  republished from `out/android_release_arm64`, and `publish_sky_packages.sh` now refuses a
  stub (#110). Its `sky_engine` and `flutter_gpu` are route-protected since #118's Caddyfile
  (2026-11-11), and the audit above is clean for it.
- **Gaps closed by #100.** `sky_engine.zip`, `flutter_gpu.zip` and the arm64
  `maven-metadata.xml` are published and route-protected for `255fd850` and `3a565f27`,
  and so are the per-hash `linux-x64` and `darwin-x64` `font-subset.zip` (ours is built with
  the fork's `const_finder`, so the stock one breaks releases). The release tars
  hold them as `overlay-extra-<hash>.tar`, pinned by `SHA256SUMS.extra`. `3a565f27`'s sky
  and gpu were packaged from the `255fd850` tree; none of their 290 build inputs differ
  (recorded in its `PROVENANCE.txt`). `audit_overlay.sh` is clean for `255fd850` on all four
  cells, including the new `macos-x64`. For `3a565f27` it is clean except the iOS cells:
  it has no iOS engine.
- **Cold `/gcs/` fetches used to stall, then 504.** The cache handler (Souin) gave each
  upstream fetch a 10 s deadline for the whole body. A cold artifact that took longer
  (`dart-sdk-*.zip`, about 150 MB, took 8 s to 17 s) was cut off at exactly 10 s with
  `Cache-Status: Souin; fwd=bypass; detail=DEADLINE-EXCEEDED`, nothing stored. Fixed by a
  `timeout { backend 10m }` in the Caddyfile's `cache` block, with `dial_timeout 10s` and
  `read_timeout 60s` on the upstream so a dead or stalled upstream still fails fast. An
  earlier version of the fix has run on ci-build since 2026-11-10; this one is live once
  PR #106's deploy steps are done.
- **Fixed: the mirror's memory grew with its cache** (task 11b). Two causes:
  - The Caddyfile set only `path`, so NutsDB ran in its default `HintKeyValAndRAMIdxMode`,
    which keeps every value in its index. The key-only `HintKeyAndRAMIdxMode` has to go in
    `configuration` with `Dir`: storages/nuts ignores `path` once `configuration` is set.
  - That alone made no difference after a restart, which is what the earlier scratch test
    measured (686 MB against 687 MB for a 680 MB cache). NutsDB v1.0.4's `ParsePayload`
    makes the key a sub-slice of the buffer holding key and value, and recovery keeps the
    key in the index and in the expiry callback of every entry with a TTL, which every
    cached response has. A heap profile put 816 of 829 MB in `fileRecovery.readEntry`.
    [`cdn/nutsdb-v1.0.4-key-copy.patch`](cdn/nutsdb-v1.0.4-key-copy.patch) copies the key;
    the Dockerfile and `run_native.sh` build Caddy with it (NutsDB pinned by commit) and
    fail if the binary does not link it.

  Measured on ci-build with 1 GB cached: after a restart 140 MB (was 1,080 MB), after reading
  it all back 446 MB with `GOMEMLIMIT=1GiB` (was 2,041 MB), all hits with matching bytes. The
  compose file now sets `GOMEMLIMIT=1GiB` and `mem_limit: 8g` (a cold fetch holds 3-5 copies of
  the response, about 1 GB for a dart-sdk zip). Not measured: NutsDB's merge every 2 h, which
  rewrites live entries once there are two segments.

  Deployed to the live mirror on 2026-11-11 (it was at 4.8 GiB). Its 3.1 GB cache carried
  over: cached files still hit with the same sha256. About 530 MB after the restart; repeated
  reads of the 233 MB dart-sdk zip level off at about 1.0 GB, the `GOMEMLIMIT` target. The
  ci-build checkout got only the Dockerfile, compose file, patch and the Caddyfile's `nuts`
  block from main (backups `*.bak.20261112035903`); the previous image is tagged
  `shorebird-cdn-cdn-cache:pre-nutsfix-20261112035903` for a rollback.

<a id="ios-on-255fd850"></a>

## iOS engines (`255fd850`, `7806e0fb`)

What follows was measured on `255fd850`.

The iOS engine runs releases but takes no code patches (`shorebird_use_interpreter` is off).
The same holds for `7806e0fb`; see [Device runs on `7806e0fb`](#device-runs-on-7806e0fb) for the physical iPhone run.
What has been checked, 2026-11-10:

- **Simulator** (iPhone 17, iOS 27, debug, the only mode a simulator runs): host widget test,
  `flutter build ios --simulator --debug` and an integration test pass on Flutter
  `8b6a30d0` with artifacts from the mirror.
- **Release build** with the fork CLI and Flutter `8b6a30d0` needs:
  - `SHOREBIRD_ARTIFACT_ORIGIN=<mirror>`. With only `FLUTTER_STORAGE_BASE_URL` set, the
    patch tool and `aot-tools` still come from `storage.googleapis.com` and 404. Since #98
    the failure says so.
  - `SHOREBIRD_PUBLISHED_IOS_ENGINE_DIR` holding `{ios,ios-profile,ios-release}/artifacts.zip`,
    or the toolchain coherence check stops with `COHERENCE_UNDETERMINABLE`. Since #123 the
    variable is optional: unset, the CLI fetches the three zips from the mirror once per
    engine and keeps their digests.
  - #99. Before it, the CLI took `255fd850` for a Route B engine (it contains vanilla Dart's
    `InterpretCall`), built with patchable call sites and refused its own release.
- **Engine stamp.** The framework `Info.plist` `FlutterEngine` key in this release reads
  `3a565f27`: `copy_info_plist.py` stamps `git rev-parse HEAD` and ninja does not rerun it.
  Nothing reads it, so it is a label only. #97 fixed it: in `7806e0fb` the key reads `7806e0fb`.

## iOS code push on `2c4b0718` (Route B)

Route B is the fork's own iOS patch mechanism, built only on public Dart and Flutter. A Route B patch replaces individual Dart functions; by design the release runs the replaced functions in Dart's bytecode interpreter (`InterpretCall`). It is not upstream Shorebird's linker path (open item 11). Since `2c4b0718` the iOS release engine is built with `shorebird_route_b=true dart_dynamic_modules=true`, so the updater starts on iOS. Checked 2026-11-11, with the fork CLI from `main` merged locally with the #111 branch (`flutter.version` = shorebird-flutter `efe3162e`, the head of #12; nothing pushed), a local code push server and the ci-build mirror:

- **Physical iPhone 7** (iOS 15.8.8; logs in [shorebird-flutter#12](https://github.com/mml555/shorebird-flutter/pull/12#issuecomment-6800938572)): release 1.0.0+1 launched and downloaded patch 3. The next launch logged `active patch is a Route B container`, `ROUTEB: applied 1/1 targets` and showed the patched marker. So did the launch after. After a rollback through the server API, the next launch received the rollback and the one after ran the release again. Patches 1 and 2 were spent on test-harness problems (below), not engine faults. The logs show the patch applied; they do not show which calls ran in the interpreter.
- **Simulator** (iPhone 17e, iOS 27, debug): widget test, `flutter build ios --simulator --debug` and an integration test pass. Debug builds do not start the updater, so no patch runs on a simulator.
- **Release build**: `shorebird release ios` compiles calls so a patch can redirect them (patchable call sites). The CLI estimates this at about +4.5% app size; shorebird-flutter #10 measured +1.4% on the framework. The release then checks that the build carries enough of them: 1812 per MiB on a probe app, against a floor of 100 per MiB. Since #120 that line prints by default. The framework's `FlutterEngine` stamp reads `2c4b0718`.

Limits:

- A patch can carry only some kinds of Dart change; the rest are refused at `shorebird patch` time. On 3.44-era engines a replay of real app histories accepted 50% of the observed method changes in Wonderous (20 observations; 45% before the retention rerun) and 92.67% in LocalSend (232 observations); see [`producer_demand_2.md`](engine/route_b/evidence/producer_demand_2.md). The owner decided on 2026-11-11 not to re-measure them on 3.47, so the only measurement is the 3.44 one, not a 3.47 result. The replay could not be re-run as it was: its frozen corpus (`/Volumes/build/route-b/demand1`) is on neither this Mac nor ci-build, the scripts under `engine/route_b/coverage/` hard-code `/Volumes/build` and `/Users/mendell`, and the mirror holds only the `darwin-arm64` Route B compiler.
- `2c4b0718` is not a qualified cell: `engine/route_b/SUPPORTED_STATE.yaml` names only the `f85251f3` cell, and the release's lookup of `cell-manifests/2c4b0718….v2` gets a 404 and falls back to v1 (seen in the `-v` log).
- Before #123, release builds needed `SHOREBIRD_PUBLISHED_IOS_ENGINE_DIR`; the CLI now fetches the published iOS engines (about 175 MB, once per engine) when it is unset.
- iOS asks the user once per install before an app may reach a LAN address, so a device test against a LAN server needs one tap on "OK". Observed on this phone: a reinstall resets it, and a build signed with another app's application-identifier stayed blocked after the tap. Inferred from the `nehelper` and `UserEventAgent` logs: the permission is keyed to the bundle ID iOS first saw for the executable's Mach-O UUID, so a build re-signed under a second bundle ID is blocked too.

## Device runs on `7806e0fb`

2026-11-10, release builds only, with the fork CLI 1.6.138 built from the #111 branch (`flutter.version` = shorebird-flutter `9056dae9`, superseded by #134, nothing committed to it), a local code push server, and the ci-build mirror.

- **Android, physical** (OnePlus CPH2551): release 1.0.0+1 installed and showed its marker; a patch published with `--release-version` was downloaded on the next launch and showed the patched marker after a restart and again after a second one. The marker is read from `uiautomator dump`, as in `scripts/android1_device.sh`. The engine's updater is `87c198d30f87` (shorebird-flutter DEPS), seen in `libflutter.so` and in the device's `__patch_download__` and `__patch_install__` events.
- **iOS, physical** (iPhone 7, iOS 15.8.8, resign mode with the team wildcard development profile): the release installs and runs, the log shows its marker and `This engine cannot run iOS patches, not starting the Shorebird updater.`, and `shorebird patch ios` refuses. No iOS patch was attempted on the device: `shorebird patch ios` refuses before building. That is the expected result until item 11.

Found on the way. None has an issue; each is small enough to fix with the next mirror or engine change, and the ones fixed since say so:

- Fixed: the six `ios-usb-dependencies` zips that `flutter precache` fetches were not in the overlay, so the mirror fetched them from upstream GCS through its `/gcs/` passthrough, which a sealed mirror refuses. [`cdn/publish_flutter_pins.sh`](cdn/publish_flutter_pins.sh) now copies them, `fonts.zip` and `gradle-wrapper.tgz` into the overlay, read from a Flutter checkout's pins and checked against GCS's md5. Run on ci-build 2026-11-11: all eight serve with `X-Overlay: hit`.
- `aot-tools.dill` for `7806e0fb` 404s on the mirror (Android does not need it).
- A bare `flutter create` reaches `download.shorebird.dev` and `storage.googleapis.com` unless `FLUTTER_STORAGE_BASE_URL` points at the mirror first.
- `shorebird release ios` on `7806e0fb` stops with `COHERENCE_UNDETERMINABLE` until `SHOREBIRD_PUBLISHED_IOS_ENGINE_DIR` points at the three `ios*/artifacts.zip` from the overlay (fixed by #123: the CLI fetches them itself).
- Fixed (documented in [`INTEGRATION.md`](INTEGRATION.md#connecting-your-app)): an app with an `http://` `base_url` needs cleartext allowed: `usesCleartextTraffic` on Android, an ATS exception on iOS.
- Profile and debug engines for `7806e0fb` are not built; the mirror serves those from the stock fallback engine, so a profile or debug build pairs a stock engine with our framework and its behaviour is untested.

## Stable baseline

The project is at a stable point when every row is done.

| # | Condition | State |
|---|---|---|
| 1 | `main` CI green on the home runners | Done: the last push run on `main` passed on the home runners (2026-11-08) |
| 2 | No stale PRs or branches | Done, except the snapshot branches below |
| 3 | Server release matches what compose pins | Tag `code_push_server-v2.1.0` (2026-11-30) exists and published the amd64 and arm64 image; both compose files and the docs name image 2.1.0. Done |
| 4 | Docs and manifests name the current revisions | Yes: `selfhost/compatibility.yaml` names CLI `1.6.144+selfhost.1` at `4a1ee69a`, shorebird-flutter `a80b03bc`, cell `e6e7c334`, engine `7db2878e` and updater `64a458f0`; earlier values are kept as written under `previous:` |
| 5 | Release and patch proven on the current engine | Yes, on cell `e6e7c334` (engine `7db2878e`, Flutter 3.50.1, 2026-12-01): the Linux promotion chain, R12 arm A and arm B passed ([`PROMOTION_e6e7c334.md`](evidence/r12-linux-ci/PROMOTION_e6e7c334.md)). An iPhone 7 regression run took a signed 3-target patch, refused three patches and rolled the patch back ([`ios-cell-e6e7c334`](engine/route_b/evidence/ios-cell-e6e7c334/RESULT.md)). An Android run on the OnePlus published two signed patches and rolled the second back to the first ([`android-cell-e6e7c334`](engine/route_b/evidence/android-cell-e6e7c334/RESULT.md)). An x86_64 emulator run (AVD `x64api34` on ci-build, not a physical device) repeated the Android steps with the CLI from a clean selfhost-v3.1.0 bootstrap ([`android-x64-cell-e6e7c334`](engine/route_b/evidence/android-x64-cell-e6e7c334/RESULT.md)). On the previous cell `e987fc45` (engine `93adf4fb`): Linux promotion chain, R12 arm A and arm B passed ([`PROMOTION_e987fc45.md`](evidence/r12-linux-ci/PROMOTION_e987fc45.md)), and an iPhone 7 regression run took a signed 3-target patch ([`ios-cell-e987fc45`](engine/route_b/evidence/ios-cell-e987fc45/RESULT.md), 2026-11-28). No Android or x86_64 run was made on `e987fc45`; the same engine ran on a OnePlus phone and an x86_64 emulator under cell `c9208259` ([`android-cell-c9208259`](engine/route_b/evidence/android-cell-c9208259/RESULT.md), [`android-x64-cell-c9208259`](engine/route_b/evidence/android-x64-cell-c9208259/RESULT.md)). Limits are in the paragraphs at the top. Earlier proof on retired pins: `d12e29ec` (engine `2c4b0718`) in CI on a pool emulator and by hand on the iPhone 7, `7806e0fb` and `3a565f27` on devices |
| 6 | Publish durability shown (no vanished publishes) | Not reproduced in an API-driver run on 1.4.0 (2026-11-10), see the limits in open item 3. Re-run against server 2.0.0 in [#334](https://github.com/mml555/shorebird/pull/334) (merged 2026-11-30): 0 lost. Shown within those limits |
| 7 | No unbounded growth on devices | Done on every supported cell: the diag logs are capped (open item 2) since engine `09c6f422` |
| 8 | Device or emulator signal in CI | Yes for Android: [#130](https://github.com/mml555/shorebird/pull/130) and [#137](https://github.com/mml555/shorebird/pull/137) run a release and a patch on a pool emulator nightly on main, the full scenarios on Sundays and on demand, and the quick path on PRs that change the test itself; CLI and server PRs don't trigger it. The full scenarios were last shown green on the retired 3.47 pin `d12e29ec` (engine `2c4b0718`), run [43300439389](https://github.com/mml555/shorebird/actions/runs/43300439389) (2026-11-12); not rechecked on cell `e987fc45`. iOS: none. |
| 9 | `PATCH_SIGNING_KEY_SECRET` and `.env` backed up off the server | Owner to confirm. Losing the key means no device accepts new patches ([`backup_restore/SECRETS_BOUNDARY.md`](backup_restore/SECRETS_BOUNDARY.md)) |

## Open items, in the order to do them

Effort: S under a day, M a few days, L a week or more.

| # | Item | Effort | Notes |
|---|---|---|---|
| 1 | ~~Promote the 3.47.9 engine~~ | Done | [#134](https://github.com/mml555/shorebird/pull/134) (2026-11-12, owner OK) moved `bin/internal/flutter.version` to shorebird-flutter `d12e29ec` (engine `2c4b0718`) and `compatibility.yaml` to updater `87c198d3`, after all eight gates of [`TOOLCHAIN_PROMOTION.md`](TOOLCHAIN_PROMOTION.md) and the two-arm R12 passed on ci-build ([`PROMOTION_d12e29ec.md`](evidence/r12-linux-ci/PROMOTION_d12e29ec.md)); #111 was closed as superseded. The Dart blockers were fixed in [dart-sdk-shorebird-lineage#1](https://github.com/mml555/dart-sdk-shorebird-lineage/pull/1). Left from it: a `selfhost-v*` tag that re-qualifies the stack (open item 11), and Android debug/profile engines of our own (see In flight). `eligibleUpdaterRevisions` is frozen by [`MEASUREMENT_MODE.md`](MEASUREMENT_MODE.md): changing it is the owner's call. |
| 1a | Alert when CI jobs sit queued | Done | `ci-host/bin/gha-watch`, cron under `oem` on ci-build every 10 minutes; see `ci-host/README.md`, "Watch the runners". It logs to `~/.local/state/gha-watch/warnings.log` and, with a `GH_TOKEN` in `~/.config/gha-watch.env`, opens one GitHub issue on the fork (for example [#323](https://github.com/mml555/shorebird/issues/323)) (#323 stays open while the cause lasts: `gha-watch` comments on it again at each check that still finds the two runs queued since 2026-11-29, 46218809593 and 46218809485, the last on 2026-12-01T21:40Z; it stops once the owner deletes them). |
| 2 | ~~Bound the updater's diag logs~~ | Done | [mirror#11](https://github.com/mml555/shorebird-updater-mirror/pull/11) (merge `9a7bdb3e`) caps `state_diag.log` and `success_diag.log` at 64 KiB plus one rotation. It is an ancestor of updater `64a458f0`, which `DEPS` of engine `09c6f422` pins as `updater_rev` (shorebird-flutter `selfhost/3.50-up`), so every supported cell has it. A device's existing oversized log is deleted at its first append. |
| 3 | ~~Re-test vanished publishes~~ | Done | Not reproduced on 1.4.0 in an API-driver run (2026-11-10): 447 releases and 445 patches (Android only, artifacts up to 200 KB, SQLite, process kill and a starved container, read back minutes later): 0 lost. Not shown: the real CLI, user-OAuth, the iOS flow, large artifacts, Postgres/S3, power loss, the API read path, same-version retries, anything that runs hours later. The 2026-08 cause stays unknown. Evidence and limits: [`evidence/publish-durability-1.4.0/`](evidence/publish-durability-1.4.0/README.md). Re-run against server 2.0.0 in [#334](https://github.com/mml555/shorebird/pull/334) (merged 2026-11-30): 0 lost. Done within those limits. |
| 4 | ~~Updater: map the HTTP client's `ConnectProxyFailed` to a transport error~~ | Done | [mirror#11](https://github.com/mml555/shorebird-updater-mirror/pull/11) maps it to `NetworkError::Transport` in the ureq builds (Linux, Windows); Android, iOS and macOS use the engine client, which already reports `HttpError::Transport`. In engine `09c6f422` and later through updater `64a458f0`, same evidence as item 2. |
| 5 | ~~E2E on the emulator pool~~ | Done for Android | [#130](https://github.com/mml555/shorebird/pull/130) and [#137](https://github.com/mml555/shorebird/pull/137): `selfhost/ci/android_pool_e2e.sh` checks a phone out of ci-build's emulator pool and runs releases and patches against a throwaway server. Quick path: release, patch 1, patched boot. Full: also a second patch, rollback to the previous patch, rollback to the release, release targeting, signed and wrongly signed patches, a refused native change and a server outage ([green run](https://github.com/mml555/shorebird/actions/runs/43300439389)). It compiles Kotlin in-process, since the runner rules block the Kotlin daemon's ports, and reads oem's Gradle cache read-only. The upstream e2e legs still need `HOSTED_RUNNERS`. |
| 6 | ~~S3 client retries~~ | Done | `cdc2cbe3f` and two follow-ups: transient failures (connection errors, timeouts, HTTP 408, 429, 500 and 502-504, and the S3 codes `SlowDown`, `RequestTimeout` and `InternalError`) retry with jittered backoff, bounded by `maxAttempts` (default 4) and `retryDeadline` (default twice `responseTimeout`). |
| 7 | ~~Document that a proxy must pass `/api/v1/patches/events`~~ | Done | `d1e2d2e76`: [`PRODUCTION.md`](../packages/code_push_server/PRODUCTION.md) lists it with a `curl` check. |
| 8 | ~~Make `dart test --concurrency` a workflow input~~ | Done | `d1e2d2e76`: `test_concurrency` in `.github/workflows/_shorebird_ci_dart.yaml`, default 4. |
| 9 | pub.dev publish via OIDC | Owner decision | Cannot be dry-run as written: `publish_dart_package.yaml` is `workflow_call` only, a tag push means a real publish, and both package names belong to upstream's shorebird.dev publisher. Drop the row, or publish under fork-owned names. Details in [#334](https://github.com/mml555/shorebird/pull/334). |
| 10 | ~~arm64 server image~~ | Done | `code_push_server-v2.0.0` (2026-11-27) published the amd64 and arm64 image; every image since then is too (2.1.0 is current). Built natively on `ubuntu-24.04-arm` by `release_code_push_server.yaml`, which publishes both architectures or nothing. 1.4.0 and earlier are amd64 only. |
| 11 | iOS code push and `aot-tools.dill` | L | **Route B is qualified and released.** The supported cell is `e6e7c334` over engine `7db2878e` (Flutter 3.50.1), with CLI `4a1ee69a` (2026-12-01; Linux promotion, then an iPhone 7 and an Android run). `selfhost-v3.1.0` (2026-12-01), the current release, ships it; `selfhost-v3.0.0` (signing mandatory, #327) shipped the previous cell `e987fc45` (engine `93adf4fb`, Flutter 3.50) with CLI `20187589`. Current pins, evidence and the superseded or withdrawn cells are in the paragraphs at the top, and the values are in [`SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml). Device evidence is limited (iPhone 7 and one Android phone, arm64, one device each; an x86_64 emulator run on `e6e7c334`, none on `e987fc45`). The 3.44 share of accepted Dart changes was not re-measured (owner, 2026-11-11). Upstream's own iOS patch path (`Shorebird_ReadLinkHeader`, the five-argument `Dart_LoadELF`, `aot_tools`) lives in Shorebird's private Dart fork and is not pursued; `aot-tools.dill` belongs to it, does not build, and the mirror 404s it (it is served by `download.shorebird.dev`). |
| 11a | ~~Diagnose the mirror's cold `/gcs/` fetch hang~~ | Done | Souin's 10 s default backend timeout; see the CDN section. |
| 11b | Find why the mirror holds its whole cache in RAM | M | **Fixed:** key-only NutsDB index plus a one-line NutsDB patch; 140 MB after a restart instead of the cache's size in a 1 GB test; about 530 MB on the live mirror with 3.1 GB cached, deployed 2026-11-11. See the CDN section. |
| 12 | Apple and desktop paths in CI | L | Partly done. shorebird-flutter runs its iOS jobs on the owner's Mac runner (`shorebird-flutter-mac`) for same-repo branches, and the `selfhost-engine-mirror` action serves self-built engines on Linux and Mac ([shorebird-flutter#25](https://github.com/mml555/shorebird-flutter/pull/25), [#29](https://github.com/mml555/shorebird-flutter/pull/29), [#31](https://github.com/mml555/shorebird-flutter/pull/31), [#33](https://github.com/mml555/shorebird-flutter/pull/33); fork [#329](https://github.com/mml555/shorebird/pull/329), [#331](https://github.com/mml555/shorebird/pull/331), [#332](https://github.com/mml555/shorebird/pull/332)). iOS code push on a device is still run by hand on the iPhone 7, not in CI. Left: macOS, Windows and Linux code push are untested ([`DESKTOP_PLATFORMS.md`](DESKTOP_PLATFORMS.md)). |
| 13 | Track upstream | M | As of 2026-12-02 the fork is 73 commits behind upstream `main` by count (cherry-picks keep counting); upstream CLI is v1.6.151, ours `1.6.144+selfhost.1`. Since 2026-12-01 upstream changes are ported by theme with `cherry-pick -x`: the Mach-O ADRP fix ([#362](https://github.com/mml555/shorebird/pull/362)), the build trace summary ([#364](https://github.com/mml555/shorebird/pull/364)), the asset extractor and patch planner, not yet wired in ([#365](https://github.com/mml555/shorebird/pull/365)), `shorebird flutter path` and `flutter precache` ([#366](https://github.com/mml555/shorebird/pull/366)), Mach-O data-offset diffs and `--verbose` under `--json` ([#368](https://github.com/mml555/shorebird/pull/368)), and Apple layout warnings ([#369](https://github.com/mml555/shorebird/pull/369)). Owner decisions left: patch asset bundling and its server routes (upstream #4555, #4556), and the prebuilt-CLI launcher (#4529 with #4527, #4540–#4542). The billing commands do not apply to a self-hosted server. Engine-side changes (Apple layout, the Dart-defines env default) go with the next engine promotion. The weekly Spawn task SHB-1 and [issue #319](https://github.com/mml555/shorebird/issues/319) (`upstream_watch.yaml`) detect; integrating is the manual process in [`TOOLCHAIN_PROMOTION.md`](TOOLCHAIN_PROMOTION.md). |
| 14 | Route B kept-check gaps | M | [#278](https://github.com/mml555/shorebird/issues/278): a `then` the analyzer cannot see on a foreign `Future` (callbacks and `FutureOr` returns). It needs a new analysis version and a cell, so it lands with the next mint. [#253](https://github.com/mml555/shorebird/issues/253) (class abstractness from the release kernel) was closed on 2026-11-30 by [#337](https://github.com/mml555/shorebird/pull/337) (analysis 26, in cell `e6e7c334`); [#254](https://github.com/mml555/shorebird/issues/254) was closed on 2026-11-29. |
| 15 | CI never exercises the engine mirror | M | `selfhost/3.50-up` pins engine `f0a7d291`, which download.shorebird.dev serves, so the mirror action steps aside. It runs only when a branch pins a self-built engine whose release is complete, and none is: the throwaway shorebird-flutter #27 found release `engine-93adf4fb` has no `overlay-93adf4fb….tar` and no Dart SDK zips. Publish one complete engine release to prove the path. |

Owner decisions, settled on 2026-11-11 under the owner's go-ahead:

- `ios_framework_patcher.dart` from cw05 is dropped. It is an older form of the file: it
  removes `main`'s `IosEnginePatchGuard`, minimum Flutter version and `--no-codesign`
  forwarding, and links through upstream's `aot_tools`, which this fork's engine can't
  run. It stays in the `archive/cw05-other-platforms` tag.
- `preserve/freeze-wt-stash-20261002`, `preserve/split-wt-stash-20261002`,
  `preserve/split-wt-wip-20261002`, `worktree-wf_88d81758-e2a-1`, `-4` and `stable` are
  tagged `archive/<branch>` on `mml555/shorebird`. The `preserve/*` branches are stash
  snapshots; the two worktree branches' changes are on `main` in later form
  (`gen_snapshot_probe.dart`, `route_b_release_kernels_test.dart`, the obfuscation-map
  handling in `patch_command.dart`). Nothing tracks `stable`: no install on the Mac or
  ci-build, and no doc. It stopped at 1.6.114, so the CLI's hint `git checkout stable`
  would install an old CLI. The owner deleted the six branches on 2026-11-11; restore any
  of them with `git push <remote> archive/<b>:refs/heads/<b>`.
- The four dated `HANDOFF-2026-*` files moved to [`archive/`](archive/README.md).
  [`HANDOFF.md`](HANDOFF.md), which eight other docs link to, stays.

Longer research lines, not blocking: foldable-constant patches that attach but do nothing
([`STATE_OF_THE_SYSTEM.md`](STATE_OF_THE_SYSTEM.md)), progressive rollout with no client
surface ([`WORKFLOW_CERTIFICATION.md`](WORKFLOW_CERTIFICATION.md)), Route B `super.foo()`
on device ([`ROUTE_B.md`](ROUTE_B.md)), and the mutable-AOT line
([`engine/mutable_aot/`](engine/mutable_aot)).
