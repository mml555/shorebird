<!-- cspell:words RUSTSEC -->

# selfhost-v3.4.0

DRAFT. This is the annotated tag message and the GitHub release text for
`selfhost-v3.4.0`, written with the records for cell `992d30f0`. It is not ready
to tag: the TODO items below belong to the release-prep PR (as #468 was for
`selfhost-v3.3.0`) and the owner's upload. Order matters, and the tagging is the
owner's to run.

TODO for the release-prep PR, before anything here is tagged:

- Re-pin the CLI (`cli_revision`) if main has moved past `ba4eef64` in
  `packages/shorebird_cli` or `bin/internal`, and refresh `cli_product_tree`.
  Today `ba4eef64` and the merge `fbba2099` have the same CLI trees.
- Decide the server version. This draft assumes `ghcr.io/mml555/code-push-server:2.3.0`
  stays (no server code changed since `selfhost-v3.3.0`). If the release-prep PR adds
  `273720ba...` to the asset default, that is a server change and a version bump.
- Merge #473 (`DartSdkCompatibility.supportedCell` to `992d30f0`) with this
  record; it merges with it.
- After the owner's `repack.sh --run`, check the release assets of `cell-992d30f0`
  (10 assets) against the digests in `SUPPORTED_STATE.yaml` (the cell tar, the
  host-extras tar, `LAYOUT.txt`, `CELL.txt` and the new `MANIFEST.sha256` are the
  local build's digests until then).
- Write the order of steps 1 to 4 as in `selfhost-v3.3.0.md` for the final server
  and distribution tags.

# What this release is

The supported stack moves to Flutter 3.50.2 and Dart 3.14.2 on cell
`992d30f0` (engine `c15dd1de`, Dart `52375874`, updater `d19ecdf6` unchanged,
fallback engine `c18c60ef`). `96785ad1` is superseded, not withdrawn: it has no
defect and stays published, and releases cut on it keep working.

## Pins

```
supported cell      992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a  (30 members, macos-ios-android; was 96785ad1)
engine              c15dd1de258307af4f5c6523bf9f0b11ea33cc32  (Dart 52375874, Flutter 3.50.2, updater d19ecdf6, unchanged; was bd6f1282)
cli_revision        ba4eef6468d402e68807e56ca1fdae58ddc8f8f9  (1.6.144+selfhost.1, the head of #471; was be6cec38)   TODO release-prep: confirm
flutter_selector    273720bac6c184009837cd4376f41b93a76ae7a1  (was 31f6e6c4)
cell distribution   release cell-992d30f0 (was cell-96785ad1)
server image        ghcr.io/mml555/code-push-server:2.3.0     TODO release-prep: confirm
```

`flutter --version` prints `3.50.2-0.0.pre-567` at this selector.

## Qualification: read this before pinning

What was run on the new cell `992d30f0`:

- **Linux promotion chain**, 2026-12-11, on ci-build
  ([`PROMOTION_992d30f0.md`](../evidence/r12-linux-ci/PROMOTION_992d30f0.md)):
  the closure guard, a sealed cold bootstrap, release and patch artifact
  discovery (`check_rp_arms` ok), R12 arm A and arm B passed. Every request count
  (boot 7, discovery 36, arm A 39, arm B 39, none to `/gcs/`) equals `96785ad1`'s.
  **The chain was resumed once**: the first run stopped at step 6 because the cold
  mirror's TLS pair, copied from the donor workspace, had expired on 2026-12-10;
  the pair was renewed and the chain resumed from step 6. Both logs are kept.
  The chain ran CLI `ba4eef64`. It does not run the darwin compiler or a device.
- **Android, OnePlus CPH2551, Android 16, arm64**, evening of 2026-12-10, CLI
  `fbba2099` (the merge of #471; same CLI trees as `ba4eef64`)
  ([`android-cell-992d30f0`](../engine/route_b/evidence/android-cell-992d30f0/RESULT.md)):
  a release and two signed patches ran, and rolling patch 2 back put the phone on
  patch 1. Snapshot ordering was on by default for Dart `52375874`.
  **The server ran with `PATCH_ASSET_FLUTTER_REVISIONS=273720ba...` set by hand**:
  the default does not list this cell. Filesystem backend only.
- **iPhone 15, iOS 27.2.1**, evening of 2026-12-10, CLI `fbba2099`
  ([`ios15-cell-992d30f0`](../engine/route_b/evidence/ios15-cell-992d30f0/RESULT.md)):
  the release was verified against the published cell, the combo, `p20` and `p30`
  patches were refused (exit 70), a signed 3-target patch applied 3/3, and the
  rollback returned the phone to the release. No screenshots.

What was not shown:

- **No iPhone 7 run exists for this cell**: the iPhone 7 was not connected.
- **Asset patching is not on by default for this cell** (see below), and was run
  on one Android phone only, with the variable set by hand. No S3 backend, no iOS
  asset patch.
- No x86_64 emulator or arm32 run, and no negative signing case, on this cell.
- The CLI that ran the device runs was `fbba2099`, not `ba4eef64`; their product
  trees are equal.
- `verify_supported_state.sh` and `audit_route_b_compiler.sh` were not run, the
  release parts were not downloaded and hashed, and the compiler's own
  `analysisVersion` was not read. `PolicyEpoch.b` does not count the updater
  `d19ecdf6f019` yet (the owner's decision).
- Releases on the previous cells were not re-patched with this CLI.
- **The IDE source jars**: upstream's `c18c60ef` manifest lists
  `flutter_embedding_{debug,profile,release}-1.0.0-<engine>-sources.jar`. The
  overlay does not serve them. They matter only to IDEs (source attachment), not
  to builds; a follow-up will add them.

## What changed for users since selfhost-v3.3.0

- **A new cell, `992d30f0`, over engine `c15dd1de` (#471).** Flutter 3.50.2 and
  Dart 3.14.2 (Dart `52375874`); the updater is unchanged. The first
  `shorebird release` downloads the new cell from `cell-992d30f0`. The CLI knows
  the new Dart's pairing and keeps snapshot ordering on for it. `96785ad1` is
  superseded, not withdrawn.
- **Asset patching is not in the server default for the new cell.** The
  server's unset `PATCH_ASSET_FLUTTER_REVISIONS` lists `928dcecd` and
  `31f6e6c4` only. For releases built on this cell (`273720ba...`) set it
  yourself and name the default ones too (a set value replaces the default).
  Until you do, patches with an asset manifest are withheld from devices.
- **Operators only:** `promo_clone.sh` renews the cold mirror's certificates when
  the donor's have under 30 days left (#472). `DartSdkCompatibility`'s
  withdrawn-engine refusal names `992d30f0` (#473).

## Upgrading from selfhost-v3.3.0

1. Server: no change is needed for this release as drafted. If you want asset
   patching on the new cell, set `PATCH_ASSET_FLUTTER_REVISIONS` (see above).
2. Run the bootstrap with the new tag (below). It checks out the CLI at
   `cli_revision` and downloads the `cell-992d30f0` engine, verifying it against
   `SUPPORTED_STATE.yaml`.
3. Apps: a new `shorebird release` builds on engine `c15dd1de` (Flutter 3.50.2).
   Try one app first.
4. Apps already released on `96785ad1` or an earlier cell keep that cell's
   analyzer. Patching them with this CLI was not run. Try a test app first, or
   keep the previous checkout for them.

Start at `selfhost/GETTING_STARTED.md`:

```
TAG=selfhost-v3.4.0
curl -fsSL "https://raw.githubusercontent.com/mml555/shorebird/$TAG/selfhost/scripts/bootstrap_selfhost.sh" -o bootstrap_selfhost.sh
bash bootstrap_selfhost.sh --root ~/shorebird-selfhost --ref "$TAG" --start-mirror
```
