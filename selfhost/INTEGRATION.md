# Integrating into your own stack

This server is designed to drop into an existing app/infrastructure with minimal
footprint. The default is **one container, one volume, no external services** —
but every piece is overridable so it coexists with what you already run.

## The footprint

| | Single container (default) | Scale profile |
|---|---|---|
| Containers | 1 (the server) | server(s) + Postgres + S3-compatible store (+ Caddy) |
| Persistence | one `/data` volume (SQLite + artifacts) | your Postgres + object store |
| External deps | **none** | a database + an S3-compatible store |
| Good for | most apps, small–mid fleets, on-prem | horizontal scale, existing managed DB |

You do **not** need Redis, a message queue, or a separate database for the
default path.

## The one hard requirement: `PUBLIC_BASE_URL`

The URL you set here is embedded in the artifact download links the on-device
updater fetches, so **it must be reachable from your users' devices** and should
be stable (it's baked into shipped apps via `base_url`). Everything else has a
safe default except the two secrets below, which have no default at all: the
server refuses to boot on the placeholder `API_KEY` / `URL_SIGNING_SECRET`
committed to this repo, because a published default is a default everyone
knows. `setup.sh` generates both for you.

## Running behind your existing reverse proxy

If you already run Nginx / Traefik / Caddy / an ALB, don't use the bundled Caddy
— just proxy to the container's port 8080 and point `PUBLIC_BASE_URL` at the
external URL:

```
# your proxy terminates TLS for https://cps.yourco.com  ->  server:8080
docker run -d --name code-push \
  -e PUBLIC_BASE_URL=https://cps.yourco.com \
  -e PRODUCTION=true \
  -e API_KEY=$(openssl rand -hex 32) \
  -e URL_SIGNING_SECRET=$(openssl rand -hex 32) \
  -e TRUSTED_PROXIES=172.17.0.1 \
  -p 127.0.0.1:8080:8080 \
  -v code_push_data:/data \
  ghcr.io/mml555/code-push-server:2.7.0
```

`TRUSTED_PROXIES` must be **your proxy's address as the container sees it**, not
`127.0.0.1` — `-p 127.0.0.1:8080:8080` binds the *host* side to loopback, but
Docker rewrites the peer to the bridge gateway (usually `172.17.0.1`). Get the
real value from `docker network inspect bridge`. Set it wrong and the server
ignores `X-Forwarded-For`, so every device in your fleet shares one rate-limit
bucket; set it to `*` on a container anyone can reach and the header becomes
spoofable. See the `TRUSTED_PROXIES` row below.

Health endpoints for your orchestrator / load balancer:
- `GET /healthz` — liveness (always 200 if the process is up)
- `GET /readyz` — readiness (`{"db":true,"object_store":true}`; checks the backends). Behind the shipped Caddyfile this is 404 from outside; probe it on the internal network.

## Using your existing Postgres / object store

Set `DATABASE_URL` and/or `S3_ENDPOINT` and the server switches those backends on
automatically (no other flag needed):

```
# Bring your own managed Postgres (RDS/Cloud SQL/Neon/…) and S3/R2:
-e DATABASE_URL=postgres://user:pass@db.internal:5432/code_push
-e S3_ENDPOINT=https://s3.us-east-1.amazonaws.com  -e S3_ACCESS_KEY=…  -e S3_SECRET_KEY=…  -e S3_BUCKET=code-push
```

You can mix them — e.g. Postgres for metadata but keep artifacts on the local
volume (set `DATABASE_URL`, leave `S3_ENDPOINT` unset).

## Getting the image

- **Pull the published image (default):** amd64 and arm64 since 2.0.0 (1.4.0 is amd64 only), built by
  `.github/workflows/release_code_push_server.yaml` from the release tag and
  what the compose files reference.
  ```
  docker pull ghcr.io/mml555/code-push-server:2.7.0
  ```
  Upgrading from 2.0.0: back up the database first. Going to 2.2.0 runs migrations 23–28 (2.1.0 added 23–25),
  which can't be undone, and a 2.0.0 replica restarted after them refuses to
  boot, so upgrade every replica. See the 2.1.0 section of
  `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.1.0 to 2.2.0: back up the database first. 2.2.0 runs
  migrations 26–28, which can't be undone, and a 2.1.0 replica restarted after
  them refuses to boot, so upgrade every replica. Replicas still on 2.1.0 keep
  serving but know none of the new routes. No setting becomes mandatory or
  invalid. What changes for you:
  - **Asset patching is on by default** for releases built on Flutter revision
    `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (cell `314f80c5`).
    `PATCH_ASSET_FLUTTER_REVISIONS` now defaults to that revision when unset; a
    set value, even an empty one, replaces it. To keep it off, set
    `PATCH_ASSET_FLUTTER_REVISIONS=` or `PATCH_ASSET_PATCHING=off`. While a
    revision is not listed, its patches that have an asset manifest are withheld
    from devices.
  - **S3 needs `S3_PUBLIC_ENDPOINT`** (the object store's URL as a device
    reaches it) for asset downloads. If you leave the list unset and the
    variable is missing or empty, the server still starts, with asset
    patching off and one warning. A set but unusable endpoint, or an explicit
    list without one, refuses to start. The `PATCH_ASSET_*` limits are
    range-checked while asset patching is on: a zero, or a `PATCH_ASSET_URL_TTL`
    above 604800, refuses to start.
  - **Startup notes** appear when `S3_PUBLIC_ENDPOINT` is plain http (downloads
    are not encrypted) or a private address (only devices on that network can
    download assets).
  - **Stale asset blobs are removed** by a purge job.
  - Crash reports from the on-device updater are now accepted (they got a 404
    before), `shorebird releases production` and linking a build run to its
    release work, and a patch's signature is kept on a release built without
    signing. See the 2.2.0 section of `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.2.0 to 2.3.0: no migration runs, no setting becomes
  mandatory or invalid, and the schema is unchanged, so you can upgrade replicas
  one at a time. Finish before cutting a release on cell `96785ad1`: a 2.2.0
  replica's default does not list its revision, so it withholds that release's
  asset patches from the devices it answers. One default changes:
  - **Asset patching is also on by default** for releases built on Flutter
    revision `31f6e6c4a296ff8459ef0256289a37c31870c010` (cell `96785ad1`), as
    well as `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (cell `314f80c5`). An
    unset `PATCH_ASSET_FLUTTER_REVISIONS` lists both. A set value still
    replaces the default, so a list that adds a revision must name both. A
    release on the new cell exists only after you cut one with `selfhost-v3.3.0`
    or later. To keep asset patching off, set
    `PATCH_ASSET_FLUTTER_REVISIONS=` or `PATCH_ASSET_PATCHING=off`. On the new
    cell it was proven on one Android phone with the filesystem backend; the S3
    backend and iOS asset patches were not run on it. See the 2.3.0 section of
    `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.3.0 to 2.4.0: no migration runs, no setting becomes
  mandatory or invalid, and the schema is unchanged, so you can upgrade replicas
  one at a time. Finish before cutting a release on cell `992d30f0`: a 2.3.0
  replica's default does not list its revision, so it withholds that release's
  asset patches from the devices it answers. One default changes:
  - **Asset patching is also on by default** for releases built on Flutter
    revision `273720bac6c184009837cd4376f41b93a76ae7a1` (cell `992d30f0`), as
    well as `31f6e6c4a296ff8459ef0256289a37c31870c010` (cell `96785ad1`) and
    `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3` (cell `314f80c5`). An unset
    `PATCH_ASSET_FLUTTER_REVISIONS` lists all three. A set value still
    replaces the default, so a list that adds a revision must name all three. A
    release on the new cell exists only after you cut one with `selfhost-v3.4.0`
    or later. To keep asset patching off, set
    `PATCH_ASSET_FLUTTER_REVISIONS=` or `PATCH_ASSET_PATCHING=off`. On the new
    cell it was proven on one Android phone with the filesystem backend; the S3
    backend and iOS asset patches were not run on it. See the 2.4.0 section of
    `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.4.0 to 2.5.0: no migration runs, no setting becomes
  mandatory or invalid, and the schema is unchanged, so you can upgrade replicas
  one at a time. (Written when `213c9dfe` was the supported cell.) Finish before cutting a release on cell `213c9dfe`: a 2.4.0
  replica's default does not list its revision, so it withholds that release's
  asset patches from the devices it answers. Three defaults change:
  - **Asset patching is also on by default** for releases built on Flutter
    revision `0fcf42b4b1d0b2f010ea016365e0d80e1c57845c` (cell `213c9dfe`,
    2026-12-13; it supersedes `992d30f0`, which is not withdrawn), as well as
    the three revisions above. An unset `PATCH_ASSET_FLUTTER_REVISIONS` lists
    all four. A set value still replaces the default, so a list that adds a
    revision must name all four. On the new cell it was proven on one Android
    phone with the filesystem backend
    ([`android-cell-213c9dfe`](engine/route_b/evidence/android-cell-213c9dfe/RESULT.md));
    the S3 backend and iOS asset patches were not run on it.
  - **`PATCH_ASSET_MAX_BYTES` defaults to 100 MiB**, was 5 MiB, and the
    per-platform device cap (`PATCH_ASSET_DEVICE_MAX_BYTES`) follows it to
    400 MiB unless set. A server that sets either keeps its value. Asset blob
    uploads now stream to a scratch file instead of memory, so the limit no
    longer sizes server memory, but each upload needs free disk in the
    server's staging directory, on its data volume: on the filesystem backend
    about twice the blob until its staged copy is discarded, plus the
    scratch file.
  - **A blob upload that stalls for two minutes fails** with `408`
    (`upload_stalled`).

  See the 2.5.0 section of `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.5.0 to 2.6.0: no migration runs, no setting becomes
  mandatory or invalid, and the schema is unchanged, so you can upgrade replicas
  one at a time. Finish before cutting a release on cell `ce959aa4`: a 2.5.0
  replica's default does not list its revision, so it withholds that release's
  asset patches from the devices it answers. One default changes:
  - **Asset patching is also on by default** for releases built on Flutter
    revision `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc` (cell `ce959aa4`,
    Flutter 3.50.3, 2026-12-14; it supersedes `213c9dfe`, which is not
    withdrawn), as well as the four revisions above. An unset
    `PATCH_ASSET_FLUTTER_REVISIONS` lists all five. A set value still replaces
    the default, so a list that adds a revision must name all five. On the new
    cell it was proven on one Android phone with the filesystem backend
    ([`android-cell-ce959aa4`](engine/route_b/evidence/android-cell-ce959aa4/RESULT.md),
    with the variable set by hand to the new revision); the S3 backend and iOS
    asset patches were not run on it.

  A server that stays on 2.5.0 must set `PATCH_ASSET_FLUTTER_REVISIONS` to name
  `6dd819cb` as well as the four revisions above before you cut a release on
  `ce959aa4`, or its asset patches are withheld. See the 2.6.0 section of
  `packages/code_push_server/CHANGELOG.md`.

  Upgrading from 2.6.0 to 2.7.0: no migration runs, no setting becomes
  mandatory or invalid, and the schema is unchanged, so you can upgrade replicas
  one at a time. Finish before cutting a release on cell `f14e16e4`: a 2.6.0
  replica's default does not list its revision, so it withholds that release's
  asset patches from the devices it answers. One default changes:
  - **Asset patching is also on by default** for releases built on Flutter
    revision `54173d77e989dd09b5164f8393a10b88f7002ee4` (cell `f14e16e4`,
    Flutter 3.50.3, 2026-12-16; it supersedes `ce959aa4`, which is not
    withdrawn), as well as the five revisions above. An unset
    `PATCH_ASSET_FLUTTER_REVISIONS` lists all six. A set value still replaces
    the default, so a list that adds a revision must name all six. On the new
    cell it was proven on one Android phone with the filesystem backend
    ([`android-cell-f14e16e4`](engine/route_b/evidence/android-cell-f14e16e4/RESULT.md),
    with the variable set by hand to the new revision); the S3 backend and iOS
    asset patches were not run on it.

  A server that stays on 2.6.0 must set `PATCH_ASSET_FLUTTER_REVISIONS` to name
  `54173d77` as well as the five revisions above before you cut a release on
  `f14e16e4`, or its asset patches are withheld. See the 2.7.0 section of
  `packages/code_push_server/CHANGELOG.md`.

  Pin the version tag rather than `:latest` — the server's compatibility with
  the Shorebird CLI/updater is tracked in `selfhost/compatibility.yaml`, which
  names one server version at a time.
- **Build from source:** in this directory, `docker build -t
  code-push-server:latest .`, then point the compose `image:` at it (or
  uncomment the `build:` block above it).
- **Mirror into your own registry** (air-gapped, or policy requires it):
  ```
  docker pull ghcr.io/mml555/code-push-server:2.7.0
  docker tag  ghcr.io/mml555/code-push-server:2.7.0 registry.yourco.com/code-push-server:2.7.0
  docker push registry.yourco.com/code-push-server:2.7.0
  ```

## Full environment variable contract

Read by `lib/src/config.dart`. Everything has a default; set only what you need.

**Core**
| Var | Default | Purpose |
|---|---|---|
| `PUBLIC_BASE_URL` | `http://localhost:8080` | device-reachable base URL (see above) |
| `PORT` | `8080` | listen port inside the container |
| `DATA_DIR` | `./data` (`/data` in image) | SQLite db + filesystem artifacts |
| `PRODUCTION` | unset | `true` → also refuse dev-default DB/S3 credentials and a non-HTTPS `PUBLIC_BASE_URL` |

**Secrets** (generate with `openssl rand -hex 32`; **required in every mode**)
| Var | Default | Purpose |
|---|---|---|
| `API_KEY` | none — the placeholder `sb_api_selfhost_dev` is refused at boot | bootstrap API key; also the credential `/login` accepts. Authenticates as an owner of the root org, so a known value is a full admin bypass. Rotate it (never blank it); issue per-user keys via `/admin/users` |
| `URL_SIGNING_SECRET` | none — the placeholder `dev-url-signing-secret` is refused at boot | signs short-lived artifact download URLs; `/download` is public and gated only by this HMAC |

**Backends** (omit for the single-container default)
| Var | Effect |
|---|---|
| `DATABASE_URL` | set → Postgres backend (else embedded SQLite) |
| `S3_ENDPOINT` / `S3_ACCESS_KEY` / `S3_SECRET_KEY` / `S3_BUCKET` | set → S3-compatible artifacts (else local files). Also `S3_REGION`, `S3_PATH_STYLE`; the old `MINIO_ROOT_USER`/`MINIO_ROOT_PASSWORD` are deprecated aliases of `S3_ACCESS_KEY`/`S3_SECRET_KEY` |
| `PATCH_ASSET_FLUTTER_REVISIONS` | comma-separated Flutter engine revisions whose releases carry `supports_assets` (default `928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3`, cell `314f80c5`, `31f6e6c4a296ff8459ef0256289a37c31870c010`, cell `96785ad1`, `273720bac6c184009837cd4376f41b93a76ae7a1`, cell `992d30f0`, `0fcf42b4b1d0b2f010ea016365e0d80e1c57845c`, cell `213c9dfe`, `6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc`, cell `ce959aa4`, and `54173d77e989dd09b5164f8393a10b88f7002ee4`, cell `f14e16e4`: asset patching on for releases built on them; on `96785ad1`, `992d30f0`, `213c9dfe`, `ce959aa4` and `f14e16e4` proven on one Android phone with the filesystem backend only, not S3 or iOS; a set value, even empty, replaces the default). A release on another revision is refused the asset routes, and **while a revision is not listed its patches that have an asset manifest are withheld from devices** (they get the newest earlier patch without one, or none). `PATCH_ASSET_PATCHING=off` is the kill switch |
| `S3_PUBLIC_ENDPOINT` | the object store's URL as a device reaches it; blob downloads are presigned for it. Required on the s3 backend while asset patching is on, and must not be loopback or a single-label host. With the list unset and this variable unset or empty, the server starts with asset patching off and a warning; a set but unusable value, or an explicit list without it, refuses to start |
| `PATCH_ASSET_MAX_BYTES` / `PATCH_ASSET_MAX_ENTRIES` / `PATCH_ASSET_DEVICE_MAX_BYTES` / `PATCH_ASSET_PENDING_TTL` / `PATCH_ASSET_URL_TTL` | asset limits per platform manifest (default 100 MiB, 5000 entries, 4 x the byte cap), seconds an unreferenced blob lives before the janitor removes it, and seconds a blob URL stays valid |
| `DB_BACKEND` / `STORAGE_BACKEND` | force `sqlite`/`postgres` and `file`/`s3` explicitly |

**Identity / login**
| Var | Default | Purpose |
|---|---|---|
| `SHOREBIRD_JWT_ISSUER` | `PUBLIC_BASE_URL` | JWT `iss`; server-side only (the CLI ignores it) |
| `LOGIN_EMAIL` | `owner@self-host.local` | identity for self-consent `shorebird login` (no IdP) |
| `IDP_CLIENT_ID` / `IDP_CLIENT_SECRET` / `IDP_AUTHORIZE_URL` / `IDP_TOKEN_URL` / `IDP_SCOPES` / `IDP_ISSUER` / `IDP_ALLOW_UNVERIFIED_EMAIL` | — | broker `shorebird login` to Google/Microsoft/Okta (see `IDP_SETUP.md`) |

**Tuning**
| Var | Default | Purpose |
|---|---|---|
| `DOWNLOAD_URL_TTL` | `300` | signed download URL lifetime (seconds) |
| `RATE_LIMIT_PER_MINUTE` | `600` | per-principal (bearer) request cap |
| `RATE_LIMIT_IP_PER_MINUTE` | `10 × RATE_LIMIT_PER_MINUTE` | per-source-IP cap; the ceiling a caller can't rotate out of |
| `TRUSTED_PROXIES` | `127.0.0.1,::1` | proxies whose `X-Forwarded-For` is believed (IPs, IPv4 CIDR, or `*`). Wrong value = no effective IP limit, or the whole fleet in one bucket |
| `RATE_LIMIT_BACKEND` | `memory` | `postgres` for a shared window across replicas |
| `UPLOAD_METHOD` | `multipart` | `resumable` for GCS-style chunked uploads |
| `MAX_SYMBOLS_BYTES` | `268435456` (256 MiB) | the `413` ceiling on one debug-symbols (SBSY) upload, checked when the CLI registers it, and the upload body is capped at the registered size. 1 to 8589934592, else the server refuses to start |
| `MAX_UPLOAD_BYTES` | `536870912` (512 MiB) | the `413` ceiling on artifact uploads. Added 2026-08-13 — it was missing from a table titled "full", and an operator whose release artifact exceeds it sees a 413 with nothing in this document to explain it |
| `DB_SSL_MODE` | `disable` | Postgres TLS mode. **Validated at boot against an exact list — an unrecognised spelling refuses to start**, so this is not a free-text field. Added 2026-08-13 for that reason: a boot-fail an operator cannot predict from the docs is the worst kind of missing row |

## Backups

Both paths are certified end to end — see
[`backup_restore/`](backup_restore) for what the guarantee covers and, more
usefully, what it does not.

- **Single container:** the `/data` volume is everything. `./setup.sh --backup`
  stops the server for the snapshot (and **refuses** rather than snapshotting a
  volume something can still write to), then writes a timestamped tarball with a
  manifest of every file's sha256. `./setup.sh --restore <file>` verifies the
  archive against that manifest *before* overwriting anything.
- **Scale:** `packages/code_push_server/ops/backup.sh`. The Postgres dump and the
  object snapshot are **one backup**: both halves carry a shared `backup_id`, and
  `ops/restore.sh` refuses a pair whose halves came from different runs. It is not
  a matched pair because the filenames agree — nothing reads a filename.

Three things worth knowing before you rely on either:

- **A backup is a credential store.** `api_keys.key` holds the plaintext key.
  Store backups encrypted, and if one leaks, revoke those rows — rotating the
  deployment's own `API_KEY` does not.
- **`.env` is not in the backup**, deliberately. Back it up separately and
  encrypted; without `URL_SIGNING_SECRET` every previously issued download URL
  breaks.
- **Restore onto the image the backup came from.** This is enforced, not advice:
  the manifest records that image's digest and restore refuses a different build,
  including the same tag republished over different code. Keep the image
  reachable — releases are also published as `:source-<commit>` for exactly that
  reason.

Snapshotting the volume with your own tooling still works, but you lose the
manifest, so a restore cannot check the archive before destroying what is there.

## Connecting your app

One field points both the CLI and the on-device updater at your server — no
engine rebuild, no fork:

```yaml
# your app's shorebird.yaml
app_id: <from `shorebird init`>
base_url: https://cps.yourco.com
```

Then the normal workflow: `shorebird release <platform> --public-key-path <pem>`
(or `--no-patch-signing`: a self-hosted release with neither is refused; see
[`SIGNING.md`](SIGNING.md)) / `shorebird patch <platform>`, with `SHOREBIRD_HOSTED_URL` + `SHOREBIRD_TOKEN` set to your server
and API key.

Non-interactively (CI, `--json`, no terminal), pass `--release-version=<version>`
(or `--release-version=latest`) to `shorebird patch`. Without it, the CLI does
not guess the release by building: it patches the app's only release, or, with
several, exits 64 at the release chooser before building anything.

A plain `http://` `base_url` (a test server on your LAN, say) also needs the app
to allow cleartext traffic, or the updater's requests fail on the device:
`android:usesCleartextTraffic="true"` on `<application>` in Android's
`AndroidManifest.xml` (or a network security config naming the host). On iOS,
`Info.plist` needs `NSAppTransportSecurity` > `NSAllowsLocalNetworking` (for a
LAN address; not `NSAllowsArbitraryLoads`) and `NSLocalNetworkUsageDescription`,
and the user must allow the Local Network prompt once per install. Both fail
silently: the app runs and the request never arrives. The airgap fixture sets
these; see [`fixtures/airgap_app/README.md`](fixtures/airgap_app/README.md). A
store build should use `https://` instead.
