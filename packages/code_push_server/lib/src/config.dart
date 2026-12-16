import 'dart:io';

/// Runtime configuration, all overridable by environment variables.
class Config {
  Config({
    required this.port,
    required this.publicBaseUrl,
    required this.bootstrapApiKey,
    required this.dbHost,
    required this.dbPort,
    required this.dbName,
    required this.dbUser,
    required this.dbPassword,
    required this.s3Endpoint,
    required this.s3Port,
    required this.s3AccessKey,
    required this.s3SecretKey,
    required this.s3Bucket,
    required this.s3UseSsl,
    this.s3Region = 'us-east-1',
    this.s3PathStyle = true,
    this.startupWarnings = const [],
    required this.urlSigningSecret,
    required this.jwtIssuer,
    required this.downloadUrlTtl,
    required this.rateLimitPerMinute,
    required this.rateLimitShared,
    this.rateLimitIpPerMinute,
    this.trustedProxies = defaultTrustedProxies,
    this.eventRetentionDays = 0,
    this.auditRetentionDays = 0,
    this.crashRetentionDays = 0,
    this.buildRunRetentionDays = 0,
    this.idpIssuer = '',
    this.idpAllowUnverifiedEmail = false,
    required this.uploadMethod,
    required this.idpClientId,
    required this.idpClientSecret,
    required this.idpAuthorizeUrl,
    required this.idpTokenUrl,
    required this.idpScopes,
    required this.production,
    required this.dbBackend,
    required this.storageBackend,
    required this.dataDir,
    required this.maxUploadBytes,
    this.maxSymbolsBytes = 268435456,
    required this.logFormat,
    required this.dbSslMode,
    required this.loginEmail,
    this.patchSigningKeySecret,
    this.patchAssetPatching = true,
    this.patchAssetFlutterRevisions = const {},
    this.patchAssetMaxBytes = defaultPatchAssetMaxBytes,
    this.patchAssetMaxEntries = 5000,
    int? patchAssetDeviceMaxBytes,
    this.patchAssetPendingTtl = const Duration(seconds: 3600),
    this.patchAssetUrlTtl = const Duration(seconds: 3600),
    this.s3PublicEndpoint,
  }) : patchAssetDeviceMaxBytes =
           patchAssetDeviceMaxBytes ?? 4 * patchAssetMaxBytes;

  /// The Flutter revisions asset patching is on for when
  /// `PATCH_ASSET_FLUTTER_REVISIONS` is unset: cells `314f80c5`, `96785ad1`,
  /// `992d30f0`, `213c9dfe`, `ce959aa4` and `f14e16e4`, whose updaters read a
  /// patch's assets root (device records under
  /// selfhost/engine/route_b/evidence/asset-patching-android-*-314f80c5,
  /// android-cell-96785ad1, android-cell-992d30f0, android-cell-213c9dfe,
  /// android-cell-ce959aa4 and android-cell-f14e16e4).
  /// Not `654a8fe2` (cell `70f295fa`): its updater reads the wrong root.
  static const defaultPatchAssetFlutterRevisions = {
    '928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3', // cell 314f80c5
    '31f6e6c4a296ff8459ef0256289a37c31870c010', // cell 96785ad1
    '273720bac6c184009837cd4376f41b93a76ae7a1', // cell 992d30f0
    '0fcf42b4b1d0b2f010ea016365e0d80e1c57845c', // cell 213c9dfe
    '6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc', // cell ce959aa4
    '54173d77e989dd09b5164f8393a10b88f7002ee4', // cell f14e16e4
  };

  /// Upstream's per-patch asset limit: 100 MiB. Blob uploads and their
  /// verification stream, so the limit does not size server memory.
  static const defaultPatchAssetMaxBytes = 104857600;

  /// Environment variables from the MinIO era, mapped to what replaced them.
  /// MinIO is no longer maintained, so the object store is now any S3-compatible
  /// server (SeaweedFS in the shipped compose files). The old names keep
  /// working, with a startup warning, until a future major release.
  static const deprecatedEnv = <String, String>{
    'MINIO_ROOT_USER': 'S3_ACCESS_KEY',
    'MINIO_ROOT_PASSWORD': 'S3_SECRET_KEY',
  };

  /// Reads the configuration from [environment] (the process environment when
  /// omitted).
  factory Config.fromEnv([Map<String, String>? environment]) {
    final rawEnv = environment ?? Platform.environment;
    // A deprecated name only fills in for its replacement: when both are set
    // the new one wins, so an operator can migrate one variable at a time.
    // An empty value counts as unset, as it does in docker-compose (`:-`) and
    // ops/lib/s3_env.sh (`-z`), so all three agree on which value is used.
    final warnings = <String>[];
    final env = {...rawEnv};
    deprecatedEnv.forEach((old, replacement) {
      final value = rawEnv[old];
      if (value == null || value.isEmpty) return;
      final used = (rawEnv[replacement] ?? '').isEmpty;
      if (used) env[replacement] = value;
      warnings.add(
        '$old is deprecated, use $replacement'
        '${used ? '' : ' ($replacement is set, so $old is ignored)'}',
      );
    });
    // An empty access key falls back to the default, like compose does. An
    // empty secret stays empty so [validate] rejects it by name rather than
    // the server quietly signing with a default.
    if (env['S3_ACCESS_KEY'] == '') env.remove('S3_ACCESS_KEY');
    // Asset patching is on by default for the listed Flutter revisions. Any
    // set value, even an empty one, replaces the default, so an operator turns
    // it off with `PATCH_ASSET_FLUTTER_REVISIONS=` (or PATCH_ASSET_PATCHING=off).
    final rawRevisions = env['PATCH_ASSET_FLUTTER_REVISIONS'];
    var assetRevisions = rawRevisions == null
        ? {...defaultPatchAssetFlutterRevisions}
        : {
            for (final r in rawRevisions.split(','))
              if (r.trim().isNotEmpty) r.trim(),
          };
    final storageBackend =
        env['STORAGE_BACKEND'] ??
        (env.containsKey('S3_ENDPOINT') ? 's3' : 'file');
    // An install that upgrades without touching its config must not start
    // failing because of a default it never chose: on the s3 backend the
    // default needs S3_PUBLIC_ENDPOINT, so while that is unset (or empty) it
    // stays off and says so. A value that is set but unusable is a mistake, not
    // an unchosen default, so it still refuses to start (see [validate]), as
    // does an explicit list.
    final publicEndpoint = env['S3_PUBLIC_ENDPOINT'];
    if (rawRevisions == null &&
        env['PATCH_ASSET_PATCHING']?.toLowerCase() != 'off' &&
        storageBackend == 's3' &&
        (publicEndpoint == null || publicEndpoint.isEmpty)) {
      assetRevisions = {};
      warnings.add(
        'asset patching is off: it is on by default, but on the s3 backend '
        'it needs S3_PUBLIC_ENDPOINT, which is not set. Until you set it to '
        'the URL of the object store as a device reaches it, releases do not '
        'get asset patching and devices receive patches without assets. Set '
        'PATCH_ASSET_PATCHING=off to silence this',
      );
    }
    final port = int.parse(env['PORT'] ?? '8080');
    final dbUri = Uri.parse(
      env['DATABASE_URL'] ?? 'postgres://cps:cps@localhost:55433/code_push',
    );
    final s3 = Uri.parse(env['S3_ENDPOINT'] ?? 'http://localhost:19000');
    // Backend selection. Defaults are the single-container, zero-dependency
    // path (embedded SQLite + local-disk artifacts). Setting DATABASE_URL /
    // S3_ENDPOINT auto-selects the scale backends, so the production compose
    // needs no extra flags.
    final dbBackend =
        env['DB_BACKEND'] ??
        (env.containsKey('DATABASE_URL') ? 'postgres' : 'sqlite');
    return Config(
      dbBackend: dbBackend,
      storageBackend: storageBackend,
      dataDir: env['DATA_DIR'] ?? './data',
      // 512 MiB default; rejects larger artifact uploads with 413.
      maxUploadBytes: int.parse(env['MAX_UPLOAD_BYTES'] ?? '536870912'),
      // 256 MiB default; a debug-symbols (SBSY) upload over it is refused 413.
      maxSymbolsBytes: _symbolsLimit(env['MAX_SYMBOLS_BYTES']),
      // Request/error log format: 'text' (human-readable, default) or 'json'
      // (one structured object per line, for log aggregators).
      logFormat: env['LOG_FORMAT'] == 'json' ? 'json' : 'text',
      port: port,
      publicBaseUrl: env['PUBLIC_BASE_URL'] ?? 'http://localhost:$port',
      // Placeholders only, so an unset value produces a named config error
      // from [validate] rather than a confusing empty-string failure. Neither
      // is accepted at boot — see [devApiKey].
      bootstrapApiKey: env['API_KEY'] ?? devApiKey,
      dbHost: dbUri.host,
      dbPort: dbUri.hasPort ? dbUri.port : 5432,
      dbName: dbUri.pathSegments.isNotEmpty
          ? dbUri.pathSegments.first
          : 'code_push',
      dbUser: dbUri.userInfo.split(':').first,
      dbPassword: dbUri.userInfo.contains(':')
          ? dbUri.userInfo.split(':').last
          : '',
      s3Endpoint: s3.host,
      s3Port: s3.hasPort ? s3.port : (s3.scheme == 'https' ? 443 : 80),
      s3AccessKey: env['S3_ACCESS_KEY'] ?? 'cps',
      s3SecretKey: env['S3_SECRET_KEY'] ?? 'cps-secret',
      s3Bucket: env['S3_BUCKET'] ?? 'code-push-artifacts',
      s3UseSsl: s3.scheme == 'https',
      s3Region: env['S3_REGION'] ?? 'us-east-1',
      // Path-style (`https://host/bucket/key`) suits SeaweedFS, Garage and any
      // self-hosted store. Set S3_PATH_STYLE=false for virtual-hosted style
      // (`https://bucket.host/key`), which AWS S3 and R2 also accept.
      s3PathStyle: _parseBool('S3_PATH_STYLE', env['S3_PATH_STYLE'], true),
      startupWarnings: warnings,
      urlSigningSecret: env['URL_SIGNING_SECRET'] ?? devUrlSigningSecret,
      // TLS to Postgres. `disable` (default, in-network compose) / `require`
      // (encrypt, no cert verification) / `verify-full` (encrypt + verify).
      // Use `verify-full` for a managed/external database.
      //
      // Kept verbatim rather than coerced: a `switch` with a `_ => 'disable'`
      // arm silently downgrades a typo like `verify_full` or `required` to
      // plaintext. [validate] rejects anything unrecognized instead.
      dbSslMode: env['DB_SSL_MODE'] ?? 'disable',
      // The identity `/login` self-consents as when no external IdP is
      // configured. Never taken from the request — see Api.login.
      loginEmail: env['LOGIN_EMAIL'] ?? 'owner@self-host.local',
      patchSigningKeySecret: switch (env['PATCH_SIGNING_KEY_SECRET']) {
        null || '' => null,
        final v => v,
      },
      patchAssetPatching: env['PATCH_ASSET_PATCHING']?.toLowerCase() != 'off',
      patchAssetFlutterRevisions: assetRevisions,
      patchAssetMaxBytes: int.parse(
        env['PATCH_ASSET_MAX_BYTES'] ?? '$defaultPatchAssetMaxBytes',
      ),
      patchAssetMaxEntries: int.parse(env['PATCH_ASSET_MAX_ENTRIES'] ?? '5000'),
      patchAssetDeviceMaxBytes: switch (env['PATCH_ASSET_DEVICE_MAX_BYTES']) {
        null || '' => null,
        final v => int.parse(v),
      },
      patchAssetPendingTtl: Duration(
        seconds: int.parse(env['PATCH_ASSET_PENDING_TTL'] ?? '3600'),
      ),
      patchAssetUrlTtl: Duration(
        seconds: int.parse(env['PATCH_ASSET_URL_TTL'] ?? '3600'),
      ),
      s3PublicEndpoint: switch (env['S3_PUBLIC_ENDPOINT']) {
        null || '' => null,
        final v => v,
      },
      jwtIssuer:
          env['SHOREBIRD_JWT_ISSUER'] ??
          env['JWT_ISSUER'] ??
          (env['PUBLIC_BASE_URL'] ?? 'http://localhost:$port'),
      downloadUrlTtl: Duration(
        seconds: int.parse(env['DOWNLOAD_URL_TTL'] ?? '300'),
      ),
      rateLimitPerMinute: int.parse(env['RATE_LIMIT_PER_MINUTE'] ?? '600'),
      rateLimitIpPerMinute: int.tryParse(env['RATE_LIMIT_IP_PER_MINUTE'] ?? ''),
      trustedProxies: _parseTrustedProxies(env['TRUSTED_PROXIES']),
      eventRetentionDays: int.tryParse(env['EVENT_RETENTION_DAYS'] ?? '') ?? 0,
      auditRetentionDays: int.tryParse(env['AUDIT_RETENTION_DAYS'] ?? '') ?? 0,
      crashRetentionDays: int.tryParse(env['CRASH_RETENTION_DAYS'] ?? '') ?? 0,
      buildRunRetentionDays:
          int.tryParse(env['BUILD_RUN_RETENTION_DAYS'] ?? '') ?? 0,
      rateLimitShared: env['RATE_LIMIT_BACKEND'] == 'postgres',
      uploadMethod: env['UPLOAD_METHOD'] == 'resumable'
          ? 'resumable'
          : 'multipart',
      idpClientId: env['IDP_CLIENT_ID'] ?? '',
      idpClientSecret: env['IDP_CLIENT_SECRET'] ?? '',
      idpAuthorizeUrl: env['IDP_AUTHORIZE_URL'] ?? '',
      idpTokenUrl: env['IDP_TOKEN_URL'] ?? '',
      idpScopes: env['IDP_SCOPES'] ?? 'openid email',
      idpIssuer: env['IDP_ISSUER'] ?? '',
      idpAllowUnverifiedEmail: _parseBool(
        'IDP_ALLOW_UNVERIFIED_EMAIL',
        env['IDP_ALLOW_UNVERIFIED_EMAIL'],
        false,
      ),
      production: parseProduction(env),
    );
  }

  /// Parses the production flag. `PRODUCTION` is strict: only `true`/`false`
  /// (also `1`/`0`, `yes`/`no`, `production`) in any case are accepted, so a
  /// near miss such as `PRODUCTION=prod` fails boot rather than silently
  /// skipping every production-only check. `ENV` is a generic variable (`sh`
  /// reads a file path from it), so it only ever turns production ON, and only
  /// for `production`; any other value is ignored.
  static bool parseProduction(Map<String, String> env) {
    final raw = env['PRODUCTION']?.trim().toLowerCase() ?? '';
    switch (raw) {
      case 'true' || '1' || 'yes' || 'production':
        return true;
      case 'false' || '0' || 'no':
        return false;
      case '':
        final e = env['ENV']?.trim().toLowerCase();
        return e == 'production';
    }
    throw FormatException(
      'PRODUCTION must be true or false, got "${env['PRODUCTION']}"',
    );
  }

  /// Whether [url]'s host is this machine (`localhost`, `127.0.0.1`, `::1`).
  static bool isLocalUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'localhost' || host == '127.0.0.1' || host == '::1';
  }

  /// Startup warnings about running a reachable server without the production
  /// checks. The server binds every interface, so a non-local
  /// [publicBaseUrl] with `PRODUCTION` off means published defaults and weak
  /// settings are reachable from the network and nothing validated them.
  List<String> get productionWarnings => [
    ..._publicEndpointWarnings,
    if (!production && !isLocalUrl(publicBaseUrl))
      'PUBLIC_BASE_URL ($publicBaseUrl) is not localhost but PRODUCTION is '
          'not true: the server listens on all interfaces and skips the '
          'production-only checks (PATCH_SIGNING_KEY_SECRET, IDP_ISSUER, '
          'default credentials, https). Set PRODUCTION=true for a real '
          'deployment',
  ];

  /// The set of values [dbSslMode] may take. Anything else is a config error
  /// rather than a silent fallback — see [validate].
  static const dbSslModes = {'disable', 'require', 'verify-full'};

  /// The placeholder [bootstrapApiKey] / [urlSigningSecret] that ship in this
  /// repository. Both are published, so neither is ever a valid runtime value —
  /// see [validate].
  static const devApiKey = 'sb_api_selfhost_dev';
  static const devUrlSigningSecret = 'dev-url-signing-secret';

  /// The `LOGIN_EMAIL` placeholder shipped in `docker-compose.yaml`,
  /// `.env.example`, and `setup.sh`'s local branch. Unlike the secrets above
  /// this is not fatal — a local stack in self-consent mode legitimately signs
  /// in as it — but it is never a real operator identity, so the root-org grant
  /// it receives must not survive into IdP mode. See `Repository.open`.
  ///
  /// Deliberately excludes `owner@self-host.local`: that is seeded as user 1,
  /// the identity the bootstrap `API_KEY` authenticates as, and revoking its
  /// membership would break the bootstrap key.
  static const placeholderLoginEmail = 'you@example.com';

  /// Refuses to boot on a misconfiguration: published placeholder secrets (in
  /// every mode), dev-default infrastructure credentials in production, and
  /// settings whose wrong value fails open. Returns the list of problems
  /// (empty = ok); the caller aborts if non-empty.
  List<String> validate() {
    final problems = <String>[];
    // Checked in every mode, not just production: an unrecognized value used
    // to fall through to `disable`, so a typo (`verify_full`, `required`,
    // `VERIFY-FULL`) sent the database credentials over the wire in the clear
    // with no error and no warning.
    if (!dbSslModes.contains(dbSslMode)) {
      problems.add(
        'DB_SSL_MODE="$dbSslMode" must be one of ${dbSslModes.join(', ')}',
      );
    }
    // Checked in every mode, NOT just production. These two literals are
    // committed to this repository, so anyone can read them:
    //
    //   * API_KEY authenticates as user 1, an owner of the root org — the
    //     identity `_authorizeServerAdmin` treats as an operator of the whole
    //     deployment. `POST /admin/users` then mints a durable key for any
    //     address, and any patch can be promoted to every device.
    //   * URL_SIGNING_SECRET forges `/download` URLs, which are public by
    //     design and gated only by that HMAC.
    //
    // Gating these behind PRODUCTION is what made `docker compose up -d` with
    // no .env a network-reachable admin bypass: nothing in the zero-config
    // path sets PRODUCTION, so the guard never ran. There is no deployment —
    // local, CI, or otherwise — where a published credential is the right
    // value, so fail closed everywhere and let setup.sh (or an explicit env
    // var) supply a real one.
    if (urlSigningSecret == devUrlSigningSecret) {
      problems.add(
        'URL_SIGNING_SECRET is the published placeholder; set it to a random '
        'value (openssl rand -hex 32) or run ./setup.sh',
      );
    }
    if (bootstrapApiKey == devApiKey) {
      problems.add(
        'API_KEY is the published placeholder; set it to a random value '
        '(sb_api_\$(openssl rand -hex 32)) or run ./setup.sh',
      );
    }
    // An empty key would otherwise match a blank `Authorization: Bearer `
    // header and authenticate the caller as the seeded owner. To retire the
    // bootstrap key, set it to a fresh random value nobody holds.
    if (bootstrapApiKey.isEmpty) problems.add('API_KEY must not be empty');
    // Required in production, where managed signing must work and its keys
    // must be recoverable; elsewhere unset just disables managed signing. A
    // weak value is worse than none: it would encrypt every managed
    // patch-signing private key under a guessable secret.
    final keySecret = patchSigningKeySecret;
    if (keySecret == null && production) {
      problems.add(
        'PATCH_SIGNING_KEY_SECRET is required in production (it encrypts '
        'managed patch-signing keys; openssl rand -hex 32, and back it up: '
        'it can never be rotated without re-wrapping the stored keys)',
      );
    }
    if (keySecret != null) {
      if (keySecret.length < minPatchSigningKeySecretLength) {
        problems.add(
          'PATCH_SIGNING_KEY_SECRET must be at least '
          '$minPatchSigningKeySecretLength characters (openssl rand -hex 32)',
        );
      } else if (keySecret == urlSigningSecret ||
          keySecret == bootstrapApiKey) {
        problems.add(
          'PATCH_SIGNING_KEY_SECRET must not reuse URL_SIGNING_SECRET or '
          'API_KEY',
        );
      }
    }
    // Presigned blob URLs are signed for the host a device calls, which the
    // server cannot learn from S3_ENDPOINT (usually an internal name), so it
    // is never guessed: with the feature on it must be said, and it must look
    // like something a device can reach.
    if (storageBackend == 's3' && patchAssetPatchingEnabled) {
      final problem = _publicEndpointProblem(s3PublicEndpoint);
      if (problem != null) problems.add(problem);
    }
    if (patchAssetPatchingEnabled) {
      void positive(String name, int value) {
        if (value <= 0) problems.add('$name must be greater than 0');
      }

      positive('PATCH_ASSET_MAX_BYTES', patchAssetMaxBytes);
      positive('PATCH_ASSET_MAX_ENTRIES', patchAssetMaxEntries);
      positive('PATCH_ASSET_DEVICE_MAX_BYTES', patchAssetDeviceMaxBytes);
      positive('PATCH_ASSET_PENDING_TTL', patchAssetPendingTtl.inSeconds);
      // S3 accepts a presigned URL for at most a week.
      final ttl = patchAssetUrlTtl.inSeconds;
      if (ttl < 1 || ttl > 604800) {
        problems.add('PATCH_ASSET_URL_TTL must be 1 to 604800 seconds');
      }
    }
    // An empty secret means the store was started without credentials (or
    // with a different secret than the server signs with), in any mode.
    if (storageBackend == 's3' && s3SecretKey.isEmpty) {
      problems.add('S3_SECRET_KEY must not be empty');
    }
    if (!production) return problems;
    // Without it any tenant of a multi-tenant IdP, or any other issuer the
    // client id happens to be valid at, can assert any email.
    if (idpEnabled && idpIssuer.isEmpty) {
      problems.add(
        'IDP_ISSUER is required in production when an IdP is configured (the '
        'exact `iss` of its id_tokens, e.g. https://accounts.google.com)',
      );
    }
    // DB/object-store credential checks apply only to the backend in use.
    if (dbBackend == 'postgres' &&
        (dbPassword.isEmpty || dbPassword == 'cps')) {
      problems.add('DATABASE_URL password');
    }
    if (storageBackend == 's3' && s3SecretKey == 'cps-secret') {
      problems.add('S3_SECRET_KEY');
    }
    final base = Uri.tryParse(publicBaseUrl);
    if (base == null ||
        (base.scheme != 'https' && !isLocalUrl(publicBaseUrl))) {
      problems.add('PUBLIC_BASE_URL should be https in production');
    }
    return problems;
  }

  /// Notes (not refusals) on `S3_PUBLIC_ENDPOINT`: plain http, which lets
  /// anything on the path swap a blob for another (the manifest's hash check
  /// catches it, but the download is wasted), and a private address, which only
  /// devices on that network reach.
  List<String> get _publicEndpointWarnings {
    final raw = s3PublicEndpoint;
    if (storageBackend != 's3' || !patchAssetPatchingEnabled || raw == null) {
      return const [];
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return const [];
    return [
      if (uri.scheme == 'http')
        'S3_PUBLIC_ENDPOINT ($raw) is plain http: blob downloads are not '
            'encrypted in transit',
      if (_isPrivateHost(uri.host))
        'S3_PUBLIC_ENDPOINT ($raw) is a private address: only devices on that '
            'network can download patch assets',
    ];
  }

  static bool _isPrivateHost(String host) {
    final a = InternetAddress.tryParse(host);
    if (a == null) return false;
    if (a.isLinkLocal) return true;
    final b = a.rawAddress;
    if (a.type == InternetAddressType.IPv4) {
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168);
    }
    return (b[0] & 0xfe) == 0xfc;
  }

  static String? _publicEndpointProblem(String? raw) {
    const why =
        'S3_PUBLIC_ENDPOINT is required on the s3 backend while '
        'asset patching is on (the URL of the object store a '
        'device can reach; the same as S3_ENDPOINT when that is already '
        'public)';
    if (raw == null) return why;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return 'S3_PUBLIC_ENDPOINT must be an http(s) URL with a host';
    }
    if (uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return 'S3_PUBLIC_ENDPOINT must be a bare origin (scheme, host and '
          'optional port): a path, query or credentials are not supported';
    }
    final host = uri.host.toLowerCase();
    final address = InternetAddress.tryParse(host);
    final loopback =
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        (address != null &&
            (address.isLoopback || address.rawAddress.every((x) => x == 0)));
    final singleLabel = address == null && !host.contains('.');
    if (loopback || singleLabel) {
      return 'S3_PUBLIC_ENDPOINT host "${uri.host}" is a loopback or '
          'single-label name that a device cannot reach';
    }
    return null;
  }

  static bool _parseBool(String name, String? raw, bool fallback) {
    if (raw == null || raw.isEmpty) return fallback;
    switch (raw.toLowerCase()) {
      case 'true' || '1' || 'yes':
        return true;
      case 'false' || '0' || 'no':
        return false;
    }
    throw FormatException('$name must be true or false, got "$raw"');
  }

  final int port;

  /// Absolute base URL embedded in artifact upload/download URLs. Must be
  /// reachable from the device (LAN IP or an `adb reverse` localhost tunnel).
  final String publicBaseUrl;

  /// A bootstrap API key accepted in addition to any user-issued keys, so the
  /// server is usable before/without seeded users. Real per-user keys live in
  /// the database (multi-tenancy).
  final String bootstrapApiKey;

  final String dbHost;
  final int dbPort;
  final String dbName;
  final String dbUser;
  final String dbPassword;

  final String s3Endpoint;
  final int s3Port;
  final String s3AccessKey;
  final String s3SecretKey;
  final String s3Bucket;
  final bool s3UseSsl;

  /// Region used to sign requests (`S3_REGION`). Self-hosted stores accept any
  /// value; AWS S3 needs the bucket's, and R2 takes `auto`.
  final String s3Region;

  /// Path-style addressing (`S3_PATH_STYLE`, default true).
  final bool s3PathStyle;

  /// Startup warnings from reading the environment (deprecated variables, and
  /// asset patching left off for want of S3_PUBLIC_ENDPOINT), one per entry.
  final List<String> startupWarnings;

  /// HMAC secret for short-lived signed download URLs.
  final String urlSigningSecret;

  /// The `iss` claim stamped into JWTs; must equal the CLI's
  /// `SHOREBIRD_JWT_ISSUER` and the `jwt_issuer` returned by `/users/me`.
  final String jwtIssuer;

  final Duration downloadUrlTtl;

  /// `PATCH_ASSET_PATCHING`: false (`off`) is the global kill switch for asset
  /// patching (selfhost/ASSET_PATCHING.md).
  final bool patchAssetPatching;

  /// `PATCH_ASSET_FLUTTER_REVISIONS`: exact `flutter_revision` values whose
  /// engine and updater speak the manifest format. Unset means
  /// [defaultPatchAssetFlutterRevisions]; set (even empty) replaces it.
  final Set<String> patchAssetFlutterRevisions;

  /// `PATCH_ASSET_MAX_BYTES`: unique blob bytes per platform manifest.
  final int patchAssetMaxBytes;

  /// `PATCH_ASSET_MAX_ENTRIES`: keys per manifest.
  final int patchAssetMaxEntries;

  /// `PATCH_ASSET_DEVICE_MAX_BYTES`: the sum over a manifest's entries.
  /// Defaults to 4 x [patchAssetMaxBytes].
  final int patchAssetDeviceMaxBytes;

  /// `PATCH_ASSET_PENDING_TTL`: how old an unreferenced blob must be before
  /// the janitor deletes it.
  final Duration patchAssetPendingTtl;

  /// `PATCH_ASSET_URL_TTL`: how long a path-signed `blob_base_url` is valid.
  final Duration patchAssetUrlTtl;

  /// `S3_PUBLIC_ENDPOINT`: the object store's URL as a device reaches it, the
  /// host presigned blob URLs are signed for. Null when unset.
  final String? s3PublicEndpoint;

  /// The kill switch is on and at least one revision is listed: the feature
  /// is meant to be live somewhere.
  bool get patchAssetPatchingEnabled =>
      patchAssetPatching && patchAssetFlutterRevisions.isNotEmpty;

  /// Whether a release built on [flutterRevision] speaks the asset manifest
  /// format. Computed at read time and never stored, so listing a new cell is
  /// a config change with no migration. Advisory: the revision is whatever the
  /// release's creator reported.
  bool supportsAssets(String? flutterRevision) =>
      patchAssetPatching &&
      flutterRevision != null &&
      patchAssetFlutterRevisions.contains(flutterRevision);

  /// Per-principal request cap: one window per bearer token.
  final int rateLimitPerMinute;

  /// Explicit `RATE_LIMIT_IP_PER_MINUTE`; null means derive it. Read through
  /// [ipRateLimitPerMinute].
  final int? rateLimitIpPerMinute;

  /// Per-source-IP request cap, and the ceiling that actually holds: a bearer
  /// token is client-supplied and is not validated until after the rate-limit
  /// middleware runs, so a caller can mint a fresh per-principal window on
  /// every request just by rotating it. Defaults to 10x [rateLimitPerMinute],
  /// since one NAT egress IP legitimately carries many principals.
  int get ipRateLimitPerMinute =>
      rateLimitIpPerMinute ?? rateLimitPerMinute * 10;

  /// Reverse proxies whose `X-Forwarded-For` this server believes: literal
  /// IPs, IPv4 CIDR blocks, or `*` for "any peer". Defaults to loopback only.
  ///
  /// The header is attacker-controlled, so trusting it from an arbitrary peer
  /// turns every IP-keyed limit into a no-op — a rotating XFF buys a fresh
  /// bucket per request. See [trustsProxy].
  final Set<String> trustedProxies;

  /// When true, rate-limit counters live in Postgres (correct across restarts
  /// and multiple nodes); otherwise an in-process fixed window (dev/single-node).
  final bool rateLimitShared;

  /// Days of device events to keep; `0` (the default) keeps them forever.
  ///
  /// `events` gets one row per device check-in from a public endpoint, so it is
  /// the fastest-growing table here and nothing sweeps it — but it is also what
  /// every analytics query reads, so discarding history is the operator's call,
  /// not a default. Set it if the data volume matters more than the history.
  final int eventRetentionDays;

  /// Days of crash reports to keep; `0` (the default) keeps them forever.
  ///
  /// `crash_reports` is written by the same unauthenticated device endpoints
  /// as `events` (bounded by request-size and per-IP limits, not by count), so
  /// it grows the same way. The default matches [eventRetentionDays] for the
  /// same reason: a default would delete operators' history on upgrade.
  final int crashRetentionDays;

  /// Days of build history (`build_runs`, one row per platform of each CLI
  /// release or patch run) to keep; `0` (the default) keeps it forever. Any
  /// collaborator of an app can add rows at the rate limit, so it grows with
  /// CI traffic; dropping history is the operator's call.
  final int buildRunRetentionDays;

  /// Startup warnings for settings that let unauthenticated traffic fill the
  /// disk. Production only, where nobody is watching the volume.
  List<String> get retentionWarnings => [
    if (production && eventRetentionDays <= 0)
      'EVENT_RETENTION_DAYS is unset: device events are kept forever and '
          'grow with every check-in',
    if (production && crashRetentionDays <= 0)
      'CRASH_RETENTION_DAYS is unset: crash reports are kept forever and '
          'grow with every crash a device posts',
  ];

  /// Days of audit entries to keep; `0` (the default) keeps them forever.
  final int auditRetentionDays;

  /// Artifact upload method advertised on register: 'multipart' (single POST)
  /// or 'resumable' (GCS-style chunked PUT with Content-Range).
  final String uploadMethod;

  /// External OAuth IdP (Google/Microsoft/etc.) to broker `shorebird login`
  /// against. When [idpEnabled] is false, /login self-consents the LOGIN_EMAIL
  /// identity (single-tenant / dev).
  final String idpClientId;
  final String idpClientSecret;
  final String idpAuthorizeUrl;
  final String idpTokenUrl;
  final String idpScopes;

  /// The exact `iss` the IdP's id_tokens carry (`IDP_ISSUER`); empty skips the
  /// check, which is only acceptable outside production. See
  /// `OAuthService.emailFromIdToken`.
  final String idpIssuer;

  /// `IDP_ALLOW_UNVERIFIED_EMAIL`: accept an id_token with no `email_verified`
  /// (or a false one). For IdPs that omit the claim, such as Microsoft Entra.
  final bool idpAllowUnverifiedEmail;

  bool get idpEnabled =>
      idpClientId.isNotEmpty &&
      idpAuthorizeUrl.isNotEmpty &&
      idpTokenUrl.isNotEmpty;

  final bool production;

  /// `sqlite` (embedded, single-container default) or `postgres` (scale).
  final String dbBackend;

  /// `file` (local-disk artifacts, default) or `s3` (any S3-compatible store).
  final String storageBackend;

  /// Directory for the SQLite database file and filesystem artifacts (the one
  /// thing to persist/back up in single-container mode).
  final String dataDir;

  /// Max artifact upload size in bytes; larger uploads are rejected with 413.
  final int maxUploadBytes;

  /// Max debug-symbols upload size in bytes; larger ones are refused with 413.
  final int maxSymbolsBytes;

  /// Request/error log format: `text` (human-readable, default) or `json`
  /// (one structured object per line, for aggregators like Loki/ELK).
  final String logFormat;

  /// TLS mode for the Postgres connection: `disable` (default), `require`, or
  /// `verify-full`. Anything other than `disable` sends credentials encrypted.
  final String dbSslMode;

  /// The identity `/login` self-consents as when [idpEnabled] is false. This is
  /// server-side configuration only; a request can never choose its own
  /// identity.
  final String loginEmail;

  /// Shortest accepted [patchSigningKeySecret].
  static const minPatchSigningKeySecretLength = 32;

  /// `PATCH_SIGNING_KEY_SECRET`: the secret that encrypts managed patch-signing
  /// private keys at rest (AES-256-GCM, key derived from it).
  ///
  /// Never derived from another secret: `URL_SIGNING_SECRET` is rotated for
  /// its own reasons, and rotating the key-encryption secret strands every
  /// stored key for good (shipped apps embed the matching public keys). Unset,
  /// managed signing is simply unavailable: `GET /apps/{id}/signing-key`
  /// answers 503 naming this variable. [validate] makes it required in
  /// production, and at boot a stored key that does not decrypt under it
  /// refuses to start. Back it up with the database and never rotate it
  /// without re-wrapping the stored keys.
  final String? patchSigningKeySecret;

  /// True when [peerIp] — the socket peer, not anything it claims to be — is a
  /// proxy listed in [trustedProxies], and its `X-Forwarded-For` may therefore
  /// be used as the client's identity.
  /// `TRUSTED_PROXIES=*`: believe `X-Forwarded-For` from any peer. Meant for a
  /// proxy whose address can't be pinned (a dynamic or IPv6 load balancer).
  ///
  /// The weakest setting, and only safe when nothing but that proxy can reach
  /// this server: any caller that can connect directly picks its own bucket by
  /// writing the header, so every IP-keyed limit becomes rotatable again.
  bool get trustsAnyProxy => trustedProxies.contains('*');

  bool trustsProxy(String? peerIp) {
    if (trustsAnyProxy) return true;
    if (peerIp == null || trustedProxies.isEmpty) return false;
    final ip = normalizeIp(peerIp);
    for (final entry in trustedProxies) {
      if (normalizeIp(entry) == ip) return true;
      if (entry.contains('/') && _inCidr(ip, entry)) return true;
    }
    return false;
  }

  /// Unwraps an IPv4-mapped IPv6 address (`::ffff:10.0.0.1`), which is how a
  /// dual-stack listener reports an IPv4 peer, so it compares equal to the
  /// plain IPv4 form an operator would write in `TRUSTED_PROXIES`.
  static String normalizeIp(String ip) =>
      ip.startsWith('::ffff:') ? ip.substring('::ffff:'.length) : ip;

  /// IPv4 CIDR containment (`172.16.0.0/12`, the Docker bridge range). An
  /// entry that doesn't parse is simply not a match — a malformed
  /// `TRUSTED_PROXIES` must never widen trust.
  static bool _inCidr(String ip, String cidr) {
    final slash = cidr.indexOf('/');
    final bits = int.tryParse(cidr.substring(slash + 1));
    if (bits == null || bits < 0 || bits > 32) return false;
    final addr = _ipv4(ip);
    final network = _ipv4(cidr.substring(0, slash));
    if (addr == null || network == null) return false;
    if (bits == 0) return true;
    final mask = (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF;
    return (addr & mask) == (network & mask);
  }

  static int? _ipv4(String s) {
    final parts = s.split('.');
    if (parts.length != 4) return null;
    var out = 0;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return null;
      out = (out << 8) | n;
    }
    return out;
  }

  /// A reverse proxy on the same host is the one peer that is safe to believe
  /// without being told about it.
  static const defaultTrustedProxies = {'127.0.0.1', '::1'};

  /// `TRUSTED_PROXIES` is a comma-separated list. Unset keeps the loopback
  /// default (a proxy on the same host); set-but-empty trusts nothing.
  static Set<String> _parseTrustedProxies(String? raw) {
    if (raw == null) return defaultTrustedProxies;
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
  }
}

/// Parses `MAX_SYMBOLS_BYTES`: a positive byte count up to 8 GiB, default
/// 256 MiB. Anything else is a named startup error, not a silent 0 (which
/// would refuse every upload) or a limit no store could meet.
int _symbolsLimit(String? raw) {
  if (raw == null) return 268435456;
  final v = int.tryParse(raw);
  if (v == null || v < 1 || v > 8589934592) {
    throw FormatException(
      'MAX_SYMBOLS_BYTES must be a byte count from 1 to 8589934592 '
      '(8 GiB), got "$raw"',
    );
  }
  return v;
}
