# Snapshot reference ordering on iOS: would patches get smaller?

Question (owner, 2026-12-11): `SHOREBIRD_SNAPSHOT_ORDER=1` is on by default for Android only. Could iOS patches
benefit, and what would it take? Read-only research, from source and records at `fork/main` `64b767406`. Nothing
was built or run on a device.

## Answer

**No, not for the iOS patches this fork ships.** An iOS Route B patch is not a diff of an AOT snapshot. It is a
small container (`SBRBPTCH`) of replacement function bodies as bytecode, and the CLI diffs it against a one-byte
synthetic base, so the stored artifact is literal bytes. Object order in a snapshot has nothing to act on: there
is no patch snapshot whose layout could be matched to the release's. The 3.63 KB patch size seen on both
iPhones is the container itself.

Ordering would matter only for a diff of two whole snapshots (the Android shape, and the shape of upstream's
iOS linker path). This fork cannot use the upstream iOS path (the linker is not in our toolchain), and nothing in
Route B reads a reference order. So turning the variable on for iOS would at most change the release's and the
patch's discarded AOT build, plus an extra `App.ref.link` in the release supplement. It would not shrink
anything and it adds risk (a changed release snapshot layout).

## Evidence

1. **What an iOS patch is.**
   - `packages/shorebird_cli/lib/src/commands/patch/ios_patcher.dart`, `createPatchArtifacts` (lines 149-397):
     for a Route B release the only valid outcomes are a Route B container or a refusal; the code comment says the
     legacy path is kept from catching a Route B release. The container is built by `_produceRouteBContainer` from
     replacement bodies (`routeBProducer.produce`, about line 1130), written to `patch.sbrbptch`.
   - `_bundleRouteBContainer` (about lines 1346-1385): "The SAME differ every other platform uses, against a
     one-byte synthetic base ... Against a synthetic base the artifact is pure literal inserts, so reconstruction
     never reads the base". The reason given: a container has nothing in common with the device's four Dart blobs.
     So bidiff runs, but against one zero byte; no release bytes are involved and no ordering can reduce it.
   - `selfhost/ROUTE_B.md` "4. Package and activate the patch" (line 1306): the container is a versioned
     header plus raw payloads; targets are named by selector, not by index or offset.
   - Evidence: `engine/route_b/evidence/ios-cell-992d30f0/RESULT.md` (iPhone 7) and `ios15-cell-992d30f0`
     (iPhone 15): a 3-target signed patch is 3.63 KB / 3.64 KB and runs (`applied 3/3`), the same size on both
     devices and on cell `96785ad1`. The size follows the number and size of replaced bodies, not the app.
2. **Where object order could still touch iOS.**
   - The patch run still does `buildIpa` and `buildAppleElfAotSnapshot` (`ios_patcher.dart` lines 127-142), a full
     AOT of the patched app with gen_snapshot. For a Route B patch that output is not uploaded (the container
     branch returns before `linkAndBundlePatch`, line 394 vs 399). Only the kernel copy is used afterwards; the AOT
     snapshot is read only on the linker path. Ordering it would change only an artifact thrown away.
   - Release side: the release AOT snapshot defines the object layout the patch binds into, by selector and
     `built-for` build ID (`SBRBPTCH`, ROUTE_B.md). The patch never mentions object positions. Reordering the
     release would not help the patch, and any layout change is a new risk to the proven "same release, same
     patch" contract (`routeBCompatibilityRevision`), so it would need a new cell and device run.
   - Behaviour: the flags are read only inside gen_snapshot (`runtime/vm/app_snapshot.cc`, `ReorderCluster`, run
     only `if (base != nullptr)`; STATUS.md "Snapshot reference ordering" paragraph, line 112). I found no reader of the
     order file in the updater or engine runtime (not searched exhaustively). Searched: `print_ref_order_to`,
     `base_ref_order`, `ref_order` and `App.ref.link` in this repo, and the first three with `gh search code` under
     shorebirdtech. The one iOS-side mention, `platform/apple/apple.dart:112`, lists `App.ref.link` among the
     supplement files copied for the linker path, which Route B does not take; no Apple build writes it today.
3. **The non-Route-B iOS path (upstream's).**
   - `apple_patcher_mixin.dart` `linkAndBundlePatch` (about lines 215-255): `AotTools.usesLinker` selects the
     private AOT linker, which writes a `.vmcode` plus a link percentage; otherwise the raw AOT file is diffed with
     bidiff against the release `App`. The linker (`aot_tools`) is a Shorebird-private binary. Our own record,
     `selfhost/AOT_LINKER_FEASIBILITY.md`, finds it ships only in Shorebird's macOS/iOS toolchain, and the fork's
     link-data flags are `--base_{ct,dt,ft,op}_link_data` / `--patch_{ct,op}_link_data` (class table, dispatch
     table, field table, object pool). That is how upstream keeps the patch's layout compatible with the release
     (pin ids, then reuse unchanged code), not reference ordering.
   - Upstream use of `--print_ref_order_to` / `--base_ref_order`: a `gh search code` for both strings found no
     shorebirdtech code (only unrelated repositories). I did not find them in the CLI in this repo apart from our
     own `SHOREBIRD_SNAPSHOT_ORDER` wiring (`artifact_builder.dart` lines 62-122, 481-514). These flags look like
     our own Dart lineage addition (`dart-sdk-shorebird-lineage` #14, #15), not upstream behaviour. I did not
     read upstream docs.shorebird.dev pages (not fetched), so "upstream has no ordering" rests on code search only.
   - Even on that path ordering is a second-order tool: the linker already reuses unchanged functions by link
     data, which is what the link percentage measures. Gains from ordering would apply to the part left as plain
     bidiff, which this fork never produces on iOS.

## What an experiment would take (only if a diff-of-snapshots iOS path is ever added)

Not worthwhile now. If Route B were replaced or complemented by a whole-snapshot iOS patch:
- Engine with `--print_ref_order_to` in the iOS gen_snapshot (our lineage Dart `07733a14` has it; the flag
  listing checked so far is the Android gen_snapshot's, so check the iOS engine's gen_snapshot lists them too). One Mac, no device.
- Measure offline: build a release and a patch of the shapes app (or `new_gallery`) twice, ordering on and off,
  and bidiff the two `App` binaries with the updater's differ. About half a day on the Mac plus an iOS engine
  already built; no phone needed for size. A device run is needed only to ship it.
- Expected gain: on Android the new-widget-class patch fell to 0.43x to 0.82x and a code change was unchanged
  (STATUS.md line 112). iOS arm64 AOT is laid out alike, so similar ratios would be the guess, but the baseline it
  would beat is a plain bidiff of full snapshots, which Route B does not do.

## Recommendation

Leave iOS as is: ordering is off for iOS and should stay off. STATUS.md (line 112) and `artifact_builder.dart`
(line 73) already say iOS Route B patches do not read the order; this note gives the reason. Revisit only if a
whole-snapshot iOS patch path appears. Size work on iOS belongs in the container: payload content, and
compression of the container's raw payloads (the diff against one byte is a plain literal insert, so the
updater's compression is the only reducer).
