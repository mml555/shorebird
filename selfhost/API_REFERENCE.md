<!-- cspell:words spki rsassa -->

# API reference

Every HTTP endpoint the server exposes. Grouped by consumer: the **CLI wire
contract** (what `shorebird` calls), the **device** endpoints (what the on-device
updater calls), **admin & team** management, **analytics**, **auth/OAuth**, and
**operational** endpoints.

Base path for the versioned API is `/api/v1`. All requests and responses are JSON
(`snake_case`) unless noted (artifact upload is `multipart/form-data`; downloads
are raw bytes).

## Conventions

**Auth.** Most endpoints require a bearer token:
```
Authorization: Bearer <token>
```
where `<token>` is either an **API key** (`sb_api_…`, bootstrap or per-user) or a
**session JWT** from `shorebird login`. Public endpoints (no auth): `/healthz`,
`/readyz`, `/console`, `/admin/ui`, `/download/*` (signed), `/login`, `/token`,
`/oauth/callback`, `/api/logout`, `/.well-known/jwks.json`, `/patches/check`,
`/patches/assets`, `/crashes`, `/patches/crashes`, `/patches/events`, `/metrics`, `GET /`, and
`/diagnostics/speedtest`.

> `/diagnostics/speedtest`, `/metrics` and `GET /` added to this list 2026-08-13.
> The speedtest is unauthenticated on **both** verbs — `GET` streams up to
> 16,000,000 zero bytes (`?size=` clamped) and any other verb drains and discards
> an upload, returning `204`. It is separately rate-limited (`speed:<ip>`, 6/min)
> precisely because it is public and moves 16 MB a call. Omitting a public
> bandwidth endpoint from the public list is the kind of gap an operator writing
> firewall or WAF rules from this document would inherit.

**Errors.** Non-2xx JSON responses are `{"code": "...", "message": "..."}` — exactly
two keys. Common statuses: `400` bad request, `403` **all auth failures**, `404` not
found, `409` state-machine violation (e.g. finalize before verified, promote a
non-ready patch).

> Corrected 2026-08-13. This block listed `401` for "missing/invalid auth" and an
> optional `details` key; the API emits neither. A missing bearer and an invalid
> credential both return **`403 {"code":"forbidden"}`** — the single
> `HttpStatus.unauthorized` in the server is the HTML login form re-render, not a
> JSON API response — and `_err` builds a two-key body with no `details`. A client
> written from the old text would branch on a 401 that never arrives and treat a
> genuine auth failure as an authorization bug.

**Auth context.** An API key resolves to a user; the bootstrap key maps to user 1
(owner of the default org). App-scoped requests require the user to own the app's
org or be a collaborator (else `403`).

---

## CLI wire contract (`/api/v1`)

These are exactly what the pinned Shorebird CLI calls for `init` / `release` /
`patch`.

### Organizations & user

| Method | Path | Body | Response |
|---|---|---|---|
| GET | `/organizations` | — | `{"organizations":[{"organization":{"id","name","organization_type"},"role"}]}` (corrected 2026-08-13 — this row said `org_type`; the server emits `organization_type`, `api.dart:1069`) |
| GET | `/users/me` | — | `PrivateUser` `{id,email,jwt_issuer,…}` (404 → treated as null by CLI) |
| POST | `/users` | `{"display_name"?}` | `PrivateUser` — **added 2026-08-13, was undocumented** in a table introduced as "every HTTP endpoint the server exposes". Authenticated; the CLI calls it to create/rename the account behind a session JWT. It upserts on the **authenticated caller's email**, never on anything in the body |

### Apps

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/apps` | `{"organization_id":1,"display_name":"My App"}` | `{"id":"<uuid>","display_name":"My App"}` |
| GET | `/apps?includeArchived=` | — | `{"apps":[AppMetadata]}` — each `{"app_id","organization_id","display_name","latest_release_version","latest_patch_number","created_at","updated_at","archived_at"?,"platforms":[…]}`. Archived apps are left out unless `includeArchived=true` (what `shorebird apps list --include-archived` sends; `include_archived=true` is accepted too); `archived_at` is present only on an archived app. `GET /apps/{appId}` answers for an archived app |
| GET | `/apps/{appId}` | — | one `AppMetadata` (upstream 1.6.138 `getApp`). **404, never 403**, for an app that does not exist and for one the caller cannot see, with the same body, so app ids cannot be probed. `patch_signing_required` is an enterprise policy with no counterpart here and is omitted |
| GET | `/apps/{appId}/signing-key` | — | `{"signing_key":{"id","public_key_pem"}}` — the **organization's** managed patch-signing key (RSA 2048, SPKI PEM), created on first fetch. Public half only. 404 for an app the caller cannot see. See **Managed patch signing** |
| PATCH | `/apps/{appId}` | `{"name"}` | 204 (app admin) |
| POST | `/apps/{appId}/archive` | — | 204 (app admin; 403 otherwise). Upstream 1.6.149's `shorebird apps archive`. The app keeps its releases, patches and artifacts but serves no patch (`patches/check` answers "no patch" and reverts nothing, so a device keeps the patch it has) and refuses `POST /releases` and `POST /patches` with **409** until unarchived. Archiving an archived app is a 204 and keeps its first `archived_at`. Audited as `app.archive`. Needs schema migration 23 |
| POST | `/apps/{appId}/unarchive` | — | 204 (app admin), idempotent as `archive` is. Audited as `app.unarchive` |

### Releases

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/apps/{appId}/releases` | `{"version":"1.0.0+1","flutter_revision":"…","flutter_version"?,"display_name"?,"notes"?}` | `{"release":{"id","app_id","version","flutter_revision","flutter_version","display_name","platforms","platform_statuses","created_at","updated_at","notes","metadata"}}`. **`platforms`** (upstream 1.6.138, cast as a non-null map by `Release.fromJson`): `{"<platform>":{"status":"draft|active","signing_mode"?:"managed|customer|unsigned"}}`. `signing_mode` is present only for a platform whose release artifacts reported `signing`. `platform_statuses` (`{"<platform>":"<status>"}`) is the deprecated form, still sent for older CLIs. `flutter_revision_issue` is never sent (no data source; nullable upstream) — corrected 2026-08-13: this row said `"status"`, and `_releaseJson` (`api.dart:2834-2849`) emits **no `status` key at all**. Per-platform state is `platform_statuses`, which the pinned CLI casts **unguarded** (`shorebird_code_push_protocol/.../release.dart`), so omitting it is a client crash, not a missing field. (`status` *is* a valid request field on `PATCH` below — different row) |
| GET | `/apps/{appId}/releases` | — | `{"releases":[Release]}` |
| DELETE | `/apps/{appId}/releases/{releaseId}` | — | 204 · deletes the release, all platforms' artifacts and every patch of it (rows and stored objects). **409** while a patch of it is live on a channel, or was rolled back or withdrawn less than 7 days ago (`releaseDeleteGrace`; the message gives the time it becomes deletable), unless `?force=true` (console or API; the CLI sends none). App admin. Audited `release.delete` |
| PATCH | `/apps/{appId}/releases/{releaseId}` | `{"status"?:"active","platform"?:"android","metadata"?,"notes"?}` | 204 · **409** if set `active` before all artifacts verified (fail-closed finalize) |

### Release artifacts

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/apps/{appId}/releases/{releaseId}/artifacts` | multipart: `arch,platform,hash,filename,size,can_sideload?,podfile_lock_hash?,signing?` (`signing` is ONE JSON-encoded field, `{"mode":"managed","key_id":1}`; `key_id` only for `managed`, and must be a key of the app's org, else 400) | `{…,"url":"…/api/v1/uploads/<token>","upload_method":"multipart"}` |
| GET | `/apps/{appId}/releases/{releaseId}/artifacts?arch=&platform=` | — | `{"artifacts":[{arch,platform,hash,size,url,…,"signing"?:{"mode","key_id"?,"public_key_pem"?}}]}` — `signing` for `managed` carries the key id and public key; `customer`/`unsigned` carry the mode only; absent for artifacts registered without it |
| DELETE | `/apps/{appId}/releases/{releaseId}/artifacts?platform=` | — | 204 · removes one platform (its artifacts and status) from the release, leaving the rest. `platform` required (400). App admin |

Register returns an upload `url` + `upload_method`. The bytes are then uploaded
(see **Uploads**). The server verifies `sha256(bytes) == hash` and `size`; a
mismatch fails the artifact (`400` on upload) and the release cannot finalize.

### Debug symbols

This fork's CLI uploads an SBSY symbol file after a release or patch is published, best-effort, when the app's metadata says `crash_reporting_enabled`. This server always says so: there is no per-app off switch. A failed upload never fails the release or patch (the CLI swallows any error, including one from extraction), and does not change their state.

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/apps/{appId}/releases/{releaseId}/symbols` | `{"platform":"android\|ios\|linux\|macos\|windows","arch","format":"sbsymbols","compression":"gzip\|zstd","size"}` | `{"url":"…/api/v1/symbol-uploads/<token>","upload_method"}` · **400** on an unknown platform, format or compression, or a non-positive `size` · **413** over `MAX_SYMBOLS_BYTES` (default 256 MiB) · **404** for a release of another app. A second registration of the same platform, arch and format replaces the first only once the new file is verified; until then the old one stays, and its object is deleted at the swap. An earlier unfinished registration of the same target is dropped. Audited `release.symbols.create` |
| POST | `/apps/{appId}/patches/{patchId}/symbols` | the same | the same · Audited `patch.symbols.create` |

`PUT /symbol-uploads/{token}` is a PUT whatever `UPLOAD_METHOD` is (that setting only picks `/uploads/{token}`'s method for artifacts). The body is capped at the registered `size`: more is a **413**. Replaced or deleted during upload, or beaten by another upload of the same target, is a **409** and the stored object is removed. Not yet handled: pending rows and staged `.partial` bytes of abandoned uploads are not reaped, and tokens do not expire.

Symbols are kept in the artifact store (S3 or the data directory) under `symbols/<release or patch>/<id>/<token>`, with a row in `symbols` (migration 24). There is no read route: neither the pinned CLI nor the console downloads them. Deleting a release removes its and its patches' symbols; deleting one platform from a release removes that release's symbols for it. Upstream keeps them 90 days; this server keeps them until the release is deleted, so retention is an operator decision (an S3 lifecycle rule on the `symbols/` prefix does it).

### Patches

| Method | Path | Body | Response |
|---|---|---|---|
| POST | `/apps/{appId}/patches` | `{"release_id":1,"metadata":{},"notes"?}` | `{"id","number","notes"}` |
| POST | `/apps/{appId}/patches/{patchId}/artifacts` (1.6.144: on a live `windows` patch it adds another architecture, `--add-to-patch`, and keeps the patch `ready`; any other promoted patch is a 409) | multipart: `arch,platform,hash,size,hash_signature?,podfile_lock_hash?` | `{…,"url","upload_method"}` · **400** if the release's build on `platform` is `managed` and the request carries `hash_signature`, or is `customer` and it does not (see **Managed patch signing**) |
| POST | `/apps/{appId}/patches/{patchId}/assets/uploads` | `{"blobs":[{"hash":"<sha256 hex>","size":n}]}` | `{"uploads":[{"hash","url":"…/api/v1/uploads/<token>","upload_method":"resumable"}]}` · asset patching (`selfhost/ASSET_PATCHING.md`). One resumable session per blob, `PUT` with `Content-Range` (a 0-byte blob is completed by `bytes */0`); the bytes are verified against the declared hash. The first call declares every platform of the patch as awaiting a manifest, so `promote` is refused (**409** `patch_asset_commit_pending`) until each commits. **403** `patch_asset_uploads_not_enabled`, **409** `patch_asset_uploads_unsupported_flutter_revision`, **413** `patch_asset_limit_exceeded`, **400** `patch_asset_uploads_malformed_request_body`. Audited `patch_asset.uploads` |
| POST | `/apps/{appId}/patches/{patchId}/assets/commit` | `{"assets":{"<key>":{"hash","size","encoding":"whole"}},"platform"?,"hash_signature"?}` | `{"hash","hash_signature"?,"asset_bytes","platform"}` · the server stores its own canonical manifest, not the request. Idempotent for the same manifest; **409** `patch_asset_commit_already_committed` for another, `patch_asset_commit_platform_live` once the platform is served, `patch_asset_blob_missing`; **400** `patch_asset_manifest_invalid`, `patch_asset_blob_size_mismatch`, `patch_asset_commit_platform_required`/`_unknown`; **413** `patch_asset_entries_exceeded`, `patch_asset_limit_exceeded`, `patch_asset_device_bytes_exceeded`. A `managed` release is signed by the server (**400** if a `hash_signature` is sent, **503** without `PATCH_SIGNING_KEY_SECRET`, **424** if signing fails); a `customer` release must send `hash_signature` (**400** `patch_signature_missing`), which is stored, not verified. Audited `patch_asset.commit` |
| POST | `/apps/{appId}/patches/promote` | `{"patch_id":1,"channel_id":1,"rollout_percentage"?:0.01-100,"platforms"?:["android"]}` | 204 · **400** if `rollout_percentage` is not a multiple of 0.01 from 0.01 to 100 · **409** if the patch isn't `ready`. Omitted: every device. **400** for a bad `platforms`. With `platforms`, promoting a platform the patch was rolled back for on that channel makes it live again (its rolled-back state is cleared on that channel only), unless another channel (deleted ones too) has the patch rolled back for one of those platforms (**409** naming each channel and platforms, also for a promote without `platforms` to a channel the patch is not live on; a promote revives only platforms rolled back on the target channel itself, never one rolled back on another channel; a rollback of one platform of a patch live on several channels rolls it back on all of them and blocks the same way, and a whole-patch rollback makes the patch impossible to promote anywhere, so publish a new one; `/patches/assets` withholds a patch's assets wherever any channel has it rolled back); without `platforms` nothing rolled back is revived, as before. Upstream 1.6.140's `--rollout` and `patches promote --rollout`. 1.6.144's `--rollout-steps` sends `rollout_steps`, `rollout_pause_weekends?`, `rollout_timezone?` instead of a percentage (**400** if both; at least 2 steps, at most 10, strictly increasing, last 100 without `duration_minutes`; see the PUT row) `rollout` (a whole percent, 0-100) is this server's older spelling and is still accepted; `rollout_percentage` wins if both are sent |
| PUT | `/apps/{appId}/releases/{releaseId}/patches/{patchId}/rollout` | `{"rollout_percentage":0.01-100,"platforms"?:["android"]}` | 204 · **400** unknown platform or one the patch lacks · **409** a named platform has no live row on the channel · **400** bad percentage · **404** patch not on that release and app · **409** if the patch is on no channel or the percentage is lower than the current one, including one raised past it by a concurrent request (the write is conditional). The same percentage again is a 204 and changes nothing. Upstream 1.6.140's `shorebird patches rollout`. Instead of `rollout_percentage` it takes `rollout_steps` (1.6.144, a timed rollout from the first step now; the current step is computed from the clock on every read, nothing runs in the background), **409** if the first step is lower than the rollout in force. The current percentage on a timed rollout holds it there and ends the schedule Audited as `patch.rollout` |
| POST | `/apps/{appId}/runs` | `{"run_id","command":"release\|patch","platform","outcome":"succeeded\|failed","reason"?,"release_id"?,"patch_id"?,"started_at","duration_ms","dry_run","metadata"?,"build_flags"?,"artifacts"?,"share_debug_info"?}` | **201** `{"id"}` · **400** on a malformed record or an id of another app. Upstream 1.6.140's build history: the CLI sends one record per platform when a run ends. A record repeated (same `run_id` and platform) is kept once and answers the first id. `artifacts` and `share_debug_info` are accepted and ignored; see below |
| GET | `/apps/{appId}/runs?limit=` | — | `{"runs":[…]}`, newest first (default 50, `limit` 1 to 200 else 400), without `metadata` and `build_flags`. `BUILD_RUN_RETENTION_DAYS` (default 0, keep forever) drops rows older than that. `POST` is audited as `build_run.record`. Not an upstream route: it is how an operator reads the history, which upstream shows in its Enterprise console |
| PATCH | `/apps/{appId}/runs/{runId}` | `{"release_id"}` | 204 · links a recorded `release` run to the release it made (upstream #4582, `shorebird release` sends it after publishing). The run must be this app's, `command` `release`, `outcome` `succeeded` and not a dry run, else **409** `build_run_not_linkable`; the release must be this app's (**404** `build_run_release_not_found`) and have the run's platform (**409** `build_run_platform_mismatch`); a run that already names another release is **409** `build_run_already_linked`, and the same release again is a 204 that changes nothing. **404** `build_run_not_found`; **400** `build_run_malformed_request_body`. Audited as `build_run.link`. No migration: it sets `build_runs.release_id` |

> **Rollout resolution and bucketing.** A rollout is stored in hundredths of a percent (`channel_patches.rollout_bps`, migration 19; `rollout` keeps the whole percent beside it). A device with `client_id` has a bucket from 0 to 9999, `sha256("app:channel_id:patch_id:client_id")` read as a number mod 10000, and is offered the patch when its bucket is below the rollout in hundredths of a percent. Raising a rollout therefore never takes the patch from a device that had it; a patch promoted again gets a new bucket space, as before. `patches/check` fails closed for a partial rollout when the request has no `client_id` (engines before Flutter 3.35.7), as the CLI's note says. Upstream's own bucketing is not public; this one is the server's own.

> **Build history and `--share-debug-info`.** The history is stored for every app (upstream gates it to Enterprise). A patch run's debug bundle is shared with Shorebird the company, so its support can read it; a self-hosted server has no one to share it with. `POST /runs` therefore never answers `artifact_uploads`, which the CLI reads as "nothing accepted": the run is unaffected, and a person who passed `--share-debug-info` sees "No debugging information was shared". The bundle stays in `build/patch-debug.zip` locally.

> Promote supersedes only active patches of the **same release** on the channel (and only those whose platforms the new patch covers). A channel can carry several live releases; each keeps its own active patch, and `/patches/check` answers from the device's release. Before this fix a promote also withdrew other releases' patches; those rows (withdrawn, not rolled back) are indistinguishable from deliberate withdrawals and were not migrated. To serve such a patch again, promote it, but only if it was not rolled back (`is_rolled_back` in the release's patch list): promoting a rolled-back patch leaves it active and also in `rolled_back_patch_numbers`.

> `rollout` (optional, default `100`) added to this row 2026-08-13 — it was undocumented, and it is the only non-admin way to promote straight into a partial rollout (`_promotePatch`). PARITY.md §6 already counts it as part of the built rollout surface.
| PATCH | `/apps/{appId}/patches/{patchId}` | `{"notes"?}` | `{"id","number","notes"}` |

> **Upstream main fields after v1.6.149 (link fields ignored, `platforms` implemented).** Upstream main after the v1.6.149 tag (protocol sync #4409, then #4484, #4485 and #4487; unreleased, so no released CLI sends these) adds `platform`, `link_key`, `git_sha` and `git_dirty` to the create-patch body, and `platforms` to the bodies of `rollback`, `rollforward`, `PUT .../rollout` and `promote`. This server reads `platforms` on `rollback`, `PUT .../rollout` and `promote` (below) and none of the others: unknown fields are never rejected. The fork keeps its single multi-platform patch per publish and does not take upstream's cross-platform linking (#4484, `link_key`, `--patch-key`); its create-patch response carries no `created` or `link`. `rollforward` is a 501 whatever it is sent. The server never emits `patch_platforms_differ` (409), and the vendored `openapi.yaml` documents that and the `created`/`link` answers, which this server never produces.
> **`platforms` (rollback, rollout, promote).** A list of platform names (`android`, `ios`, ...). Omitted or empty means every platform the patch carries, which is the behavior before it existed. A non-list, an unknown name, or a platform the patch has no artifact for is a **400**. Per-platform state lives in `channel_patches.platforms` (migration 25; NULL means every platform the patch carries); a row serving more than the targeted platforms is split. Rolling back one platform leaves the others live; the patch is `is_rolled_back` only when every platform it carries is. The rollback response and the release patch list add `rolled_back_platforms` (present only when non-empty; a fork extension the CLI does not read, so `patches list` and `patches info` do not show a partial rollback). Rollout checks every target's floor before changing any (409, nothing written). Promote with `platforms` promotes only those platforms; a promote without it raises a live patch as before. The update check and the assets route serve a device only the rows and patches live for its own platform. `deployments` entries carry a `platforms` key only for a row that serves a subset.

### Release & patch notes

Freeform operator notes (max 4096 chars) on a release or a patch — "why did this
ship". `shorebird releases info` and `shorebird patches info` already print the
field, and the console's patch cards show and edit it.

Write semantics are shared by both endpoints, and match the `notes` contract the
CLI's own `UpdateReleaseRequest` documents:

| `notes` value | Effect |
|---|---|
| absent, or `null` | left unchanged — the CLI sends `notes: null` on every mid-release status update, so this must not clear |
| `""` | cleared (reads back as `null`) |
| non-empty string | stored |
| over 4096 chars | `400`, nothing written |

`PATCH /apps/{appId}/patches/{patchId}` has no upstream counterpart: upstream's
`Patch` DTO carries `notes` but exposes no way to set it.

### Patch payload: `channel` vs `deployments`

`GET /apps/{appId}/releases/{releaseId}/patches` returns both:

- **`rollout_percentage`** — the share of `channel`'s devices the patch is offered to, as a number (`12.5`); absent when `channel` is `null`.
- **`channel`** — the single track the CLI displays (`patches list` prints it,
  `patches info` shows it as `Track:`). It is the newest deployment that is
  still `active` and not rolled back, or `null` once every promotion has been
  withdrawn or reverted.
- **`deployments`** — the full per-channel picture (`channel`, `status`,
  `rollout`, `rollout_percentage`, `rolled_back`), newest first. `rollout` is a whole number for a whole percentage and a decimal otherwise. Authoritative; a patch can be live on
  several tracks at once, which `channel` cannot express.

Each entry in `artifacts` carries `id`, `patch_id`, `arch`, `platform`, `hash`,
`size`, and `created_at`. All seven are required by the CLI's
`PatchArtifact.fromJson`, which casts `created_at` unguarded — omitting it makes
every patch with artifacts unparseable.

### Build provenance (`metadata`)

The CLI attaches a `metadata` object to every release status update
(`UpdateReleaseMetadata`) and to patch creation (`CreatePatchMetadata`) —
Shorebird and Flutter versions, OS and Xcode versions, which flags were used,
and `BuildTraceSummary` timings. It is stored per release and per patch, and
returned on `GET /apps/{appId}/releases` and
`GET /apps/{appId}/releases/{releaseId}/patches` as a `metadata` object (null if
never sent). The console shows it under **Build provenance** on release rows and
patch cards.

- The pinned CLI ignores the extra response key — its DTOs parse field by field.
- **Recorded even when the request fails.** Unlike `notes`, metadata is written
  before the release status gate, so provenance survives a `409` from activating
  before all artifacts verified — the case where knowing what built the release
  matters most.
- **Never fatal.** The shape is upstream's to change, so a `metadata` that isn't
  a JSON object is ignored rather than rejected, and a blob over 64 KiB is
  dropped with a warning. A release is never failed over its diagnostics.

Two related upstream requests need CLI-side changes before they're fully
covered, because the fields aren't in the blob yet: recording the git commit a
release was built from (#3443) and the `--dart-define` values set at release
time so a patch can warn when they changed (#3700). This is the storage and
display half.

**Partly overtaken on the fork side, and worth knowing before anyone implements
#3700 here.** A Route B release already records its effective define set — but in
the SHIPPED SUPPLEMENT (`route_b.json`'s `buildConfig`), not in this blob, so the
server still cannot answer "what defines built this release" and the statement
above remains true of the API. What exists CLI-side:

* `effectiveDefines` — the user's `--dart-define` and `--dart-define-from-file`
  values, canonicalized. **This is what compatibility is decided on**, and a patch
  is refused before compiling when it disagrees.
* `injectedDefines` — the six Flutter injects into every build
  (`FLUTTER_VERSION` and siblings). **Deliberately outside the fingerprint** and
  used only to compile a patch's replacement in the same `-D` environment. See
  `PARITY.md` §4 `G4.1c`.

So #3700's "warn when they changed" is already a *refusal* on this fork, and
anyone adding the server-side field should mirror that split rather than
flattening both maps into one — they answer different questions. The same gap
`R8` recorded for the engine/cell field applies: the authoritative record lives
in the on-device artifact rather than on the server.

A patch's `hash` is the **inflated-output** hash (the reconstructed `libapp.so`),
while the uploaded bytes are a binary diff — so the server verifies only the
patch's `size`; the device verifies the hash after inflating.

### Channels

| Method | Path | Body | Response |
|---|---|---|---|
| GET | `/apps/{appId}/channels` | — | `[{"id","app_id","name"}]` (bare array) |
| POST | `/apps/{appId}/channels` | `{"channel":"stable"}` | `{"id","app_id","name"}` |

### Metrics (per-patch, event-derived)

| Method | Path | Response |
|---|---|---|
| GET | `/apps/{appId}/metrics` | `{"patches":[{"patch_number","downloads","installs","install_failures","update_failures","unique_clients"}]}` — plus **top-level** `total_events`, `unique_clients` and an `events_by_type` map, which the handler spreads alongside `patches` (`return _json({...app, 'patches': patches})`). Noted 2026-08-13; `unique_clients` appears at both levels with different meanings — per-app at the top, per-patch inside. |

### Crashes (read, with symbolication)

`GET /api/v1/apps/{appId}/crashes`
Optional: `release_version`, `patch_number`, `limit` (default 100),
`symbolicate=true`.

Returns `{ "crashes": [ { id, client_id, release_version, patch_number, platform,
arch, kind, message, stack, frames, dedup_hash, signal, exception_class_id, ts,
received_at } ] }`. `frames`, `dedup_hash`, `signal` and `exception_class_id` are
set only on reports from the on-device updater (`POST /patches/crashes` below) and
are `null` on the others; `kind`, `message`, `stack` and `client_id` are the reverse.

With `symbolicate=true`, each entry gains **`stack_symbolicated`** — the trace
resolved against the debug symbols retained for that patch (`arch: symbols`,
uploaded when the patch was built with `--split-debug-info`). `null` is a normal
outcome: a crash on an unpatched release has no retained symbols, and symbols may
be uploaded after a crash arrives. The raw `stack` is always present alongside.

Notable choices:

- **Opt-in**, because resolving costs a fetch, unzip and DWARF parse per distinct
  patch in the page. Off by default the response is unchanged for existing callers.
- **Read-time, never ingest-time.** Ingest must stay unfailable, and symbols
  routinely arrive *after* a crash, so resolving at ingest would permanently miss.
- **Pure Dart** (`package:native_stack_traces`, the same one `flutter symbolize`
  uses), which reads both the ELF form (Android) and the Mach-O form (Apple). One
  implementation covers every platform with no native toolchain in the image —
  `llvm-symbolizer` and `atos` would only matter for native C/Objective-C frames,
  which a Dart crash handler does not produce.

### Uploads

| Method | Path | Body | Notes |
|---|---|---|---|
| POST | `/uploads/{token}` | multipart, file field `file` | multipart upload (default) |
| PUT | `/symbol-uploads/{token}` | chunk bytes + `Content-Range` (`bytes a-b/TOTAL`; `TOTAL` must equal the registered `size`, else 400) | the session a symbols registration opened (see **Debug symbols**): `308` + `Range` while incomplete, `200` once every byte is stored (a repeat after that is `200` too). Access to the app, as for `/uploads`. Audited `symbols.upload` |
| PUT | `/uploads/{token}` | chunk bytes + `Content-Range` | GCS-style resumable (`308` + `Range` while incomplete, `2xx` on completion). Enable with `UPLOAD_METHOD=resumable`. |

### Diagnostics (CLI `doctor`)

| Method | Path | Response |
|---|---|---|
| GET | `/diagnostics/gcp_upload` | `{"upload_url": "…/diagnostics/speedtest"}` |
| GET | `/diagnostics/gcp_download` | `{"download_url": "…/diagnostics/speedtest?size=…"}` |

---

## Device endpoints (on-device updater)

The updater reads `base_url` from the bundled `shorebird.yaml` and calls these —
**no auth** (the app id + signed download URLs are the trust boundary).

### Patch check

`POST /api/v1/patches/check`
```json
{ "app_id":"<uuid>", "release_version":"1.0.0+1", "platform":"android",
  "arch":"aarch64", "channel":"stable", "client_id":"<uuid>",
  "current_patch_number": 1,
  "supported_patch_kinds": ["code","assets"] }
```

> `current_patch_number` is what the pinned updater actually sends, and it is
> **omitted entirely on a fresh install** rather than sent as `0` (corrected
> 2026-08-13 — this block documented only `patch_number: 0`). `patch_number` is
> the LEGACY spelling and is still accepted: the server reads
> `current_patch_number ?? patch_number ?? 0`. Documenting only the legacy name
> left `API_REFERENCE.md` and `UPDATER_CONTRACT.md` §2 describing two different
> request shapes for the same endpoint.

Response:
```json
{ "patch_available": true,
  "patch": { "number": 1, "download_url": "…/download/<token>?exp=&sig=",
             "hash": "<sha256>", "hash_signature": "<base64>|null",
             "kind": "code" },
  "rolled_back_patch_numbers": [] }
```
A patch is offered only if its artifact is verified, the patch is `ready` (not
invalidated), an **active** channel-patch makes this `client_id` eligible under
the current rollout, and its number exceeds the client's. A rolled-back patch's
number appears in `rolled_back_patch_numbers` (installed devices revert), and the
prior patch is offered in its place (see Rollout & rollback).

**`kind`** (always present) is `code` for the usual patch, or `assets` for a
patch whose payload is assets and nothing else — the shape that lets the
engine's asset overlay ship where code cannot, because there is nothing to link
or interpret.

**`supported_patch_kinds`** (optional, defaults to code-only) is a *capability
gate, not a hint*. An assets-only patch is offered **only** to a client that
lists `assets`. A stock updater handed one would try to inflate an asset archive
as a binary diff against the release snapshot, fail, and tombstone the patch as
permanently bad for that release — so silence must mean "code only". A
wrong-typed value is read as no support, failing closed like every other field
on this endpoint.

Where a patch carries both a code artifact and an asset bundle, `kind` is
`code`: the bundle rides alongside and is fetched separately via
`/patches/assets`.

### Events

`POST /api/v1/patches/events`
```json
{ "event": { "app_id":"…","client_id":"…","type":"__patch_install__",
  "patch_number":1,"platform":"android","arch":"aarch64",
  "release_version":"1.0.0+1","timestamp":1785000000,"message":null } }
```
Returns `204`, or `422` if the event cannot be stored even verbatim (a
permanent refusal; do not retry). Idempotent (deduped by `client_id|app_id|release_version|
patch_number|type|timestamp`). Known types: `__patch_download__`,
`__patch_install__`, plus `__patch_install_failure__` / `__patch_update_failure__`.

**Updated 2026-08-20/23 — a fifth type and a seventh dedupe field.**

* `__patch_boot_lifecycle__` — NON-TERMINAL boot-lifecycle telemetry. Carries five
  optional fields the server columnises: `outcome` (`ambiguous_boot_retry` |
  `recovered_after_ambiguity` | `retired_after_ambiguity`),
  `ambiguous_attempt_count`, `boot_failure_threshold`, `boot_started_at`,
  `updater_revision`. All are absent from every other type, and a deployment that
  never receives one is unaffected.
* **The dedupe key appends `outcome` when it is present**, making it seven fields for
  lifecycle events and leaving all four older types byte-identical. Required for
  correctness, not tidiness: a retry and the recovery from that same launch can land
  in the same timestamp-second, and the six-field key discarded the recovery as a
  duplicate.
* These rows feed `Repository.bootLifecycleMetrics()`, which has **no HTTP endpoint
  today** — it is queried directly. Eligibility is keyed to `updater_revision`
  (`NULL` is ineligible), and the behaviour is frozen while data is collected:
  `selfhost/MEASUREMENT_MODE.md`.

### Patch asset bundle

`POST /api/v1/patches/assets`
```json
{ "app_id":"<uuid>", "release_version":"1.0.0+1", "platform":"android",
  "patch_number": 1 }
```
Response:
```json
{ "assets_available": true,
  "assets": { "url": "…/download/<token>?exp=&sig=", "hash": "<sha256>",
              "size": 114524 } }
```
Serves the `flutter_assets` overlay attached to a patch, so a patch can change
assets and not only Dart code. The bundle is an ordinary patch artifact tagged
`arch: assets` (see [`PLATFORM_MATRIX.md`](PLATFORM_MATRIX.md)); no schema or
protocol change was needed because `arch` is free-form end to end.

The **native updater never sees this** — it downloads exactly one artifact and
applies it as a binary diff. App-side Dart fetches the bundle instead
([`code_push_runtime`](../packages/code_push_runtime)), which is what keeps the
feature off the engine-build critical path and therefore working on iOS.

Malformed or unknown input answers `{"assets_available": false, "assets": null}`
rather than erroring: this is polled on launch by app code, and a hard failure
would be a needless crash path for a purely additive feature. A **rolled-back**
patch stops serving its assets, or an app that had reverted would keep using the
newer bundle against older code.

### Crash reports

`POST /api/v1/crashes`
```json
{ "app_id":"<uuid>", "client_id":"<uuid>", "release_version":"1.0.0+1",
  "patch_number": 1, "platform":"android", "arch":"arm64",
  "kind":"StateError", "message":"Bad state: …",
  "stack":"*** *** ***\npid: …\n    #00 abs 0000… virt 0000…",
  "timestamp": 1785000000 }
```
Always answers `200 {"stored": <bool>}`. **It never fails**, and swallows
malformed input on purpose: the client is an app that just died, and making it
fight 4xx/5xx is a second failure on top of the first. A test named
`garbage never fails the reporter` guards this.

`arch` matters — it selects which retained symbol file the trace is resolved
against, and the wrong one resolves every frame to a wrong address. Read back via
`GET /api/v1/apps/{appId}/crashes` below.

`POST /api/v1/patches/crashes` — the report the on-device updater sends
(`crash_reporting: true` in the checked-in shorebird.yaml). Public, with no bearer.
```json
{ "app_id":"<uuid>", "release_version":"1.0.0+1", "patch_number": 2,
  "platform":"android", "arch":"aarch64", "dedup_hash":"<hex>",
  "frames":[{"image_kind":"vmcode","pc_offset":4660}],
  "exception_class_id": -3, "signal": 11, "timestamp": 1785000000 }
```
`dedup_hash` must be 64 lowercase hex characters (the updater's SHA-256). The request body is not kept, only the parsed fields. `image_kind` is `release`, `vmcode` or `engine`; `pc_offset` is a byte offset into
that image. `exception_class_id`, `signal` and `timestamp` are optional. There is no
`client_id`. Unlike `POST /crashes` it answers honestly, because the updater drops a
report on 400, 413 or 422 and retries on anything else: `200 {"stored": true}` or
`200 {"stored": false, "reason": "duplicate"|"capped"|"archived"}` (`duplicate` is the same
`app_id`, `release_version`, `patch_number` and `dedup_hash` seen before; `capped` is a patch
with 1000 stored updater reports or an app with 20000; `archived` is an archived app), `422` for an unknown app, an unknown `release_version`, a non-zero `patch_number` that is not a patch of that release (0 is the unpatched release), a malformed body or bad
frames (at most 64), `413` over 32 KiB. The frames are stored as received and are not
symbolicated (`stack_symbolicated` is `null` for them); the existing `/crashes` route
is unchanged.

### Download

`GET /download/{token}?exp=<unix>&sig=<hmac>` — streams the artifact bytes.
Honors HTTP `Range` (`206` + `Content-Range`). The `exp`/`sig` are validated
(short-lived HMAC); tampered or expired links are rejected. This is the URL the
`patch.download_url` points at.

---

## Admin & team (`/admin`)

Bearer required. Org mutations require an **owner/admin** role; app mutations
require app access. Also drives the console's Team UI.

### Users & API keys

| Method | Path | Auth | Response |
|---|---|---|---|
| POST | `/admin/users?email=&name=` | root-org owner/admin | `{"user_id","email","api_key"}` — creates/updates a user and issues an API key (shown once) |

This route returns the **existing** account on an email conflict, so it can
hand out a fresh key for an address that already exists. It is therefore
restricted to an owner/admin of the root organization — the identity the
bootstrap `API_KEY` maps to. Any other caller gets **403**; app-level admin on
some app is not enough. To add someone to *your* org instead, use an invitation.

### Organization members

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/admin/orgs/{orgId}/members` | org member | `{"members":[{user_id,email,display_name,role}]}` |
| PATCH | `/admin/orgs/{orgId}/members/{userId}?role=` | org admin | `{org_id,user_id,role}` |
| DELETE | `/admin/orgs/{orgId}/members/{userId}` | org admin | `{"removed":true}` · **409** removing the last owner/admin |

### Invitations

| Method | Path | Auth | Response |
|---|---|---|---|
| POST | `/admin/orgs/{orgId}/invitations?email=&role=` | org admin | `{"token","email","role","accept_url"}` |
| GET | `/admin/orgs/{orgId}/invitations` | org admin | `{"invitations":[{token,email,role,created_at,expires_at}]}` (pending only) |
| DELETE | `/admin/orgs/{orgId}/invitations/{token}` | org admin | `{"revoked":true}` |
| POST | `/api/v1/invitations/{token}/accept` | the invited user (bearer) | `{"joined_org","role"}` — email must match the invite; not expired/accepted |

### Allowed email domains (org restriction)

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/admin/orgs/{orgId}/domains` | org admin | `{"domains":["company.com"]}` — empty means unrestricted |
| PUT | `/admin/orgs/{orgId}/domains?domains=a.com,b.com` | org admin | `{org_id,domains}` · `?domains=` clears · **409** if it would exclude every owner/admin · **400** if nothing in the list parses as a domain |

Restricts an org to one or more email domains, so a personal account can't be
added to a company org or onto one of its apps. With a policy set, both
`POST /admin/orgs/{orgId}/invitations` and
`POST /admin/apps/{appId}/collaborators` reject an out-of-domain address with
`403`, naming the policy.

- **Unrestricted is the default**, so an existing deployment is unaffected.
- **Existing members are never evicted.** The policy governs who can be *added*
  from then on; it does not re-check people who are already in.
- **Matching is exact on the domain.** `company.com` does not admit
  `mail.company.com`, so the org can't be widened by a subdomain someone else
  controls. Input is normalized: case-insensitive, and a leading `@` or `*.` is
  accepted and stripped.

### App collaborators

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/admin/apps/{appId}/collaborators` | app access | `{"collaborators":[{user_id,email,display_name,role}]}` |
| POST | `/admin/apps/{appId}/collaborators?email=&role=` | app access | `{app_id,user_id,role}` — the user must already exist · **403** if the owning org restricts email domains |
| DELETE | `/admin/apps/{appId}/collaborators/{userId}` | app access | `{"removed":true}` |

### Rollout & rollback

| Method | Path | Response |
|---|---|---|
| POST | `/admin/apps/{appId}/patches/{patchId}/rollout?channel=&percent=` | `{patch_id,rollout}` — set a partial rollout (0–100, a decimal in steps of 0.01 such as `12.5` is accepted). Unlike `PUT …/rollout` it may also lower it |
| POST | `/admin/apps/{appId}/patches/{patchId}/withdraw?channel=&rollback=true\|false` | `{withdrawn:true,rolled_back,restored}` — stop serving (`rollback=true` also reverts installed devices and restores the prior patch, below; with it the response and the audit detail also carry `channels`: the named channel, then any other channel the patch was marked rolled back on) |
| POST | `/apps/{appId}/releases/{releaseId}/patches/{patchId}/rollback` | `{withdrawn,patch_id,rolled_back,channels,restored}` — upstream's `shorebird patches rollback`: the same rollback on every channel where the patch is active; with `platforms`, only those platforms (adds `rolled_back_platforms`; **400** for a platform the patch lacks). **304** if already rolled back and active nowhere, **409** if never promoted |

**Rollback restores the prior patch.** Rolling back the active patch of a
channel puts the newest earlier patch of the same release that a promote
superseded on that channel (never rolled back, still `ready`, with a verified
artifact for the platform) back as active, so
`/patches/check` offers it and a device that deleted it when the newer patch
booted downloads it again. `restored` lists `{patch_id, number, channel,
rollout}` for each. Rolling back again walks further back; rolling back the
last one leaves the base release.

- **Per platform**, as promote is: the patches restored are the newest
  qualifying ones for each platform the rolled-back patch carried and no other
  active patch still serves. An earlier patch that is already active, or is for
  other platforms, is left alone.
- **Rollout is kept**, not reset: a restored patch comes back at the
  percentage it was promoted with, so a rollback never widens exposure beyond
  what was chosen for it. Raise it with `rollout` if wanted.
- **A patch withdrawn by an operator is never restored.** Only rows a promote
  superseded qualify (`channel_patches.superseded`, set by promote alone, false
  for every row that existed before this was added). A patch withdrawn without
  `rollback=true` stays withdrawn when a newer patch is rolled back.
- **Rolling back a patch that is not active** (superseded, or withdrawn
  without `rollback=true`) marks it rolled back on every channel where it was
  withdrawn, instead of returning 409: it is reported in
  `rolled_back_patch_numbers` and can never be restored. Rolling back a patch
  also marks it on channels where it is only superseded, so a rollback pulls the
  patch everywhere (as `/patches/assets` already assumes). **A rollback adds the
  patch's number to `rolled_back_patch_numbers` on every channel it was on**,
  including channels where it was only superseded or had been withdrawn by an
  operator, so devices on those channels that run it revert too; the response's
  `channels` and `shorebird patches rollback` list them. The admin
  `withdraw?channel=&rollback=true` route does the same, though it names one
  channel. The rollback and the
  restore are one transaction. A partial-rollout restore reverts a device
  outside the bucket to the base release.
- A rolled-back patch stays rolled back: `rollforward` is still a 501.
- A device that reports it is running a patch the response rolls back is
  offered the restored patch in the same response (its own number is not
  counted against the offer).
- Each restored patch writes a `patch.restore` audit detail row (target = the
  restored patch id) beside the request's `patch.withdraw` event, whose
  `detail.restored` lists them.

**Roles:** `owner`, `admin`, `appManager`, `developer`, `viewer`.

### Audit log

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/admin/audit?…` | root-org owner/admin | `{"ceiling",<max id>,"count",n,"events":[…]}` |

The record of every **mutating** control-plane operation — both the patch
lifecycle and the identity/tenancy state that decides who may touch it: who did
what to which app/release/patch/user/org, with what outcome, and which request
caused it. Root-org only — the trail names who shipped what and who was given
access, across the whole deployment.

Filters, all optional and AND-ed: `app_id`, `release_id`, `patch_id`, `org_id`,
`target_kind` (`user` | `org` | `invitation` | `api_key`), `target`,
`request_id`, `operation` (comma-separated), `result`
(`success` | `refused` | `error`), `after` (exclusive audit id), `since`
(ISO-8601), `limit` (default 100, max 1000). Rows come back oldest-first. An
unrecognized `result` or `target_kind` is a **400**, never a silently empty
answer.

Each event:

| field | meaning |
|---|---|
| `id` | monotonic audit id; `ceiling` is the current maximum |
| `timestamp` | when |
| `request_id` | the request that caused it — also returned to that caller in `X-Request-Id`, and on its request log line |
| `kind` | `request` (the outcome of one HTTP request) or `detail` (a sub-fact of one, e.g. `release.ready`) |
| `operation` | *patch lifecycle:* `app.create`, `release.create`, `release.update`, `release.artifact.create`, `patch.create`, `patch.update`, `patch.promote`, `patch.artifact.create`, `patch.withdraw`, `patch.restore` (detail row), `patch.rollout`, `channel.create`, `artifact.upload`. *identity & tenancy:* `user.create`, `user.register`, `org.invite`, `org.invite.accept`, `org.invite.revoke`, `org.member.role`, `org.member.remove`, `org.domains`, `app.collaborator.add`, `app.collaborator.remove` |
| `route`, `method` | the route template that matched. Never holds an id, and never an upload token |
| `actor`, `actor_id` | the account that acted |
| `actor_credential` | `<kind>:<fingerprint>` — `bootstrap`, `api_key`, `oauth`, `rejected`, `anonymous`, plus 12 hex characters of SHA-256 of the bearer. Distinguishes two keys on one account; never the credential itself |
| `app_id`, `release_id`, `patch_id`, `patch_number`, `track` | what was operated on, as far as the request got |
| `org_id` | the organization an identity/tenancy mutation was scoped to |
| `target_kind`, `target` | the SUBJECT of the mutation, when it isn't an app/release/patch. `user` → a user id or email; `org` → an org id; `invitation` / `api_key` → a **fingerprint**, never the credential. A row with no `target_kind` is a legacy note whose `target` nobody can type |
| `result` | `success` \| `refused` \| `error`, derived from the response status — a handler cannot assert it |
| `http_status` | the status the caller received |
| `detail` | JSON: operation-specific extras (`rollout`, `arch`, `rollback`, `role_before` / `role_after`, `domains_before` / `domains_after`, `api_key_issued`, `account_existed`, …) |

**Exactly one `kind: "request"` row per audited mutating request**, written after
the outcome is known — including requests refused by rate limiting, by a bad
credential, or by authorization, none of which reach a handler. Reads write
nothing at all, so a read cannot appear as a mutation. Never recorded: API keys,
JWTs, authorization headers, upload tokens, invitation tokens, request bodies.

Access-control mutations bank **both sides** in `detail`, so a quiet privilege
change is legible rather than merely present — `role_before` / `role_after` on
memberships and collaborator grants, `domains_before` / `domains_after` on the
org email policy. A refusal keeps the requested value, so an attempt to grant
`owner` shows up as an attempt to grant `owner`.

Two things stay outside this table on purpose. `POST /login` and
`GET /oauth/callback` are **public**, so classifying them would let an
unauthenticated caller write a row per request; a successful consent still
records a `login.consent` detail row. And `admin.denied` remains a detail row
because it also fires for denied *reads* of the operator surface — including
`GET /admin/audit` itself, which writes no mutation event, so it is the only
trace of someone probing the trail.

**"Did anyone attempt to create/promote/withdraw a patch for release 142?"**

```bash
# release-precise
curl -H "Authorization: Bearer $KEY" \
  "$BASE/admin/audit?release_id=142&operation=patch.create,patch.promote,patch.withdraw"
# complete: also catches attempts refused BEFORE the body was parsed, which
# therefore carry the app but not the release
curl -H "Authorization: Bearer $KEY" \
  "$BASE/admin/audit?app_id=$APP&operation=patch.create,patch.promote,patch.withdraw"
```

**"Who changed access to app X, what did they attempt, and did it succeed?"**

```bash
curl -H "Authorization: Bearer $KEY" \
  "$BASE/admin/audit?app_id=$APP&operation=app.collaborator.add,app.collaborator.remove"
```

Each row names the actor and their credential fingerprint, the person granted or
removed, the role before and after, and the result — so a refused attempt to
self-grant `owner` reads as exactly that.

**"What has been done to this account, and which key was issued to it?"**

```bash
curl -H "Authorization: Bearer $KEY" \
  "$BASE/admin/audit?target_kind=user&target=someone@example.com"
curl -H "Authorization: Bearer $KEY" "$BASE/admin/audit?org_id=1&operation=org.member.role"
```

`user.create` banks `api_key_issued`: 12 hex characters of SHA-256 of the key it
returned. Fingerprint a key found in a CI config the same way
(`printf %s "$key" | shasum -a 256 | cut -c1-12`) to find the request that
issued it — the trail never holds a usable credential. It also banks
`account_existed`, because that route returns the **existing** account on an
email conflict, so "a key was issued for an account that already existed" is a
distinct and more interesting event.

Invitation tokens are fingerprinted the same way, which is what links an
invitation's `org.invite`, `org.invite.accept` and `org.invite.revoke` rows
without any of them holding the token.

**Proving something wrote nothing.** Snapshot `ceiling`, run the thing, then ask
what appeared above it:

```bash
CEILING=$(curl -sH "Authorization: Bearer $KEY" "$BASE/admin/audit?limit=0" | jq .ceiling)
# … run the operation you expect to publish nothing …
curl -sH "Authorization: Bearer $KEY" "$BASE/admin/audit?after=$CEILING&operation=patch.create"
```

A `count` of 0 is a falsifiable claim only if the same probe would have reported
a create that *did* happen — so pair it with one known-valid create.
`selfhost/scripts/audit_qualification.sh` runs exactly that pairing.

Retention is `AUDIT_RETENTION_DAYS` (unset = keep forever; `EVENT_RETENTION_DAYS`
and `CRASH_RETENTION_DAYS` work the same way for events and crash reports). Nothing in the
server updates or deletes an audit row apart from that purge.

---

## Analytics (`/api/v1/apps/{appId}/analytics/*`)

All GET, bearer + app access. Event-derived; work on both SQLite and Postgres.

| Path | Key query params | Shape |
|---|---|---|
| `/analytics/patch-adoption` | `release_version,granularity,start,end` | `GetPatchAdoptionResponse` (cumulative adoption per patch) |
| `/analytics/unique-users` | `window_days,granularity,group_by` | `GetUniqueUsersResponse` (current + previous window) |
| `/analytics/version-distribution` | `active_window_days` | `GetVersionDistributionResponse` |
| `/analytics/activity-heatmap` | `lookback_days` | 168-cell UTC weekday×hour grid |
| `/analytics/active-hours` | `lookback_days` | 24-hour UTC profile + recommended low-activity window |
| `/analytics/new-devices` | `window_days` | first-seen devices, current + previous |
| `/analytics/patch-installs` · `/analytics/patch-downloads` | `window_days,granularity,group_by,release_version,patch_number` | `GetPatchMetricResponse` |

`shorebird metrics` calls the same handlers at `/api/v1/apps/{appId}/metrics/{name}`
(`patch-adoption`, `unique-users` and `patch-installs`/`patch-downloads` take `start` and `end`, ISO 8601,
read as UTC when they carry no offset; `end` defaults to now and `start` to 28 days before `end`, `window_days`
sets that default; a span or `window_days` over 366 days, or a window that is not positive, is a 400. The
console's `analytics/` routes keep their lenient handling and 30-day default), and the release-scoped
`/api/v1/apps/{appId}/releases/{releaseId}/metrics/patch-installs|patch-downloads`.
`GET /api/v1/plan` answers `{"level": "self_hosted"}` (a self-hosted server has no plan limits).
`shorebird whoami` prints the level as is; its `--json` `plan` field maps any level but `free` to `"paid"`, which is the CLI's own mapping.

`granularity` ∈ `hour|day|week`. Distinct-device counts are exact (not HLL), so
time-bucketed series need not sum to the window total.

---

## Managed patch signing

Upstream 1.6.138's `shorebird release` embeds a Shorebird-held public key by
default and `shorebird patch` then sends no signature. This server plays that
role:

- **Key scope: one RSA-2048 key per organization**, created on the first
  `GET /apps/{appId}/signing-key` (migration 14, `signing_keys`). Apps in the
  org share it; a transferred app keeps using the key its releases embed (the
  artifact records the key id).
- **Storage:** the private key is a JWE (`dir` + `A256GCM`) of the private JWK.
  It is encrypted under `PATCH_SIGNING_KEY_SECRET` (required in production, at
  least 32 characters; never derived from `URL_SIGNING_SECRET`; the JWE header
  carries `kid` `v1`). Unset, this route answers 503 naming the variable. It is
  never logged or returned by any route. Changing the secret makes existing
  keys unreadable, and the server refuses to boot if a stored key does not
  decrypt.
- **Registration:** a release artifact may carry `signing={mode,key_id?}`. Per
  platform, the release's mode is read back from its artifacts (`platforms`
  `signing_mode`, artifact `signing`).
- **Signing a patch** (`POST …/patches/{id}/artifacts`), by the release's mode
  on that artifact's platform:
  - `managed`: the server signs `hash` and stores it; a client `hash_signature`
    is 400.
  - `customer`: the client must send `hash_signature` (400 otherwise); stored
    untouched. The server holds no key for it and cannot verify it.
  - `unsigned`, or nothing reported (every release made before this feature, or
    by an older CLI): stored exactly as sent, **never server-signed**; those
    builds embed no managed key.
- **Algorithm:** RSASSA-PKCS1-v1_5, SHA-256, over the UTF-8 bytes of the patch's
  lowercase-hex SHA-256 string (not the file), base64. `hash_signature` is
  returned by `patches/check` from the stored value. See `UPDATER_CONTRACT.md`.

## Auth / OAuth

| Method | Path | Purpose |
|---|---|---|
| GET | `/login?continue=<loopback>` or `/login?response_type=code&client_id=shorebird-cli&redirect_uri=<loopback>&scope=api&state=&code_challenge=&code_challenge_method=S256` | start `shorebird login`. Self-consent mode returns an API-key form; broker mode redirects to the external IdP. The loopback URL (`continue`, or `redirect_uri` from upstream 1.6.138) must be `http://localhost`/`127.0.0.1`/`[::1]`. `state` is echoed on the redirect. A `code_challenge` must be S256 (`plain` is a 400); the login then binds it to the code |
| POST | `/login` | self-consent credential check (form: `continue`, `api_key`, `code_challenge?`); a valid key 302s to `continue` with an auth code, otherwise 401 |
| GET | `/oauth/callback` | IdP redirect target; exchanges the IdP code and issues our own auth code |
| POST | `/token` | exchange auth code / refresh token → `{access_token, refresh_token, …}` (RS256 JWT; codes + refresh tokens are single-use, persisted, rotated). A code issued for a `code_challenge` needs the matching `code_verifier` (RFC 7636 S256), else 400 `invalid_grant`, and the code is spent; a code issued without a challenge (older CLI) redeems as before. `client_id` and `scope` are accepted and ignored |
| POST | `/revoke` | RFC 7009 (form `token`): revokes a refresh token, 200 whether or not it was live (upstream 1.6.138 `shorebird logout`) |
| POST | `/api/logout` | bearer is the refresh token; revokes it |
| GET | `/.well-known/jwks.json` | public JWKS for verifying issued JWTs |

Register the IdP redirect URI as `<PUBLIC_BASE_URL>/oauth/callback`. See
`IDP_SETUP.md`.

---

## Operational

| Method | Path | Auth | Response |
|---|---|---|---|
| GET | `/healthz` | public | `ok` (liveness) |
| GET | `/readyz` | public | `{"db":true,"object_store":true}` (readiness — checks both backends) |
| GET | `/metrics` | public | Prometheus text exposition — request counts by method/status class, a request-duration histogram, in-flight gauge, and uptime. Low-cardinality (no path/app-id labels). Firewall it to your monitoring network if you don't want it internet-reachable. |
| GET | `/console` | public page | the web dashboard (connect with an API key) |
| GET | `/admin/ui` | public page | thin admin page |

Request/error logs are plain text by default, or one structured JSON object per
line (`level`, `msg`, `method`, `path`, `status`, `duration_ms`) when
`LOG_FORMAT=json` — see `.env.example`.

---

## Headers the CLI sends

Every CLI request also carries `x-version:<pkg>` and `x-cli-version:<pkg>`
alongside `Authorization`. The server does not gate on these; they're advisory.
