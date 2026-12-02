<!-- cspell:words presign presigned presigning presigns blobs unreferenced unrenamed reqwest -->

# Asset patching (upstream manifest format): the spec

Status: **design, nothing implemented beyond the inert planner (#365) and the protocol/client port (#378).**
Written 2026-12-02. The research behind it is the scoping of upstream #4547, #4555, #4556 and #4572
(`shorebird-wt/tmp/asset_patching_scope.md`, not checked in). Upstream's server is closed, so every
server rule here is ours; the wire shapes are upstream's from #4555 plus one fork extension.

An *asset patch* here means a **code patch that also carries changed Flutter assets**, delivered as a
manifest plus content-addressed blobs. It is a different thing from this fork's own assets path
(`--assets`, `--assets-only`, `POST /patches/assets`, sidecar `arch: assets`, `dlc.assets`), which is
**left untouched and unrenamed**. Both exist side by side; see [Relation to the fork's own assets](#relation-to-the-forks-own-assets).

## Owner decisions (2026-12-02, not reopened)

1. Adopt upstream's asset-manifest format for code patches that carry assets. The fork's own assets
   path stays as it is. The flag clash is settled in [CLI](#cli).
2. The device side waits for the next engine promotion. CLI and server land now with `supports_assets`
   false for every release on the current cell. The server computes it and never serves a manifest to a
   release it did not mark supported.
3. A manifest **per platform** (upstream has one per patch). The API gains an optional `platform`
   that upstream's single-platform calls do not need.
4. Blobs are served from object storage by presigned URL, not proxied through the control plane.
5. The per-patch limit is upstream's 5 MiB by default, configurable on the server
   (`PATCH_ASSET_MAX_BYTES`) and returned to the CLI, not a CLI constant.

## Contents

[Wire format](#wire-format) | [Routes](#server-routes) | [Tables](#tables-and-migration-26) |
[Storage and presigning](#storage-layout-and-presigning) | [supports_assets](#the-supports_assets-rule) |
[Promote guard](#promote-before-commit-guard) | [CLI](#cli) | [Limits](#limits) | [Extractor safety](#extractor-safety-items) |
[Rollout](#rollout-and-gating) | [Engine promotion](#what-changes-at-the-engine-promotion) | [Tests](#test-plan) |
[Open points](#open-points)

## Wire format

Everything below is upstream's #4555 (`shorebird_code_push_protocol`) except the three fields marked
**fork**. JSON names are snake_case. Hashes are lowercase 64-character hex SHA-256.

### Release and create-patch responses

```json
{ "id": 7, "version": "1.0.0", "flutter_revision": "<sha>", "platforms": { "android": { "status": "active" } },
  "supports_assets": false,
  "asset_max_bytes": 5242880 }
```

- `supports_assets` (bool, default false): in upstream `Release` and `CreatePatchResponse`.
- `asset_max_bytes` (int64, optional) **fork**: `PATCH_ASSET_MAX_BYTES`. Present when the server could
  serve asset patches at all (`PATCH_ASSET_MAX_BYTES` is always configured, so it is present on every
  release the server returns). A client that does not see it (an upstream-style server) uses its own
  default of 5 MiB. It is on `Release`, not on the create-patch response, because the CLI plans before
  it creates a patch (dry run creates none).

### Upload sessions: `POST /api/v1/apps/{appId}/patches/{patchId}/assets/uploads`

```json
{ "blobs": [ { "hash": "<sha256>", "size": 128 } ] }
```
```json
{ "uploads": [ { "hash": "<sha256>", "url": "https://cps.example/api/v1/uploads/<token>", "upload_method": "resumable" } ] }
```

No `platform`. Blobs are content-addressed per patch and shared by every platform of the patch: a
logo that is byte-identical on Android and iOS is uploaded once. The CLI sends the union of the
platforms' blobs, de-duplicated by hash. `size` is the blob size; a 0-byte blob is legal and is uploaded
with `Content-Range: bytes */0` (the client change in #4555). The `url` is the fork's existing resumable
session (`/api/v1/uploads/{token}`), so uploads still pass through the control plane, as artifact uploads
do. Only downloads are presigned.

A hash already `verified` for the patch still gets a session in the response (the response has one
entry per requested blob); re-uploading identical bytes is idempotent.

### Commit: `POST /api/v1/apps/{appId}/patches/{patchId}/assets/commit`

```json
{ "assets": { "assets/logo.png": { "hash": "<sha256>", "size": 128, "encoding": "whole" } },
  "hash_signature": "<base64>",
  "platform": "android" }
```
```json
{ "hash": "<sha256 of the canonical manifest>", "hash_signature": "<base64>", "asset_bytes": 128, "platform": "android" }
```

- `assets`: canonical relative POSIX keys under `flutter_assets`. `encoding` is `whole` only.
- `hash_signature` (optional): required on a customer-signed release, refused on a managed one, exactly
  as upstream's openapi describes (`patch_signature_missing`,
  `patch_asset_commit_signature_on_managed_release`).
- `platform` (optional) **fork**: see [Platform field](#the-platform-field). The response echoes the
  platform the manifest was committed for.

### Patch check (device): `asset_manifest`

`POST /api/v1/patches/check` adds, per platform of the request, to `patch`:

```json
{ "patch": { "number": 2, "download_url": "...", "hash": "...", "hash_signature": "...",
    "asset_manifest": { "manifest_url": "https://...", "blob_base_url": "https://cps.example/api/v1/patch-assets/7/1767312000/<sig>/blobs",
                        "hash": "<manifest hash>", "hash_signature": "<base64>" } } }
```

Absent unless the release `supports_assets` AND the patch has a committed manifest for the requesting
device's platform. The field is ignored by an updater that does not know it (serde), which is why the
gate matters.

### The manifest bytes

`manifest.json` is **exactly** the canonical string
`jsonEncode({'version': 1, 'assets': {<keys sorted ascending>: {'hash','size','encoding'}}})`
with no whitespace and the entry key order `hash`, `size`, `encoding`. The manifest hash is the SHA-256
of those bytes. The CLI computes it and, on a signed release, signs it; the device hashes the file it
downloads and compares to `asset_manifest.hash`, then verifies the signature over that same hash. So the
server **builds the file itself from the request** with the same canonicalisation, computes the hash,
and (on a customer-signed release) checks it equals what the signature covers by verifying the
signature. It never stores the request body verbatim and never trusts a client-supplied hash. A golden
test pins the bytes (see [Test plan](#test-plan)).

### Error codes

The server returns upstream's codes verbatim so the CLI's handling works unchanged:
`patch_asset_manifest_invalid`, `patch_asset_blob_missing`, `patch_asset_blob_size_mismatch`,
`patch_asset_commit_platform_unknown`, `patch_signature_missing`,
`patch_asset_commit_signature_on_managed_release`, `patch_asset_commit_not_enabled`,
`patch_signing_required`, `patch_asset_commit_patch_not_found`,
`patch_asset_commit_patch_under_approval`, `patch_asset_commit_already_committed`,
`patch_asset_commit_unsupported_flutter_revision`, `patch_asset_limit_exceeded` (413),
`app_archived`. Fork additions, all 4xx with the same `{code, message}` body:

| Code | Status | When |
|---|---|---|
| `patch_asset_commit_platform_required` | 400 | `platform` omitted and the patch has more than one platform |
| `patch_asset_commit_patch_live` | 409 | the patch is already live on a channel; its manifest can no longer change |
| `patch_asset_commit_pending` | 409 | **promote** only: an asset plan is declared and not fully committed (see [Promote guard](#promote-before-commit-guard)) |
| `patch_asset_entries_exceeded` | 413 | more than `PATCH_ASSET_MAX_ENTRIES` keys |

### The platform field

Why: a fork patch holds every platform's artifacts, and each platform has its own `flutter_assets`.
Upstream's patch has one platform, so its manifest is one per patch.

Shape: optional `platform` (a `ReleasePlatform` string) on the commit request and response, nothing
else. Resolution on the server:

| Request | Patch has | Result |
|---|---|---|
| no `platform` | exactly one platform | that platform. This is upstream's call, unchanged. |
| no `platform` | several platforms | 400 `patch_asset_commit_platform_required` |
| `platform: X` | X among its platforms | commits for X |
| `platform: X` | X not among them | 400 `patch_asset_commit_platform_unknown` (upstream's own code for the same situation) |

Merge pain stays small because the generated types gain one optional field and the HTTP paths are
upstream's. A later upstream change to the commit message rebases over a one-line optional property.
A cost accepted: the patch-check `asset_manifest` needs no platform because `patches/check` already
names the device's platform.

Re-committing the **same** manifest for the same `(patch, platform)` is idempotent (200 with the stored
hash). A different one is 409 `patch_asset_commit_already_committed`.

## Server routes

All under `packages/code_push_server`. Auth and gates are copied from the artifact routes
(`_ownedPatch`, `_requireNotArchived`, `patches.create`, protected-track and approval refusal).

| Method and path | Purpose |
|---|---|
| `POST /api/v1/apps/{appId}/patches/{patchId}/assets/uploads` | declare blobs, open sessions |
| `PUT /api/v1/uploads/{token}` | existing resumable route; looks the token up in `artifacts` and now also in `patch_asset_blobs` |
| `POST /api/v1/apps/{appId}/patches/{patchId}/assets/commit` | validate, build and store the manifest for one platform |
| `GET /api/v1/patch-assets/{patchId}/{exp}/{sig}/blobs/{hash}` | blob download: a **302 to a presigned object URL** on S3, a streamed ranged response on the filesystem backend |
| `GET /api/v1/patch-assets/{patchId}/{exp}/{sig}/{platform}/manifest.json` | manifest download on the filesystem backend only (S3 presigns the object directly) |

Changes to existing routes: `_patchesCheck` adds `asset_manifest`; `_releaseJson` and the create-patch
response add `supports_assets` (and `asset_max_bytes` on the release); the promote route adds the guard;
patch, release and app deletion sweep the new keys; `audit.dart` names the new routes;
`selfhost/API_REFERENCE.md` documents them (in the implementing PR, not this one).

### What commit validates

Every referenced blob exists, is `verified` and has the declared size; each key is canonical (no
`\`, empty segment, `.`, `..`, NUL, or `:`; no leading `/`); no two keys equal after case-folding
(`A.png` and `a.png`); none of the poison keys (`AssetManifest.json`, `AssetManifest.bin`,
`AssetManifest.bin.json`, `FontManifest.json`, `NOTICES.Z`, `NOTICES`); `encoding == "whole"`; entry
count within `PATCH_ASSET_MAX_ENTRIES`; `asset_bytes` (the sum over **unique** blobs) within
`PATCH_ASSET_MAX_BYTES`; the release's `supports_assets` is true. The CLI checks the same keys; the
server checks again because it is the boundary (extractor item 4).

## Tables and migration 26

One forward-only migration (the last is 25), with `schema_guard_test.dart` and `db_test.dart` updated.

```sql
CREATE TABLE patch_asset_blobs(
  id          INTEGER PRIMARY KEY,
  patch_id    INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
  hash        TEXT    NOT NULL,
  size        INTEGER NOT NULL,
  token       TEXT    NOT NULL UNIQUE,   -- the resumable session
  status      TEXT    NOT NULL,          -- pending | uploading | verified | failed
  storage_key TEXT,
  created_at  TEXT    NOT NULL
);
CREATE UNIQUE INDEX patch_asset_blobs_patch_hash ON patch_asset_blobs(patch_id, hash);

CREATE TABLE patch_asset_manifests(
  patch_id      INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
  platform      TEXT    NOT NULL,
  manifest_hash TEXT    NOT NULL,
  hash_signature TEXT,
  asset_bytes   INTEGER NOT NULL,         -- unique blob bytes, the number the cap is on
  entry_count   INTEGER NOT NULL,
  device_bytes  INTEGER NOT NULL,         -- sum over entries: what the device writes
  storage_key   TEXT    NOT NULL,
  committed_at  TEXT    NOT NULL,
  PRIMARY KEY (patch_id, platform)
);
CREATE TABLE patch_asset_manifest_entries(   -- which blobs a manifest references
  patch_id INTEGER NOT NULL, platform TEXT NOT NULL, key TEXT NOT NULL, hash TEXT NOT NULL,
  PRIMARY KEY (patch_id, platform, key)
);
```

(Match the dialect and column types of migrations 1-25 when writing it; the sketch is for shape. The
entries table exists so the blob route can serve only blobs a committed manifest references.)

## Storage layout and presigning

```
patch-assets/{appId}/{patchId}/blobs/{sha256}
patch-assets/{appId}/{patchId}/{platform}/manifest.json
```

Keyed with the app id first so the existing delete sweep (`repository.dart`, storage keys listed on
patch, release and app deletion) covers them. De-duplication is per patch.

A blob upload stages through the control plane exactly like an artifact (`stageChunk`,
`commitStaged`, `verify` against the declared hash and size), then is committed to the key above and the
row goes `verified`.

### Why the blob URL is a path-signed redirect, not a bare presigned URL

The updater builds a blob URL as `blob_base_url.trim_end('/') + "/" + hash` (updater
`cache/asset_manifest.rs`). An S3 presigned URL is signed for one exact object and carries its
signature in the query string, so no single presigned URL can be a prefix for many hashes. So:

- `blob_base_url` is `{PUBLIC_BASE_URL}/api/v1/patch-assets/{patchId}/{exp}/{sig}/blobs`, with `sig` an
  HMAC over `(patchId, exp)` with the server's existing URL-signing key (`signing.dart`). Its
  signature sits in the path, so appending `/{hash}` is well formed.
- On the **S3 backend**, `GET .../blobs/{hash}` checks the signature and expiry, checks the blob is
  referenced by a committed manifest of a patch that is not rolled back, and answers **302** with a
  SigV4 presigned `GET` for the object, valid for `DOWNLOAD_URL_TTL` (300 s). The bytes never touch the
  control plane; only a small redirect does. `Range` is the store's (S3 and MinIO support it).
- `manifest_url` is a presigned object URL directly (a single file needs no prefix).

This is the reading of decision 4 that survives the updater's URL rule. It costs one extra round trip per
blob and needs the updater's HTTP client to follow redirects with `Range` kept (reqwest does by default);
**verify this against the promoted updater before turning the feature on** (the test plan has it).

### What the S3 client needs

`s3_client.dart` signs requests with SigV4 *headers* only. Add a query-string presigner
(`presignGet(key, ttl, {responseContentType})`) built on the same canonicalisation helpers
(`X-Amz-Algorithm`, `X-Amz-Credential`, `X-Amz-Date`, `X-Amz-Expires`, `X-Amz-SignedHeaders=host`,
`X-Amz-Signature`; payload `UNSIGNED-PAYLOAD`). Presigned URLs must be reachable by a device, but
`S3_ENDPOINT` is usually an internal name (`http://minio:9000`). New config **`S3_PUBLIC_ENDPOINT`**:
the host the presigned URL is signed for and that devices call. Unset on a deployment whose
`S3_ENDPOINT` is already public; **when the S3 backend is selected and `S3_PUBLIC_ENDPOINT` is unset
and `S3_ENDPOINT` is not publicly routable, the server cannot presign.** It refuses to start only if
`PATCH_ASSET_FLUTTER_REVISIONS` is set (the feature is on); with the feature off nothing is presigned.

### The filesystem backend (no S3)

Decision: **fall back to the server's own signed path.** On `STORAGE_BACKEND=file` the same
`blob_base_url` route streams the blob from the store with `Range` support (`ArtifactStore.openRead`
already takes `offset` and `length`), and `manifest_url` is the `.../{platform}/manifest.json` route
on the same signed prefix. So the URLs a device sees have the **same shape on both backends**; only
what answers differs. That is also the behaviour the test suite exercises by default. The filesystem
backend is the small-install and CI mode, where proxying a 5 MiB patch is not a load concern, so
decision 4's goal (keep bytes off the control plane) is met where it matters and waived where it
costs more than it saves.

## The supports_assets rule

```
supports_assets(release) =
     PATCH_ASSET_FLUTTER_REVISIONS contains release.flutter_revision
```

- `PATCH_ASSET_FLUTTER_REVISIONS`: comma-separated exact `flutter_revision` values (full git SHAs) whose
  engine+updater cell speaks the manifest format. **Default empty, so false for every release on every
  existing cell.** A single global kill switch, `PATCH_ASSET_PATCHING=off`, also forces false
  whatever the list says.
- Computed at read time, never stored on the release, so enabling a new cell is a config change with no
  migration and no backfill, and disabling it takes effect on the next request.
- The same function is called at **four** places, so a release it did not mark supported cannot get a
  manifest: `_releaseJson` and the create-patch response (what the CLI sees); `commit` (409
  `patch_asset_commit_unsupported_flutter_revision`); `uploads` (the same 409); and `_patchesCheck`
  (no `asset_manifest` even if a manifest row exists). The last one is the load-bearing one: it makes
  the rule hold for a manifest committed while the list was different.
- Assumption to confirm at the promotion: a new engine commit gives a new `flutter_revision` (the fork's
  Flutter tree pins its engine), so a release built before the promotion can never share a revision with
  one built after. If a cell ever reuses a `flutter_revision` with a different engine, the key must become
  the engine revision instead.

## Promote-before-commit guard

A patch becomes `ready` when its code artifacts verify, which is before its assets commit. Upstream's CLI
promotes after the commit, but a console or API promote could land in between and ship code without its
assets.

Rule: **promote is refused (409 `patch_asset_commit_pending`) while the patch has a blob that no committed
manifest references and that was created within `PATCH_ASSET_PENDING_TTL` (default 1 hour).** The CLI
uploads the union of blobs first and commits each platform after, so between the first upload and the last
commit there is always an unreferenced blob. After the TTL a stranded plan (a crashed CLI) stops blocking
promotion, and a janitor sweep deletes the unreferenced blobs and their rows. Commit after the patch is
live is refused (`patch_asset_commit_patch_live`), so a served manifest never changes under a device.

Residual window: platform B's blobs all being byte-identical to ones platform A's committed manifest
already references leaves nothing unreferenced between A's commit and B's. The CLI promotes only after
every commit, so only a concurrent console promote in a window of milliseconds can see it. Accepted and
documented; closing it would need the declared platform set, which upstream's upload request does not
carry.

## CLI

Lands in the fork's multi-platform `patch_command.dart`, not as upstream's single-patcher hook.

### Flag decision

The fork's `--assets` (opt-in, attach the full assets zip as a sidecar) and `--assets-only` keep their
exact meaning and spelling. Upstream's `--assets` (hidden, default on) is **not** adopted under that
name. The manifest feature gets its own hidden, negatable flag:

```
--[no-]asset-manifest     default: on. Ship changed assets with a code patch (the manifest format).
                           A no-op unless the release supports_assets.
```

Why this and not the alternatives: renaming the fork's flag changes what existing users' scripts do;
making upstream's `--assets` mean the new thing silently changes a documented opt-in. A distinct name
costs one rebase line in a file already rewritten against upstream. Default **on** is safe because it is
gated on the server's `release.supportsAssets`, which is false everywhere until the promotion, so no run
behaves differently today. Interactions: `--assets-only` implies `--no-asset-manifest` (it ships assets as
a sidecar and no code). `--assets` and `--asset-manifest` are independent and may both apply (the sidecar
feeds app-side `code_push_runtime`; the manifest feeds the engine). `--add-to-patch-number` skips
the manifest, as upstream.

### Behaviour

```
shouldBundleAssets = release.supportsAssets && assetManifest && !assetsOnly
                     && addToPatchNumber == null && AssetExtractor.supportsReleaseType(...)
```

1. Per platform, when `shouldBundleAssets`: set `patcher.bundleAssets` **before** the diff check so
   changed assets stop being a blocker (`allowAssetDiffs = bundleAssets || assetsOnly`).
2. Extract release and patch `flutter_assets` (hardened, [below](#extractor-safety-items)) and plan.
3. Cap check against `release.assetMaxBytes ?? 5 MiB`. Over it: fail with the cap, the attempted bytes and
   the largest entries; `--dry-run` exits 70, and a real run also fails **before** creating a patch.
   Build-history reason `assetLimitExceeded`; metadata `attempted_asset_bytes`.
4. After code artifacts upload and **before** promote: `createPatchAssetUploads` with the union of blobs,
   `uploadPatchAssetBlob` for each, then one `commitPatchAssets(platform: ...)` per platform with a
   non-empty plan (the `platform` argument is omitted when the patch has one platform, so the call is
   upstream's). Sign the canonical manifest hash when a signing key is configured
   (`signAssetManifestHash`).
5. Dry-run and JSON output: `asset_count`, `asset_bytes` (unique blobs, what is uploaded),
   `asset_device_bytes` (sum over entries, what the device writes), plus a line naming removed keys
   ([item 5](#extractor-safety-items)).

## Limits

| Limit | Default | Where |
|---|---|---|
| `PATCH_ASSET_MAX_BYTES` | 5 MiB (5242880) | unique blob bytes per patch **per platform**; server config, returned as `Release.asset_max_bytes`; the CLI has no constant of its own except the fallback for a server that does not state one |
| `PATCH_ASSET_MAX_ENTRIES` | 5000 | keys per manifest |
| `PATCH_ASSET_DEVICE_MAX_BYTES` | 4 x `PATCH_ASSET_MAX_BYTES` | sum over entries; the updater writes one file per key |
| `PATCH_ASSET_PENDING_TTL` | 3600 s | unreferenced blobs, and the promote guard |
| `PATCH_ASSET_URL_TTL` | 3600 s | the path-signed `blob_base_url` |
| `DOWNLOAD_URL_TTL` | 300 s (existing) | each presigned object URL minted by the blob redirect |
| `MAX_UPLOAD_BYTES` | existing | a single blob is also bounded by it |

The cap is **per platform manifest**, not per patch summed across platforms: each platform's device
downloads only its own manifest, and a shared blob counts once in each. (Upstream's 5 MiB "per patch" is
the same number for a one-platform patch.) A blob over the cap fails alone with 413
`patch_asset_limit_exceeded`. Exceeding `PATCH_ASSET_DEVICE_MAX_BYTES` or `PATCH_ASSET_MAX_ENTRIES` is a
413 with its own code. The URL TTLs are the reason a slow device re-asks: the update check mints fresh
ones each time.

## Extractor safety items

From the #365 review. Neither #4555 nor #4556 touches `asset_extractor.dart` or `asset_patch_planner.dart`,
so all six carry over and land with the CLI PR (the planner and extractor already exist from #365).

1. **Cap entry count and decompressed size while streaming.** Today every matching entry of both archives
   is read with `Uint8List.fromList(entry.content)`. Add a running entry count and byte total, and fail
   on the first entry that crosses `maxEntries` or a decompressed-size ceiling, before holding the archive
   in memory. The limits come from `PATCH_ASSET_MAX_ENTRIES` and a multiple of the byte cap.
2. **A release archive that is not an AAB, or yields nothing.** The patch side builds an AAB
   (`base/assets/flutter_assets/`); an APK-only release does not match, and an extractor that finds
   nothing returns an empty plan, so changed assets would be silently dropped once `bundleAssets` lets
   the diff checker pass them. Fail when either archive yields zero `flutter_assets` entries while the
   diff checker saw asset changes, and say which archive.
3. **Reject duplicate zip entry names.** `assets[key] = bytes` into a `SplayTreeMap` lets the last entry
   win silently. Throw on a repeated key.
4. **Reject NUL, `:` and case-fold collisions.** `isCanonicalAssetKey` checks only `\`, empty, `.`, `..`.
   The updater rejects NUL; the engine rejects any `:` (`IsCanonicalRelativePath`) and a bad key fails the
   whole manifest read, disabling every patched asset while the updater reports success. `A.png` and
   `a.png` overwrite each other on case-insensitive APFS (iOS, macOS) and both pass their hash check.
   Reject in the CLI and again at server commit.
5. **Removed assets cannot be expressed.** `version: 1` lists changed and added entries only; the device
   falls through to the release bundle for any key not in it, so a removed asset remains available, and
   poison keys (`AssetManifest.*`, `FontManifest.json`, `NOTICES*`) are skipped with a warning, so new
   fonts or assets that need registry entries do not register. Accepted by design. The CLI prints removed
   keys and skipped poison keys in its summary and the docs say so.
6. **`totalBytes` is upload size, not on-device size.** It counts each unique blob once, but the updater
   writes one file per key, so ten keys sharing a blob take ten times the space. Report both numbers and
   cap the sum over entries (`PATCH_ASSET_DEVICE_MAX_BYTES`), in the planner and at commit
   (`device_bytes`).

## Relation to the fork's own assets

| | Fork's own (kept) | Manifest format (this spec) |
|---|---|---|
| Carried by | sidecar artifact `arch: assets`, a zip | `patch_asset_blobs`, `patch_asset_manifests` |
| Route | `POST /patches/assets`, `kind: assets` | `.../assets/uploads`, `.../assets/commit` |
| Flags | `--assets`, `--assets-only` | `--[no-]asset-manifest` |
| Device | `dlc.assets` + app-side `PatchAssetStore` | updater #465-#467 + engine resolver |
| Works today | yes, through app-side Dart | no, until the engine promotion |

Both may be present on one patch. They share nothing in storage or tables. Neither is deprecated here;
retiring the fork's path is a later decision once the manifest path is device-proven.

## Rollout and gating

1. **Spec** (this PR).
2. **Protocol and client port** (#378): inert.
3. **Server**: migration 26, routes, presigner, supports_assets, guard, limits, tests, API_REFERENCE.
   `PATCH_ASSET_FLUTTER_REVISIONS` empty: every route that depends on support answers 409/absent.
4. **CLI**: per-platform wiring and the six safety items, behind `release.supportsAssets`.
5. **#4572 Linux rollback e2e** (a baseline, not proof of asset patching).
6. **Engine promotion** (below). Only then does step 7 happen.
7. **Turn on**: add the new cell's `flutter_revision` to `PATCH_ASSET_FLUTTER_REVISIONS`.

Until step 7, a CLI against a new server and a new CLI against an old server both do nothing different
from today: `supports_assets` is false or absent, so no plan is made, nothing is uploaded and no flag has
an effect. An old CLI against a new server never calls the new routes.

## What changes at the engine promotion

The promotion mints a new engine commit and cell (`TOOLCHAIN_PROMOTION.md`) that takes:

- updater #465, #466, #467 into the Route B mirror (manifest parse, asset lifecycle and boot validation,
  verified install, blob reuse), with the `UPDATER_CONTRACT.md` update;
- flutter #381 and #383 (the asset resolver and its `RunConfiguration` and Android hooks) into the 3.50.1
  engine, plus the DEPS `updater_rev` bump.

Then: add the cell's `flutter_revision` to `PATCH_ASSET_FLUTTER_REVISIONS`; update `compatibility.yaml`;
run a device end to end (a changed asset arrives; rollback; a truncated patch falls back; boot failure),
on Android first, and confirm on the promoted updater that its HTTP client follows the blob redirect with
`Range` kept. Nothing in the server needs a code change at that point, which is what the revision list is
for.

## Test plan

Server (`packages/code_push_server`, `dart test -x integration` plus integration against MinIO in CI):
migration 26 and the schema guard; the canonical manifest bytes and hash **golden** (a fixed asset map
with the exact expected string and SHA-256, shared with the CLI's test so the two cannot drift);
uploads and commit happy path for one and several platforms; every error code above; platform
resolution table; idempotent re-commit and the 409 on a different one; blob verify against a wrong hash
and wrong size; `supports_assets` false -> uploads, commit and check all refuse or omit; key rules
(`:`, NUL, case-fold, poison, entry count); the promote guard (blocks, unblocks after commit, unblocks
after TTL); commit after live; path-signature expiry and tampering; S3 302 target is a valid SigV4
presigned URL for the public endpoint (signature recomputed in the test); filesystem backend serves ranges;
deletion sweeps blobs and manifests; a patch rolled back is not served.

Protocol and client (#378): the shapes, `platform` sent and omitted.

CLI: extractor items 1-4 (a zip bomb, an APK release, a duplicate entry, `a:b.png`, `A.png`/`a.png`),
item 6 numbers, flag matrix (`--assets-only`, `--assets`, `--no-asset-manifest`, `--add-to-patch-number`),
per-platform commit calls and the omitted `platform` on a one-platform patch, dry-run exit 70 over the
cap, the cap read from `Release.asset_max_bytes`, signing the manifest hash.

Device (at the promotion only): the e2e list under [What changes](#what-changes-at-the-engine-promotion).

## Open points

- The `flutter_revision`-is-unique-per-cell assumption in [supports_assets](#the-supports_assets-rule).
- Whether the promoted updater follows the blob redirect with `Range` (the test plan has the check).
- The per-platform reading of the 5 MiB cap versus a per-patch sum; chosen per platform here because a
  device downloads one platform's manifest.
