<!-- cspell:words presign presigned presigning presigns blobs unreferenced unrenamed reqwest odex vdex -->

# Asset patching (upstream manifest format): the spec

Status: **server (#383) and CLI (#382) implemented, off until the engine promotion; each PR lists its deviations from this spec.**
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
5. The per-patch limit is 100 MiB by default on the server, the same as the CLI's fallback ([Limits](#limits)
   says what bounds server memory), configurable on the server (`PATCH_ASSET_MAX_BYTES`) and returned to the CLI,
   not a CLI constant.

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
  "asset_max_bytes": 104857600 }
```

- `supports_assets` (bool, default false): in upstream `Release` and `CreatePatchResponse`.
- `asset_max_bytes` (int64, optional) **fork**: `PATCH_ASSET_MAX_BYTES`. Present when the server could
  serve asset patches at all (`PATCH_ASSET_MAX_BYTES` is always configured, so it is present on every
  release the server returns). A client that does not see it (an upstream-style server) uses its own
  fallback, see [Limits](#limits). It is on `Release`, not on the create-patch response, because the CLI
  plans before it creates a patch (dry run creates none).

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

**Server change this needs (do not skip).** Today `_upload` parses `bytes */TOTAL` as a status query
(`content_range.dart`, `isQuery: true`) and commits only when `size > 0 && size >= total`; for total 0 it
answers 308 (resume incomplete at 0), so the client retries until its failure budget is spent and throws,
and an empty asset (a `.gitkeep`, an empty JSON file) would fail every patch that carries one. The
blob upload path must treat a total-0 query as a **completion**: verify the empty hash
(`e3b0c442...b855`), commit, answer 200. The same change lets the existing artifact route accept an
empty artifact, which it does not today; keep that out of scope unless it falls out for free, and test
the blob case on both backends.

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
    "asset_manifest": { "manifest_url": "https://...", "blob_base_url": "https://cps.example/api/v1/patch-assets/7/android/3/1767312000/<sig>/blobs",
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
so the hash it stores and returns is the one the signature must cover. It never stores the request body verbatim and never trusts a client-supplied hash.

**Signing.** On a **managed** release the server signs the manifest hash itself with the managed key
(the `_patchHashSignature` / `PatchSigner.signHash` path artifacts use), stores the signature and returns
it in the commit response and in the check's `asset_manifest.hash_signature`; a signature in the request
is refused (`patch_asset_commit_signature_on_managed_release`). A failed signing is 424
`patch_asset_commit_signing_error`; no managed key configured is 503
`patch_asset_commit_signing_unavailable`. On a **customer-signed** release the request must carry
`hash_signature`, which the server stores as sent (at most 4096 characters) and does not verify: the
customer's private key never reaches the server, and the server holds no public key to check it against,
so the updater is the verifier. Missing is `patch_signature_missing`. (This fork has no enterprise policy,
so there is no `patch_signing_required`.) A release with no signing at all stores no signature, even if
the request carries one, and the updater then has nothing to verify, exactly as for code (`SIGNING.md`). A golden
test pins the bytes (see [Test plan](#test-plan)).

### Error codes

The server returns upstream's codes so the CLI's handling works unchanged. Upstream's `uploads` codes:
`patch_asset_uploads_malformed_request_body` (400), `patch_asset_uploads_not_enabled` (403),
`patch_asset_uploads_patch_not_found` (404), `patch_asset_uploads_patch_under_approval` (409),
`patch_asset_uploads_unsupported_flutter_revision` (409), `patch_asset_limit_exceeded` (413), plus
`app_archived` (403). Upstream's `commit` codes: `patch_asset_manifest_invalid`,
`patch_asset_blob_missing`, `patch_asset_blob_size_mismatch`, `patch_asset_commit_platform_unknown`,
`patch_signature_missing`, `patch_asset_commit_signature_on_managed_release`,
`patch_asset_commit_not_enabled`, `patch_signing_required`, `patch_asset_commit_patch_not_found`,
`patch_asset_commit_patch_under_approval`, `patch_asset_commit_already_committed`,
`patch_asset_commit_unsupported_flutter_revision`, `patch_asset_limit_exceeded` (413),
`patch_asset_commit_signing_error` (424, the managed signer failed) and
`patch_asset_commit_signing_unavailable` (503, no managed signing key is configured).

When `supports_assets` is false, which code fires: `not_enabled` (403) is for the **global switch**
(`PATCH_ASSET_PATCHING=off`, or an enterprise policy that disables it); `unsupported_flutter_revision`
(409) is for a release whose revision is not in `PATCH_ASSET_FLUTTER_REVISIONS`. Both apply to `uploads`
and `commit`, using the `uploads_` or `commit_` prefix of the route.

Fork additions, all 4xx/5xx with the same `{code, message}` body:

| Code | Status | When |
|---|---|---|
| `patch_asset_commit_platform_required` | 400 | `platform` omitted and the patch has more than one platform |
| `patch_asset_commit_platform_live` | 409 | the patch is already live for that platform; its manifest can no longer change |
| `patch_asset_commit_pending` | 409 | **promote** only: a declared asset plan has an uncommitted platform among the promote's targets (see [Promote guard](#promote-before-commit-guard)) |
| `patch_asset_entries_exceeded` | 413 | more than `PATCH_ASSET_MAX_ENTRIES` keys |
| `patch_asset_device_bytes_exceeded` | 413 | sum over entries above `PATCH_ASSET_DEVICE_MAX_BYTES` |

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

"Live" is per `(patch, platform)`: `_promotePatch` accepts `platforms`, so promoting Android alone must
not freeze iOS's manifest. A platform is live when a `channel_patches` row serves it (a NULL `platforms`
column serves all).

Re-committing the **same** manifest for the same `(patch, platform)` is idempotent (200 with the stored
hash). A different one is 409 `patch_asset_commit_already_committed`.

## Server routes

All under `packages/code_push_server`. Auth and gates are copied from the artifact routes
(`_ownedPatch`, `_requireNotArchived`, `patches.create`, protected-track and approval refusal).

| Method and path | Purpose |
|---|---|
| `POST /api/v1/apps/{appId}/patches/{patchId}/assets/uploads` | declare blobs, open sessions |
| `PUT /api/v1/uploads/{token}` | existing resumable route, generalised to blobs (see [Cost of the uploads route](#cost-of-the-uploads-route)) |
| `POST /api/v1/apps/{appId}/patches/{patchId}/assets/commit` | validate, build and store the manifest for one platform |
| `GET /api/v1/patch-assets/{patchId}/{platform}/{channelId}/{exp}/{sig}/blobs/{hash}` | blob download: a **302 to a presigned object URL** on S3, a streamed ranged response on the filesystem backend |
| `GET /api/v1/patch-assets/{patchId}/{platform}/{channelId}/{exp}/{sig}/manifest.json` | manifest download on the filesystem backend only (S3 presigns the object directly) |

Input validation on the two GET routes, before any value reaches a storage key or a filesystem path
(the filesystem backend builds paths from these segments): `{hash}` must match `^[0-9a-f]{64}$`,
`{platform}` must parse as a `ReleasePlatform`, `{patchId}` and `{exp}` must be integers; anything else is
404 with no lookup. The blob is then looked up in `patch_asset_manifest_entries`, which bounds what a
valid signature can reach.

Changes to existing routes: `_patchesCheck` adds `asset_manifest`; `_releaseJson` and the create-patch
response add `supports_assets` (and `asset_max_bytes` on the release); the promote route adds the guard;
patch, release and app deletion sweep the new keys; `audit.dart` names the two POST routes (`patch_asset.uploads`, `patch_asset.commit`) and records the
GET routes as nothing, and access logs and audit mask the `{sig}` segment of `/patch-assets/...` exactly
as they do the token of `/uploads/{token}` (it is a capability in the path);
`selfhost/API_REFERENCE.md` documents them (in the implementing PR, not this one).

### What commit validates

Every referenced blob exists, is `verified` and has the declared size; each key is canonical (no
`\`, empty segment, `.`, `..`, NUL, or `:`; no leading `/`); no two keys equal after case-folding
(`A.png` and `a.png`); none of the poison keys (`AssetManifest.json`, `AssetManifest.bin`,
`AssetManifest.bin.json`, `FontManifest.json`, `NOTICES.Z`, `NOTICES`); not the generated (bundled)
`shorebird.yaml`, which the device reads from the release bundle and the CLI never uploads (upstream
#4587; a real change to it is reported by the archive differ, not shipped); `encoding == "whole"`; entry
count within `PATCH_ASSET_MAX_ENTRIES`; `asset_bytes` (the sum over **unique** blobs) within
`PATCH_ASSET_MAX_BYTES`; the release's `supports_assets` is true. The CLI checks the same keys; the
server checks again because it is the boundary (extractor item 4).

## Tables and migration 26

One forward-only migration (the last is 25), with `schema_guard_test.dart` and `db_test.dart` updated.
Postgres, in the style of the existing `CREATE TABLE IF NOT EXISTS` entries (`SERIAL`, `TIMESTAMPTZ`):

```sql
CREATE TABLE IF NOT EXISTS patch_asset_blobs(
  id SERIAL PRIMARY KEY,
  patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
  hash TEXT NOT NULL, size BIGINT NOT NULL,
  token TEXT UNIQUE NOT NULL,            -- the resumable session
  status TEXT NOT NULL,                  -- pending | uploading | verified | failed
  storage_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE(patch_id, hash));
CREATE TABLE IF NOT EXISTS patch_asset_plans(      -- a declared plan: the promote guard's input
  patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
  platform TEXT NOT NULL,
  declared_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (patch_id, platform));
CREATE TABLE IF NOT EXISTS patch_asset_manifests(
  patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
  platform TEXT NOT NULL,
  manifest_hash TEXT NOT NULL, hash_signature TEXT,
  asset_bytes BIGINT NOT NULL,           -- unique blob bytes, the number the cap is on
  device_bytes BIGINT NOT NULL,          -- sum over entries: what the device writes
  entry_count INTEGER NOT NULL,
  storage_key TEXT NOT NULL,
  committed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (patch_id, platform));
CREATE TABLE IF NOT EXISTS patch_asset_manifest_entries(  -- which blobs a manifest references
  patch_id INTEGER NOT NULL, platform TEXT NOT NULL, key TEXT NOT NULL, hash TEXT NOT NULL,
  PRIMARY KEY (patch_id, platform, key),
  FOREIGN KEY (patch_id, platform) REFERENCES patch_asset_manifests(patch_id, platform) ON DELETE CASCADE,
  FOREIGN KEY (patch_id, hash) REFERENCES patch_asset_blobs(patch_id, hash));
```

The entries table exists so the blob route serves only blobs a committed manifest references. Its composite
FK cascades from `patch_asset_manifests`, which cascades from `patches`, so no deletion path needs special
cleanup for it; add `FOREIGN KEY (patch_id, hash) REFERENCES patch_asset_blobs(patch_id, hash)` as well so
an entry cannot name a blob that is not there (blob deletion is then blocked while a manifest references
it). A plan is
"committed" when a `patch_asset_manifests` row exists for its `(patch_id, platform)`.

## Storage layout and presigning

```
patch-assets/{appId}/{patchId}/blobs/{sha256}
patch-assets/{appId}/{patchId}/{platform}/manifest.json
```

De-duplication is per patch. The app id comes first for readability and for an operator's bucket
listing, **not** because anything sweeps by prefix: the existing delete path is row-based
(`repository.dart` selects `storage_key` from `artifacts` and `symbols` and deletes those objects), so
the new tables need explicit hooks. When a patch, release or app is deleted, select `storage_key` from
`patch_asset_blobs` and `patch_asset_manifests` for the affected patches in the same place and delete
those objects after the rows (the FK cascades remove the rows). A janitor also deletes a blob row and
object that no manifest references after `PATCH_ASSET_PENDING_TTL`.

A blob upload stages through the control plane exactly like an artifact (`stageChunk`,
`commitStaged`, `verify` against the declared hash and size), then is committed to the key above and the
row goes `verified`.

### Cost of the uploads route

This is not a small extension. `_upload`, `_reclaimIfStale`, `_claimCommit` and `_commitResumable` are
written against `ArtifactRow` and `ArtifactStatus`, and `_createPatchArtifact` flips the patch's status
and freezes a promoted patch's artifact set. Decision: blobs stay in **their own table** (so they can never
count toward a patch's "ready" computation or its artifact freeze), and the resumable machinery is
generalised over a small `UploadTarget` view (token, store key, declared hash and size, status, a
`commit(verified)` callback) that both `ArtifactRow` and a blob row implement. Estimate: one to two days
of the server step, mostly in the existing tests of that machinery, which must keep passing unchanged.

### Why the blob URL is a path-signed redirect, not a bare presigned URL

The updater builds a blob URL as `blob_base_url.trim_end('/') + "/" + hash` (updater
`cache/asset_manifest.rs`). An S3 presigned URL is signed for one exact object and carries its
signature in the query string, so no single presigned URL can be a prefix for many hashes. So:

- `blob_base_url` is `{PUBLIC_BASE_URL}/api/v1/patch-assets/{patchId}/{platform}/{channelId}/{exp}/{sig}/blobs`,
  with `sig` an HMAC from the existing `UrlSigner` (`signing.dart`), **domain-separated**: the signed
  message is `patch-assets:{patchId}:{platform}:{channelId}:{exp}`, so a `/download` signature can never be
  replayed here and the reverse. The URL names the exact deployment the device was offered: the patch, the
  device's platform, and the channel the check resolved. The signature sits in the path, so appending
  `/{hash}` is well formed. The manifest route uses the same prefix and message.
- **Every GET re-checks that deployment, not just the signature.** The route requires, at request time,
  that `channel_patches` still serves `(patchId, platform)` on `channelId`, that this channel has not rolled
  the patch back for that platform (`rolledBackPlatforms` is evaluated for the one channel and platform,
  not unioned across channels), that the release still `supports_assets`, and, for a blob, that it is an
  entry of that platform's committed manifest. Anything else is 404. So an Android request that stays live
  is unaffected by an iOS rollback, and a rolled-back beta channel stops serving while stable keeps going.
- On the **S3 backend**, `GET .../blobs/{hash}` checks the signature, expiry and the deployment above, and answers **302** with a
  SigV4 presigned `GET` for the object, valid for `DOWNLOAD_URL_TTL` (300 s), and
  `Cache-Control: no-store` (the `_downloadCacheControl` pattern) so no CDN caches a redirect past the
  presigned URL's expiry. The bytes never touch the
  control plane; only a small redirect does. `Range` is the store's (S3 and MinIO support it).
- `manifest_url` is a presigned object URL directly (a single file needs no prefix).

This is the reading of decision 4 that survives the updater's URL rule. It costs one extra round trip per
blob and needs the updater's HTTP client to follow redirects with `Range` kept (reqwest does by default);
**verify this against the promoted updater before turning the feature on**, including that it accepts a
redirect from the control plane's HTTPS URL to the object store's (a downgrade to plain HTTP, or any
HTTPS-only rule in the updater's client, would break it). The test plan has the check. Owner decision
(2026-12-02, on the review): keep the per-blob 302.

### What the S3 client needs

`s3_client.dart` signs requests with SigV4 *headers* only. Add a query-string presigner
(`presignGet(key, ttl, {responseContentType})`) built on the same canonicalisation helpers
(`X-Amz-Algorithm`, `X-Amz-Credential`, `X-Amz-Date`, `X-Amz-Expires`, `X-Amz-SignedHeaders=host`,
`X-Amz-Signature`; payload `UNSIGNED-PAYLOAD`). Presigned URLs must be reachable by a device, but
`S3_ENDPOINT` is usually an internal name (`http://minio:9000`). New config **`S3_PUBLIC_ENDPOINT`**:
the host the presigned URL is signed for and that devices call. Unset on a deployment whose
`S3_ENDPOINT` is already public; **the server cannot tell whether `S3_ENDPOINT` is publicly routable, so it does not guess:** when the S3
backend is selected and `PATCH_ASSET_FLUTTER_REVISIONS` is non-empty (the feature is on),
`S3_PUBLIC_ENDPOINT` is required, and a loopback or single-label host there is refused at startup. A
deployment whose `S3_ENDPOINT` is already public sets it to the same value. With the feature off nothing is
presigned and nothing is required.

The one exception is the built-in default list (below). When `PATCH_ASSET_FLUTTER_REVISIONS` is **unset**
and `S3_PUBLIC_ENDPOINT` is unset or empty, the server still starts, with asset patching off and one
startup warning naming `S3_PUBLIC_ENDPOINT`, so an install that upgrades without touching its config does not
begin failing because of a default it never chose. A value that is set but unusable (a path, loopback, a
single-label host) is refused at startup either way, and so is a missing value when the list is set explicitly.
Removing the variable from a deployment that is running with asset patching on turns it off and withholds its
live asset-bearing patches (below), so remove it only on purpose.

### The filesystem backend (no S3)

Decision: **fall back to the server's own signed path.** On `STORAGE_BACKEND=file` the same
`blob_base_url` route streams the blob from the store with `Range` support (`ArtifactStore.openRead`
already takes `offset` and `length`), and `manifest_url` is the `.../{platform}/manifest.json` route
on the same signed prefix. So the URLs a device sees have the **same shape on both backends**; only
what answers differs. That is also the behaviour the test suite exercises by default. The filesystem
backend is the small-install and CI mode, where proxying a patch of up to 100 MiB (the default cap) is not a load concern, so
decision 4's goal (keep bytes off the control plane) is met where it matters and waived where it
costs more than it saves.

## The supports_assets rule

```
supports_assets(release) =
     PATCH_ASSET_PATCHING != off
  && PATCH_ASSET_FLUTTER_REVISIONS contains release.flutter_revision
```

- `PATCH_ASSET_FLUTTER_REVISIONS`: comma-separated exact `flutter_revision` values (full git SHAs) whose
  engine+updater cell speaks the manifest format. **Unset, it is `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3`
  (cell `314f80c5`), `31f6e6c4a296ff8459ef0256289a37c31870c010` (cell `96785ad1`),
  `273720bac6c184009837cd4376f41b93a76ae7a1` (cell `992d30f0`),
  `0fcf42b4b1d0b2f010ea016365e0d80e1c57845c` (cell `213c9dfe`),
  `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc` (cell `ce959aa4`) and
  `54173d77e989dd09b5164f8393a10b88f7002ee4` (cell `f14e16e4`): on by default for releases built on those revisions, false for every
  other revision.**
  The owner decided this for `928dcecd` on 2026-12-07, after the device runs in
  [`asset-patching-android-314f80c5`](engine/route_b/evidence/asset-patching-android-314f80c5/RESULT.md) and
  [`asset-patching-android-s3-314f80c5`](engine/route_b/evidence/asset-patching-android-s3-314f80c5/RESULT.md),
  for `31f6e6c4` on 2026-12-10, after the OnePlus run in
  [`android-cell-96785ad1`](engine/route_b/evidence/android-cell-96785ad1/RESULT.md) (filesystem backend only),
  `273720ba` follows the same rule on 2026-12-10, after the OnePlus run in
  [`android-cell-992d30f0`](engine/route_b/evidence/android-cell-992d30f0/RESULT.md) (filesystem backend only),
  and so do `0fcf42b4`, after the OnePlus run in
  [`android-cell-213c9dfe`](engine/route_b/evidence/android-cell-213c9dfe/RESULT.md) (filesystem backend only),
  `6dd819cb`, after the OnePlus run in
  [`android-cell-ce959aa4`](engine/route_b/evidence/android-cell-ce959aa4/RESULT.md) (filesystem backend only),
  and `54173d77`, after the OnePlus run in
  [`android-cell-f14e16e4`](engine/route_b/evidence/android-cell-f14e16e4/RESULT.md) (filesystem backend only).
  `654a8fe2` (cell `70f295fa`) is not in the default: its updater reads the wrong assets root.
  **A set value replaces the default entirely**, so `PATCH_ASSET_FLUTTER_REVISIONS=` (empty) turns asset
  patching off, and a list lets you add a revision only by naming the default ones too. The list may hold
  several revisions for one cell. `PATCH_ASSET_PATCHING=off` is a global kill switch that wins over any list.
  To turn it off, set either one; turning it off withholds already-published asset patches (next paragraph).
- Computed at read time, never stored on the release, so enabling a new cell is a config change with no
  migration and no backfill, and disabling it takes effect on the next request.
- The same function is called at **four** places, so a release it did not mark supported cannot get a
  manifest: `_releaseJson` and the create-patch response (what the CLI sees); `uploads` and `commit` (the
  409 or 403 above); and `_patchesCheck` (no `asset_manifest` even if a manifest row exists). The last is
  the load-bearing one: it makes the rule hold for a manifest committed while the list was different.

**Turning support off withholds the patch, not just its manifest.** If an asset-bearing patch is already
  live and its revision leaves the list (or the kill switch is used), serving its code without
  `asset_manifest` would install code that expects changed assets on top of the release's old ones. So
  when `supports_assets` is false for the release, `_patchesCheck` treats every patch with a committed
  manifest as **not offered** (the device is told no update, or is offered the newest earlier patch with no
  manifest, as for a rolled-back patch), and the blob and manifest routes 404. Switching support off is
  therefore equivalent to withholding those patches until it is switched back on or they are rolled
  back; the operator docs say so next to the variable.

Why `flutter_revision` is the right key (evidence read at the base of this branch, closing what an
earlier draft carried as an open point): this fork records `flutter_revision` as the shorebird-flutter
commit read from `bin/internal/flutter.version`. In `compatibility.yaml` that commit is the engine plus a
one-line `engine.version`, so a cell is named inside the commit. Cells map one to one onto revisions (the
"RE-CELLED" entries show one engine under a different revision, never one revision under two cells). A
promotion that bumps the updater pin in DEPS therefore produces a **new** revision, and a release built
before it can never match the new one. The pin is `engine.version`, not "the Flutter tree pins its
engine".

Three caveats, stated rather than hidden:

1. **The gate is advisory, not authoritative.** `flutter_revision` is client-supplied text at release
   create (`_optStringField(body, 'flutter_revision')`); the release's `metadata` carries
   `engineRevision` provenance (`route_b_provenance.dart`), also self-reported. A caller with write access
   to an app can claim a revision it does not run. The damage is bounded to that caller's own app (it can
   already publish any code to it), and the check-time gate still depends on what the release recorded.
   Do not describe `supports_assets` as proof the device can apply a manifest.
2. **Profile and debug engines for some cells come from the stock fallback under the same revision**
   (`STATUS.md`). Asset patching targets release builds only; the CLI patches release artifacts, and the
   spec does not claim anything for debug or profile.
3. **A revision on the list that does not actually carry the updater and engine change** (a typo, or the
   wrong cell) turns the feature on for devices that cannot use it. The list is edited by hand at the
   promotion step; the promotion checklist must include the device run before the edit.

## Promote-before-commit guard

A patch becomes `ready` when its code artifacts verify, which is before its assets commit. A console or
API promote landing between `ready` and the commit would ship code without its assets. Keying a guard on
blob rows is not enough: between `ready` and the first `uploads` call there is no row at all (the CLI
re-extracts, hashes and talks to the network in that gap). So the plan is **declared first**:

1. **Declaration.** The CLI declares its plan **at patch creation**: an optional fork field on the
   create-patch request, `asset_platforms: ["android","ios"]`, the platforms whose plan is non-empty
   (omitted otherwise). The server writes one `patch_asset_plans` row per platform in the same transaction
   that creates the patch, so the patch is never `ready` and undeclared. For a client that does not send
   it (an upstream-style single-platform CLI), the first `uploads` call declares **every platform of the
   patch** that has artifact rows at that moment, conservatively (a platform whose artifact is registered
   later is not declared; the CLI uploads code before assets, so this window is closed in practice); each
   commit clears nothing but satisfies its row. (This field is one more
   optional protocol field, added with the server PR as a small commit on top of #378's shapes.)
2. **Guard.** A platform is *pending* when it has a `patch_asset_plans` row and no
   `patch_asset_manifests` row. Promote is refused (409 `patch_asset_commit_pending`, naming the
   platforms) when any platform the promote targets is pending. A promote with `platforms: [android]` is
   unaffected by a pending iOS, and a promote of all platforms needs all of them committed.
3. **Locking.** `_promotePatch` currently reads `patch.status` and calls `repo.promote` in separate steps,
   so a guard added the same way is check-then-act. The guard is evaluated **inside the promote
   transaction under `SELECT ... FROM patches WHERE id = $1 FOR UPDATE`**, and `uploads` and `commit` take
   the same row lock when they write a plan or a manifest. A commit that wins the lock first is seen by
   promote; one that loses the race finds the platform live and gets
   `patch_asset_commit_platform_live`.
4. **Stranded plans.** A plan whose CLI died before committing leaves the patch not promotable for that
   platform. There is **no expiry**: expiring it would reopen exactly the hole this closes, and the same
   "stranded for good" convention already exists for artifacts (`api.dart`, the `_createPatchArtifact`
   comment). The fix is to publish a new patch. The 409 message says so. Unreferenced blobs of such a patch
   are cleaned by the janitor after `PATCH_ASSET_PENDING_TTL`.

No residual window is claimed: with the declaration at creation and the lock, a platform cannot be live
with a declared-but-uncommitted plan.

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

### Asset contents are not checked

The CLI does not inspect what an asset contains: any changed `flutter_assets` file ships, on the manifest
path and the sidecar path alike, including files that are native code or bytecode (`.so`, `.dex`, an ELF or
Mach-O image). The updater installs them as files under the patch's assets root and the engine reads
them through the asset resolver; neither loads one as code. An app's own code can still load such a file,
and it reaches devices without store review, so whether an app may ship such a file over the air is the app's own call
under its store's rules. Upstream #4639 added a refusal and upstream #4652 removed it; this fork followed
both.

### Behaviour

```
shouldBundleAssets = release.supportsAssets && assetManifest && !assetsOnly
                     && addToPatchNumber == null && AssetExtractor.supportsReleaseType(...)
```

1. Per platform, when `shouldBundleAssets`: set `patcher.bundleAssets` **before** the diff check so
   changed assets stop being a blocker (`allowAssetDiffs = bundleAssets || assetsOnly`).
2. Extract release and patch `flutter_assets` (hardened, [below](#extractor-safety-items)) and plan.
3. Cap check against `release.assetMaxBytes ?? 100 MiB`. Over it: fail with the cap, the attempted bytes and
   the largest entries; `--dry-run` exits 70, and a real run also fails **before** creating a patch.
   Build-history reason `assetLimitExceeded`; metadata `attempted_asset_bytes`.
4. At patch creation send `asset_platforms` (the platforms whose plan is non-empty), which declares the plan
   for the [promote guard](#promote-before-commit-guard). After code artifacts upload and **before** promote: `createPatchAssetUploads` with the union of blobs,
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
| `PATCH_ASSET_MAX_BYTES` | 100 MiB (104857600) | unique blob bytes per patch **per platform**; server config, returned as `Release.asset_max_bytes`; the CLI has no constant of its own except the fallback for a server that does not state one |
| `PATCH_ASSET_MAX_ENTRIES` | 5000 | keys per manifest |
| `PATCH_ASSET_DEVICE_MAX_BYTES` | 4 x `PATCH_ASSET_MAX_BYTES` | sum over entries; the updater writes one file per key |
| `PATCH_ASSET_PENDING_TTL` | 3600 s | the janitor's age for unreferenced blobs (the promote guard has no expiry and the plan is never cleared by time) |
| `PATCH_ASSET_URL_TTL` | 3600 s | the path-signed `blob_base_url` |
| `DOWNLOAD_URL_TTL` | 300 s (existing) | each presigned object URL minted by the blob redirect |
| `MAX_UPLOAD_BYTES` | 512 MiB (existing) | a single blob is also bounded by it; its default is above the asset cap, so only an operator who sets it below `PATCH_ASSET_MAX_BYTES` notices |

**Memory.** Blob uploads and the commit-time hash check stream, so memory per upload does not grow with the
blob. The request body is copied to a scratch file in the staging directory as it arrives (one read chunk in
memory, the declared size enforced mid-stream), joined to the staged blob once the row is re-read, and then
hashed by reading the stored object back as a stream (a file stream on the filesystem backend, a streaming GET
on S3). On S3 the commit is one `PUT` signed with the real payload hash, read from the staged file twice (once to
hash, once to send), so it needs no multipart upload and works on SeaweedFS, MinIO and AWS S3 alike, over HTTP
or HTTPS. Disk is not bounded the same way: on the filesystem backend the commit is a copy, so the staged blob and the
stored object are both on disk until the upload is discarded (about twice the blob, plus the scratch copy of the
chunk being received), so keep the staging directory on the data volume or a volume with comparable free space.
A body that sends nothing for two minutes fails with `408` (`upload_stalled`), and scratch files left by a crash
are removed at the next start once an hour old. A chunk is limited to the bytes left after its offset, and a
write to a blob whose commit is running in the same process is refused with `409`. This is why the server default now equals upstream's CLI default of 100 MiB (#4618); the CLI's
`defaultMaxAssetBytes` is only the fallback for a server that states no cap. The release-artifact and symbol
upload paths use the same streaming commit and verify, but still buffer each chunk body in memory, bounded by
`MAX_UPLOAD_BYTES`.

The CLI also bounds the decompressed `flutter_assets` of each archive, which it holds in memory: 64 times
the cap the server states, or 320 MiB when the server states none. With the server's default of 100 MiB that
ceiling is 6.4 GiB. It is a ceiling, not an allocation (an archive allocates what it holds), and the CLI is
version-pinned, so it is not changed here. The ceiling covers the whole bundle, not
only the changed assets, and extraction runs before the cap checks, so a bundle over the ceiling fails
extraction even when little changed. With no stated cap that is below the 400 MiB device cap (the 100 MiB
fallback times 4), so a change set of 320 to 400 MiB made of duplicated blobs fails extraction rather than
the device cap.

The cap is **per platform manifest**, not per patch summed across platforms: each platform's device
downloads only its own manifest, and a shared blob counts once in each. (Upstream's cap "per patch" is the
same number for a one-platform patch.) Owner decision (2026-12-02, on the review): keep it per
platform manifest.

**Divergence from upstream, named.** Upstream's `uploads` enforces `patch_asset_limit_exceeded` on the
total declared bytes **per request**. This server does not: the CLI sends the **union** of every
platform's blobs, which can exceed the per-platform cap while each manifest fits. Instead the server
enforces (a) each blob's size against the cap (a blob over it fails alone with 413
`patch_asset_limit_exceeded`), (b) the per-platform sum at `commit`, and (c) a **patch total** so storage
is not unbounded: the cumulative unique declared bytes of a patch across all its `uploads` calls may not
exceed (platforms of the patch) x `PATCH_ASSET_MAX_BYTES`, also 413 `patch_asset_limit_exceeded`. A
client keyed on upstream's per-request total sees a looser limit here, never a tighter one. Exceeding `PATCH_ASSET_DEVICE_MAX_BYTES` or `PATCH_ASSET_MAX_ENTRIES` is a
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
3. **Server** (#383, done): migration 26, routes, presigner, supports_assets, guard, limits, tests, API_REFERENCE.
   `PATCH_ASSET_FLUTTER_REVISIONS` empty: every route that depends on support answers 409/absent.
4. **CLI** (#382, done): per-platform wiring and the six safety items, behind `release.supportsAssets`.
5. **#4572 Linux rollback e2e** (#375, done; a baseline, not proof of asset patching).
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
(`:`, NUL, case-fold, poison, entry count); the promote guard (a plan declared at creation blocks promote between `ready` and the first
`uploads`; unblocks after commit; a promote of one platform ignores another's pending plan; the
`FOR UPDATE` race between promote and commit; no expiry); a 0-byte blob uploads and commits on both
backends (the total-0 query completes); managed-release signing (the stored and returned signature
verifies; `signing_error` 424 and `signing_unavailable` 503), customer-signed storage (not verification); commit after
live per platform; `{hash}` and `{platform}` validation, domain separation (a `/download` signature
is refused on `/patch-assets`), the platform binding of the manifest signature, `Cache-Control: no-store`
on the 302, the platform+channel binding and the per-request deployment re-check (a rolled-back channel or platform stops serving while another keeps serving; support turned off withholds a committed-manifest patch), the signature masked in audit and access logs; the patch-total cap across several `uploads`
calls; the upload-side error codes; path-signature expiry and tampering; S3 302 target is a valid SigV4
presigned URL for the public endpoint (signature recomputed in the test); filesystem backend serves ranges;
deletion sweeps blobs and manifests; a patch rolled back is not served.

Protocol and client (#378): the shapes, `platform` sent and omitted.

CLI: extractor items 1-4 (a zip bomb, an APK release, a duplicate entry, `a:b.png`, `A.png`/`a.png`),
item 6 numbers, flag matrix (`--assets-only`, `--assets`, `--no-asset-manifest`, `--add-to-patch-number`),
per-platform commit calls and the omitted `platform` on a one-platform patch, dry-run exit 70 over the
cap, the cap read from `Release.asset_max_bytes`, signing the manifest hash.

Device (at the promotion only): the e2e list under [What changes](#what-changes-at-the-engine-promotion).

## Open points

- Whether the promoted updater follows the blob redirect with `Range` kept, over HTTPS to the object
  store's host (the test plan has the check). Decided to keep the per-blob 302 regardless of the answer;
  a failing check changes the fallback (the control plane streams blobs, as on the filesystem backend),
  not the format.
