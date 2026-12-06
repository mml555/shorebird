// cspell:words pkce queryability unactivated xact
import 'dart:convert';
import 'dart:math';

import 'package:code_push_server/src/asset_patching.dart';
import 'package:code_push_server/src/config.dart';
import 'package:code_push_server/src/db.dart';
import 'package:code_push_server/src/domain.dart';
import 'package:code_push_server/src/observability.dart';
import 'package:code_push_server/src/rollout.dart';
import 'package:meta/meta.dart';

// ---------------------------------------------------------------------------
// Row types
// ---------------------------------------------------------------------------

class AppRow {
  AppRow(
    this.appId,
    this.displayName,
    this.orgId,
    this.createdAt,
    this.updatedAt, [
    this.archivedAt,
  ]);
  final String appId;
  final String displayName;
  final int orgId;
  final String createdAt;
  final String updatedAt;

  /// When the app was archived; null while it is not.
  final String? archivedAt;
}

class ReleaseRow {
  ReleaseRow({
    required this.id,
    required this.appId,
    required this.version,
    required this.flutterRevision,
    required this.flutterVersion,
    required this.displayName,
    required this.lifecycle,
    required this.createdAt,
    required this.updatedAt,
    required this.platformStatuses,
    this.notes,
    this.metadata,
  });
  final int id;
  final String appId;
  final String version;
  final String? flutterRevision;
  final String? flutterVersion;
  final String? displayName;
  final ReleaseLifecycle lifecycle;
  final String createdAt;
  final String updatedAt;
  final Map<String, String> platformStatuses;

  /// Freeform operator-supplied release notes, surfaced by
  /// `shorebird releases info`. Null when never set.
  final String? notes;

  /// Build provenance as sent by the CLI (`UpdateReleaseMetadata`). Null if the
  /// release predates metadata capture or was created by something that sends
  /// none.
  final Map<String, Object?>? metadata;
}

class PatchRow {
  PatchRow(
    this.id,
    this.appId,
    this.releaseId,
    this.number,
    this.status, {
    this.notes,
    this.metadata,
    this.createdAt,
  });
  final int id;
  final String appId;
  final int releaseId;
  final int number;
  final PatchStatus status;

  /// When the patch was created, ISO-8601 UTC.
  final String? createdAt;

  /// Freeform operator-supplied patch notes, surfaced by
  /// `shorebird patches info`. Null when never set.
  final String? notes;

  /// Build provenance as sent by the CLI (`CreatePatchMetadata`). Null if the
  /// patch predates metadata capture or was created by something that sends
  /// none.
  final Map<String, Object?>? metadata;
}

class ChannelRow {
  ChannelRow(this.id, this.appId, this.name, {this.deleted = false});
  final int id;
  final String appId;
  final String name;

  /// Soft-deleted: hidden from listings and promotion, but patch-check still
  /// answers for it so devices on it keep receiving rollback signals.
  final bool deleted;
}

/// One blob of a patch's asset manifest, content-addressed by its SHA-256.
/// `status` is `pending`, `uploading`, `verified` or `failed`.
class AssetBlobRow {
  AssetBlobRow({
    required this.id,
    required this.patchId,
    required this.hash,
    required this.size,
    required this.token,
    required this.status,
    required this.storageKey,
  });
  final int id;
  final int patchId;
  final String hash;
  final int size;
  final String token;
  final String status;
  final String storageKey;

  bool get verified => status == 'verified';
}

/// A committed asset manifest: one per `(patch, platform)`.
class AssetManifestRow {
  AssetManifestRow({
    required this.patchId,
    required this.platform,
    required this.hash,
    required this.hashSignature,
    required this.assetBytes,
    required this.deviceBytes,
    required this.entryCount,
    required this.storageKey,
  });
  final int patchId;
  final String platform;
  final String hash;
  final String? hashSignature;
  final int assetBytes;
  final int deviceBytes;
  final int entryCount;
  final String storageKey;
}

class ChannelPatchRow {
  ChannelPatchRow({
    required this.id,
    required this.channelId,
    required this.patchId,
    required this.status,
    required this.rolloutBps,
    required this.rolledBack,
    this.rolloutSchedule,
    this.platforms,
  });
  final int id;
  final int channelId;
  final int patchId;
  final ChannelPatchStatus status;

  /// The platforms this row serves, or null for every platform the patch
  /// carries.
  final Set<String>? platforms;

  /// The share of the channel's devices the patch is offered to, in basis
  /// points (hundredths of a percent): 0 to 10000.
  final int rolloutBps;
  final bool rolledBack;

  /// The stored timed schedule (JSON), or null for a fixed rollout. Pass it
  /// back to [Repository.setRollout] as `expectSchedule` to change the row
  /// only if no one else did.
  final String? rolloutSchedule;
}

/// A patch a rollback made active again on [channelId].
class RestoredPatch {
  RestoredPatch(this.channelId, this.patchId, this.number, this.rolloutBps);
  final int channelId;
  final int patchId;
  final int number;

  /// The rollout it was promoted with, in basis points.
  final int rolloutBps;
}

/// What [Repository.rollbackAndRestore] changed.
class RollbackOutcome {
  RollbackOutcome({
    required this.activeChannelIds,
    required this.markedChannelIds,
    required this.restored,
  });

  /// Channels where the patch was active and is now withdrawn and rolled back.
  final List<int> activeChannelIds;

  /// Channels where it was already withdrawn and is now marked rolled back.
  final List<int> markedChannelIds;
  final List<RestoredPatch> restored;

  bool get changed =>
      activeChannelIds.isNotEmpty || markedChannelIds.isNotEmpty;
}

/// One debug-symbols (SBSY) upload: see migration 24.
class SymbolsRow {
  const SymbolsRow({
    required this.id,
    required this.token,
    required this.ownerKind,
    required this.ownerId,
    required this.platform,
    required this.arch,
    required this.format,
    required this.compression,
    required this.size,
    required this.verified,
    required this.storageKey,
  });

  factory SymbolsRow.fromMap(Map<String, Object?> m) => SymbolsRow(
    id: (m['id']! as num).toInt(),
    token: m['token']! as String,
    ownerKind: m['owner_kind']! as String,
    ownerId: (m['owner_id']! as num).toInt(),
    platform: m['platform']! as String,
    arch: m['arch']! as String,
    format: m['format']! as String,
    compression: m['compression']! as String,
    size: (m['size']! as num).toInt(),
    verified: m['status'] == 'verified',
    storageKey: m['storage_key']! as String,
  );

  final int id;
  final String token;
  final String ownerKind;
  final int ownerId;
  final String platform;
  final String arch;
  final String format;
  final String compression;
  final int size;
  final bool verified;
  final String storageKey;
}

class ArtifactRow {
  ArtifactRow({
    required this.id,
    required this.token,
    required this.ownerKind,
    required this.ownerId,
    required this.arch,
    required this.platform,
    required this.hash,
    required this.size,
    required this.hashSignature,
    required this.podfileLockHash,
    required this.canSideload,
    required this.status,
    required this.storageKey,
    required this.createdAt,
    this.signingMode,
    this.signingKeyId,
    this.uploadingAt,
  });
  final int id;
  final String token;
  final String ownerKind;
  final int ownerId;
  final String arch;
  final String platform;
  final String hash;
  final int size;
  final String? hashSignature;
  final String? podfileLockHash;
  final bool canSideload;
  final ArtifactStatus status;
  final String storageKey;

  /// When the current `uploading` claim began, epoch milliseconds; null if the
  /// artifact was never claimed (or was claimed before migration 17).
  final int? uploadingAt;

  /// When the artifact row was created, ISO-8601 UTC. Part of the CLI's
  /// `PatchArtifact` wire contract, which requires it.
  final String createdAt;

  /// `managed`, `customer` or `unsigned` for a release artifact whose build
  /// reported its signing; null otherwise (see migration 14).
  final String? signingMode;

  /// The `signing_keys` row a `managed` artifact's build embeds.
  final int? signingKeyId;
}

/// A managed patch-signing key. [privateKeyEncrypted] never leaves the server.
class SigningKeyRow {
  SigningKeyRow(
    this.id,
    this.orgId,
    this.publicKeyPem,
    this.privateKeyEncrypted,
  );
  final int id;
  final int orgId;
  final String publicKeyPem;
  final String privateKeyEncrypted;
}

class UserRow {
  UserRow(this.id, this.email, this.displayName);
  final int id;
  final String email;
  final String? displayName;
}

class MembershipRow {
  MembershipRow(
    this.orgId,
    this.orgName,
    this.orgType,
    this.role,
    this.createdAt,
    this.updatedAt,
  );
  final int orgId;
  final String orgName;
  final String orgType;
  final String role;
  final String createdAt;
  final String updatedAt;
}

// ---------------------------------------------------------------------------
// Repository — backend-agnostic (Postgres or SQLite via [Db])
// ---------------------------------------------------------------------------

/// A policy epoch: one lifecycle behaviour, one sample.
///
/// WHY THIS IS NOT A GROWING ALLOW-LIST. It used to be a single flat set, and
/// a flat set has one fatal property — adding a revision to it silently POOLS
/// that revision's clients with every earlier one. That is exactly the mistake
/// this shape exists to make impossible: six months from now, adding both
/// revisions to one set would recombine two samples that are not comparable,
/// and nothing would complain.
///
/// Epochs are therefore closed, not extended. The one exception is B, which
/// the owner extended on 2026-11-07 and again on 2026-11-22; its doc comment
/// says what that costs.
enum PolicyEpoch {
  /// CLOSED. Preserved as instrumentation and behavioural evidence; its
  /// clients must never count toward a later epoch's threshold.
  a(
    updaterRevisions: {'f729f958e9be'},
    cell: '2c4443cedd654fad8eebd877bbc215edbdd11615',
    closed: true,
  ),

  /// CURRENT — ACTIVATED 2026-08-27. Collecting from ZERO.
  ///
  /// Activated only after the checklist in `selfhost/MEASUREMENT_MODE.md` was
  /// discharged against a real production specimen, not the Signing fixture:
  /// `killswitch-g15` release 1.9.0+1 (server id 134) cut on this cell, its
  /// PUBLISHED artifact fetched back, `af6e842ccf87` read out of THAT app's
  /// shipped engine bytes, and real `__patch_download__` / `__patch_install__`
  /// rows persisted from a fresh non-rig client
  /// (`e0af82b8-0b05-4e22-a1cd-e10f98870584`) and read back out of the database.
  /// Evidence: `selfhost/evidence/epoch-b-canary/CANARY_EVIDENCE.md`.
  ///
  /// EXPECT `bootLifecycleMetrics` TO BE EMPTY FOR A WHILE. The canary produced
  /// transport events only, and lifecycle rows require a real ambiguous boot.
  /// Zero rows here means "no client has hit a first ambiguity yet", NOT that
  /// activation failed — and an ambiguity must never be manufactured to make
  /// this query non-empty.
  ///
  /// EXTENDED 2026-11-07, BY THE OWNER'S DECISION, against the "closed, not
  /// extended" rule above. `87c198d30f87` (updater route-b-ca91f4b3 head,
  /// pinned by the Flutter 3.47.9 fork's DEPS) also counts toward B, although
  /// it changes retry, flush and delivery behaviour and defaults
  /// `patch_verification` to `install_only`. From then B pooled two client
  /// behaviours. Read its numbers with that in mind, and split by
  /// `updater_revision` when comparing them. `cell` still names B's original
  /// cell; `87c198d30f87` later shipped in the Flutter 3.47 cells through
  /// `54117a2f` (`selfhost/compatibility.yaml`).
  ///
  /// EXTENDED AGAIN 2026-11-22, BY THE OWNER'S DECISION. `a58774ab8a88`
  /// (updater mirror route-b with upstream `91dbbddb958a` merged, pinned by the
  /// Flutter 3.50 fork's DEPS at `52347b61`, shipped in cell `a377ecb7`) also
  /// counts toward B. It is 13 commits ahead of `87c198d30f87`, among them
  /// upstream #453-#455, which change launch reporting and retention, so B now
  /// pools three client behaviours. Split by `updater_revision` when comparing.
  /// It was counted before its engine-side evidence checks (4-6 of
  /// `selfhost/ci/engine_updater_evidence_guard.sh`) were run against it; they
  /// passed the same day (`selfhost/compatibility.yaml`).
  ///
  /// EXTENDED AGAIN 2026-11-22. `64a458f034c8` (updater mirror
  /// `route-b-91dbbdd` after mirror PR #14, pinned by the Flutter 3.50 fork's
  /// DEPS at `09c6f422`, shipped in cell `f2458551`) also counts toward B. It is
  /// the same 3.50 line as `a58774ab8a88`; the only change is mirror #10 and
  /// #11 (bounded diagnostic logs; a proxy refusing CONNECT is a transport
  /// error in the ureq builds, Linux and Windows, not Android or iOS). B now
  /// holds four revisions; on Android and iOS the last two differ only in
  /// diagnostic logging.
  /// Split by `updater_revision` when comparing. The engine-side evidence
  /// checks passed against it (`selfhost/compatibility.yaml`).
  b(
    updaterRevisions: {
      'af6e842ccf87',
      '87c198d30f87',
      'a58774ab8a88',
      '64a458f034c8',
    },
    cell: '4792f0eca461f3761001a1adbe131b4b115e3684',
    closed: false,
  );

  const PolicyEpoch({
    required this.updaterRevisions,
    required this.cell,
    required this.closed,
  });

  /// The revisions whose clients belong to this epoch. Never union these across
  /// epochs — see the class comment.
  final Set<String> updaterRevisions;

  /// The engine cell this epoch's lifecycle behaviour shipped in.
  final String cell;

  /// Whether this epoch is finished collecting.
  final bool closed;
}

/// {@template schema_too_new}
/// Thrown when the database has been migrated by a newer server than this
/// binary implements. Rolling a release back does not roll its schema back, so
/// this is the ordinary consequence of starting an old image against a
/// database a newer one has already upgraded.
///
/// The supported recovery is the one PRODUCTION.md documents and
/// UPGRADE-ROLLBACK-1 certifies: restore the pre-upgrade backup taken with the
/// image you are rolling back to, then start that image.
/// {@endtemplate}
class SchemaTooNewException implements Exception {
  /// {@macro schema_too_new}
  const SchemaTooNewException({required this.applied, required this.known});

  /// The highest migration version recorded in the database.
  final int applied;

  /// The highest migration version this binary implements.
  final int known;

  @override
  String toString() =>
      'database schema is at version $applied but this server implements only '
      'up to $known. It has been migrated by a newer release. Start that '
      'release, or restore the backup taken before the upgrade with the image '
      'you are rolling back to.';
}

/// How long after a patch of a release was withdrawn (rolled back, or
/// superseded) the release cannot be deleted without `?force=true`: devices
/// that have not checked in since learn to drop the patch from its
/// `channel_patches` row, which deleting the release removes. Whole days.
const releaseDeleteGrace = Duration(days: 7);

class Repository {
  Repository(this._db);

  static Future<Repository> open(Config cfg) async {
    final db = await Db.open(cfg);
    final repo = Repository(db);
    await repo._migrate();
    await repo._seed();
    // Only in self-consent mode. With an IdP broker configured, LOGIN_EMAIL is
    // documented as ignored (IDP_SETUP.md, .env.example) and setup.sh's local
    // branch leaves the placeholder `you@example.com` behind, so honoring it
    // here would grant root-org ownership — and with it `POST /admin/users`,
    // which issues an API key for any address — to whoever can present that
    // identity to the IdP.
    if (cfg.idpEnabled) {
      // Skipping the grant only helps a stack that had the IdP configured from
      // its first boot. A stack that ran in self-consent mode first already has
      // the placeholder in `org_members`, and that row outlives the config
      // change: `_auth` resolves an IdP identity through `userByEmail`, so
      // whoever can present `you@example.com` to the broker lands on a root-org
      // owner. Undo the grant we made rather than leaving it for the operator
      // to notice.
      await repo.revokeSeededRootOwner(Config.placeholderLoginEmail);
    } else {
      await repo.ensureRootOwner(cfg.loginEmail);
    }
    return repo;
  }

  final Db _db;
  final _rng = Random.secure();

  /// The underlying database, exposed for read-only analytics queries.
  Db get db => _db;

  Future<void> close() => _db.close();

  /// Readiness probe: true if the database answers a trivial query.
  Future<bool> ping() => _db.ping();

  Future<List<Map<String, Object?>>> _q(
    String sql, [
    Map<String, Object?> params = const {},
  ]) => _db.query(sql, params);

  static String _ts(Object? v) =>
      v is DateTime ? v.toUtc().toIso8601String() : v.toString();

  int _int(Object? v) => (v as num).toInt();

  /// Ordered schema migrations. Version 1 is the idempotent baseline (safe to
  /// run against an already-populated database). Add new versions below; each
  /// runs once, in its own transaction, and is recorded in `schema_migrations`.
  static List<(int, List<String>)> get _migrations => [
    (1, _v1Baseline),
    (
      2,
      [
        '''CREATE TABLE IF NOT EXISTS invitations(
              token TEXT PRIMARY KEY,
              org_id INTEGER NOT NULL REFERENCES organizations(id),
              email TEXT NOT NULL, role TEXT NOT NULL,
              created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              expires_at TIMESTAMPTZ NOT NULL, accepted_at TIMESTAMPTZ)''',
      ],
    ),
    (3, _v3Indexes),
    (
      4,
      [
        // CSRF state for the external-IdP broker flow. Persisted (not in
        // process memory) so it survives restarts and works across replicas.
        '''CREATE TABLE IF NOT EXISTS idp_states(
              state TEXT PRIMARY KEY, continue_url TEXT NOT NULL,
              expires_at TIMESTAMPTZ NOT NULL)''',
      ],
    ),
    (
      5,
      [
        // Release/patch notes. The wire contract already carried a `notes`
        // field on both DTOs and `shorebird releases info` / `patches info`
        // already print it — there was just never anywhere to store it, so it
        // was hardcoded null on every response. Deliberately plain `ALTER
        // TABLE ADD COLUMN` with no `IF NOT EXISTS`: SQLite doesn't support
        // that clause, and a versioned migration runs exactly once anyway.
        'ALTER TABLE releases ADD COLUMN notes TEXT',
        'ALTER TABLE patches ADD COLUMN notes TEXT',
      ],
    ),
    (
      6,
      [
        // Optional per-org email-domain allowlist, stored as a comma-separated
        // list of lowercase domains. NULL/empty means unrestricted, which is
        // every org's default — so an existing deployment is unaffected.
        'ALTER TABLE organizations ADD COLUMN allowed_email_domains TEXT',
      ],
    ),
    (
      7,
      [
        // Build provenance. The CLI already sends a `metadata` blob on every
        // release status update and patch creation (Flutter/Shorebird versions,
        // OS, Xcode version, flags used, build timings) — the server simply
        // discarded it. Stored as JSON text rather than Postgres JSONB so the
        // same column works on the SQLite backend.
        'ALTER TABLE releases ADD COLUMN metadata TEXT',
        'ALTER TABLE patches ADD COLUMN metadata TEXT',
      ],
    ),
    (
      8,
      [
        // Crash reports posted by devices. Shorebird's boot-crash detection
        // already rolls a bad patch back, but the stack trace that explains WHY
        // never leaves the device — the CLI only emits symbols for third-party
        // crash tools. This is the store behind zero-config crash reporting:
        // reports land keyed to (app, release_version, patch_number, arch) so a
        // symbol set retained for the same tuple can resolve them later.
        //
        // `raw` keeps the exact payload. Everything else is a projection for
        // querying, mirroring how `events` is shaped — the same reasoning
        // applies (a device wire format we do not control should be stored
        // verbatim and indexed opportunistically).
        //
        // dedupe_key is UNIQUE: crash reporters retry, and a device that cannot
        // reach the server buffers and re-posts. Without it a single crash loop
        // would flood the table.
        '''CREATE TABLE IF NOT EXISTS crash_reports(
              id SERIAL PRIMARY KEY, dedupe_key TEXT UNIQUE, raw TEXT NOT NULL,
              app_id TEXT, client_id TEXT, release_version TEXT,
              patch_number INTEGER, platform TEXT, arch TEXT,
              kind TEXT, message TEXT, stack TEXT, ts BIGINT,
              received_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
        'CREATE INDEX IF NOT EXISTS crash_reports_app_idx ON crash_reports(app_id)',
        'CREATE INDEX IF NOT EXISTS crash_reports_tuple_idx '
            'ON crash_reports(app_id, release_version, patch_number)',
      ],
    ),
    (
      9,
      [
        // Boot-lifecycle observations. The device already reports TERMINAL
        // outcomes (`__patch_install_failure__`), which is survivor bias: we
        // hear about patches that were retired and never about the ones that
        // hit one ambiguous unfinished boot and then recovered. The retry
        // threshold cannot be justified from retirements alone, because the
        // recoveries are exactly what justify HAVING a threshold.
        //
        // These columns are extracted from the raw body for queryability. They
        // are all nullable and unset for every pre-existing event type, so a
        // deployment that never receives a lifecycle event is unaffected.
        'ALTER TABLE events ADD COLUMN outcome TEXT',
        'ALTER TABLE events ADD COLUMN ambiguous_attempt_count INTEGER',
        'ALTER TABLE events ADD COLUMN boot_failure_threshold INTEGER',
        // Retained even though policy currently IGNORES boot age, so we can
        // later determine whether a 40ms unfinished boot and a 40-day stale
        // breadcrumb are the same population BEFORE changing the age rule.
        'ALTER TABLE events ADD COLUMN boot_started_at BIGINT',
        'CREATE INDEX IF NOT EXISTS events_lifecycle_idx '
            'ON events(app_id, release_version, patch_number, outcome)',
      ],
    ),
    (
      10,
      [
        // The updater revision that produced the event. Eligibility for
        // lifecycle-policy analysis is a property of the BEHAVIOUR-BEARING CLIENT
        // CODE — whether it shipped the event-loss fixes — and inferring that from
        // an app release version is a proxy that only holds for one app.
        'ALTER TABLE events ADD COLUMN updater_revision TEXT',
        'CREATE INDEX IF NOT EXISTS events_updater_rev_idx '
            'ON events(app_id, updater_revision)',
      ],
    ),
    (
      11,
      [
        // Makes `audit_log` a queryable record of control-plane MUTATIONS
        // rather than a scattering of free-text notes.
        //
        // The columns an operator has to be able to answer from, without
        // reconstructing anything from database side effects: who acted, on
        // which app/release/patch, with what outcome, and which request caused
        // it. `action`, `actor`, `target` and `detail` are unchanged, so every
        // pre-existing row still reads.
        //
        // All nullable. A row with `result IS NULL` is either a pre-migration
        // row or a DETAIL row — a sub-fact of the request named by its
        // `request_id`, not that request's outcome. Only `result IS NOT NULL`
        // rows are request-outcome events, and there is exactly one per
        // audited mutating request.
        'ALTER TABLE audit_log ADD COLUMN request_id TEXT',
        'ALTER TABLE audit_log ADD COLUMN route TEXT',
        'ALTER TABLE audit_log ADD COLUMN method TEXT',
        'ALTER TABLE audit_log ADD COLUMN actor_id INTEGER',
        'ALTER TABLE audit_log ADD COLUMN actor_credential TEXT',
        'ALTER TABLE audit_log ADD COLUMN app_id TEXT',
        'ALTER TABLE audit_log ADD COLUMN release_id INTEGER',
        'ALTER TABLE audit_log ADD COLUMN patch_id INTEGER',
        'ALTER TABLE audit_log ADD COLUMN patch_number INTEGER',
        'ALTER TABLE audit_log ADD COLUMN track TEXT',
        'ALTER TABLE audit_log ADD COLUMN result TEXT',
        'ALTER TABLE audit_log ADD COLUMN http_status INTEGER',
        // The access paths `GET /admin/audit` exposes. `(action, id)` carries
        // the ceiling control: "no `patch.create` row above id N".
        'CREATE INDEX IF NOT EXISTS audit_log_action_id ON audit_log(action, id)',
        'CREATE INDEX IF NOT EXISTS audit_log_app ON audit_log(app_id, id)',
        'CREATE INDEX IF NOT EXISTS audit_log_release ON audit_log(release_id, id)',
        'CREATE INDEX IF NOT EXISTS audit_log_patch ON audit_log(patch_id, id)',
        'CREATE INDEX IF NOT EXISTS audit_log_request ON audit_log(request_id)',
      ],
    ),
    (
      12,
      [
        // Identity and tenancy mutations become first-class audit outcomes
        // too — who was invited, whose role changed, which app someone was
        // given access to, which credential was issued. That state decides who
        // may mutate releases and patches at all, so recording it as an
        // untyped free-text note was the weakest link in the trail.
        //
        // An identity mutation's SUBJECT is not an app/release/patch, so it
        // needs its own columns. `target` already existed as free text; paired
        // with `target_kind` it becomes queryable, and a row without
        // `target_kind` is a legacy note whose `target` nobody can type.
        'ALTER TABLE audit_log ADD COLUMN org_id INTEGER',
        'ALTER TABLE audit_log ADD COLUMN target_kind TEXT',
        'CREATE INDEX IF NOT EXISTS audit_log_org ON audit_log(org_id, id)',
        'CREATE INDEX IF NOT EXISTS audit_log_target '
            'ON audit_log(target_kind, target, id)',
      ],
    ),
    (
      13,
      [
        // Channel delete is a SOFT delete. `channel_patches` references
        // `channels(id)`, and cascading would erase deployment history along
        // with the rollback signal: devices still on a deleted channel could
        // never again be told to revert a patch. See
        // selfhost/upstream/ADOPTION-1.6.123.md §5.
        'ALTER TABLE channels ADD COLUMN deleted_at TIMESTAMPTZ',
      ],
    ),
    (
      14,
      [
        // Managed patch signing (upstream 1.6.138). One RSA key per ORGANIZATION,
        // created on the first `GET /apps/{app}/signing-key` (upstream's client
        // documents "the organization's key"). `private_key_enc` is a JWE, never
        // plaintext, and no route returns it.
        '''CREATE TABLE IF NOT EXISTS signing_keys(
              id SERIAL PRIMARY KEY,
              org_id INTEGER NOT NULL REFERENCES organizations(id),
              public_key_pem TEXT NOT NULL,
              private_key_enc TEXT NOT NULL,
              created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              UNIQUE(org_id))''',
        // How a release artifact's build is signed: `managed`, `customer` or
        // `unsigned`; NULL for every artifact registered before this migration
        // or by a CLI that does not report signing. NULL means "embeds no
        // Shorebird-managed key", so its patches are never server-signed.
        'ALTER TABLE artifacts ADD COLUMN signing_mode TEXT',
        'ALTER TABLE artifacts ADD COLUMN signing_key_id INTEGER',
      ],
    ),
    (
      15,
      [
        // PKCE (RFC 7636): the S256 code challenge a login asked for, kept with
        // the auth code (and across the external-IdP round trip) so `/token`
        // can check the verifier. NULL for a login that sent none (older CLIs).
        'ALTER TABLE auth_codes ADD COLUMN code_challenge TEXT',
        'ALTER TABLE idp_states ADD COLUMN code_challenge TEXT',
      ],
    ),
    (
      16,
      [
        // The `CRASH_RETENTION_DAYS` sweep filters on received_at; without
        // this every hourly run is a sequential scan.
        'CREATE INDEX IF NOT EXISTS crash_reports_received_idx '
            'ON crash_reports(received_at)',
      ],
    ),
    (
      17,
      [
        // When the current `uploading` claim began, epoch milliseconds. Without
        // it a process killed mid-write leaves the artifact `uploading` with
        // nothing to tell that apart from a commit still running, so the token
        // is stuck. Null on a row that has never been claimed, and on one
        // claimed by a replica that predates this migration: reclaim starts
        // that row's clock the first time a request sees it, so a live claim
        // from an old replica is not stolen at once.
        //
        // `claim` is the owner's fence: a random value set when the claim is
        // taken. Every later change to a claimed row names it, so a holder
        // whose claim was reclaimed cannot reset, verify or fail the new
        // owner's artifact.
        'ALTER TABLE artifacts ADD COLUMN uploading_at BIGINT',
        'ALTER TABLE artifacts ADD COLUMN claim TEXT',
      ],
    ),
    (
      18,
      [
        // Why a `channel_patches` row was withdrawn. Set only by promote's
        // supersede UPDATE; an operator's withdraw, a rollback and a channel
        // restore leave it false. A rollback of the patch that superseded a row
        // restores only rows with this set, so a patch an operator pulled is
        // never brought back by an unrelated rollback. Every existing row
        // defaults to false: nothing withdrawn before this migration is ever
        // restored automatically.
        'ALTER TABLE channel_patches ADD COLUMN superseded BOOLEAN NOT NULL DEFAULT false',
      ],
    ),
    (
      19,
      [
        // A rollout in basis points (hundredths of a percent), so that
        // `--rollout 12.5` and the other multiples of 0.01 the CLI accepts
        // are expressible. `rollout` (whole percent) is still written beside
        // it, for pods of an older release still running during a rolling
        // upgrade; see `effectiveRolloutBps`. Backfilled from `rollout`, which
        // gives every existing row the same bucket threshold it had.
        'ALTER TABLE channel_patches ADD COLUMN rollout_bps INTEGER',
        'UPDATE channel_patches SET rollout_bps = rollout * 100',
      ],
    ),
    (
      20,
      [
        // The build history: one row per platform of each `shorebird release`
        // or `shorebird patch` run, as the CLI reports it (POST
        // /apps/{app}/runs). Never holds logs, paths or dart-define values;
        // the CLI sends hashes.
        '''CREATE TABLE IF NOT EXISTS build_runs(
              id SERIAL PRIMARY KEY, app_id TEXT NOT NULL,
              run_id TEXT NOT NULL, command TEXT NOT NULL,
              platform TEXT NOT NULL, outcome TEXT NOT NULL, reason TEXT,
              release_id INTEGER, patch_id INTEGER,
              started_at TEXT NOT NULL, duration_ms BIGINT NOT NULL,
              dry_run BOOLEAN NOT NULL DEFAULT false,
              metadata TEXT, build_flags TEXT,
              created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              UNIQUE(app_id, run_id, platform))''',
        'CREATE INDEX IF NOT EXISTS build_runs_app ON build_runs(app_id, id)',
      ],
    ),
    (
      21,
      [
        // A timed rollout (upstream 1.6.144 `--rollout-steps`): the schedule
        // as JSON (steps, weekend pause, time zone, start). The rollout is
        // computed from it whenever it is read (see `effectiveRolloutBps`),
        // so nothing has to advance it. `rollout_bps` keeps the first step's
        // value, which is what an older reader of the row sees. NULL is a
        // fixed rollout.
        'ALTER TABLE channel_patches ADD COLUMN rollout_schedule TEXT',
      ],
    ),
    (
      22,
      [
        // One live artifact per patch, architecture and platform (a release may
        // hold several of one kind): two
        // concurrent `--add-to-patch` of the same architecture cannot both
        // land. Failed uploads are left out, since a retry registers a new
        // artifact beside the failed one.
        // A database the old check-then-insert raced on may already hold two:
        // keep the lowest id live (what an unordered lookup most likely
        // served) and mark the rest failed, so the index can be built.
        "UPDATE artifacts SET status = 'failed' WHERE owner_kind = 'patch' "
            "AND status <> 'failed' AND id > (SELECT MIN(a2.id) FROM artifacts a2 "
            'WHERE a2.owner_kind = artifacts.owner_kind '
            'AND a2.owner_id = artifacts.owner_id AND a2.arch = artifacts.arch '
            "AND a2.platform = artifacts.platform AND a2.status <> 'failed')",
        'CREATE UNIQUE INDEX IF NOT EXISTS artifacts_one_live '
            "ON artifacts(owner_kind, owner_id, arch, platform) WHERE owner_kind = 'patch' AND status <> 'failed'",
      ],
    ),
    (
      23,
      [
        // Upstream 1.6.149 `shorebird apps archive`: when the app was archived,
        // NULL while it is live. An archived app serves no patches and takes
        // no new release or patch; nothing is deleted, so unarchiving restores
        // it as it was. Older pods ignore the column and keep serving it
        // during a rolling upgrade.
        'ALTER TABLE apps ADD COLUMN archived_at TIMESTAMPTZ',
      ],
    ),
    (
      // Debug symbols (SBSY) the CLI uploads after a release or patch. Kept out
      // of `artifacts` so a symbols upload can never gate a release's or a
      // patch's readiness. One row per owner, platform, arch and format: a
      // second upload of the same four replaces the first once it verifies.
      24,
      [
        '''CREATE TABLE IF NOT EXISTS symbols(
              id SERIAL PRIMARY KEY,
              token TEXT UNIQUE NOT NULL,
              owner_kind TEXT NOT NULL,
              owner_id INTEGER NOT NULL,
              platform TEXT NOT NULL,
              arch TEXT NOT NULL,
              format TEXT NOT NULL,
              compression TEXT NOT NULL,
              size BIGINT NOT NULL,
              status TEXT NOT NULL,
              storage_key TEXT NOT NULL,
              created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
        // One verified file per target. Pending rows may overlap, so a
        // re-upload never disturbs the verified file until its own bytes are
        // verified and swapped in.
        'CREATE UNIQUE INDEX IF NOT EXISTS symbols_one_verified '
            'ON symbols(owner_kind, owner_id, platform, arch, format) '
            "WHERE status = 'verified'",
      ],
    ),
    (
      25,
      [
        // Per-platform rollout and rollback state for a patch that carries
        // several platforms' artifacts: the platforms a `channel_patches` row
        // serves, comma-separated and sorted. NULL (every row until a
        // `platforms` request splits one) means every platform the patch
        // carries, so existing rows and an omitted `platforms` behave as they
        // always did. Forward-only; undo by restoring a backup.
        'ALTER TABLE channel_patches ADD COLUMN platforms TEXT',
      ],
    ),
    (
      26,
      [
        // Asset patching (selfhost/ASSET_PATCHING.md). Blobs are content
        // addressed per patch and shared by every platform of it; `token` is
        // the resumable upload session.
        '''CREATE TABLE IF NOT EXISTS patch_asset_blobs(
              id SERIAL PRIMARY KEY,
              patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
              hash TEXT NOT NULL, size BIGINT NOT NULL,
              token TEXT UNIQUE NOT NULL,
              status TEXT NOT NULL,
              storage_key TEXT,
              created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              UNIQUE(patch_id, hash))''',
        // A declared plan: the promote guard's input. A platform is pending
        // while it has a plan row and no manifest row.
        '''CREATE TABLE IF NOT EXISTS patch_asset_plans(
              patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
              platform TEXT NOT NULL,
              declared_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              PRIMARY KEY (patch_id, platform))''',
        '''CREATE TABLE IF NOT EXISTS patch_asset_manifests(
              patch_id INTEGER NOT NULL REFERENCES patches(id) ON DELETE CASCADE,
              platform TEXT NOT NULL,
              manifest_hash TEXT NOT NULL, hash_signature TEXT,
              asset_bytes BIGINT NOT NULL,
              device_bytes BIGINT NOT NULL,
              entry_count INTEGER NOT NULL,
              storage_key TEXT NOT NULL,
              committed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
              PRIMARY KEY (patch_id, platform))''',
        // Which blobs a manifest references: the blob route serves only these.
        '''CREATE TABLE IF NOT EXISTS patch_asset_manifest_entries(
              patch_id INTEGER NOT NULL, platform TEXT NOT NULL,
              key TEXT NOT NULL, hash TEXT NOT NULL,
              PRIMARY KEY (patch_id, platform, key),
              FOREIGN KEY (patch_id, platform)
                REFERENCES patch_asset_manifests(patch_id, platform)
                ON DELETE CASCADE,
              FOREIGN KEY (patch_id, hash)
                REFERENCES patch_asset_blobs(patch_id, hash))''',
      ],
    ),
    (
      27,
      [
        // `shorebird releases production`: a platform's production setting,
        // set by a person or an API key. A row exists only for `production`
        // and `not_production`; `automatic` (the default) has none. Forward
        // only; undo by restoring a backup.
        '''CREATE TABLE IF NOT EXISTS release_platform_production(
              release_id INTEGER NOT NULL REFERENCES releases(id),
              platform TEXT NOT NULL, setting TEXT NOT NULL,
              PRIMARY KEY(release_id, platform))''',
      ],
    ),
    (
      28,
      [
        // The on-device updater's own crash report (`POST /patches/crashes`):
        // native frames as image + offset rather than a text stack, plus the
        // updater's dedup hash, signal and exception class. Additive; rows
        // from `POST /crashes` leave all four NULL. `frames` is the JSON array
        // as received (validated at ingest).
        'ALTER TABLE crash_reports ADD COLUMN frames TEXT',
        'ALTER TABLE crash_reports ADD COLUMN dedup_hash TEXT',
        'ALTER TABLE crash_reports ADD COLUMN signal INTEGER',
        'ALTER TABLE crash_reports ADD COLUMN exception_class_id INTEGER',
      ],
    ),
  ];

  /// Indexes for the access paths that would otherwise scan. `events` is the
  /// hot one: it grows with device count x check frequency and backs every
  /// analytics query.
  static const List<String> _v3Indexes = [
    'CREATE INDEX IF NOT EXISTS events_app_ts ON events(app_id, ts)',
    'CREATE INDEX IF NOT EXISTS events_app_client ON events(app_id, client_id)',
    'CREATE INDEX IF NOT EXISTS events_app_type_ts ON events(app_id, type, ts)',
    'CREATE INDEX IF NOT EXISTS events_app_release ON events(app_id, release_version)',
    'CREATE INDEX IF NOT EXISTS artifacts_owner ON artifacts(owner_kind, owner_id)',
    'CREATE INDEX IF NOT EXISTS channel_patches_channel_status ON channel_patches(channel_id, status)',
    'CREATE INDEX IF NOT EXISTS channel_patches_patch ON channel_patches(patch_id)',
    'CREATE INDEX IF NOT EXISTS patches_release ON patches(release_id)',
    'CREATE INDEX IF NOT EXISTS patches_app ON patches(app_id)',
    'CREATE INDEX IF NOT EXISTS releases_app ON releases(app_id)',
    'CREATE INDEX IF NOT EXISTS apps_org ON apps(org_id)',
    'CREATE INDEX IF NOT EXISTS api_keys_user ON api_keys(user_id)',
    'CREATE INDEX IF NOT EXISTS org_members_user ON org_members(user_id)',
    'CREATE INDEX IF NOT EXISTS app_collaborators_user ON app_collaborators(user_id)',
    'CREATE INDEX IF NOT EXISTS rate_limits_window ON rate_limits(window_start)',
  ];

  /// Runs the boot migrations. Visible so a test can drive it against a
  /// recording [Db]; production code reaches it through [open].
  @visibleForTesting
  Future<void> migrate() => _migrate();

  /// High half of the advisory-lock key [_lockPatch] builds (its low half is
  /// the patch id), so it cannot meet [migrationLockKey].
  static const _patchLockClass = 0x504c5243;

  /// Serializes the transactions that split, narrow or write the channel rows
  /// of one patch for the rest of transaction [s]. Postgres only: SQLite
  /// already serializes transactions.
  ///
  /// A `platforms` request reads a row and then splits it. Under READ COMMITTED
  /// two such requests for different platforms of the same patch both read the
  /// unsplit row, and the second one's write is lost: both answer 200 and the
  /// other platform stays live. Taking this lock first makes the second wait,
  /// and every read after it sees the first's commit.
  Future<void> _lockPatch(DbSession s, int patchId) async {
    if (_db.dialect != Dialect.postgres) return;
    await s.query('SELECT pg_advisory_xact_lock(@k)', {
      'k': (_patchLockClass << 32) | patchId,
    });
  }

  /// Key of the Postgres advisory lock that serializes migrations.
  static const migrationLockKey = 0x5348524d;

  /// Takes the migration lock for the rest of transaction [s]. Postgres only:
  /// SQLite is a single file, and [SqliteDb] already serializes transactions.
  ///
  /// Without it, replicas booting together (`--scale server=N`, or a restart
  /// racing a rolling upgrade) each read the same `applied` set and then race
  /// to run the same DDL; the losers crash on a duplicate object or on the
  /// `schema_migrations` primary key. The lock is transaction-scoped, so it
  /// cannot outlive a crashed replica or leak through the connection pool.
  /// There is deliberately no lock_timeout: a replica queued behind a long
  /// migration should wait for it, and an orchestrator healthcheck decides how
  /// long is too long.
  Future<void> _lockMigrations(DbSession s) async {
    if (_db.dialect != Dialect.postgres) return;
    await s.query('SELECT pg_advisory_xact_lock(@k)', {'k': migrationLockKey});
  }

  Future<void> _migrate() async {
    await _db.tx((s) async {
      await _lockMigrations(s);
      await s.query(
        'CREATE TABLE IF NOT EXISTS schema_migrations('
        'version INTEGER PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())',
      );
    });
    final applied = (await _q(
      'SELECT version FROM schema_migrations',
    )).map((m) => _int(m['version'])).toSet();

    // A database migrated by a NEWER server than this one. The migration loop
    // below simply skips versions it does not know, so without this the old
    // binary boots, answers /healthz AND /readyz with 200, serves every table
    // the newer schema did not touch -- and 500s the device update path.
    // Measured 2026-09-06 against a schema this binary did not implement:
    // healthz 200, readyz 200, apps 200, releases 200, patches/check 500.
    // An orchestrator sees a ready server; every device sees a broken one.
    //
    // Refusing to boot is the safer failure. A control plane that cannot serve
    // patch checks must not be in rotation, and being down is visible in a way
    // that a 500 on one route is not.
    final maxKnown = _migrations.fold<int>(0, (a, m) => m.$1 > a ? m.$1 : a);
    final maxApplied = applied.fold<int>(0, (a, v) => v > a ? v : a);
    if (maxApplied > maxKnown) {
      throw SchemaTooNewException(applied: maxApplied, known: maxKnown);
    }

    for (final (version, statements) in _migrations) {
      if (applied.contains(version)) continue;
      final ran = await _db.tx((s) async {
        await _lockMigrations(s);
        // Another replica may have applied it while this one waited.
        final done = await s.query(
          'SELECT 1 FROM schema_migrations WHERE version = @v',
          {'v': version},
        );
        if (done.isNotEmpty) return false;
        for (final stmt in statements) {
          await s.query(stmt);
        }
        await s.query('INSERT INTO schema_migrations(version) VALUES (@v)', {
          'v': version,
        });
        return true;
      });
      if (ran) logInfo('applied schema migration', {'version': version});
    }
  }

  static const List<String> _v1Baseline = [
    '''CREATE TABLE IF NOT EXISTS users(
          id SERIAL PRIMARY KEY, email TEXT UNIQUE NOT NULL,
          display_name TEXT, created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS api_keys(
          key TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
          created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS organizations(
          id SERIAL PRIMARY KEY, name TEXT NOT NULL, org_type TEXT NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS org_members(
          org_id INTEGER NOT NULL REFERENCES organizations(id),
          user_id INTEGER NOT NULL REFERENCES users(id),
          role TEXT NOT NULL, PRIMARY KEY(org_id, user_id))''',
    '''CREATE TABLE IF NOT EXISTS apps(
          app_id TEXT PRIMARY KEY, display_name TEXT NOT NULL,
          org_id INTEGER NOT NULL REFERENCES organizations(id),
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS app_collaborators(
          app_id TEXT NOT NULL REFERENCES apps(app_id),
          user_id INTEGER NOT NULL REFERENCES users(id),
          role TEXT NOT NULL, PRIMARY KEY(app_id, user_id))''',
    '''CREATE TABLE IF NOT EXISTS releases(
          id SERIAL PRIMARY KEY, app_id TEXT NOT NULL, version TEXT NOT NULL,
          flutter_revision TEXT, flutter_version TEXT, display_name TEXT,
          lifecycle TEXT NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE(app_id, version))''',
    '''CREATE TABLE IF NOT EXISTS release_platform_status(
          release_id INTEGER NOT NULL REFERENCES releases(id),
          platform TEXT NOT NULL, status TEXT NOT NULL,
          PRIMARY KEY(release_id, platform))''',
    '''CREATE TABLE IF NOT EXISTS patches(
          id SERIAL PRIMARY KEY, app_id TEXT NOT NULL,
          release_id INTEGER NOT NULL REFERENCES releases(id),
          number INTEGER NOT NULL, status TEXT NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE(release_id, number))''',
    '''CREATE TABLE IF NOT EXISTS channels(
          id SERIAL PRIMARY KEY, app_id TEXT NOT NULL, name TEXT NOT NULL,
          UNIQUE(app_id, name))''',
    '''CREATE TABLE IF NOT EXISTS channel_patches(
          id SERIAL PRIMARY KEY, channel_id INTEGER NOT NULL REFERENCES channels(id),
          patch_id INTEGER NOT NULL REFERENCES patches(id),
          status TEXT NOT NULL, rollout INTEGER NOT NULL DEFAULT 100,
          rolled_back BOOLEAN NOT NULL DEFAULT false,
          promoted_at TIMESTAMPTZ NOT NULL DEFAULT now(), withdrawn_at TIMESTAMPTZ)''',
    '''CREATE TABLE IF NOT EXISTS artifacts(
          id SERIAL PRIMARY KEY, token TEXT UNIQUE NOT NULL,
          owner_kind TEXT NOT NULL, owner_id INTEGER NOT NULL,
          arch TEXT NOT NULL, platform TEXT NOT NULL, hash TEXT NOT NULL,
          size INTEGER NOT NULL, hash_signature TEXT, podfile_lock_hash TEXT,
          can_sideload BOOLEAN NOT NULL DEFAULT false, status TEXT NOT NULL,
          storage_key TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS events(
          id SERIAL PRIMARY KEY, dedupe_key TEXT UNIQUE, raw TEXT NOT NULL,
          app_id TEXT, client_id TEXT, type TEXT, patch_number INTEGER,
          platform TEXT, arch TEXT, release_version TEXT, ts BIGINT,
          received_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS audit_log(
          id SERIAL PRIMARY KEY, actor TEXT, action TEXT NOT NULL,
          target TEXT, detail TEXT, created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    '''CREATE TABLE IF NOT EXISTS auth_codes(
          code TEXT PRIMARY KEY, email TEXT NOT NULL, expires_at TIMESTAMPTZ NOT NULL)''',
    '''CREATE TABLE IF NOT EXISTS refresh_tokens(
          token TEXT PRIMARY KEY, email TEXT NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    // Server-wide singleton settings (e.g. the persisted OAuth signing key),
    // so a restart / a second node reuses the same values.
    '''CREATE TABLE IF NOT EXISTS settings(
          key TEXT PRIMARY KEY, value TEXT NOT NULL,
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now())''',
    // Fixed-window rate-limit counters shared across nodes.
    '''CREATE TABLE IF NOT EXISTS rate_limits(
          bucket TEXT NOT NULL, window_start BIGINT NOT NULL, count INTEGER NOT NULL,
          PRIMARY KEY(bucket, window_start))''',
  ];

  /// Replicas booting together against an empty database all get here once
  /// the migration lock frees, so each insert tolerates the row another
  /// replica just wrote (migration_lock_pg_test.dart). Only the replica whose
  /// insert landed moves the id sequence, so a loser can't rewind it past an id
  /// handed out since.
  Future<void> _seed() async {
    final org = await _q('SELECT id FROM organizations WHERE id = 1');
    if (org.isEmpty) {
      // A default personal org (id 1) + a default owner user, so the bootstrap
      // API key maps to a real membership. Multi-tenant users are added later.
      final inserted = await _q(
        "INSERT INTO organizations(id, name, org_type) VALUES (1, 'self-host', 'personal') "
        'ON CONFLICT DO NOTHING RETURNING id',
      );
      if (inserted.isNotEmpty && _db.dialect == Dialect.postgres) {
        await _q("SELECT setval('organizations_id_seq', 1, true)");
      }
    }
    final user = await _q('SELECT id FROM users WHERE id = 1');
    if (user.isEmpty) {
      final inserted = await _q(
        "INSERT INTO users(id, email, display_name) VALUES (1, 'owner@self-host.local', 'Owner') "
        'ON CONFLICT DO NOTHING RETURNING id',
      );
      if (inserted.isEmpty) {
        // Either another replica just seeded user 1, or a different user
        // already holds the seed address.
        if ((await _q('SELECT id FROM users WHERE id = 1')).isEmpty) {
          throw StateError(
            'Cannot seed user 1: another user already has the email '
            'owner@self-host.local.',
          );
        }
      } else if (_db.dialect == Dialect.postgres) {
        await _q("SELECT setval('users_id_seq', 1, true)");
      }
      await _q(
        "INSERT INTO org_members(org_id, user_id, role) VALUES (1, 1, 'owner') ON CONFLICT DO NOTHING",
      );
    }
  }

  /// Makes [email] — the `LOGIN_EMAIL` the bootstrap key authenticates as — an
  /// owner of the root org (id 1).
  ///
  /// `_seed` hardcodes `owner@self-host.local` as user 1, but `setup.sh` writes
  /// a `LOGIN_EMAIL` of its own. Without this, signing in through `/login` with
  /// the bootstrap key produces a *different* user in a personal org, who is
  /// then refused by the operator-only routes (`POST /admin/users`) that the
  /// login page itself points at. Idempotent, and safe to run against an
  /// existing database.
  /// Runs on every boot, so it must grant exactly once per address and then
  /// never again — otherwise it silently undoes a deliberate demotion, or
  /// re-admits an operator who was removed from the org (offboarding), simply
  /// because `LOGIN_EMAIL` still names them. A marker in `settings` records
  /// that this address has had its grant, so membership after that belongs
  /// entirely to the API.
  Future<void> ensureRootOwner(String email) async {
    if (email.isEmpty) return;
    final marker = 'root_owner_seeded:$email';
    if (await getSetting(marker) != null) return;
    final user = await userByEmail(email) ?? await upsertUser(email, null);
    await _q(
      "INSERT INTO org_members(org_id, user_id, role) VALUES (1, @u, 'owner') "
      'ON CONFLICT(org_id, user_id) DO NOTHING',
      {'u': user.id},
    );
    await _q(
      "INSERT INTO settings(key, value) VALUES (@k, 'true') "
      'ON CONFLICT(key) DO NOTHING',
      {'k': marker},
    );
  }

  /// Undoes an [ensureRootOwner] grant for [email], for the enable-the-IdP-later
  /// path where a placeholder address must not keep root-org ownership.
  ///
  /// Gated on the same `settings` marker [ensureRootOwner] writes, so it only
  /// removes membership *this code* granted. An address deliberately made an
  /// owner through the API has no marker and is left alone — otherwise every
  /// boot would silently offboard a legitimate operator who happens to share
  /// the address. User 1 is never touched: it is the identity the bootstrap
  /// `API_KEY` maps to, so dropping its membership would lock out the key.
  Future<void> revokeSeededRootOwner(String email) async {
    if (email.isEmpty) return;
    final marker = 'root_owner_seeded:$email';
    if (await getSetting(marker) == null) return;
    final user = await userByEmail(email);
    if (user != null && user.id != 1) {
      await _q('DELETE FROM org_members WHERE org_id = 1 AND user_id = @u', {
        'u': user.id,
      });
    }
    await _q('DELETE FROM settings WHERE key = @k', {'k': marker});
  }

  String _uuid() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    String hex(int a, int c) =>
        b.sublist(a, c).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  String newToken() => List<int>.generate(
    16,
    (_) => _rng.nextInt(256),
  ).map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  // ---- Auth / users ----

  /// Resolves an API key to its user id. The bootstrap key maps to user 1.
  Future<int?> userIdForApiKey(String key) async {
    final r = await _q('SELECT user_id FROM api_keys WHERE key = @k', {
      'k': key,
    });
    if (r.isEmpty) return null;
    return _int(r.first['user_id']);
  }

  Future<UserRow?> userById(int id) async {
    final r = await _q('SELECT * FROM users WHERE id = @id', {'id': id});
    if (r.isEmpty) return null;
    final m = r.first;
    return UserRow(
      _int(m['id']),
      m['email'] as String,
      m['display_name'] as String?,
    );
  }

  Future<UserRow> upsertUser(String email, String? displayName) async {
    final r = await _q(
      'INSERT INTO users(email, display_name) VALUES (@e, @d) '
      'ON CONFLICT(email) DO UPDATE SET display_name = COALESCE(EXCLUDED.display_name, users.display_name) '
      'RETURNING id, email, display_name',
      {'e': email, 'd': displayName},
    );
    final m = r.first;
    final user = UserRow(
      _int(m['id']),
      m['email'] as String,
      m['display_name'] as String?,
    );
    // On first sight, give the user a personal org + owner membership.
    final existing = await _q('SELECT 1 FROM org_members WHERE user_id = @u', {
      'u': user.id,
    });
    if (existing.isEmpty) {
      final org = await _q(
        "INSERT INTO organizations(name, org_type) VALUES (@n, 'personal') RETURNING id",
        {'n': email},
      );
      await _q(
        "INSERT INTO org_members(org_id, user_id, role) VALUES (@o, @u, 'owner')",
        {'o': org.first['id'], 'u': user.id},
      );
    }
    return user;
  }

  Future<String> createApiKey(int userId) async {
    final key = 'sb_api_${newToken()}${newToken()}';
    await _q('INSERT INTO api_keys(key, user_id) VALUES (@k, @u)', {
      'k': key,
      'u': userId,
    });
    return key;
  }

  Future<UserRow?> userByEmail(String email) async {
    final r = await _q('SELECT * FROM users WHERE email = @e', {'e': email});
    if (r.isEmpty) return null;
    final m = r.first;
    return UserRow(
      _int(m['id']),
      m['email'] as String,
      m['display_name'] as String?,
    );
  }

  /// True if [userId] can access [appId] via org membership or collaboration.
  Future<bool> userCanAccessApp(int userId, String appId) async {
    final r = await _q(
      'SELECT 1 FROM apps a JOIN org_members m ON m.org_id = a.org_id '
      'WHERE a.app_id = @a AND m.user_id = @u '
      'UNION SELECT 1 FROM app_collaborators c WHERE c.app_id = @a AND c.user_id = @u',
      {'a': appId, 'u': userId},
    );
    return r.isNotEmpty;
  }

  /// True if [userId] may administer [appId] — i.e. manage its collaborators.
  /// That means an owner/admin of the owning org, or a collaborator who was
  /// themselves granted an owner/admin role. A plain `developer` collaborator
  /// can ship patches but cannot change who else has access.
  Future<bool> userIsAppAdmin(int userId, String appId) async {
    final r = await _q(
      'SELECT 1 FROM apps a JOIN org_members m ON m.org_id = a.org_id '
      "WHERE a.app_id = @a AND m.user_id = @u AND m.role IN ('owner','admin') "
      'UNION SELECT 1 FROM app_collaborators c '
      "WHERE c.app_id = @a AND c.user_id = @u AND c.role IN ('owner','admin')",
      {'a': appId, 'u': userId},
    );
    return r.isNotEmpty;
  }

  Future<bool> userInOrg(int userId, int orgId) async {
    final r = await _q(
      'SELECT 1 FROM org_members WHERE user_id = @u AND org_id = @o',
      {'u': userId, 'o': orgId},
    );
    return r.isNotEmpty;
  }

  /// True if [userId] is an owner/admin of [orgId] (may invite others).
  Future<bool> userIsOrgAdmin(int userId, int orgId) async {
    final r = await _q(
      "SELECT 1 FROM org_members WHERE user_id = @u AND org_id = @o "
      "AND role IN ('owner','admin')",
      {'u': userId, 'o': orgId},
    );
    return r.isNotEmpty;
  }

  Future<String> createInvitation(int orgId, String email, String role) async {
    final token = 'sb_inv_${newToken()}';
    await _q(
      "INSERT INTO invitations(token, org_id, email, role, expires_at) "
      "VALUES (@t,@o,@e,@r, now() + interval '7 days')",
      {'t': token, 'o': orgId, 'e': email, 'r': role},
    );
    return token;
  }

  /// The invitation for [token], with an `expired` flag computed **in SQL**.
  ///
  /// The comparison has to happen here, not in Dart. `expires_at` is
  /// `TIMESTAMPTZ`, which the SQLite translation rewrites to `TEXT`, so the
  /// caller gets a `DateTime` on Postgres and a `String` on SQLite — the
  /// default backend. A `value is DateTime` guard therefore silently never
  /// fired on single-container deployments and the 7-day expiry set by
  /// [createInvitation] was not enforced at all. Both backends compare
  /// correctly here: [_tsFmt] keeps the SQLite text form lexicographically
  /// chronological, which is the same reason `consumeAuthCode` and
  /// `consumeIdpState` filter in SQL.
  Future<Map<String, dynamic>?> invitation(String token) async {
    final r = await _q(
      'SELECT *, (expires_at <= now()) AS expired FROM invitations '
      'WHERE token = @t',
      {'t': token},
    );
    return r.isEmpty ? null : r.first;
  }

  /// Accepts an invitation for [userId] (whose email must match the invite):
  /// records acceptance and adds org membership, transactionally.
  Future<void> acceptInvitation(
    String token,
    int userId,
    int orgId,
    String role,
  ) => _db.tx((s) async {
    await s.query(
      'UPDATE invitations SET accepted_at = now() WHERE token = @t',
      {'t': token},
    );
    await s.query(
      "INSERT INTO org_members(org_id, user_id, role) VALUES (@o,@u,@r) "
      "ON CONFLICT(org_id, user_id) DO UPDATE SET role = EXCLUDED.role",
      {'o': orgId, 'u': userId, 'r': role},
    );
  });

  Future<void> addCollaborator(String appId, int userId, String role) => _q(
    'INSERT INTO app_collaborators(app_id, user_id, role) VALUES (@a,@u,@r) '
    'ON CONFLICT(app_id, user_id) DO UPDATE SET role = EXCLUDED.role',
    {'a': appId, 'u': userId, 'r': role},
  );

  // ---- Team management (read + mutate) ----

  /// Members of [orgId]: `{user_id, email, display_name, role}` per row.
  Future<List<Map<String, Object?>>> orgMembers(int orgId) async {
    final r = await _q(
      'SELECT u.id AS user_id, u.email, u.display_name, m.role '
      'FROM org_members m JOIN users u ON u.id = m.user_id '
      'WHERE m.org_id = @o ORDER BY u.email',
      {'o': orgId},
    );
    return r
        .map(
          (m) => {
            'user_id': _int(m['user_id']),
            'email': m['email'],
            'display_name': m['display_name'],
            'role': m['role'],
          },
        )
        .toList();
  }

  /// [userId]'s role in [orgId], or null if not a member.
  ///
  /// Exists so a role change can bank the role it REPLACED. "admin -> owner"
  /// and "developer -> owner" are very different events, and an audit row that
  /// records only the new value cannot tell them apart.
  Future<String?> memberRole(int orgId, int userId) async {
    final r = await _q(
      'SELECT role FROM org_members WHERE org_id = @o AND user_id = @u',
      {'o': orgId, 'u': userId},
    );
    return r.isEmpty ? null : r.first['role'] as String?;
  }

  /// [userId]'s role on [appId], or null if not a collaborator. Same purpose
  /// as [memberRole]: the before value of a grant.
  Future<String?> collaboratorRole(String appId, int userId) async {
    final r = await _q(
      'SELECT role FROM app_collaborators WHERE app_id = @a AND user_id = @u',
      {'a': appId, 'u': userId},
    );
    return r.isEmpty ? null : r.first['role'] as String?;
  }

  Future<void> setMemberRole(int orgId, int userId, String role) => _q(
    'UPDATE org_members SET role = @r WHERE org_id = @o AND user_id = @u',
    {'r': role, 'o': orgId, 'u': userId},
  );

  Future<void> removeMember(int orgId, int userId) => _q(
    'DELETE FROM org_members WHERE org_id = @o AND user_id = @u',
    {'o': orgId, 'u': userId},
  );

  /// Count of members with an owner/admin role — used to refuse removing the
  /// last owner (which would orphan the org).
  Future<int> orgAdminCount(int orgId) async {
    final r = await _q(
      "SELECT COUNT(*) AS c FROM org_members WHERE org_id = @o AND role IN ('owner','admin')",
      {'o': orgId},
    );
    return _int(r.first['c']);
  }

  /// The org's email-domain allowlist, lowercased. Empty means unrestricted.
  Future<List<String>> orgAllowedDomains(int orgId) async {
    final r = await _q(
      'SELECT allowed_email_domains AS d FROM organizations WHERE id = @o',
      {'o': orgId},
    );
    if (r.isEmpty) return const [];
    return parseDomainList(r.first['d'] as String?);
  }

  /// Replaces the org's allowlist. An empty [domains] clears it (unrestricted).
  Future<void> setOrgAllowedDomains(int orgId, List<String> domains) => _q(
    'UPDATE organizations SET allowed_email_domains = @d, updated_at = now() '
    'WHERE id = @o',
    {'d': domains.isEmpty ? null : domains.join(','), 'o': orgId},
  );

  /// The org that owns [appId], or null if there is no such app. Needed to
  /// resolve an app-scoped request back to the org whose policy governs it.
  Future<int?> appOrgId(String appId) async {
    final r = await _q('SELECT org_id FROM apps WHERE app_id = @a', {
      'a': appId,
    });
    return r.isEmpty ? null : _int(r.first['org_id']);
  }

  /// Pending (unaccepted) invitations for [orgId].
  Future<List<Map<String, Object?>>> orgInvitations(int orgId) async {
    final r = await _q(
      'SELECT token, email, role, created_at, expires_at FROM invitations '
      'WHERE org_id = @o AND accepted_at IS NULL ORDER BY created_at DESC',
      {'o': orgId},
    );
    return r
        .map(
          (m) => {
            'token': m['token'],
            'email': m['email'],
            'role': m['role'],
            'created_at': _ts(m['created_at']),
            'expires_at': _ts(m['expires_at']),
          },
        )
        .toList();
  }

  Future<void> revokeInvitation(int orgId, String token) => _q(
    'DELETE FROM invitations WHERE org_id = @o AND token = @t',
    {'o': orgId, 't': token},
  );

  /// Collaborators on [appId]: `{user_id, email, display_name, role}` per row.
  Future<List<Map<String, Object?>>> appCollaborators(String appId) async {
    final r = await _q(
      'SELECT u.id AS user_id, u.email, u.display_name, c.role '
      'FROM app_collaborators c JOIN users u ON u.id = c.user_id '
      'WHERE c.app_id = @a ORDER BY u.email',
      {'a': appId},
    );
    return r
        .map(
          (m) => {
            'user_id': _int(m['user_id']),
            'email': m['email'],
            'display_name': m['display_name'],
            'role': m['role'],
          },
        )
        .toList();
  }

  Future<void> removeCollaborator(String appId, int userId) => _q(
    'DELETE FROM app_collaborators WHERE app_id = @a AND user_id = @u',
    {'a': appId, 'u': userId},
  );

  Future<List<MembershipRow>> memberships(int userId) async {
    final r = await _q(
      'SELECT o.* , m.role FROM org_members m JOIN organizations o ON o.id = m.org_id '
      'WHERE m.user_id = @u ORDER BY o.id',
      {'u': userId},
    );
    return r.map((m) {
      return MembershipRow(
        _int(m['id']),
        m['name'] as String,
        m['org_type'] as String,
        m['role'] as String,
        _ts(m['created_at']),
        _ts(m['updated_at']),
      );
    }).toList();
  }

  // ---- Apps ----

  Future<AppRow> createApp(String displayName, int orgId) async {
    final appId = _uuid();
    final r = await _q(
      'INSERT INTO apps(app_id, display_name, org_id) VALUES (@a, @d, @o) '
      'RETURNING app_id, display_name, org_id, created_at, updated_at',
      {'a': appId, 'd': displayName, 'o': orgId},
    );
    final m = r.first;
    return AppRow(
      m['app_id'] as String,
      m['display_name'] as String,
      _int(m['org_id']),
      _ts(m['created_at']),
      _ts(m['updated_at']),
    );
  }

  Future<void> renameApp(String appId, String displayName) => _q(
    'UPDATE apps SET display_name = @d, updated_at = now() WHERE app_id = @a',
    {'a': appId, 'd': displayName},
  );

  /// Moves [appId] into [orgId]. Access through org membership follows the
  /// app; `app_collaborators` grants are per-app and move with it.
  Future<void> transferApp(String appId, int orgId) => _q(
    'UPDATE apps SET org_id = @o, updated_at = now() WHERE app_id = @a',
    {'a': appId, 'o': orgId},
  );

  /// Apps visible to [orgIds] (org ownership); if [orgIds] is null, all apps.
  /// Archived apps are left out when [includeArchived] is false.
  Future<List<AppRow>> apps({
    List<int>? orgIds,
    bool includeArchived = true,
  }) async {
    final List<Map<String, Object?>> r;
    if (orgIds == null) {
      r = await _q(
        'SELECT * FROM apps${includeArchived ? '' : ' WHERE archived_at IS NULL'} '
        'ORDER BY created_at',
      );
    } else if (orgIds.isEmpty) {
      return [];
    } else {
      final placeholders = <String>[];
      final params = <String, Object?>{};
      for (var i = 0; i < orgIds.length; i++) {
        placeholders.add('@o$i');
        params['o$i'] = orgIds[i];
      }
      r = await _q(
        'SELECT * FROM apps WHERE org_id IN (${placeholders.join(',')})'
        '${includeArchived ? '' : ' AND archived_at IS NULL'} ORDER BY created_at',
        params,
      );
    }
    return r.map((m) {
      return AppRow(
        m['app_id'] as String,
        m['display_name'] as String,
        _int(m['org_id']),
        _ts(m['created_at']),
        _ts(m['updated_at']),
        m['archived_at'] == null ? null : _ts(m['archived_at']),
      );
    }).toList();
  }

  /// Archives [appId]. Idempotent: an app already archived keeps its original
  /// `archived_at`.
  Future<void> archiveApp(String appId) => _q(
    'UPDATE apps SET archived_at = COALESCE(archived_at, now()), '
    'updated_at = now() WHERE app_id = @a AND archived_at IS NULL',
    {'a': appId},
  );

  /// Brings [appId] back from the archive. Idempotent.
  Future<void> unarchiveApp(String appId) => _q(
    'UPDATE apps SET archived_at = NULL, updated_at = now() '
    'WHERE app_id = @a AND archived_at IS NOT NULL',
    {'a': appId},
  );

  /// Whether [appId] is archived. False for an app that does not exist.
  Future<bool> appArchived(String appId) async {
    final r = await _q('SELECT archived_at FROM apps WHERE app_id = @a', {
      'a': appId,
    });
    return r.isNotEmpty && r.first['archived_at'] != null;
  }

  // ---- Releases ----

  Future<ReleaseRow> createRelease({
    required String appId,
    required String version,
    String? flutterRevision,
    String? flutterVersion,
    String? displayName,
    String? notes,
  }) async {
    final r = await _q(
      'INSERT INTO releases(app_id, version, flutter_revision, flutter_version, '
      'display_name, lifecycle, notes) VALUES (@a,@v,@fr,@fv,@dn,@l,@n) RETURNING id',
      {
        'a': appId,
        'v': version,
        'fr': flutterRevision,
        'fv': flutterVersion,
        'dn': displayName,
        'l': ReleaseLifecycle.draft.name,
        'n': notes,
      },
    );
    return (await release(_int(r.first['id'])))!;
  }

  Future<ReleaseRow?> release(int id) async {
    final r = await _q('SELECT * FROM releases WHERE id = @id', {'id': id});
    if (r.isEmpty) return null;
    return _releaseFrom(r.first);
  }

  Future<ReleaseRow?> releaseByVersion(String appId, String version) async {
    final r = await _q(
      'SELECT * FROM releases WHERE app_id = @a AND version = @v',
      {'a': appId, 'v': version},
    );
    if (r.isEmpty) return null;
    return _releaseFrom(r.first);
  }

  Future<List<ReleaseRow>> releases(String appId) async {
    final r = await _q('SELECT * FROM releases WHERE app_id = @a ORDER BY id', {
      'a': appId,
    });
    return Future.wait(r.map(_releaseFrom));
  }

  Future<ReleaseRow> _releaseFrom(Map<String, Object?> m) async {
    final id = _int(m['id']);
    final ps = <String, String>{};
    final statuses = await _q(
      'SELECT platform, status FROM release_platform_status WHERE release_id = @id',
      {'id': id},
    );
    for (final s in statuses) {
      ps[s['platform'] as String] = s['status'] as String;
    }
    return ReleaseRow(
      id: id,
      appId: m['app_id'] as String,
      version: m['version'] as String,
      flutterRevision: m['flutter_revision'] as String?,
      flutterVersion: m['flutter_version'] as String?,
      displayName: m['display_name'] as String?,
      lifecycle: ReleaseLifecycle.parse(m['lifecycle'] as String),
      createdAt: _ts(m['created_at']),
      updatedAt: _ts(m['updated_at']),
      platformStatuses: ps,
      notes: m['notes'] as String?,
      metadata: _decodeMetadata(m['metadata']),
    );
  }

  /// Decodes a stored metadata blob. Tolerates anything that isn't a JSON
  /// object: the column is written only by us, but a hand-edited or
  /// externally-migrated row must not take down every read of the release.
  static Map<String, Object?>? _decodeMetadata(Object? v) {
    if (v is! String || v.isEmpty) return null;
    try {
      final decoded = jsonDecode(v);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// Records the build-provenance blob the CLI sends with a release update.
  Future<void> setReleaseMetadata(
    int releaseId,
    Map<String, Object?> metadata,
  ) => _q(
    'UPDATE releases SET metadata = @m, updated_at = now() WHERE id = @id',
    {'m': jsonEncode(metadata), 'id': releaseId},
  );

  /// Sets (or, with a null [notes], clears) the release's notes.
  Future<void> setReleaseNotes(int releaseId, String? notes) => _q(
    'UPDATE releases SET notes = @n, updated_at = now() WHERE id = @id',
    {'n': notes, 'id': releaseId},
  );

  Future<void> setReleaseLifecycle(int releaseId, ReleaseLifecycle lifecycle) =>
      _q(
        'UPDATE releases SET lifecycle = @l, updated_at = now() WHERE id = @id',
        {'l': lifecycle.name, 'id': releaseId},
      );

  /// The explicit production settings of [releaseId], platform to `production`
  /// or `not_production`. A platform on `automatic` is absent.
  Future<Map<String, String>> releaseProductionSettings(int releaseId) async {
    final rows = await _q(
      'SELECT platform, setting FROM release_platform_production '
      'WHERE release_id = @r',
      {'r': releaseId},
    );
    return {
      for (final r in rows) r['platform'] as String: r['setting'] as String,
    };
  }

  /// Sets [platform]'s production setting: `production` or `not_production`
  /// stores a row, `automatic` removes it.
  Future<void> setReleaseProductionSetting(
    int releaseId,
    String platform,
    String setting,
  ) async {
    if (setting == 'automatic') {
      await _q(
        'DELETE FROM release_platform_production '
        'WHERE release_id = @r AND platform = @p',
        {'r': releaseId, 'p': platform},
      );
    } else {
      await _q(
        'INSERT INTO release_platform_production(release_id, platform, setting) '
        'VALUES (@r,@p,@s) '
        'ON CONFLICT(release_id, platform) DO UPDATE SET setting = EXCLUDED.setting',
        {'r': releaseId, 'p': platform, 's': setting},
      );
    }
    await _q('UPDATE releases SET updated_at = now() WHERE id = @id', {
      'id': releaseId,
    });
  }

  Future<void> setReleasePlatformStatus(
    int releaseId,
    String platform,
    String status,
  ) async {
    await _q(
      'INSERT INTO release_platform_status(release_id, platform, status) VALUES (@r,@p,@s) '
      'ON CONFLICT(release_id, platform) DO UPDATE SET status = EXCLUDED.status',
      {'r': releaseId, 'p': platform, 's': status},
    );
    await _q('UPDATE releases SET updated_at = now() WHERE id = @id', {
      'id': releaseId,
    });
  }

  /// Deletes [releaseId] with every platform's artifacts and every patch of it
  /// (their artifacts and channel deployments included), in one transaction.
  /// Returns the storage keys of the removed artifacts so the caller can delete
  /// the objects. Device events keep their history.
  Future<List<String>> deleteRelease(int releaseId) => _db.tx((s) async {
    const mine =
        "((owner_kind = 'release' AND owner_id = @r) OR (owner_kind = 'patch' "
        'AND owner_id IN (SELECT id FROM patches WHERE release_id = @r)))';
    final p = {'r': releaseId};
    final keys = (await s.query(
      'SELECT storage_key FROM artifacts WHERE $mine',
      p,
    )).map((m) => m['storage_key'] as String).toList();
    await s.query('DELETE FROM artifacts WHERE $mine', p);
    keys.addAll(await _deleteSymbolsWhere(s, mine, p));
    keys.addAll(await _assetKeysOfRelease(s, releaseId));
    await s.query(
      'DELETE FROM channel_patches WHERE patch_id IN '
      '(SELECT id FROM patches WHERE release_id = @r)',
      p,
    );
    // The entries reference the blobs, so they go first; the rest cascade.
    await s.query(
      'DELETE FROM patch_asset_manifest_entries WHERE patch_id IN '
      '(SELECT id FROM patches WHERE release_id = @r)',
      p,
    );
    await s.query('DELETE FROM patches WHERE release_id = @r', p);
    await s.query(
      'DELETE FROM release_platform_status WHERE release_id = @r',
      p,
    );
    await s.query(
      'DELETE FROM release_platform_production WHERE release_id = @r',
      p,
    );
    await s.query('DELETE FROM releases WHERE id = @r', p);
    return keys;
  });

  /// Removes [platform] from [releaseId]: its release artifacts and its status
  /// row. The release and its other platforms stay. Returns the storage keys
  /// of the removed artifacts.
  Future<List<String>> deleteReleasePlatform(
    int releaseId,
    String platform,
  ) => _db.tx((s) async {
    final p = {'r': releaseId, 'p': platform};
    const where = "owner_kind = 'release' AND owner_id = @r AND platform = @p";
    final keys = (await s.query(
      'SELECT storage_key FROM artifacts WHERE $where',
      p,
    )).map((m) => m['storage_key'] as String).toList();
    await s.query('DELETE FROM artifacts WHERE $where', p);
    keys.addAll(await _deleteSymbolsWhere(s, where, p));
    await s.query(
      'DELETE FROM release_platform_status WHERE release_id = @r AND platform = @p',
      p,
    );
    await s.query(
      'DELETE FROM release_platform_production '
      'WHERE release_id = @r AND platform = @p',
      p,
    );
    await s.query('UPDATE releases SET updated_at = now() WHERE id = @r', {
      'r': releaseId,
    });
    return keys;
  });

  /// Deletes the `symbols` rows matching [where] (written against the same
  /// owner columns as `artifacts`) and returns their storage keys.
  Future<List<String>> _deleteSymbolsWhere(
    DbSession s,
    String where,
    Map<String, Object?> params,
  ) async {
    final keys = (await s.query(
      'SELECT storage_key FROM symbols WHERE $where',
      params,
    )).map((m) => m['storage_key'] as String).toList();
    await s.query('DELETE FROM symbols WHERE $where', params);
    return keys;
  }

  // ---- Symbols ----

  /// Registers a symbols upload for ([ownerKind], [ownerId]) and returns its
  /// row, `pending`. A verified file for the same platform, arch and format
  /// stays until this one verifies ([verifySymbols]); only an earlier
  /// unfinished registration of the same target is dropped.
  Future<SymbolsRow> registerSymbols({
    required String ownerKind,
    required int ownerId,
    required String platform,
    required String arch,
    required String format,
    required String compression,
    required int size,
  }) => _db.tx((s) async {
    final target = {
      'ok': ownerKind,
      'oi': ownerId,
      'pl': platform,
      'ar': arch,
      'f': format,
    };
    await s.query(
      'DELETE FROM symbols WHERE $_symbolsTarget AND status = \'pending\'',
      target,
    );
    final token = newToken();
    final key = 'symbols/$ownerKind/$ownerId/$token';
    await s.query(
      'INSERT INTO symbols(token, owner_kind, owner_id, platform, arch, format, '
      'compression, size, status, storage_key) '
      "VALUES (@t,@ok,@oi,@pl,@ar,@f,@c,@sz,'pending',@sk)",
      {...target, 't': token, 'c': compression, 'sz': size, 'sk': key},
    );
    final row = (await s.query('SELECT * FROM symbols WHERE token = @t', {
      't': token,
    })).first;
    return SymbolsRow.fromMap(row);
  });

  static const _symbolsTarget =
      'owner_kind = @ok AND owner_id = @oi AND platform = @pl '
      'AND arch = @ar AND format = @f';

  /// Makes [row] the verified file for its target and removes the one it
  /// replaces, in one transaction. `replacedKeys` are the storage keys of the
  /// replaced objects, for the caller to delete. `ok` is false when [row] is
  /// no longer pending (a newer registration or a deleted release removed
  /// it): nothing changed, and the caller must drop the object it wrote. A
  /// concurrent verify of the same target loses to the unique index, which
  /// throws (see `isUniqueViolation`).
  Future<({bool ok, List<String> replacedKeys})> verifySymbols(
    SymbolsRow row,
  ) => _db.tx((s) async {
    final live = await s.query(
      "SELECT 1 FROM symbols WHERE id = @i AND status = 'pending'",
      {'i': row.id},
    );
    if (live.isEmpty) return (ok: false, replacedKeys: const <String>[]);
    final target = {
      'ok': row.ownerKind,
      'oi': row.ownerId,
      'pl': row.platform,
      'ar': row.arch,
      'f': row.format,
      'i': row.id,
    };
    const old = "$_symbolsTarget AND status = 'verified' AND id <> @i";
    final keys = (await s.query(
      'SELECT storage_key FROM symbols WHERE $old',
      target,
    )).map((m) => m['storage_key'] as String).toList();
    await s.query('DELETE FROM symbols WHERE $old', target);
    await s.query("UPDATE symbols SET status = 'verified' WHERE id = @i", {
      'i': row.id,
    });
    return (ok: true, replacedKeys: keys);
  });

  Future<SymbolsRow?> symbolsByToken(String token) async {
    final r = await _q('SELECT * FROM symbols WHERE token = @t', {'t': token});
    return r.isEmpty ? null : SymbolsRow.fromMap(r.first);
  }

  /// The symbols rows of one release or patch; for tests and diagnostics.
  Future<List<SymbolsRow>> symbolsFor(String ownerKind, int ownerId) async {
    final r = await _q(
      'SELECT * FROM symbols WHERE owner_kind = @ok AND owner_id = @oi ORDER BY id',
      {'ok': ownerKind, 'oi': ownerId},
    );
    return [for (final m in r) SymbolsRow.fromMap(m)];
  }

  // ---- Patch assets (selfhost/ASSET_PATCHING.md) ----

  AssetBlobRow _blobFrom(Map<String, Object?> m) => AssetBlobRow(
    id: _int(m['id']),
    patchId: _int(m['patch_id']),
    hash: m['hash'] as String,
    size: _int(m['size']),
    token: m['token'] as String,
    status: m['status'] as String,
    storageKey: m['storage_key'] as String,
  );

  AssetManifestRow _manifestFrom(Map<String, Object?> m) => AssetManifestRow(
    patchId: _int(m['patch_id']),
    platform: m['platform'] as String,
    hash: m['manifest_hash'] as String,
    hashSignature: m['hash_signature'] as String?,
    assetBytes: _int(m['asset_bytes']),
    deviceBytes: _int(m['device_bytes']),
    entryCount: _int(m['entry_count']),
    storageKey: m['storage_key'] as String,
  );

  /// The platforms of [patchId] with a declared asset plan and no committed
  /// manifest, read inside [s].
  Future<Set<String>> _pendingAssetPlatformsIn(DbSession s, int patchId) async {
    final r = await s.query(
      'SELECT pl.platform AS platform FROM patch_asset_plans pl '
      'WHERE pl.patch_id = @p AND NOT EXISTS ('
      '  SELECT 1 FROM patch_asset_manifests m '
      '  WHERE m.patch_id = pl.patch_id AND m.platform = pl.platform)',
      {'p': patchId},
    );
    return {for (final m in r) m['platform']! as String};
  }

  /// Whether a `channel_patches` row serves [platform] of [patchId] on any
  /// channel, whatever its status: promoting is what freezes a manifest, and a
  /// withdrawn row says the platform was live. A NULL `platforms` column
  /// serves every platform the patch carries ([full]).
  Future<bool> _platformPromotedIn(
    DbSession s,
    int patchId,
    String platform,
    Set<String> full,
  ) async {
    final r = await s.query(
      'SELECT platforms FROM channel_patches WHERE patch_id = @p',
      {'p': patchId},
    );
    return r.any(
      (m) => (_platformSet(m['platforms']) ?? full).contains(platform),
    );
  }

  /// Declares (or re-opens) the blobs of [patchId] and returns their rows, in
  /// the order of [blobs]. The first call of a patch with no declared plan
  /// declares every platform of it that is not live, conservatively.
  ///
  /// Throws 400 for a hash already declared with another size, and 413
  /// `patch_asset_limit_exceeded` when the unique declared bytes of the patch
  /// would pass [perPlatformCap] times its platform count (at least one).
  Future<List<AssetBlobRow>> declareAssetBlobs(
    PatchRow patch,
    List<({String hash, int size})> blobs, {
    required int perPlatformCap,
    required int perPlatformBlobs,
  }) => _db.tx((s) async {
    await _lockPatch(s, patch.id);
    final platforms = await _patchPlatformsIn(s, patch.id);
    final plans = await s.query(
      'SELECT platform FROM patch_asset_plans WHERE patch_id = @p',
      {'p': patch.id},
    );
    if (plans.isEmpty) {
      for (final platform in platforms) {
        if (await _platformPromotedIn(s, patch.id, platform, platforms)) {
          continue;
        }
        await s.query(
          'INSERT INTO patch_asset_plans(patch_id, platform) VALUES (@p, @pl)',
          {'p': patch.id, 'pl': platform},
        );
      }
    }
    final existing = {
      for (final m in await s.query(
        'SELECT * FROM patch_asset_blobs WHERE patch_id = @p',
        {'p': patch.id},
      ))
        m['hash']! as String: _blobFrom(m),
    };
    final fresh = <String, int>{};
    for (final b in blobs) {
      final known = existing[b.hash];
      if ((known?.size ?? fresh[b.hash] ?? b.size) != b.size) {
        throw DomainException(
          400,
          'patch_asset_uploads_malformed_request_body',
          'Blob ${b.hash} was already declared with another size.',
        );
      }
      if (known == null) fresh[b.hash] = b.size;
    }
    final count = existing.length + fresh.length;
    final countCap =
        perPlatformBlobs * (platforms.isEmpty ? 1 : platforms.length);
    if (count > countCap) {
      throw DomainException(
        413,
        'patch_asset_limit_exceeded',
        'This patch would have $count blobs, over the limit of $countCap '
            '($perPlatformBlobs per platform).',
      );
    }
    final total =
        existing.values.fold<int>(0, (a, b) => a + b.size) +
        fresh.values.fold<int>(0, (a, b) => a + b);
    final cap = perPlatformCap * (platforms.isEmpty ? 1 : platforms.length);
    if (total > cap) {
      throw DomainException(
        413,
        'patch_asset_limit_exceeded',
        'The blobs of this patch total $total bytes, over the limit of $cap '
            '($perPlatformCap per platform).',
      );
    }
    for (final MapEntry(:key, :value) in fresh.entries) {
      await s.query(
        'INSERT INTO patch_asset_blobs(patch_id, hash, size, token, status, '
        'storage_key) VALUES (@p, @h, @sz, @t, @st, @k)',
        {
          'p': patch.id,
          'h': key,
          'sz': value,
          't': newToken(),
          'st': 'pending',
          'k': assetBlobKey(patch.appId, patch.id, key),
        },
      );
    }
    // A failed session starts over under its token, and so does an `uploading`
    // one that nothing has touched for [assetInflightWindow] (a crash
    // mid-commit); a commit still inside the window is never reset.
    final now = DateTime.now().toUtc();
    await s.query(
      "UPDATE patch_asset_blobs SET status = 'pending', updated_at = @now "
      "WHERE patch_id = @p AND (status = 'failed' OR "
      "(status = 'uploading' AND updated_at < @stale))",
      {'p': patch.id, 'now': now, 'stale': now.subtract(assetInflightWindow)},
    );
    // Declaring a blob again is a sign of life: the janitor's clock restarts.
    final hashes = {for (final b in blobs) b.hash}.toList();
    for (var i = 0; i < hashes.length; i += 200) {
      final chunk = hashes.sublist(
        i,
        i + 200 > hashes.length ? hashes.length : i + 200,
      );
      await s.query(
        'UPDATE patch_asset_blobs SET created_at = @now WHERE patch_id = @p '
        'AND hash IN (${[for (var k = 0; k < chunk.length; k++) '@h$k'].join(',')})',
        {
          'p': patch.id,
          'now': now,
          for (var k = 0; k < chunk.length; k++) 'h$k': chunk[k],
        },
      );
    }
    final rows = {
      for (final m in await s.query(
        'SELECT * FROM patch_asset_blobs WHERE patch_id = @p',
        {'p': patch.id},
      ))
        m['hash']! as String: _blobFrom(m),
    };
    return [for (final b in blobs) rows[b.hash]!];
  });

  Future<AssetBlobRow?> assetBlobByToken(String token) async {
    final r = await _q('SELECT * FROM patch_asset_blobs WHERE token = @t', {
      't': token,
    });
    return r.isEmpty ? null : _blobFrom(r.first);
  }

  /// Takes the commit of a `pending` blob (`pending -> uploading`) with a
  /// compare-and-set; false when another request holds it.
  Future<bool> claimAssetBlob(int blobId) async {
    final r = await _q(
      "UPDATE patch_asset_blobs SET status = 'uploading', "
      "updated_at = @now WHERE id = @id AND status = 'pending' RETURNING id",
      {'id': blobId, 'now': DateTime.now().toUtc()},
    );
    return r.isNotEmpty;
  }

  /// Ends the commit of [blobId], moving it from `uploading` to [to]
  /// (`pending`, `verified` or `failed`).
  Future<bool> settleAssetBlob(int blobId, String to) async {
    final r = await _q(
      'UPDATE patch_asset_blobs SET status = @to '
      "WHERE id = @id AND status = 'uploading' RETURNING id",
      {'id': blobId, 'to': to},
    );
    return r.isNotEmpty;
  }

  /// Whether [patchId] has a declared asset plan.
  Future<bool> patchHasAssetPlan(int patchId) async => (await _q(
    'SELECT 1 FROM patch_asset_plans WHERE patch_id = @p LIMIT 1',
    {'p': patchId},
  )).isNotEmpty;

  Future<AssetManifestRow?> assetManifest(int patchId, String platform) async {
    final r = await _q(
      'SELECT * FROM patch_asset_manifests '
      'WHERE patch_id = @p AND platform = @pl',
      {'p': patchId, 'pl': platform},
    );
    return r.isEmpty ? null : _manifestFrom(r.first);
  }

  /// Whether [hash] is an entry of the committed manifest of
  /// ([patchId], [platform]); returns the blob's storage key when it is.
  Future<String?> manifestBlobKey(
    int patchId,
    String platform,
    String hash,
  ) async {
    final r = await _q(
      'SELECT b.storage_key AS storage_key FROM patch_asset_manifest_entries e '
      'JOIN patch_asset_blobs b ON b.patch_id = e.patch_id AND b.hash = e.hash '
      "WHERE e.patch_id = @p AND e.platform = @pl AND e.hash = @h "
      "AND b.status = 'verified' LIMIT 1",
      {'p': patchId, 'pl': platform, 'h': hash},
    );
    return r.isEmpty ? null : r.first['storage_key'] as String?;
  }

  /// Whether the deployment a device was offered still holds: an active,
  /// not-rolled-back `channel_patches` row of [channelId] serves [platform] of
  /// [patchId], and no row of that channel has it rolled back for [platform].
  Future<bool> channelServesPatchPlatform(
    int channelId,
    int patchId,
    String platform,
  ) async {
    final rows = await _q(
      'SELECT status, rolled_back, platforms FROM channel_patches '
      'WHERE channel_id = @c AND patch_id = @p',
      {'c': channelId, 'p': patchId},
    );
    if (rows.isEmpty) return false;
    final full = await patchPlatforms(patchId);
    var served = false;
    for (final m in rows) {
      final eff = _platformSet(m['platforms']) ?? full;
      if (!eff.contains(platform)) continue;
      if (asDbBool(m['rolled_back'])) return false;
      if (m['status'] == ChannelPatchStatus.active.name) served = true;
    }
    return served;
  }

  /// Commits the manifest [manifest] of ([patchId], [platform]) under the
  /// patch lock, writing its object with [putObject] first. Returns the stored
  /// row; an identical earlier commit is returned as is.
  ///
  /// Throws `patch_asset_blob_missing` (409) for a referenced blob that is
  /// absent or not verified, `patch_asset_blob_size_mismatch` (400),
  /// `patch_asset_commit_already_committed` (409) for a different earlier
  /// manifest, and `patch_asset_commit_platform_live` (409) when the platform
  /// is already promoted.
  Future<AssetManifestRow> commitAssetManifest(
    PatchRow patch,
    String platform,
    Map<String, AssetEntry> entries,
    CanonicalManifest manifest, {
    required String? hashSignature,
    required Future<void> Function(String key, List<int> bytes) putObject,
    required Future<void> Function(String key) deleteObject,
    required Future<int?> Function(String key) objectSize,
  }) => _db.tx((s) async {
    await _lockPatch(s, patch.id);
    final blobs = {
      for (final m in await s.query(
        'SELECT * FROM patch_asset_blobs WHERE patch_id = @p',
        {'p': patch.id},
      ))
        m['hash']! as String: _blobFrom(m),
    };
    for (final e in entries.values) {
      final blob = blobs[e.hash];
      if (blob == null || !blob.verified) {
        throw DomainException(
          409,
          'patch_asset_blob_missing',
          'Blob ${e.hash} has not been uploaded and verified.',
        );
      }
      // The row says verified; the object must still say so (a janitor or an
      // operator may have removed it).
      if (await objectSize(blob.storageKey) != blob.size) {
        throw DomainException(
          409,
          'patch_asset_blob_missing',
          'Blob ${e.hash} is no longer in storage; upload it again.',
        );
      }
      if (blob.size != e.size) {
        throw DomainException(
          400,
          'patch_asset_blob_size_mismatch',
          'Blob ${e.hash} is ${blob.size} bytes, not ${e.size}.',
        );
      }
    }
    final prior = await s.query(
      'SELECT * FROM patch_asset_manifests '
      'WHERE patch_id = @p AND platform = @pl',
      {'p': patch.id, 'pl': platform},
    );
    if (prior.isNotEmpty) {
      final row = _manifestFrom(prior.first);
      if (row.hash == manifest.hash) return row;
      throw DomainException(
        409,
        'patch_asset_commit_already_committed',
        'Patch ${patch.id} already has a different asset manifest for '
            '$platform.',
      );
    }
    final full = await _patchPlatformsIn(s, patch.id);
    if (await _platformPromotedIn(s, patch.id, platform, full)) {
      throw DomainException(
        409,
        'patch_asset_commit_platform_live',
        'Patch ${patch.id} is already live for $platform, so its asset '
            'manifest can no longer change. Publish a new patch.',
      );
    }
    final key = assetManifestKey(patch.appId, patch.id, platform);
    // No manifest row exists for this key (checked above, under the lock), so
    // the object is ours to remove if the rows do not follow.
    await putObject(key, utf8.encode(manifest.json));
    try {
      await s.query(
        'INSERT INTO patch_asset_manifests(patch_id, platform, manifest_hash, '
        'hash_signature, asset_bytes, device_bytes, entry_count, storage_key) '
        'VALUES (@p, @pl, @h, @sig, @ab, @db, @n, @k)',
        {
          'p': patch.id,
          'pl': platform,
          'h': manifest.hash,
          'sig': hashSignature,
          'ab': manifest.assetBytes,
          'db': manifest.deviceBytes,
          'n': entries.length,
          'k': key,
        },
      );
      for (final MapEntry(:key, :value) in entries.entries) {
        await s.query(
          'INSERT INTO patch_asset_manifest_entries(patch_id, platform, key, '
          'hash) VALUES (@p, @pl, @k, @h)',
          {'p': patch.id, 'pl': platform, 'k': key, 'h': value.hash},
        );
      }
    } on Object {
      await deleteObject(key).catchError((Object _) {});
      rethrow;
    }
    return AssetManifestRow(
      patchId: patch.id,
      platform: platform,
      hash: manifest.hash,
      hashSignature: hashSignature,
      assetBytes: manifest.assetBytes,
      deviceBytes: manifest.deviceBytes,
      entryCount: entries.length,
      storageKey: key,
    );
  });

  /// The storage keys of every asset blob and manifest of [releaseId]'s
  /// patches, read inside [s]; the rows go with their patches.
  Future<List<String>> _assetKeysOfRelease(DbSession s, int releaseId) async {
    const sub = '(SELECT id FROM patches WHERE release_id = @r)';
    final p = {'r': releaseId};
    return [
      for (final m in await s.query(
        'SELECT storage_key FROM patch_asset_blobs WHERE patch_id IN $sub '
        'AND storage_key IS NOT NULL',
        p,
      ))
        m['storage_key']! as String,
      for (final m in await s.query(
        'SELECT storage_key FROM patch_asset_manifests WHERE patch_id IN $sub',
        p,
      ))
        m['storage_key']! as String,
    ];
  }

  /// Removes the blobs no manifest references that were last declared more than
  /// [ttl] ago, and not those mid-commit within the window; returns how many.
  /// Each goes under its patch's lock, re-checked there, with the object
  /// deleted by [deleteObject] before its row, so a declare that races the
  /// janitor either refreshes the row first (kept) or finds it gone and
  /// re-creates it after the object is.
  Future<int> purgeStaleAssetBlobs(
    Duration ttl, {
    required Future<void> Function(String key) deleteObject,
  }) async {
    final cut = DateTime.now().toUtc().subtract(ttl);
    const stale =
        'b.created_at < @cut AND (b.status <> \'uploading\' OR '
        'b.updated_at < @cut) AND NOT EXISTS ('
        '  SELECT 1 FROM patch_asset_manifest_entries e '
        '  WHERE e.patch_id = b.patch_id AND e.hash = b.hash)';
    final candidates = await _q(
      'SELECT b.id AS id, b.patch_id AS patch_id FROM patch_asset_blobs b '
      'WHERE $stale',
      {'cut': cut},
    );
    var removed = 0;
    for (final c in candidates) {
      removed += await _db.tx((s) async {
        await _lockPatch(s, _int(c['patch_id']));
        final r = await s.query(
          'SELECT b.storage_key AS storage_key FROM patch_asset_blobs b '
          'WHERE b.id = @id AND $stale',
          {'id': _int(c['id']), 'cut': cut},
        );
        if (r.isEmpty) return 0;
        final key = r.first['storage_key'] as String?;
        if (key != null) await deleteObject(key);
        await s.query('DELETE FROM patch_asset_blobs WHERE id = @id', {
          'id': _int(c['id']),
        });
        return 1;
      });
    }
    return removed;
  }

  // ---- Patches ----

  Future<PatchRow> createPatch(
    String appId,
    int releaseId, {
    String? notes,
    Map<String, Object?>? metadata,
    Set<String> assetPlatforms = const {},
  }) async {
    // The number is computed inside the INSERT, so there is no window between
    // reading MAX(number) and writing. SQLite serializes every statement, which
    // makes that atomic. Postgres runs concurrent statements, so two publishers
    // can still compute the same number; UNIQUE(release_id, number) rejects the
    // loser, and we retry, where the winner's row is now visible.
    //
    // Must not be called inside `tx`: on Postgres a 23505 aborts the whole
    // transaction, so every retry would fail with 25P02 instead.
    const insert =
        'INSERT INTO patches(app_id, release_id, number, status, notes, metadata) '
        'VALUES (@a, @r, (SELECT COALESCE(MAX(number),0)+1 FROM patches '
        'WHERE release_id = @r), @s, @no, @md) RETURNING id';
    final params = {
      'a': appId,
      'r': releaseId,
      's': PatchStatus.draft.name,
      'no': notes,
      'md': metadata == null ? null : jsonEncode(metadata),
    };
    const maxAttempts = 8;
    for (var attempt = 1; ; attempt++) {
      try {
        final int id;
        if (assetPlatforms.isEmpty) {
          id = _int((await _q(insert, params)).first['id']);
        } else {
          // The declared asset plan is written with the patch, so the patch is
          // never visible without it (the promote guard's input).
          id = await _db.tx((s) async {
            final r = await s.query(insert, params);
            final patchId = _int(r.first['id']);
            for (final platform in assetPlatforms) {
              await s.query(
                'INSERT INTO patch_asset_plans(patch_id, platform) '
                'VALUES (@p, @pl)',
                {'p': patchId, 'pl': platform},
              );
            }
            return patchId;
          });
        }
        return (await patch(id))!;
      } on Object catch (e) {
        if (!isUniqueViolation(e) || attempt >= maxAttempts) rethrow;
        // Jitter, so a burst of publishers does not collide in lockstep.
        await Future<void>.delayed(
          Duration(milliseconds: 2 + _rng.nextInt(10 * attempt)),
        );
      }
    }
  }

  Future<PatchRow?> patch(int id) async {
    final r = await _q('SELECT * FROM patches WHERE id = @id', {'id': id});
    if (r.isEmpty) return null;
    return _patchFrom(r.first);
  }

  Future<void> setPatchStatus(int patchId, PatchStatus status) => _q(
    'UPDATE patches SET status = @s WHERE id = @id',
    {'s': status.name, 'id': patchId},
  );

  /// Sets (or, with a null [notes], clears) the patch's notes.
  Future<void> setPatchNotes(int patchId, String? notes) => _q(
    'UPDATE patches SET notes = @n WHERE id = @id',
    {'n': notes, 'id': patchId},
  );

  Future<List<PatchRow>> patchesForRelease(int releaseId) async {
    final r = await _q(
      'SELECT * FROM patches WHERE release_id = @r ORDER BY number',
      {'r': releaseId},
    );
    return r.map(_patchFrom).toList();
  }

  PatchRow _patchFrom(Map<String, Object?> m) => PatchRow(
    _int(m['id']),
    m['app_id'] as String,
    _int(m['release_id']),
    _int(m['number']),
    PatchStatus.parse(m['status'] as String),
    notes: m['notes'] as String?,
    metadata: _decodeMetadata(m['metadata']),
    createdAt: m['created_at'] == null ? null : _ts(m['created_at']),
  );

  /// Per-channel deployment state for [patchId]: `{channel, status, rollout,
  /// rolled_back, channel_deleted}` per row (newest promotion first).
  /// Empty = not promoted.
  Future<List<Map<String, Object?>>> patchDeployments(int patchId) async {
    final r = await _q(
      'SELECT c.name AS channel, c.deleted_at, cp.status, cp.rollout, cp.rollout_bps, cp.rollout_schedule, '
      'cp.rolled_back, cp.platforms '
      'FROM channel_patches cp JOIN channels c ON c.id = cp.channel_id '
      'WHERE cp.patch_id = @p ORDER BY cp.promoted_at DESC',
      {'p': patchId},
    );
    return r
        .map(
          (m) => {
            'channel': m['channel'],
            'status': m['status'],
            // A number: whole percentages stay integers, as they always were.
            'rollout': percentageOf(effectiveRolloutBps(m)),
            'rollout_percentage': effectiveRolloutBps(m) / 100,
            ..._scheduleJson(m),
            'rolled_back': asDbBool(m['rolled_back']),
            // Present only for a row that serves some of the patch's
            // platforms; absent means every platform it carries.
            if (_platformSet(m['platforms']) case final set?)
              'platforms': (set.toList()..sort()),
            'channel_deleted': m['deleted_at'] != null,
          },
        )
        .toList();
  }

  /// The timed-rollout keys of a deployment row. `rollout_steps` (the steps
  /// still ahead, from the one in force) and `rollout_next_step_at` appear
  /// only while a schedule is in progress; the weekend pause and zone are
  /// always reported.
  Map<String, Object?> _scheduleJson(Map<String, Object?> m) {
    final schedule = RolloutSchedule.tryParse(m['rollout_schedule']);
    if (schedule == null) {
      return {'rollout_pause_weekends': false, 'rollout_timezone': 'UTC'};
    }
    final pos = schedule.positionAt(rolloutClock());
    final next = pos.nextStepAt;
    return {
      if (next != null) ...{
        'rollout_steps': [
          for (final s in schedule.steps.skip(pos.index))
            {'percentage': percentageOf(s.bps), 'duration_minutes': ?s.minutes},
        ],
        'rollout_next_step_at': next.toUtc().toIso8601String(),
      },
      'rollout_pause_weekends': schedule.pauseWeekends,
      'rollout_timezone': schedule.timezone,
    };
  }

  /// True if [patchId] has ever been promoted to a channel (active or since
  /// withdrawn). A promoted patch's artifact set is frozen: accepting a new
  /// arch afterwards would flip the patch back to `uploading` and silently
  /// unserve it mid-rollout.
  Future<bool> patchIsPromoted(int patchId) async {
    final r = await _q(
      'SELECT 1 FROM channel_patches WHERE patch_id = @p LIMIT 1',
      {'p': patchId},
    );
    return r.isNotEmpty;
  }

  /// True if any patch of [releaseId] is live on a channel right now: a
  /// `channel_patches` row still `active`. A rolled-back (or superseded) row
  /// is `withdrawn`, so rolling a patch back is the first step to deleting its
  /// release, which then waits out [releaseDeleteGrace] (7 days) after the
  /// rollback unless forced.
  Future<bool> releaseHasLivePatch(int releaseId) async {
    final r = await _q(
      'SELECT 1 FROM channel_patches WHERE status = @a AND patch_id IN '
      '(SELECT id FROM patches WHERE release_id = @r) LIMIT 1',
      {'r': releaseId, 'a': ChannelPatchStatus.active.name},
    );
    return r.isNotEmpty;
  }

  /// When the newest withdrawal (a rollback, or a patch superseded on its
  /// channel) of any patch of [releaseId] happened, if that was less than
  /// [releaseDeleteGrace] ago; null if there is none that recent.
  ///
  /// Deleting the release deletes its `channel_patches` rows, rolled-back ones
  /// included, and a device that has not checked in since a rollback learns to
  /// drop the patch only from such a row. The comparison is in SQL because
  /// `withdrawn_at` is a `DateTime` on Postgres and a `String` on SQLite.
  Future<DateTime?> releaseRecentWithdrawal(int releaseId) async {
    final r = await _q(
      'SELECT MAX(cp.withdrawn_at) AS w FROM channel_patches cp '
      'JOIN patches p ON p.id = cp.patch_id WHERE p.release_id = @r '
      "AND cp.withdrawn_at > now() - interval '${releaseDeleteGrace.inDays} days'",
      {'r': releaseId},
    );
    final w = r.isEmpty ? null : r.first['w'];
    if (w == null) return null;
    return w is DateTime ? w.toUtc() : DateTime.parse(w.toString()).toUtc();
  }

  /// True if [patchId] has been rolled back on any channel.
  Future<bool> patchRolledBack(int patchId) async {
    final r = await _q(
      'SELECT 1 FROM channel_patches WHERE patch_id = @p AND rolled_back = true LIMIT 1',
      {'p': patchId},
    );
    return r.isNotEmpty;
  }

  Future<int?> latestPatchNumberForApp(String appId) async {
    final r = await _q(
      'SELECT MAX(number) AS n FROM patches WHERE app_id = @a',
      {'a': appId},
    );
    final n = r.first['n'];
    return n == null ? null : _int(n);
  }

  // ---- Channels ----

  Future<ChannelRow> createChannel(String appId, String name) async {
    final r = await _q(
      'INSERT INTO channels(app_id, name) VALUES (@a,@n) RETURNING id',
      {'a': appId, 'n': name},
    );
    return ChannelRow(_int(r.first['id']), appId, name);
  }

  ChannelRow _chFrom(Map<String, Object?> m) => ChannelRow(
    _int(m['id']),
    m['app_id'] as String,
    m['name'] as String,
    deleted: m['deleted_at'] != null,
  );

  /// The channel named [name] on [appId]. A soft-deleted channel is returned
  /// only with [includeDeleted]: patch-check needs it, so devices on it still
  /// learn about rollbacks, and channel create needs it to restore rather than
  /// collide with `UNIQUE(app_id, name)`.
  Future<ChannelRow?> channel(
    String appId,
    String name, {
    bool includeDeleted = false,
  }) async {
    final r = await _q(
      'SELECT * FROM channels WHERE app_id = @a AND name = @n'
      '${includeDeleted ? '' : ' AND deleted_at IS NULL'}',
      {'a': appId, 'n': name},
    );
    return r.isEmpty ? null : _chFrom(r.first);
  }

  Future<ChannelRow?> channelById(int id, {bool includeDeleted = false}) async {
    final r = await _q(
      'SELECT * FROM channels WHERE id = @id'
      '${includeDeleted ? '' : ' AND deleted_at IS NULL'}',
      {'id': id},
    );
    return r.isEmpty ? null : _chFrom(r.first);
  }

  /// Live channels on [appId]; soft-deleted ones are not listed.
  Future<List<ChannelRow>> channels(String appId) async {
    final r = await _q(
      'SELECT * FROM channels WHERE app_id = @a AND deleted_at IS NULL '
      'ORDER BY id',
      {'a': appId},
    );
    return r.map(_chFrom).toList();
  }

  /// Soft-deletes [channelId]. Its `channel_patches` rows are left exactly as
  /// they are, so a later rollback of a patch that was live here still marks
  /// this channel and still reaches its devices through patch-check.
  Future<void> deleteChannel(int channelId) => _q(
    'UPDATE channels SET deleted_at = now() '
    'WHERE id = @id AND deleted_at IS NULL',
    {'id': channelId},
  );

  /// Restores a soft-deleted channel when its name is created again. Devices
  /// know a channel only by name, so this is the same channel to them. Whatever
  /// was active at deletion is withdrawn first (superseded, not rolled back),
  /// so a restored channel serves nothing until something is promoted to it.
  Future<ChannelRow> restoreChannel(ChannelRow channel) => _db.tx((s) async {
    await s.query(
      'UPDATE channel_patches SET status = @w, withdrawn_at = now() '
      'WHERE channel_id = @c AND status = @a',
      {
        'w': ChannelPatchStatus.withdrawn.name,
        'a': ChannelPatchStatus.active.name,
        'c': channel.id,
      },
    );
    await s.query('UPDATE channels SET deleted_at = NULL WHERE id = @c', {
      'c': channel.id,
    });
    return ChannelRow(channel.id, channel.appId, channel.name);
  });

  // ---- ChannelPatches ----

  /// Promote [patchId] to [channelId] transactionally: supersede other active
  /// patches on the channel (stop serving them — not a rollback) and activate
  /// this one.
  ///
  /// Supersession is scoped to the incoming patch's **release**: a channel can
  /// carry several live releases, and promoting a patch of one never withdraws
  /// another's.
  ///
  /// Supersession is also scoped **per platform**. The Shorebird CLI creates one
  /// patch per platform — `--platforms=android,ios` publishes TWO patches — so
  /// withdrawing every other active patch made the last-promoted platform evict
  /// the other, and those devices silently fell back to no patch. A channel
  /// therefore holds at most one active patch *per platform*, not one overall.
  ///
  /// A patch is superseded only when the incoming one **fully covers** it —
  /// every platform it carries is also carried by [patchId]. Withdrawing on any
  /// overlap re-created the same bug in the opposite direction: nothing stops a
  /// patch carrying artifacts for several platforms (`_createPatchArtifact`
  /// takes `platform` per artifact), and promoting an android-only patch over
  /// an active android+ios one would withdraw the whole `channel_patches` row,
  /// unserving the iOS devices. Leaving a partially-covered patch active is
  /// safe because [activeChannelPatch] resolves per platform and takes the
  /// highest patch number: android gets the newcomer, iOS keeps the incumbent.
  ///
  /// With [platforms] (a subset of the patch's platforms) the new row serves
  /// only those, and only patches whose platforms all lie inside them are
  /// superseded. Omitted means every platform the patch carries.
  ///
  /// With [clearRolledBack] (the request named `platforms`), promoting a
  /// platform the patch was rolled back for on [channelId] clears that
  /// rolled-back state there, so the platform is live again and no device on
  /// the channel is told to revert it: the rows that carried it lose their
  /// `rolled_back` mark (split first when they carried more). Other channels
  /// keep theirs. Without it a re-promote would add a live row beside the
  /// stale one, and a device would be offered the patch and told to roll it
  /// back in one response. Not set, nothing is cleared, as before `platforms`
  /// existed.
  ///
  /// [raise] (the rows of the patch already live on [channelId] that [raisePlatforms]
  /// names, with the schedule the caller read, as for [setRolloutPlatforms]) is
  /// raised in the same transaction. False, with nothing written, when a guard
  /// on one of them fails.
  Future<bool> promote(
    int channelId,
    int patchId, {
    int rolloutBps = 10000,
    RolloutSchedule? schedule,
    Set<String>? platforms,
    Map<int, ({String? stored, DateTime? before})>? raise,
    Set<String> raisePlatforms = const {},
    bool clearRolledBack = false,
  }) async {
    try {
      await _promoteTx(
        channelId,
        patchId,
        rolloutBps: rolloutBps,
        schedule: schedule,
        platforms: platforms,
        raise: raise,
        raisePlatforms: raisePlatforms,
        clearRolledBack: clearRolledBack,
      );
      return true;
    } on _RolloutRace {
      return false;
    }
  }

  Future<void> _promoteTx(
    int channelId,
    int patchId, {
    required int rolloutBps,
    RolloutSchedule? schedule,
    Set<String>? platforms,
    Map<int, ({String? stored, DateTime? before})>? raise,
    required Set<String> raisePlatforms,
    required bool clearRolledBack,
  }) => _db.tx((s) async {
    await _lockPatch(s, patchId);
    final full = await _patchPlatformsIn(s, patchId);
    final incoming = platforms ?? full;
    // A declared asset plan with no committed manifest for a platform this
    // promote targets would ship that platform's code without its assets.
    // Evaluated under the patch lock, which `assets/commit` takes too, so a
    // commit is either seen here or finds the platform live. No expiry: see
    // selfhost/ASSET_PATCHING.md, "Promote-before-commit guard".
    final pending = (await _pendingAssetPlatformsIn(
      s,
      patchId,
    )).intersection(incoming);
    if (pending.isNotEmpty) {
      final names = (pending.toList()..sort()).join(', ');
      throw DomainException(
        409,
        'patch_asset_commit_pending',
        'Patch $patchId declared asset changes for $names but has not '
            'committed them, so it cannot be promoted for '
            '${pending.length == 1 ? 'that platform' : 'those platforms'}. '
            'Its CLI run did not finish; publish a new patch.',
      );
    }
    // `/patches/assets` names no channel and withholds a patch's assets
    // wherever any channel has it rolled back, so promoting it here while
    // another channel has it rolled back would offer a device the patch with
    // no assets. Checked under the patch lock, so a rollback cannot land
    // between the check and the write.
    final elsewhere = await _rolledBackElsewhereIn(
      s,
      patchId,
      channelId,
      incoming,
      full,
    );
    if (elsewhere.isNotEmpty) throw RolledBackElsewhere(elsewhere);
    if (raise != null && raise.isNotEmpty) {
      await _raiseIn(
        s,
        channelId,
        patchId,
        rolloutBps,
        raisePlatforms,
        schedule,
        raise,
        full,
      );
    }
    // Clear the rolled-back state of the platforms being promoted.
    final stale = clearRolledBack
        ? await s.query(
            'SELECT id, platforms FROM channel_patches '
            'WHERE patch_id = @p AND channel_id = @c AND rolled_back = true '
            'ORDER BY id',
            {'p': patchId, 'c': channelId},
          )
        : const <Map<String, Object?>>[];
    for (final m in stale) {
      final eff = _platformSet(m['platforms']) ?? full;
      final hit = eff.intersection(incoming);
      if (hit.isEmpty) continue;
      final id = await _splitRow(s, _int(m['id']), eff, hit, full);
      await s.query(
        'UPDATE channel_patches SET rolled_back = false, superseded = false '
        'WHERE id = @id',
        {'id': id},
      );
    }
    // Only patches of the incoming patch's own release: numbers and platforms
    // mean something per release, and a channel can carry several live
    // releases. A patch with no artifacts has an empty platform set and so
    // supersedes nothing (it can serve no device).
    final rows = await s.query(
      'SELECT cp.id AS id, cp.patch_id AS patch_id, cp.platforms AS platforms '
      'FROM channel_patches cp JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.status = @a AND cp.patch_id <> @p '
      'AND p.release_id = (SELECT release_id FROM patches WHERE id = @p)',
      {'a': ChannelPatchStatus.active.name, 'c': channelId, 'p': patchId},
    );
    final carried = <int, Set<String>>{};
    for (final m in rows) {
      final other = _int(m['patch_id']);
      final eff =
          _platformSet(m['platforms']) ??
          (carried[other] ??= await _patchPlatformsIn(s, other));
      if (eff.isEmpty || !incoming.containsAll(eff)) continue;
      await s.query(
        'UPDATE channel_patches SET status = @w, withdrawn_at = now(), '
        'superseded = true WHERE id = @id',
        {'w': ChannelPatchStatus.withdrawn.name, 'id': _int(m['id'])},
      );
    }
    await s.query(
      'INSERT INTO channel_patches(channel_id, patch_id, status, rollout, '
      'rollout_bps, rollout_schedule, rolled_back, platforms) '
      'VALUES (@c,@p,@s,@r,@b,@sch,false,@pl)',
      {
        'sch': schedule?.toStored(),
        'c': channelId,
        'p': patchId,
        's': ChannelPatchStatus.active.name,
        // `rollout` stays the whole percentage, rounded down, for a server
        // that predates `rollout_bps` and for anything reading the column.
        'r': rolloutBps ~/ 100,
        'b': rolloutBps,
        'pl': _platformsColumn(incoming, full),
      },
    );
  });

  /// Newest active patch of [releaseId] on [channelId]. Required: patch
  /// numbers are per release, so a newer release's patch 3 must not outrank this
  /// release's patch 1, and a caller that forgot the release would bring that
  /// bug back. When [platform] is given, only considers patches that actually carry an
  /// artifact for it.
  ///
  /// The platform filter matters because a channel can hold one active patch
  /// per platform (see [promote]); picking the globally-newest active patch
  /// would hand an Android device an iOS-only patch and serve it nothing.
  Future<ChannelPatchRow?> activeChannelPatch(
    int channelId, {
    required int releaseId,
    String? platform,
  }) async {
    final r = await _q(
      'SELECT cp.* FROM channel_patches cp JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.status = @s '
      'AND p.release_id = @rel '
      '${platform == null ? '' : 'AND EXISTS ('
                '  SELECT 1 FROM artifacts a'
                "  WHERE a.owner_kind = 'patch' AND a.owner_id = cp.patch_id"
                '    AND a.platform = @plat'
                ') '}'
      'ORDER BY p.number DESC, cp.id DESC',
      {
        'c': channelId,
        's': ChannelPatchStatus.active.name,
        'rel': releaseId,
        if (platform != null) 'plat': platform,
      },
    );
    // A row serving only some of its patch's platforms counts only for those.
    for (final m in r) {
      final only = _platformSet(m['platforms']);
      if (platform == null || only == null || only.contains(platform)) {
        return _cpFrom(m);
      }
    }
    return null;
  }

  /// Previously-promoted, never-rolled-back channel patches for [channelId],
  /// newest first.
  ///
  /// Exists for one narrow case: the active patch is of a kind this client
  /// cannot install (an assets-only patch reaching a stock updater), and
  /// offering it nothing would silently strip a patch it was already entitled
  /// to. Superseded patches are still perfectly good code — they were replaced,
  /// not withdrawn for being broken — whereas a rolled-back patch was pulled
  /// deliberately and must never be served again.
  Future<List<ChannelPatchRow>> supersededChannelPatches(
    int channelId, {
    required int releaseId,
    String? platform,
  }) async {
    final r = await _q(
      'SELECT cp.* FROM channel_patches cp JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.status = @s AND cp.rolled_back = false '
      'AND p.release_id = @rel '
      '${platform == null ? '' : 'AND EXISTS ('
                '  SELECT 1 FROM artifacts a'
                "  WHERE a.owner_kind = 'patch' AND a.owner_id = cp.patch_id"
                '    AND a.platform = @plat'
                ') '}'
      'ORDER BY p.number DESC, cp.id DESC',
      {
        'c': channelId,
        's': ChannelPatchStatus.withdrawn.name,
        'rel': releaseId,
        if (platform != null) 'plat': platform,
      },
    );
    return [
      for (final m in r)
        if (platform == null ||
            (_platformSet(m['platforms'])?.contains(platform) ?? true))
          _cpFrom(m),
    ];
  }

  Future<ChannelPatchRow?> activeChannelPatchForPatch(
    int channelId,
    int patchId,
  ) async {
    final r = await _q(
      'SELECT * FROM channel_patches WHERE channel_id = @c AND patch_id = @p AND status = @s LIMIT 1',
      {'c': channelId, 'p': patchId, 's': ChannelPatchStatus.active.name},
    );
    if (r.isEmpty) return null;
    return _cpFrom(r.first);
  }

  ChannelPatchRow _cpFrom(Map<String, Object?> m) => ChannelPatchRow(
    id: _int(m['id']),
    channelId: _int(m['channel_id']),
    patchId: _int(m['patch_id']),
    status: ChannelPatchStatus.parse(m['status'] as String),
    rolloutBps: effectiveRolloutBps(m),
    rolledBack: asDbBool(m['rolled_back']),
    rolloutSchedule: m['rollout_schedule'] as String?,
    platforms: _platformSet(m['platforms']),
  );

  /// The platforms a `channel_patches.platforms` value names; null for NULL
  /// (every platform the patch carries).
  static Set<String>? _platformSet(Object? v) {
    final s = v?.toString() ?? '';
    return s.isEmpty ? null : s.split(',').toSet();
  }

  /// The column value for a row serving [set] of a patch carrying [full]:
  /// NULL when it is all of them.
  static String? _platformsColumn(Set<String> set, Set<String> full) =>
      set.containsAll(full) ? null : (set.toList()..sort()).join(',');

  /// The platforms [patchId] has artifacts for.
  Future<Set<String>> patchPlatforms(int patchId) async {
    final r = await _q(
      'SELECT DISTINCT platform FROM artifacts '
      "WHERE owner_kind = 'patch' AND owner_id = @p",
      {'p': patchId},
    );
    return {for (final m in r) m['platform']! as String};
  }

  Future<Set<String>> _patchPlatformsIn(DbSession s, int patchId) async {
    final r = await s.query(
      'SELECT DISTINCT platform FROM artifacts '
      "WHERE owner_kind = 'patch' AND owner_id = @p",
      {'p': patchId},
    );
    return {for (final m in r) m['platform']! as String};
  }

  /// Narrows row [rowId], which serves [eff], to the [hit] subset of it and
  /// returns the id of the row that now serves exactly [hit]: [rowId] itself
  /// when [hit] is all of [eff], else a copy of the row (every column) for
  /// [hit], with [rowId] left serving the rest.
  Future<int> _splitRow(
    DbSession s,
    int rowId,
    Set<String> eff,
    Set<String> hit,
    Set<String> full,
  ) async {
    final rest = eff.difference(hit);
    if (rest.isEmpty) return rowId;
    await s.query('UPDATE channel_patches SET platforms = @pl WHERE id = @id', {
      'pl': _platformsColumn(rest, full) ?? (rest.toList()..sort()).join(','),
      'id': rowId,
    });
    final r = await s.query(
      'INSERT INTO channel_patches(channel_id, patch_id, status, rollout, '
      'rollout_bps, rollout_schedule, rolled_back, superseded, promoted_at, '
      'withdrawn_at) '
      'SELECT channel_id, patch_id, status, rollout, rollout_bps, '
      'rollout_schedule, rolled_back, superseded, promoted_at, withdrawn_at '
      'FROM channel_patches WHERE id = @id RETURNING id',
      {'id': rowId},
    );
    final newId = _int(r.first['id']);
    await s.query('UPDATE channel_patches SET platforms = @pl WHERE id = @id', {
      'pl': (hit.toList()..sort()).join(','),
      'id': newId,
    });
    return newId;
  }

  /// Every active row of [patchId] on [channelId], oldest first. A patch has
  /// several only after a `platforms` request split one.
  Future<List<ChannelPatchRow>> activeChannelRowsForPatch(
    int channelId,
    int patchId,
  ) async {
    final r = await _q(
      'SELECT * FROM channel_patches WHERE channel_id = @c AND patch_id = @p '
      'AND status = @s ORDER BY id',
      {'c': channelId, 'p': patchId, 's': ChannelPatchStatus.active.name},
    );
    return r.map(_cpFrom).toList();
  }

  /// The platforms [patchId] is rolled back for on any channel (the union of
  /// what its rolled-back rows serve).
  Future<Set<String>> rolledBackPlatforms(int patchId) async {
    final r = await _q(
      'SELECT platforms FROM channel_patches '
      'WHERE patch_id = @p AND rolled_back = true',
      {'p': patchId},
    );
    if (r.isEmpty) return const <String>{};
    final full = await patchPlatforms(patchId);
    return {for (final m in r) ...(_platformSet(m['platforms']) ?? full)};
  }

  /// The other channels (by name, deleted ones included, as
  /// [rolledBackPlatforms] counts them) where [patchId] is rolled back for any
  /// of [platforms], with the platforms of [platforms] it is rolled back for
  /// there, read inside transaction [s].
  Future<Map<String, Set<String>>> _rolledBackElsewhereIn(
    DbSession s,
    int patchId,
    int channelId,
    Set<String> platforms,
    Set<String> full,
  ) async {
    final r = await s.query(
      'SELECT c.name AS channel, cp.platforms AS platforms '
      'FROM channel_patches cp JOIN channels c ON c.id = cp.channel_id '
      'WHERE cp.patch_id = @p AND cp.rolled_back = true '
      'AND cp.channel_id <> @c',
      {'p': patchId, 'c': channelId},
    );
    final out = <String, Set<String>>{};
    for (final m in r) {
      final hit = (_platformSet(m['platforms']) ?? full).intersection(
        platforms,
      );
      if (hit.isNotEmpty) (out[m['channel']! as String] ??= {}).addAll(hit);
    }
    return out;
  }

  /// Records one platform of a CLI run in [appId]'s build history. A record
  /// the CLI sent twice (same run and platform) is kept once: the id of the
  /// first is returned.
  Future<int> recordBuildRun(
    String appId, {
    required String runId,
    required String command,
    required String platform,
    required String outcome,
    String? reason,
    int? releaseId,
    int? patchId,
    required String startedAt,
    required int durationMs,
    required bool dryRun,
    Map<String, Object?>? metadata,
    Map<String, Object?>? buildFlags,
  }) async {
    Future<int?> existing() async {
      final r = await _q(
        'SELECT id FROM build_runs WHERE app_id = @a AND run_id = @r '
        'AND platform = @p',
        {'a': appId, 'r': runId, 'p': platform},
      );
      return r.isEmpty ? null : _int(r.first['id']);
    }

    final seen = await existing();
    if (seen != null) return seen;
    try {
      final r = await _q(
        'INSERT INTO build_runs(app_id, run_id, command, platform, outcome, '
        'reason, release_id, patch_id, started_at, duration_ms, dry_run, '
        'metadata, build_flags) VALUES (@a,@r,@c,@p,@o,@re,@rel,@pa,@st,@d,'
        '@dr,@md,@bf) RETURNING id',
        {
          'a': appId,
          'r': runId,
          'c': command,
          'p': platform,
          'o': outcome,
          're': reason,
          'rel': releaseId,
          'pa': patchId,
          'st': startedAt,
          'd': durationMs,
          'dr': dryRun,
          'md': metadata == null ? null : jsonEncode(metadata),
          'bf': buildFlags == null ? null : jsonEncode(buildFlags),
        },
      );
      return _int(r.first['id']);
    } on Object catch (e) {
      // Two sends of one record racing: the loser reads the winner's row.
      if (!isUniqueViolation(e)) rethrow;
      return (await existing())!;
    }
  }

  /// One build run of [appId] (`command`, `platform`, `outcome`, `dry_run`,
  /// `release_id`), or null when the app has none with [id].
  Future<Map<String, Object?>?> buildRun(String appId, int id) async {
    final r = await _q(
      'SELECT * FROM build_runs WHERE app_id = @a AND id = @i',
      {'a': appId, 'i': id},
    );
    return r.isEmpty ? null : r.first;
  }

  /// Links build run [id] of [appId] to [releaseId]. False when it already
  /// names another release; linking the same release again is true. One
  /// conditional write, so two linkers cannot both win.
  Future<bool> linkBuildRun(String appId, int id, int releaseId) async {
    final r = await _q(
      'UPDATE build_runs SET release_id = @rel WHERE app_id = @a AND id = @i '
      'AND (release_id IS NULL OR release_id = @rel) RETURNING id',
      {'a': appId, 'i': id, 'rel': releaseId},
    );
    return r.isNotEmpty;
  }

  /// [appId]'s build history, newest first.
  Future<List<Map<String, Object?>>> buildRuns(
    String appId, {
    int limit = 50,
    bool withBlobs = true,
  }) async {
    final r = await _q(
      'SELECT * FROM build_runs WHERE app_id = @a ORDER BY id DESC LIMIT @l',
      {'a': appId, 'l': limit},
    );
    return [
      for (final m in r)
        {
          'id': _int(m['id']),
          'run_id': m['run_id'],
          'command': m['command'],
          'platform': m['platform'],
          'outcome': m['outcome'],
          'reason': ?m['reason'],
          'release_id': ?m['release_id'],
          'patch_id': ?m['patch_id'],
          'started_at': m['started_at'],
          'duration_ms': _int(m['duration_ms']),
          'dry_run': asDbBool(m['dry_run']),
          if (withBlobs) 'metadata': ?_decodeMetadata(m['metadata']),
          if (withBlobs) 'build_flags': ?_decodeMetadata(m['build_flags']),
          'created_at': _ts(m['created_at']),
        },
    ];
  }

  /// Sets the rollout of the active row of [patchId] on [channelId] to
  /// [rolloutBps], on the timed [schedule] when given and as a fixed rollout
  /// otherwise (which ends any schedule the row was on).
  ///
  /// With [onlyRaise] the UPDATE itself refuses a value below the current one
  /// (read through the same rule as [effectiveRolloutBps], so a row an old pod
  /// wrote is judged by its `rollout`), and the result says whether it wrote:
  /// two concurrent raises cannot lower each other. With [expectSchedule] it
  /// writes only while the row still has that stored schedule (null: none), so
  /// a read of a timed rollout's current step cannot be applied after another
  /// request replaced it. With [ifBefore] (the instant the caller read the
  /// next step of a timed rollout to start at) it also writes only while the
  /// database clock is before it, so a slow UPDATE or a pod whose clock runs
  /// behind cannot lower the rollout under devices a step just reached.
  /// False means nothing was written.
  Future<bool> setRollout(
    int channelId,
    int patchId,
    int rolloutBps, {
    bool onlyRaise = false,
    RolloutSchedule? schedule,
    ({String? stored})? expectSchedule,
    DateTime? ifBefore,
  }) async {
    final expected = expectSchedule?.stored;
    final r = await _q(
      'UPDATE channel_patches SET rollout = @r, rollout_bps = @b, '
      'rollout_schedule = @sch '
      'WHERE channel_id = @c AND patch_id = @p AND status = @s '
      '${expectSchedule == null
          ? ''
          : expected == null
          ? 'AND rollout_schedule IS NULL '
          : 'AND rollout_schedule = @exp '}'
      '${ifBefore == null ? '' : 'AND now() < @before '}'
      '${onlyRaise ? 'AND (CASE WHEN rollout_bps IS NOT NULL '
                'AND rollout_bps / 100 = rollout THEN rollout_bps '
                'ELSE rollout * 100 END) <= @b ' : ''}'
      'RETURNING id',
      {
        'r': rolloutBps ~/ 100,
        'b': rolloutBps,
        'sch': schedule?.toStored(),
        'c': channelId,
        'p': patchId,
        's': ChannelPatchStatus.active.name,
        if (expected != null) 'exp': expected,
        if (ifBefore != null) 'before': ifBefore.toUtc(),
      },
    );
    return r.isNotEmpty;
  }

  /// [setRollout] for the rows of [patchId] on [channelId] named in
  /// [expected] (row id to the schedule the caller read and the instant its
  /// next step applies), narrowed to [platforms]: a row serving more than
  /// those is split first, so only those platforms change. All or nothing: if
  /// any row is no longer active, or its schedule changed, or a fixed rollout
  /// would be lowered, nothing is written and the result is false.
  Future<bool> setRolloutPlatforms(
    int channelId,
    int patchId,
    int rolloutBps,
    Set<String> platforms, {
    RolloutSchedule? schedule,
    required Map<int, ({String? stored, DateTime? before})> expected,
  }) async {
    try {
      return await _db.tx((s) async {
        await _lockPatch(s, patchId);
        final full = await _patchPlatformsIn(s, patchId);
        await _raiseIn(
          s,
          channelId,
          patchId,
          rolloutBps,
          platforms,
          schedule,
          expected,
          full,
        );
        return true;
      });
    } on _RolloutRace {
      return false;
    }
  }

  /// The writes of [setRolloutPlatforms], inside transaction [s]; throws
  /// [_RolloutRace] when a guard fails.
  Future<void> _raiseIn(
    DbSession s,
    int channelId,
    int patchId,
    int rolloutBps,
    Set<String> platforms,
    RolloutSchedule? schedule,
    Map<int, ({String? stored, DateTime? before})> expected,
    Set<String> full,
  ) async {
    for (final MapEntry(key: id, value: guard) in expected.entries) {
      final cur = await s.query(
        'SELECT platforms FROM channel_patches WHERE id = @id '
        'AND channel_id = @c AND patch_id = @p AND status = @s',
        {
          'id': id,
          'c': channelId,
          'p': patchId,
          's': ChannelPatchStatus.active.name,
        },
      );
      if (cur.isEmpty) throw _RolloutRace();
      final eff = _platformSet(cur.first['platforms']) ?? full;
      final hit = platforms.isEmpty ? eff : eff.intersection(platforms);
      final rowId = await _splitRow(s, id, eff, hit, full);
      final done = await s.query(
        'UPDATE channel_patches SET rollout = @r, rollout_bps = @b, '
        'rollout_schedule = @sch '
        'WHERE id = @id AND status = @s '
        '${guard.stored == null ? 'AND rollout_schedule IS NULL ' : 'AND rollout_schedule = @exp '}'
        '${guard.before == null ? '' : 'AND now() < @before '}'
        '${guard.stored != null ? '' : 'AND (CASE WHEN rollout_bps IS NOT NULL '
                  'AND rollout_bps / 100 = rollout THEN rollout_bps '
                  'ELSE rollout * 100 END) <= @b '}'
        'RETURNING id',
        {
          'r': rolloutBps ~/ 100,
          'b': rolloutBps,
          'sch': schedule?.toStored(),
          'id': rowId,
          's': ChannelPatchStatus.active.name,
          if (guard.stored != null) 'exp': guard.stored,
          if (guard.before != null) 'before': guard.before!.toUtc(),
        },
      );
      if (done.isEmpty) throw _RolloutRace();
    }
  }

  /// Drops build history older than [days], on the same terms as
  /// [purgeOldEvents] (`days <= 0` keeps everything, the default).
  Future<void> purgeOldBuildRuns(int days) async {
    if (days <= 0) return;
    await _q(
      "DELETE FROM build_runs WHERE created_at < now() - interval '$days days'",
    );
  }

  /// Withdraws [patchId] on [channelId]. With [rollback] it also marks the row
  /// rolled back, which takes the patch lock like every other write of
  /// rolled-back state (see [_lockPatch]).
  Future<void> withdraw(int channelId, int patchId, {required bool rollback}) =>
      _db.tx((s) async {
        if (rollback) await _lockPatch(s, patchId);
        await s.query(
          'UPDATE channel_patches SET status = @w, withdrawn_at = now(), '
          'rolled_back = @rb, superseded = false '
          'WHERE channel_id = @c AND patch_id = @p AND status = @a',
          {
            'w': ChannelPatchStatus.withdrawn.name,
            'rb': rollback,
            'c': channelId,
            'p': patchId,
            'a': ChannelPatchStatus.active.name,
          },
        );
      });

  /// [withdraw] with `rollback: true` on every channel where [patchId] is
  /// active, for the release-scoped upstream rollback route, which names no
  /// channel. One statement, so a concurrent caller cannot also claim the
  /// change: the loser sees no rows. Returns the channel ids it rolled back;
  /// empty means nothing was active.
  Future<List<int>> rollbackActive(int patchId) => _db.tx((s) async {
    await _lockPatch(s, patchId);
    final r = await s.query(
      'UPDATE channel_patches SET status = @w, withdrawn_at = now(), rolled_back = true '
      'WHERE patch_id = @p AND status = @a RETURNING channel_id',
      {
        'w': ChannelPatchStatus.withdrawn.name,
        'p': patchId,
        'a': ChannelPatchStatus.active.name,
      },
    );
    return r.map((m) => _int(m['channel_id'])).toList();
  });

  /// Rolls [patchId] back everywhere and restores the prior patch where it was
  /// active, all in one transaction, so a failure between the two cannot leave
  /// a patch rolled back with nothing restored (a retry would answer "already
  /// rolled back" and repair nothing).
  ///
  /// - On every channel where it is `active`: withdrawn and rolled back, then
  ///   the prior patch is restored (see [_restorePriorIn]).
  /// - On every other channel where it has a withdrawn row (superseded, or
  ///   withdrawn without a rollback): the row is marked rolled back, so devices
  ///   on that channel are told to revert and the patch can never be restored
  ///   there. A rollback therefore means "pulled", on all channels, which is
  ///   also what `/patches/assets` assumes ([patchRolledBack] is any channel).
  ///
  /// Both lists are empty when nothing changed (never promoted, or already
  /// rolled back everywhere).
  ///
  /// With [platforms] (a subset of the patch's platforms) only those platforms
  /// are rolled back: a row serving more is split, the others stay live, and
  /// only the platforms rolled back are restored. Omitted, or all of them,
  /// means the whole patch, as above.
  Future<RollbackOutcome> rollbackAndRestore(
    int patchId, {
    Set<String>? platforms,
  }) => _db.tx((s) async {
    await _lockPatch(s, patchId);
    final full = await _patchPlatformsIn(s, patchId);
    if (platforms != null &&
        platforms.isNotEmpty &&
        !platforms.containsAll(full)) {
      return _rollbackPlatforms(s, patchId, platforms, full);
    }
    final active = await s.query(
      'UPDATE channel_patches SET status = @w, withdrawn_at = now(), '
      'rolled_back = true WHERE patch_id = @p AND status = @a '
      'RETURNING channel_id',
      {
        'w': ChannelPatchStatus.withdrawn.name,
        'p': patchId,
        'a': ChannelPatchStatus.active.name,
      },
    );
    final marked = await s.query(
      'UPDATE channel_patches SET rolled_back = true '
      'WHERE patch_id = @p AND status = @w AND rolled_back = false '
      'RETURNING channel_id',
      {'p': patchId, 'w': ChannelPatchStatus.withdrawn.name},
    );
    final activeIds = [for (final m in active) _int(m['channel_id'])];
    final restored = <RestoredPatch>[];
    for (final channelId in activeIds) {
      restored.addAll(await _restorePriorIn(s, channelId, patchId));
    }
    return RollbackOutcome(
      activeChannelIds: activeIds,
      markedChannelIds: [for (final m in marked) _int(m['channel_id'])],
      restored: restored,
    );
  });

  Future<RollbackOutcome> _rollbackPlatforms(
    DbSession s,
    int patchId,
    Set<String> target,
    Set<String> full,
  ) async {
    final rows = await s.query(
      'SELECT id, channel_id, status, rolled_back, platforms '
      'FROM channel_patches WHERE patch_id = @p ORDER BY id',
      {'p': patchId},
    );
    final activeIds = <int>[];
    final markedIds = <int>[];
    for (final m in rows) {
      if (asDbBool(m['rolled_back'])) continue;
      final eff = _platformSet(m['platforms']) ?? full;
      final hit = eff.intersection(target);
      if (hit.isEmpty) continue;
      final id = await _splitRow(s, _int(m['id']), eff, hit, full);
      final channelId = _int(m['channel_id']);
      if (m['status'] == ChannelPatchStatus.active.name) {
        await s.query(
          'UPDATE channel_patches SET status = @w, withdrawn_at = now(), '
          'rolled_back = true WHERE id = @id',
          {'w': ChannelPatchStatus.withdrawn.name, 'id': id},
        );
        if (!activeIds.contains(channelId)) activeIds.add(channelId);
      } else {
        await s.query(
          'UPDATE channel_patches SET rolled_back = true WHERE id = @id',
          {'id': id},
        );
        if (!markedIds.contains(channelId)) markedIds.add(channelId);
      }
    }
    final restored = <RestoredPatch>[];
    for (final channelId in activeIds) {
      restored.addAll(
        await _restorePriorIn(s, channelId, patchId, only: target),
      );
    }
    return RollbackOutcome(
      activeChannelIds: activeIds,
      markedChannelIds: markedIds,
      restored: restored,
    );
  }

  /// [withdraw] with `rollback: true` on [channelId] for the admin route, plus
  /// marking the patch's withdrawn rows on every other channel rolled back and
  /// the restore, in one transaction. The caller has already checked the patch
  /// is active there; if it no longer is (a lost race) nothing changes and the
  /// outcome is empty. `activeChannelIds` is `[channelId]` on success and
  /// `markedChannelIds` are the other channels it marked.
  Future<RollbackOutcome> withdrawRollbackAndRestore(
    int channelId,
    int patchId,
  ) => _db.tx((s) async {
    await _lockPatch(s, patchId);
    final won = await s.query(
      'UPDATE channel_patches SET status = @w, withdrawn_at = now(), '
      'rolled_back = true WHERE channel_id = @c AND patch_id = @p '
      'AND status = @a RETURNING id',
      {
        'w': ChannelPatchStatus.withdrawn.name,
        'c': channelId,
        'p': patchId,
        'a': ChannelPatchStatus.active.name,
      },
    );
    if (won.isEmpty) {
      return RollbackOutcome(
        activeChannelIds: const [],
        markedChannelIds: const [],
        restored: const [],
      );
    }
    // Rolled back means pulled everywhere, as on the release-scoped route: mark
    // the patch's other withdrawn rows too, so it is reported on every channel
    // it was on and can never be restored.
    final marked = await s.query(
      'UPDATE channel_patches SET rolled_back = true '
      'WHERE patch_id = @p AND status = @w AND rolled_back = false '
      'RETURNING channel_id',
      {'p': patchId, 'w': ChannelPatchStatus.withdrawn.name},
    );
    return RollbackOutcome(
      activeChannelIds: [channelId],
      markedChannelIds: [for (final m in marked) _int(m['channel_id'])],
      restored: await _restorePriorIn(s, channelId, patchId),
    );
  });

  /// After [rolledBackPatchId] was rolled back on [channelId], makes the
  /// newest earlier patch of the same release active again, so devices that
  /// lost it when the rolled-back patch booted are offered it again.
  ///
  /// Only a row that [promote] **superseded** qualifies (`superseded`), not one
  /// an operator withdrew without a rollback: that was a decision to stop
  /// serving the patch, and an unrelated rollback must not undo it. Rows from
  /// before the column existed default to not superseded, so nothing old is
  /// restored. The patch must also still be `ready`, have a lower number, never
  /// have been rolled back on this channel, and carry a `verified` artifact for
  /// the platform it is restored for (an unverified one could not be served,
  /// and the response would claim a restore that offers something older).
  ///
  /// Per platform, like [promote]: for each platform the rolled-back patch
  /// carried that no other active patch of the release still serves, the newest
  /// qualifying patch carrying it comes back, so a rolled-back android+ios
  /// patch can restore an android patch and an ios patch. The "still serves"
  /// test does not look at `patches.status`: an invalidated active patch still
  /// blocks a restore for its platforms, as it still holds the channel row.
  /// A restored patch keeps the rollout percentage it was promoted with, so a
  /// rollback never widens exposure; a device outside that bucket reverts to
  /// the base release. Raise it with the rollout endpoint. Its artifacts are
  /// untouched, so its hash and signature are what they were.
  ///
  /// The UPDATE re-checks `superseded`, `status` and `rolled_back`: under
  /// Postgres READ COMMITTED a concurrent rollback of the candidate may commit
  /// between the SELECT and the UPDATE, and the guard makes the UPDATE a no-op
  /// then instead of leaving a row both active and rolled back.
  Future<List<RestoredPatch>> _restorePriorIn(
    DbSession s,
    int channelId,
    int rolledBackPatchId, {
    Set<String>? only,
  }) async {
    // A deleted channel serves nothing; leave its rows exactly as they are.
    final ch = await s.query('SELECT deleted_at FROM channels WHERE id = @c', {
      'c': channelId,
    });
    if (ch.isEmpty || ch.first['deleted_at'] != null) {
      return const <RestoredPatch>[];
    }
    final pr = await s.query(
      'SELECT release_id, number FROM patches WHERE id = @p',
      {'p': rolledBackPatchId},
    );
    if (pr.isEmpty) return const <RestoredPatch>[];
    final releaseId = _int(pr.first['release_id']);
    final number = _int(pr.first['number']);

    // platform -> archs of [patchId]'s artifacts (verified ones only if asked).
    Future<Map<String, Set<String>>> archesOf(
      int patchId, {
      bool verified = false,
    }) async {
      final r = await s.query(
        'SELECT DISTINCT platform, arch FROM artifacts '
        "WHERE owner_kind = 'patch' AND owner_id = @p"
        "${verified ? " AND status = '${ArtifactStatus.verified.name}'" : ''}",
        {'p': patchId},
      );
      final out = <String, Set<String>>{};
      for (final m in r) {
        (out[m['platform']! as String] ??= {}).add(m['arch']! as String);
      }
      return out;
    }

    final carried = {
      for (final e in (await archesOf(rolledBackPatchId)).entries)
        if (only == null || only.contains(e.key)) e.key: e.value,
    };

    final needed = carried.keys.toSet();
    // What the release's other active rows still serve: a row's own platforms,
    // or all its patch carries.
    final stillActive = await s.query(
      'SELECT cp.patch_id AS patch_id, cp.platforms AS platforms '
      'FROM channel_patches cp JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.status = @a AND p.release_id = @r',
      {'c': channelId, 'a': ChannelPatchStatus.active.name, 'r': releaseId},
    );
    for (final m in stillActive) {
      needed.removeAll(
        _platformSet(m['platforms']) ??
            (await archesOf(_int(m['patch_id']))).keys,
      );
    }
    if (needed.isEmpty) return const <RestoredPatch>[];

    // A patch can have several rows on a channel (promoted again after being
    // superseded), hence the newest row first.
    final rows = await s.query(
      'SELECT cp.id AS id, cp.patch_id AS patch_id, p.number AS number, '
      'cp.rollout AS rollout, cp.rollout_bps AS rollout_bps, '
      'cp.rollout_schedule AS rollout_schedule, cp.withdrawn_at AS withdrawn_at, '
      'cp.rolled_back AS rolled_back, cp.platforms AS platforms, '
      'cp.superseded AS superseded '
      'FROM channel_patches cp JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.status = @w AND p.release_id = @r '
      'AND p.number < @n AND p.status = @ready '
      'ORDER BY p.number DESC, cp.id DESC',
      {
        'c': channelId,
        'w': ChannelPatchStatus.withdrawn.name,
        'r': releaseId,
        'n': number,
        'ready': PatchStatus.ready.name,
      },
    );
    // A patch rolled back here stays rolled back, whichever of its rows says so.
    // (per platform: a patch rolled back for ios alone can still come back
    // for android).
    final rolledBack = <int, Set<String>>{};
    for (final m in rows) {
      if (!asDbBool(m['rolled_back'])) continue;
      final pid = _int(m['patch_id']);
      (rolledBack[pid] ??= {}).addAll(
        _platformSet(m['platforms']) ?? (await archesOf(pid)).keys,
      );
    }
    final restored = <RestoredPatch>[];
    for (final m in rows) {
      final patchId = _int(m['patch_id']);
      if (asDbBool(m['rolled_back'])) continue;
      if (!asDbBool(m['superseded'])) continue;
      // A patch with several rows can restore through each, for the platforms
      // still `needed`; the platform filter below stops it twice over.
      // A platform counts only if the candidate has a verified artifact for
      // every arch the rolled-back patch carried there: the check serves by
      // arch and platform, and a patch verified for another arch alone would
      // report a restore that the check then answers with something older.
      // All-or-nothing per platform: one missing arch disqualifies the whole
      // platform for this candidate, and a lower candidate may then be tried.
      // If the rolled-back patch is assets-only on a platform (its only arch
      // is the assets pseudo-arch), a code-only candidate never has that arch,
      // so it never qualifies on that platform.
      final verifiedArches = await archesOf(patchId, verified: true);
      final rowOnly = _platformSet(m['platforms']);
      final platforms = {
        for (final e in verifiedArches.entries)
          if (needed.contains(e.key) &&
              !(rolledBack[patchId]?.contains(e.key) ?? false) &&
              (rowOnly == null || rowOnly.contains(e.key)) &&
              e.value.containsAll(carried[e.key] ?? const <String>{}))
            e.key,
      };
      if (platforms.isEmpty) continue;
      // A timed rollout resumes where it stood when it was superseded, with
      // the clock restarted there: the step in force at `withdrawn_at`, held
      // for its full duration from now. Keeping the old start would let the
      // time spent superseded count, and a restored patch could jump to 100%.
      var restoredBps = effectiveRolloutBps(m);
      String? restoredSchedule;
      final old = RolloutSchedule.tryParse(m['rollout_schedule']);
      if (old != null) {
        DateTime at;
        try {
          at = DateTime.parse(_ts(m['withdrawn_at']));
        } on Object {
          at = rolloutClock();
        }
        final pos = old.positionAt(at);
        restoredBps = pos.bps;
        if (pos.nextStepAt != null) {
          restoredSchedule = RolloutSchedule(
            steps: old.steps.skip(pos.index).toList(),
            pauseWeekends: old.pauseWeekends,
            timezone: old.timezone,
            startedAt: rolloutClock().toUtc(),
          ).toStored();
        }
      }
      final done = await s.query(
        'UPDATE channel_patches SET status = @a, withdrawn_at = NULL, superseded = false, '
        'rollout = @r, rollout_bps = @b, rollout_schedule = @sch '
        'WHERE id = @id AND status = @w AND rolled_back = false '
        'AND superseded = true RETURNING id',
        {
          'r': restoredBps ~/ 100,
          'b': restoredBps,
          'sch': restoredSchedule,
          'a': ChannelPatchStatus.active.name,
          'w': ChannelPatchStatus.withdrawn.name,
          'id': _int(m['id']),
        },
      );
      if (done.isEmpty) continue;
      restored.add(
        RestoredPatch(channelId, patchId, _int(m['number']), restoredBps),
      );
      needed.removeAll(platforms);
      if (needed.isEmpty) break;
    }
    return restored;
  }

  /// The numbers of the release's patches rolled back on [channelId]; with
  /// [platform], only those rolled back for it.
  Future<List<int>> rolledBackPatchNumbers(
    int channelId,
    int releaseId, {
    String? platform,
  }) async {
    final r = await _q(
      'SELECT p.number AS n, cp.platforms AS platforms FROM channel_patches cp '
      'JOIN patches p ON p.id = cp.patch_id '
      'WHERE cp.channel_id = @c AND cp.rolled_back = true AND p.release_id = @r ORDER BY p.number',
      {'c': channelId, 'r': releaseId},
    );
    return [
      for (final m in r)
        if (platform == null ||
            (_platformSet(m['platforms'])?.contains(platform) ?? true))
          _int(m['n']),
    ];
  }

  // ---- Artifacts ----

  Future<ArtifactRow> createArtifact({
    required String ownerKind,
    required int ownerId,
    required String arch,
    required String platform,
    required String hash,
    required int size,
    String? hashSignature,
    String? podfileLockHash,
    bool canSideload = false,
    String? signingMode,
    int? signingKeyId,
  }) async {
    final token = newToken();
    final storageKey = '$ownerKind/$ownerId/$token';
    final r = await _q(
      'INSERT INTO artifacts(token, owner_kind, owner_id, arch, platform, hash, size, '
      'hash_signature, podfile_lock_hash, can_sideload, status, storage_key, '
      'signing_mode, signing_key_id) '
      'VALUES (@t,@ok,@oi,@ar,@pl,@h,@sz,@hs,@ph,@cs,@st,@sk,@sm,@sk2) RETURNING id',
      {
        't': token,
        'ok': ownerKind,
        'oi': ownerId,
        'ar': arch,
        'pl': platform,
        'h': hash,
        'sz': size,
        'hs': hashSignature,
        'ph': podfileLockHash,
        'cs': canSideload,
        'st': ArtifactStatus.pending.name,
        'sk': storageKey,
        'sm': signingMode,
        'sk2': signingKeyId,
      },
    );
    return (await _artifactById(_int(r.first['id'])))!;
  }

  Future<ArtifactRow?> _artifactById(int id) async {
    final r = await _q('SELECT * FROM artifacts WHERE id = @id', {'id': id});
    if (r.isEmpty) return null;
    return _artifactFrom(r.first);
  }

  /// An existing non-`failed` artifact for this owner/arch/platform, if any.
  /// Used to reject duplicate registration with 409 (failed uploads are
  /// retryable and are ignored here).
  Future<ArtifactRow?> existingArtifact(
    String ownerKind,
    int ownerId,
    String arch,
    String platform,
  ) async {
    final r = await _q(
      "SELECT * FROM artifacts WHERE owner_kind = @ok AND owner_id = @oi "
      "AND arch = @ar AND platform = @pl AND status <> 'failed' LIMIT 1",
      {'ok': ownerKind, 'oi': ownerId, 'ar': arch, 'pl': platform},
    );
    if (r.isEmpty) return null;
    return _artifactFrom(r.first);
  }

  Future<ArtifactRow?> artifactByToken(String token) async {
    final r = await _q('SELECT * FROM artifacts WHERE token = @t', {
      't': token,
    });
    if (r.isEmpty) return null;
    return _artifactFrom(r.first);
  }

  ArtifactRow _artifactFrom(Map<String, Object?> m) => ArtifactRow(
    id: _int(m['id']),
    token: m['token'] as String,
    ownerKind: m['owner_kind'] as String,
    ownerId: _int(m['owner_id']),
    arch: m['arch'] as String,
    platform: m['platform'] as String,
    hash: m['hash'] as String,
    size: _int(m['size']),
    hashSignature: m['hash_signature'] as String?,
    podfileLockHash: m['podfile_lock_hash'] as String?,
    canSideload: asDbBool(m['can_sideload']),
    status: ArtifactStatus.parse(m['status'] as String),
    storageKey: m['storage_key'] as String,
    uploadingAt: m['uploading_at'] == null ? null : _int(m['uploading_at']),
    createdAt: _ts(m['created_at']),
    signingMode: m['signing_mode'] as String?,
    signingKeyId: m['signing_key_id'] == null
        ? null
        : _int(m['signing_key_id']),
  );

  /// Compare-and-set: moves the artifact from [from] to [to] only if it is
  /// still in [from]. Returns whether this call made the move. Use it where two
  /// requests can race on one artifact (same upload token).
  Future<bool> transitionArtifactStatus(
    int artifactId,
    ArtifactStatus from,
    ArtifactStatus to,
  ) async {
    requireArtifactTransition(from, to);
    final r = await _q(
      'UPDATE artifacts SET status = @to, claim = NULL, uploading_at = '
      '${to == ArtifactStatus.uploading ? _nowMs : 'NULL'} '
      'WHERE id = @id AND status = @from RETURNING id',
      {'to': to.name, 'from': from.name, 'id': artifactId},
    );
    return r.isNotEmpty;
  }

  /// The database's clock in epoch milliseconds (whole seconds on SQLite), so
  /// replicas with skewed clocks agree on how old a claim is.
  String get _nowMs => _db.dialect == Dialect.postgres
      ? '(extract(epoch from clock_timestamp()) * 1000)::bigint'
      : "(cast(strftime('%s', 'now') as integer) * 1000)";

  /// Takes the upload claim of a `pending` artifact (`pending -> uploading`)
  /// with a compare-and-set. Returns the claim, a random fence the holder
  /// passes to every later call, or null if another request holds it.
  Future<String?> claimArtifact(int artifactId) async {
    final claim = _newClaim();
    final r = await _q(
      "UPDATE artifacts SET status = 'uploading', claim = @c, "
      "uploading_at = $_nowMs WHERE id = @id AND status = 'pending' "
      'RETURNING id',
      {'c': claim, 'id': artifactId},
    );
    return r.isEmpty ? null : claim;
  }

  /// Ends the claim [claim] on [artifactId], moving it to [to] (`pending`,
  /// `verified` or `failed`). Succeeds only while that claim is still the
  /// current one, so a holder whose claim was reclaimed cannot touch what the
  /// new owner is doing.
  Future<bool> settleClaim(
    int artifactId,
    String claim,
    ArtifactStatus to,
  ) async {
    requireArtifactTransition(ArtifactStatus.uploading, to);
    final r = await _q(
      'UPDATE artifacts SET status = @to, claim = NULL, uploading_at = NULL '
      "WHERE id = @id AND status = 'uploading' AND claim = @c RETURNING id",
      {'to': to.name, 'id': artifactId, 'c': claim},
    );
    return r.isNotEmpty;
  }

  /// Restarts the staleness clock of [claim]; false if it is no longer the
  /// current claim. A holder calls it between the phases of a long write.
  Future<bool> touchClaim(int artifactId, String claim) async {
    final r = await _q(
      'UPDATE artifacts SET uploading_at = $_nowMs '
      "WHERE id = @id AND status = 'uploading' AND claim = @c RETURNING id",
      {'id': artifactId, 'c': claim},
    );
    return r.isNotEmpty;
  }

  /// Hands an `uploading` claim older than [age] back to `pending`, for an
  /// artifact whose holder died mid-write. Returns whether this call did it. A
  /// claim with no recorded start (an old replica's) gets its clock started
  /// here and is reclaimed only after a full [age] from this sighting.
  Future<bool> reclaimStaleUpload(int artifactId, Duration age) async {
    requireArtifactTransition(ArtifactStatus.uploading, ArtifactStatus.pending);
    await _q(
      'UPDATE artifacts SET uploading_at = $_nowMs '
      "WHERE id = @id AND status = 'uploading' AND uploading_at IS NULL",
      {'id': artifactId},
    );
    final r = await _q(
      "UPDATE artifacts SET status = 'pending', claim = NULL, "
      "uploading_at = NULL WHERE id = @id AND status = 'uploading' "
      'AND uploading_at <= $_nowMs - @age RETURNING id',
      {'id': artifactId, 'age': age.inMilliseconds},
    );
    return r.isNotEmpty;
  }

  static String _newClaim() {
    final rng = Random.secure();
    return List<String>.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> setArtifactStatus(int artifactId, ArtifactStatus status) => _q(
    'UPDATE artifacts SET status = @s WHERE id = @id',
    {'s': status.name, 'id': artifactId},
  );

  Future<List<ArtifactRow>> releaseArtifacts(
    int releaseId, {
    String? arch,
    String? platform,
  }) async {
    final where = StringBuffer("owner_kind = 'release' AND owner_id = @o");
    final args = <String, Object?>{'o': releaseId};
    if (arch != null && arch.isNotEmpty) {
      where.write(' AND arch = @ar');
      args['ar'] = arch;
    }
    if (platform != null && platform.isNotEmpty) {
      where.write(' AND platform = @pl');
      args['pl'] = platform;
    }
    final r = await _q(
      'SELECT * FROM artifacts WHERE $where ORDER BY id',
      args,
    );
    return r.map(_artifactFrom).toList();
  }

  /// How each platform of [releaseId] was signed, from its live (non-`failed`)
  /// release artifacts: platform -> (mode, key id). A platform whose artifacts
  /// reported no signing (anything registered before migration 14, or by an
  /// older CLI) is absent, which callers must read as "not signed by us".
  Future<Map<String, ({String mode, int? keyId})>> releaseSigning(
    int releaseId,
  ) async {
    final r = await _q(
      "SELECT platform, signing_mode, signing_key_id FROM artifacts "
      "WHERE owner_kind = 'release' AND owner_id = @o AND status <> 'failed' "
      "AND signing_mode IS NOT NULL ORDER BY id",
      {'o': releaseId},
    );
    final out = <String, ({String mode, int? keyId})>{};
    for (final m in r) {
      out.putIfAbsent(
        m['platform'] as String,
        () => (
          mode: m['signing_mode'] as String,
          keyId: m['signing_key_id'] == null ? null : _int(m['signing_key_id']),
        ),
      );
    }
    return out;
  }

  /// How [platform] of [releaseId] was signed by its live artifacts of an
  /// architecture other than [exceptArch], or null when none reported any.
  Future<({String mode, int? keyId})?> releaseSigningOf(
    int releaseId, {
    required String platform,
    required String exceptArch,
  }) async {
    final r = await _q(
      "SELECT signing_mode, signing_key_id FROM artifacts "
      "WHERE owner_kind = 'release' AND owner_id = @o AND platform = @p "
      "AND arch <> @a AND status <> 'failed' AND signing_mode IS NOT NULL "
      "ORDER BY id LIMIT 1",
      {'o': releaseId, 'p': platform, 'a': exceptArch},
    );
    if (r.isEmpty) return null;
    return (
      mode: r.first['signing_mode'] as String,
      keyId: r.first['signing_key_id'] == null
          ? null
          : _int(r.first['signing_key_id']),
    );
  }

  // ---- Managed patch-signing keys ----

  Future<SigningKeyRow?> signingKeyById(int id) async {
    final r = await _q('SELECT * FROM signing_keys WHERE id = @id', {'id': id});
    return r.isEmpty ? null : _signingKeyFrom(r.first);
  }

  /// Any one stored key (the oldest).
  Future<SigningKeyRow?> anySigningKey() async {
    final r = await _q('SELECT * FROM signing_keys ORDER BY id LIMIT 1', {});
    return r.isEmpty ? null : _signingKeyFrom(r.first);
  }

  /// Every stored key, oldest first, for the boot-time trial decrypt (the
  /// table has at most one row per org, so it is small).
  Future<List<SigningKeyRow>> allSigningKeys() async {
    final r = await _q('SELECT * FROM signing_keys ORDER BY id', {});
    return [for (final row in r) _signingKeyFrom(row)];
  }

  Future<SigningKeyRow?> signingKeyForOrg(int orgId) async {
    final r = await _q('SELECT * FROM signing_keys WHERE org_id = @o', {
      'o': orgId,
    });
    return r.isEmpty ? null : _signingKeyFrom(r.first);
  }

  /// Stores [publicKeyPem] / [privateKeyEncrypted] as [orgId]'s key unless the
  /// org already has one, and returns whichever key the org ends up with, so
  /// two racing first fetches converge on one key.
  Future<SigningKeyRow> insertSigningKeyIfAbsent(
    int orgId,
    String publicKeyPem,
    String privateKeyEncrypted,
  ) async {
    await _q(
      'INSERT INTO signing_keys(org_id, public_key_pem, private_key_enc) '
      'VALUES (@o,@pub,@priv) ON CONFLICT(org_id) DO NOTHING',
      {'o': orgId, 'pub': publicKeyPem, 'priv': privateKeyEncrypted},
    );
    return (await signingKeyForOrg(orgId))!;
  }

  SigningKeyRow _signingKeyFrom(Map<String, Object?> m) => SigningKeyRow(
    _int(m['id']),
    _int(m['org_id']),
    m['public_key_pem'] as String,
    m['private_key_enc'] as String,
  );

  Future<List<ArtifactRow>> patchArtifacts(int patchId) async {
    final r = await _q(
      "SELECT * FROM artifacts WHERE owner_kind = 'patch' AND owner_id = @o ORDER BY id",
      {'o': patchId},
    );
    return r.map(_artifactFrom).toList();
  }

  Future<ArtifactRow?> patchArtifact(
    int patchId,
    String arch,
    String platform,
  ) async {
    // A failed upload stays as a row when the client registers the arch
    // again (artifacts_one_live allows any number of failed rows beside the
    // one live row), so prefer the live row, then the newest.
    final r = await _q(
      "SELECT * FROM artifacts WHERE owner_kind = 'patch' AND owner_id = @o AND arch = @ar AND platform = @pl "
      "ORDER BY CASE WHEN status = 'failed' THEN 1 ELSE 0 END, id DESC LIMIT 1",
      {'o': patchId, 'ar': arch, 'pl': platform},
    );
    if (r.isEmpty) return null;
    return _artifactFrom(r.first);
  }

  // ---- Events (idempotent) ----

  Future<bool> insertEvent({
    required String raw,
    String? dedupeKey,
    String? appId,
    String? clientId,
    String? type,
    int? patchNumber,
    String? platform,
    String? arch,
    String? releaseVersion,
    int? ts,
    String? outcome,
    int? ambiguousAttemptCount,
    int? bootFailureThreshold,
    int? bootStartedAt,
    String? updaterRevision,
  }) async {
    final r = await _q(
      'INSERT INTO events(dedupe_key, raw, app_id, client_id, type, patch_number, '
      'platform, arch, release_version, ts, outcome, ambiguous_attempt_count, '
      'boot_failure_threshold, boot_started_at, updater_revision) '
      'VALUES (@dk,@raw,@a,@c,@t,@pn,@pl,@ar,@rv,@ts,@oc,@aac,@bft,@bsa,@ur) '
      'ON CONFLICT(dedupe_key) DO NOTHING RETURNING id',
      {
        'dk': dedupeKey,
        'raw': raw,
        'a': appId,
        'c': clientId,
        't': type,
        'pn': patchNumber,
        'pl': platform,
        'ar': arch,
        'rv': releaseVersion,
        'ts': ts,
        'oc': outcome,
        'aac': ambiguousAttemptCount,
        'bft': bootFailureThreshold,
        'bsa': bootStartedAt,
        'ur': updaterRevision,
      },
    );
    return r.isNotEmpty;
  }

  // ---- Crash reports (device-posted, deduped) ----

  /// Stores a crash report. Returns false when [dedupeKey] was already seen,
  /// which is the normal case for a retrying reporter or a crash loop rather
  /// than an error.
  Future<bool> insertCrashReport({
    required String raw,
    String? dedupeKey,
    String? appId,
    String? clientId,
    String? releaseVersion,
    int? patchNumber,
    String? platform,
    String? arch,
    String? kind,
    String? message,
    String? stack,
    int? ts,
    String? frames,
    String? dedupHash,
    int? signal,
    int? exceptionClassId,
  }) async {
    final r = await _q(
      'INSERT INTO crash_reports(dedupe_key, raw, app_id, client_id, '
      'release_version, patch_number, platform, arch, kind, message, stack, ts, '
      'frames, dedup_hash, signal, exception_class_id) '
      'VALUES (@dk,@raw,@a,@c,@rv,@pn,@pl,@ar,@k,@m,@st,@ts,@fr,@dh,@sg,@ec) '
      'ON CONFLICT(dedupe_key) DO NOTHING RETURNING id',
      {
        'dk': dedupeKey,
        'raw': raw,
        'a': appId,
        'c': clientId,
        'rv': releaseVersion,
        'pn': patchNumber,
        'pl': platform,
        'ar': arch,
        'k': kind,
        'm': message,
        'st': stack,
        'ts': ts,
        'fr': frames,
        'dh': dedupHash,
        'sg': signal,
        'ec': exceptionClassId,
      },
    );
    return r.isNotEmpty;
  }

  /// How many updater crash reports (`POST /patches/crashes`) are stored for
  /// one app, release version and patch number.
  Future<int> updaterCrashCount(
    String appId,
    String releaseVersion,
    int patchNumber,
  ) async {
    final r = await _q(
      'SELECT count(*) AS n FROM crash_reports WHERE app_id = @a '
      'AND release_version = @rv AND patch_number = @pn '
      'AND dedup_hash IS NOT NULL',
      {'a': appId, 'rv': releaseVersion, 'pn': patchNumber},
    );
    return _int(r.first['n']);
  }

  /// How many updater crash reports are stored for [appId] in all.
  Future<int> updaterCrashCountForApp(String appId) async {
    final r = await _q(
      'SELECT count(*) AS n FROM crash_reports WHERE app_id = @a '
      'AND dedup_hash IS NOT NULL',
      {'a': appId},
    );
    return _int(r.first['n']);
  }

  /// Crash reports for an app, newest first. [releaseVersion] and [patchNumber]
  /// narrow to the tuple a symbol set would be retained against.
  Future<List<Map<String, Object?>>> crashReports(
    String appId, {
    String? releaseVersion,
    int? patchNumber,
    int limit = 100,
  }) async {
    final where = <String>['app_id = @a'];
    final args = <String, Object?>{'a': appId, 'lim': limit};
    if (releaseVersion != null) {
      where.add('release_version = @rv');
      args['rv'] = releaseVersion;
    }
    if (patchNumber != null) {
      where.add('patch_number = @pn');
      args['pn'] = patchNumber;
    }
    return _q(
      'SELECT * FROM crash_reports WHERE ${where.join(' AND ')} '
      'ORDER BY id DESC LIMIT @lim',
      args,
    );
  }

  // ---- OAuth codes + refresh tokens (persisted, single-use) ----

  Future<void> insertAuthCode(
    String code,
    String email,
    DateTime expiresAt, {
    String? codeChallenge,
  }) => _q(
    'INSERT INTO auth_codes(code, email, expires_at, code_challenge) '
    'VALUES (@c,@e,@x,@cc)',
    {'c': code, 'e': email, 'x': expiresAt, 'cc': codeChallenge},
  );

  /// Atomically consumes an unexpired auth code, returning its email (or null).
  Future<String?> consumeAuthCode(String code) async =>
      (await consumeAuthCodeGrant(code))?.email;

  /// Like [consumeAuthCode], also returning the PKCE challenge the login asked
  /// for (null when it sent none).
  Future<({String email, String? codeChallenge})?> consumeAuthCodeGrant(
    String code,
  ) async {
    final r = await _q(
      'DELETE FROM auth_codes WHERE code = @c AND expires_at > now() '
      'RETURNING email, code_challenge',
      {'c': code},
    );
    if (r.isEmpty) return null;
    return (
      email: r.first['email'] as String,
      codeChallenge: r.first['code_challenge'] as String?,
    );
  }

  Future<void> insertRefreshToken(String token, String email) => _q(
    'INSERT INTO refresh_tokens(token, email) VALUES (@t,@e)',
    {'t': token, 'e': email},
  );

  /// Atomically consumes (rotates) a refresh token, returning its email.
  Future<String?> consumeRefreshToken(String token) async {
    final r = await _q(
      'DELETE FROM refresh_tokens WHERE token = @t RETURNING email',
      {'t': token},
    );
    return r.isEmpty ? null : r.first['email'] as String;
  }

  Future<void> revokeRefreshToken(String token) =>
      _q('DELETE FROM refresh_tokens WHERE token = @t', {'t': token});

  /// Best-effort cleanup of expired auth codes (call periodically).
  Future<void> purgeExpiredAuthCodes() =>
      _q('DELETE FROM auth_codes WHERE expires_at < now()');

  // ---- IdP broker CSRF state (persisted, single-use) ----

  Future<void> insertIdpState(
    String state,
    String continueUrl,
    DateTime expiresAt, {
    String? codeChallenge,
  }) => _q(
    'INSERT INTO idp_states(state, continue_url, expires_at, code_challenge) '
    'VALUES (@s,@c,@x,@cc)',
    {'s': state, 'c': continueUrl, 'x': expiresAt, 'cc': codeChallenge},
  );

  /// Atomically consumes an unexpired IdP state, returning its `continue` URL.
  Future<String?> consumeIdpState(String state) async =>
      (await consumeIdpStateGrant(state))?.continueUrl;

  /// Like [consumeIdpState], also returning the PKCE challenge to carry onto
  /// the auth code issued at the end of the round trip.
  Future<({String continueUrl, String? codeChallenge})?> consumeIdpStateGrant(
    String state,
  ) async {
    final r = await _q(
      'DELETE FROM idp_states WHERE state = @s AND expires_at > now() '
      'RETURNING continue_url, code_challenge',
      {'s': state},
    );
    if (r.isEmpty) return null;
    return (
      continueUrl: r.first['continue_url'] as String,
      codeChallenge: r.first['code_challenge'] as String?,
    );
  }

  /// Drops IdP states abandoned mid-login (call periodically).
  Future<void> purgeExpiredIdpStates() =>
      _q('DELETE FROM idp_states WHERE expires_at < now()');

  /// Drops rate-limit counters for windows that have closed. Without this the
  /// table grows one row per bucket per minute, forever.
  Future<void> purgeOldRateWindows({int keepMinutes = 10}) => _q(
    'DELETE FROM rate_limits WHERE window_start < @w',
    {'w': DateTime.now().millisecondsSinceEpoch ~/ 60000 - keepMinutes},
  );

  /// Drops device events older than [days]. `events` is written one row per
  /// check-in by the public `/patches/events`, storing the raw body, so it is
  /// the fastest-growing table in the schema — but it is also what every
  /// analytics query reads, so retention is opt-in (`days <= 0` keeps
  /// everything, which is the default).
  Future<void> purgeOldEvents(int days) async {
    if (days <= 0) return;
    await _q(
      "DELETE FROM events WHERE received_at < now() - interval '$days days'",
    );
  }

  /// Drops crash reports older than [days], on the same terms as
  /// [purgeOldEvents]: written by an unauthenticated endpoint, so it grows
  /// without bound, but dropping history is the operator's call (`days <= 0`
  /// keeps everything, the default).
  Future<void> purgeOldCrashReports(int days) async {
    if (days <= 0) return;
    await _q(
      "DELETE FROM crash_reports WHERE received_at < now() - interval '$days days'",
    );
  }

  /// Drops audit entries older than [days]. Opt-in for the same reason: the
  /// audit trail is often the thing an operator most wants to keep.
  Future<void> purgeOldAuditLog(int days) async {
    if (days <= 0) return;
    await _q(
      "DELETE FROM audit_log WHERE created_at < now() - interval '$days days'",
    );
  }

  // ---- Metrics (event-derived) ----

  /// Client releases whose lifecycle telemetry is NOT valid for policy analysis.
  ///
  /// THE TELEMETRY VALIDITY EPOCH. Recovery metrics are meaningful only for
  /// clients that shipped BOTH halves of the fix:
  ///
  ///   * outcome-aware event dedupe on the server (schema migration 9), without
  ///     which a recovery arriving in the same second as its retry was discarded
  ///     as a duplicate;
  ///   * exact event acknowledgement in the client, without which the event
  ///     flusher wiped the whole queue after sending a batch captured earlier,
  ///     destroying anything enqueued during the send.
  ///
  /// Both bugs zeroed the RECOVERY NUMERATOR while leaving the ambiguity
  /// DENOMINATOR intact, so pre-epoch rows do not merely add noise — they bias
  /// P(recovery | first ambiguity) toward zero. They stay queryable as evidence of
  /// the instrumentation failures and must never enter an estimator.
  ///
  /// ~~LIMITATION, stated rather than hidden: the correct predicate is the CLIENT's
  /// updater revision, and events do not carry it. Until they do, the epoch can
  /// only be enforced by naming the affected releases for this deployment. Adding
  /// an updater-revision field to the event envelope is the durable fix, and is
  /// what would make this list unnecessary.~~
  ///
  /// CLOSED: events carry `updater_revision` (migration 10), and the durable fix
  /// named above is the field immediately below. The release-name list is now
  /// defence in depth, not the predicate. Kept rather than deleted because it
  /// records that the proxy was known to be a proxy while it was in use.
  /// Updater revisions known to carry ALL the event-loss fixes: outcome-aware
  /// dedupe on the server side is ours, but the client must also have exact event
  /// acknowledgement and failure rotation, or recovery events are destroyed or
  /// censored before they are sent.
  ///
  /// This is the AUTHORITATIVE eligibility predicate. `preEpochReleaseVersions`
  /// below is the legacy proxy, kept only for events recorded before the client
  /// reported its revision — those carry NULL and are treated as ineligible,
  /// because an unknown client cannot be assumed to have the fixes.
  /// The epoch a query answers for unless told otherwise.
  ///
  /// WHY THE EPOCH MOVED from A to B, and it is NOT merely the rejection fix:
  /// `af6e842ccf87` made boot attribution atomic with boot selection, which moves
  /// WHEN A BOOT BECOMES ATTRIBUTABLE. Under `f729f958e9be`,
  /// `report_launch_start` ran BEFORE validation, so a process that died during
  /// validation left a breadcrumb and was counted as an ambiguity. Under
  /// `af6e842ccf87`, validation precedes attribution, so the same death leaves no
  /// breadcrumb and is not an ambiguity at all.
  ///
  /// The counters, the retry threshold and the emission path are untouched. The
  /// DEFINITION OF THE MEASURED POPULATION is not. Pooling the two would carry a
  /// small but entirely avoidable semantic discontinuity into the one number the
  /// threshold decision rests on, and the 100-distinct-client minimum means there
  /// was never any upside to accepting it.
  static const activePolicyEpoch = PolicyEpoch.b;

  /// Revisions eligible for [activePolicyEpoch].
  ///
  /// Empty while epoch B is unactivated, and callers must handle that rather than
  /// interpolate an empty SQL `IN ()`.
  static Set<String> get eligibleUpdaterRevisions =>
      activePolicyEpoch.updaterRevisions;

  static const preEpochReleaseVersions = <String>[
    '1.4.0+1', // recovery arrived; pre-migration-9 server deduped it away
    '1.5.0+1', // recovery destroyed client-side by the queue wipe
    '1.6.0+1', // recovery destroyed client-side by the queue wipe
  ];

  /// Boot-lifecycle rates for an app, the numbers that decide whether the
  /// retry threshold is defensible.
  ///
  /// Terminal failure events alone cannot answer this: they are survivor-biased,
  /// showing only patches that were RETIRED and never the ones that hit a single
  /// ambiguous unfinished boot and then recovered — which are exactly the cases
  /// that justify having a threshold at all.
  ///
  /// Counts DISTINCT clients rather than rows, so a device that re-reports does
  /// not inflate the denominator.
  ///
  ///   P(recovery | first ambiguity) = recovered        / first_ambiguity
  ///   P(second   | first ambiguity) = second_ambiguity / first_ambiguity
  Future<List<Map<String, dynamic>>> bootLifecycleMetrics(
    String appId, {
    PolicyEpoch epoch = activePolicyEpoch,
  }) async {
    // An unactivated epoch has no eligible clients, and that is an ANSWER, not a
    // failure: "epoch B has not started" is exactly zero rows. Returning early
    // also avoids interpolating `IN ()`, which is a SQL syntax error rather than
    // an empty match — so a naive build would fail loudly at the database instead
    // of here, and a careless "fix" could easily have dropped the predicate
    // altogether and pooled every revision.
    if (epoch.updaterRevisions.isEmpty) return const [];
    final r = await _q(
      "SELECT release_version, patch_number, "
      "COUNT(DISTINCT CASE WHEN outcome = 'ambiguous_boot_retry' "
      "  AND ambiguous_attempt_count = 1 THEN client_id END) AS first_ambiguity, "
      "COUNT(DISTINCT CASE WHEN outcome = 'ambiguous_boot_retry' "
      "  AND ambiguous_attempt_count >= 2 THEN client_id END) AS second_ambiguity, "
      "COUNT(DISTINCT CASE WHEN outcome = 'recovered_after_ambiguity' "
      "  THEN client_id END) AS recovered, "
      "COUNT(DISTINCT CASE WHEN outcome = 'retired_after_ambiguity' "
      "  THEN client_id END) AS retired "
      "FROM events WHERE app_id = @a AND outcome IS NOT NULL "
      // AUTHORITATIVE PREDICATE: the client must report an updater revision known
      // to carry the event-loss fixes. NULL is ineligible — an unknown client
      // cannot be ASSUMED to have them, and assuming would re-import the bias the
      // epoch exists to exclude. This deliberately excludes the closure run's rows,
      // which predate the field; they were an integration proof, never a fleet
      // estimate, and the 100-client minimum already disqualified them.
      "AND updater_revision IN (${epoch.updaterRevisions.map((v) => "'$v'").join(',')}) "
      // Defence in depth. Now subsumed by the revision predicate, kept because the
      // cost is zero and it documents which releases were affected.
      "AND release_version NOT IN (${preEpochReleaseVersions.map((v) => "'$v'").join(',')}) "
      "GROUP BY release_version, patch_number "
      "ORDER BY release_version, patch_number",
      {'a': appId},
    );
    return r;
  }

  /// Per-patch download/install counts and unique clients for an app, sourced
  /// from the append-only events table. Event types are device-verified
  /// (`__patch_download__`, `__patch_install__`).
  Future<List<Map<String, dynamic>>> patchMetrics(String appId) async {
    final r = await _q(
      '''SELECT patch_number,
           COUNT(*) FILTER (WHERE type = '__patch_download__') AS downloads,
           COUNT(*) FILTER (WHERE type = '__patch_install__')  AS installs,
           COUNT(*) FILTER (WHERE type = '__patch_install_failure__') AS install_failures,
           COUNT(*) FILTER (WHERE type = '__patch_update_failure__')  AS update_failures,
           COUNT(DISTINCT client_id) AS unique_clients
         FROM events WHERE app_id = @a AND patch_number IS NOT NULL
         GROUP BY patch_number ORDER BY patch_number''',
      {'a': appId},
    );
    return r;
  }

  Future<Map<String, dynamic>> appMetrics(String appId) async {
    final byType = <String, int>{};
    for (final m in await _q(
      'SELECT type, COUNT(*) AS c FROM events WHERE app_id = @a GROUP BY type',
      {'a': appId},
    )) {
      byType[(m['type'] as String?) ?? 'unknown'] = _int(m['c']);
    }
    final uc = await _q(
      'SELECT COUNT(DISTINCT client_id) AS c FROM events WHERE app_id = @a',
      {'a': appId},
    );
    final total = await _q(
      'SELECT COUNT(*) AS c FROM events WHERE app_id = @a',
      {'a': appId},
    );
    return {
      'total_events': _int(total.first['c']),
      'unique_clients': _int(uc.first['c']),
      'events_by_type': byType,
    };
  }

  // ---- Settings (singletons) ----

  Future<String?> getSetting(String key) async {
    final r = await _q('SELECT value FROM settings WHERE key = @k', {'k': key});
    return r.isEmpty ? null : r.first['value'] as String;
  }

  /// Load-or-create a singleton setting atomically-ish. If absent, calls
  /// [create] and persists it. (A race between nodes at first boot is harmless:
  /// the ON CONFLICT keeps the first writer's value; callers re-read.)
  Future<String> getOrCreateSetting(
    String key,
    String Function() create,
  ) async {
    final existing = await getSetting(key);
    if (existing != null) return existing;
    final value = create();
    await _q(
      'INSERT INTO settings(key, value) VALUES (@k, @v) ON CONFLICT(key) DO NOTHING',
      {'k': key, 'v': value},
    );
    return (await getSetting(
      key,
    ))!; // re-read to win any race deterministically
  }

  // ---- Rate limiting (shared, fixed-window) ----

  /// Atomically increments the counter for [bucket] in the current minute and
  /// returns the new count. Shared across nodes via the database.
  Future<int> incrementRateWindow(String bucket, int windowStart) async {
    final r = await _q(
      'INSERT INTO rate_limits(bucket, window_start, count) VALUES (@b, @w, 1) '
      'ON CONFLICT(bucket, window_start) DO UPDATE SET count = rate_limits.count + 1 '
      'RETURNING count',
      {'b': bucket, 'w': windowStart},
    );
    return _int(r.first['count']);
  }

  // ---- Audit log ----

  /// Appends one row to `audit_log` and returns its id.
  ///
  /// Append-only by construction: nothing in this class updates or deletes a
  /// row except [purgeOldAuditLog], which an operator opts into with
  /// `AUDIT_RETENTION_DAYS`.
  ///
  /// [action] is the operation name; the remaining fields are the structured
  /// record (see migration 11). A caller that supplies [result] is recording a
  /// request OUTCOME; one that omits it is recording a detail sub-fact of the
  /// request named by [requestId].
  Future<int> audit(
    String action, {
    String? actor,
    String? target,
    String? detail,
    String? requestId,
    String? route,
    String? method,
    int? actorId,
    String? actorCredential,
    String? appId,
    int? releaseId,
    int? patchId,
    int? patchNumber,
    String? track,
    int? orgId,
    String? targetKind,
    String? result,
    int? httpStatus,
  }) async {
    final r = await _q(
      'INSERT INTO audit_log(actor, action, target, detail, request_id, route, '
      'method, actor_id, actor_credential, app_id, release_id, patch_id, '
      'patch_number, track, org_id, target_kind, result, http_status) '
      'VALUES (@ac,@an,@tg,@dt,@rq,@rt,@mt,@ai,@cr,@ap,@rl,@pt,@pn,@tk,@og,@tp,'
      '@rs,@hs) '
      'RETURNING id',
      {
        'ac': actor,
        'an': action,
        'tg': target,
        'dt': detail,
        'rq': requestId,
        'rt': route,
        'mt': method,
        'ai': actorId,
        'cr': actorCredential,
        'ap': appId,
        'rl': releaseId,
        'pt': patchId,
        'pn': patchNumber,
        'tk': track,
        'og': orgId,
        'tp': targetKind,
        'rs': result,
        'hs': httpStatus,
      },
    );
    return _int(r.first['id']);
  }

  /// The highest audit id written so far, or 0 when the log is empty.
  ///
  /// This is the CEILING an operator snapshots before running something they
  /// expect to write nothing: "no `patch.create` row exists above this id"
  /// is a falsifiable claim, whereas "I saw nothing in the log" is not.
  Future<int> auditCeiling() async {
    final r = await _q('SELECT MAX(id) AS m FROM audit_log');
    final m = r.first['m'];
    return m == null ? 0 : _int(m);
  }

  /// Audit rows matching the given filters, oldest first.
  ///
  /// Every filter is AND-ed and every one is optional. [after] is exclusive, so
  /// pairing it with a ceiling from [auditCeiling] answers "what happened
  /// since?". [operations] matches `action` exactly.
  Future<List<Map<String, Object?>>> auditEvents({
    String? appId,
    int? releaseId,
    int? patchId,
    int? orgId,
    String? targetKind,
    String? target,
    String? requestId,
    List<String> operations = const [],
    String? result,
    int? after,
    DateTime? since,
    int limit = 100,
  }) async {
    final where = <String>[];
    final params = <String, Object?>{};
    void eq(String column, String name, Object? value) {
      if (value == null) return;
      where.add('$column = @$name');
      params[name] = value;
    }

    eq('app_id', 'ap', appId);
    eq('release_id', 'rl', releaseId);
    eq('patch_id', 'pt', patchId);
    eq('org_id', 'og', orgId);
    eq('target_kind', 'tp', targetKind);
    eq('target', 'tg', target);
    eq('request_id', 'rq', requestId);
    eq('result', 'rs', result);
    if (after != null) {
      where.add('id > @after');
      params['after'] = after;
    }
    if (since != null) {
      where.add('created_at >= @since');
      params['since'] = since.toUtc().toIso8601String();
    }
    if (operations.isNotEmpty) {
      // Named placeholders, so the operation strings are bound, never
      // interpolated: they arrive from a query parameter.
      final names = <String>[];
      for (var i = 0; i < operations.length; i++) {
        names.add('@op$i');
        params['op$i'] = operations[i];
      }
      where.add('action IN (${names.join(',')})');
    }
    final clause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')} ';
    // `limit` is clamped by the caller and interpolated because the SQLite
    // adapter binds parameters positionally and LIMIT placeholders are not
    // portable across both backends.
    final rows = await _q(
      'SELECT id, created_at, request_id, action, route, method, actor, '
      'actor_id, actor_credential, app_id, release_id, patch_id, patch_number, '
      'track, org_id, target_kind, result, http_status, target, detail '
      'FROM audit_log '
      '${clause}ORDER BY id ASC LIMIT ${limit.clamp(0, 1000)}',
      params,
    );
    return [
      for (final r in rows)
        {
          'id': _int(r['id']),
          'timestamp': _ts(r['created_at']),
          'request_id': r['request_id'],
          // `request` rows carry the outcome of one HTTP request; `detail`
          // rows are sub-facts correlated to it by `request_id` (and, before
          // migration 11, every row was a detail row).
          'kind': r['result'] == null ? 'detail' : 'request',
          'operation': r['action'],
          'route': r['route'],
          'method': r['method'],
          'actor': r['actor'],
          'actor_id': r['actor_id'] == null ? null : _int(r['actor_id']),
          'actor_credential': r['actor_credential'],
          'app_id': r['app_id'],
          'release_id': r['release_id'] == null ? null : _int(r['release_id']),
          'patch_id': r['patch_id'] == null ? null : _int(r['patch_id']),
          'patch_number': r['patch_number'] == null
              ? null
              : _int(r['patch_number']),
          'track': r['track'],
          'org_id': r['org_id'] == null ? null : _int(r['org_id']),
          'target_kind': r['target_kind'],
          'result': r['result'],
          'http_status': r['http_status'] == null
              ? null
              : _int(r['http_status']),
          'target': r['target'],
          'detail': r['detail'],
        },
    ];
  }
}

/// Thrown inside a transaction to abandon it when a guarded write lost a race.
class _RolloutRace implements Exception {}

/// A promote was refused because the patch is rolled back, for a platform it
/// would serve, on other channels: [channels] maps each channel's name to the
/// platforms it has the patch rolled back for.
class RolledBackElsewhere implements Exception {
  RolledBackElsewhere(this.channels);
  final Map<String, Set<String>> channels;
}
