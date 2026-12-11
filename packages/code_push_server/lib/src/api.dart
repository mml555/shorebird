// cspell:words bidiff
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:code_push_server/src/analytics.dart';
import 'package:code_push_server/src/artifact_store.dart';
import 'package:code_push_server/src/asset_patching.dart';
import 'package:code_push_server/src/audit.dart';
import 'package:code_push_server/src/config.dart';
import 'package:code_push_server/src/content_range.dart';
import 'package:code_push_server/src/db.dart' show asDbBool, isUniqueViolation;
import 'package:code_push_server/src/domain.dart';
import 'package:code_push_server/src/oauth.dart';
import 'package:code_push_server/src/observability.dart';
import 'package:code_push_server/src/patch_signing.dart';
import 'package:code_push_server/src/repository.dart';
import 'package:code_push_server/src/rollout.dart';
import 'package:code_push_server/src/signing.dart';
import 'package:code_push_server/src/symbolication.dart';
import 'package:crypto/crypto.dart';
import 'package:mime/mime.dart';
import 'package:shelf/shelf.dart';

/// The path of [url] as it should appear in the request log.
///
/// Ordinarily the path ALONE. Query strings on this API carry user data — the
/// admin surface takes `?email=`, for one — so logging them wholesale would put
/// personal data into a log that is shipped, tailed, and pasted into issues.
///
/// The air-gap fixture's beacon is the deliberate exception, and it is the
/// reason this function exists. That beacon is a plain unauthenticated GET
/// whose QUERY STRING *is* the payload: the device fixture reports its rendered
/// state by asking for `/selfhost-beacon/state?release=…&param=…`, no endpoint
/// is served (the 403 is the expected response), and the acceptance harness
/// reads the values back out of this log line. Logging only the path made every
/// beacon-based device assertion unrunnable — the value arrived and was thrown
/// away one layer above where it was needed.
///
/// Two properties this must keep, because a log line is parsed by machines:
///   * the query is CLIPPED, so an unbounded URL cannot write an unbounded line;
///   * bytes outside printable ASCII become `?`, so a caller cannot inject a
///     newline and forge a second log line. Percent-encoding normally prevents
///     that on its own; this does not rely on it.
String loggedRequestPath(Uri url) {
  const beaconPrefix = 'selfhost-beacon/';
  const maxQuery = 512;

  final path = _maskPatchAssetSignature(url.path);
  final query = url.query;
  if (query.isEmpty || !path.startsWith(beaconPrefix)) return path;

  final safe = query
      .replaceAll(RegExp(r'[^\x20-\x7E]'), '?')
      .replaceAll('"', '%22');
  return safe.length > maxQuery
      ? '$path?${safe.substring(0, maxQuery)}(clipped)'
      : '$path?$safe';
}

/// [path] with the signature segment of a `/patch-assets/...` URL replaced by
/// `{sig}`. That segment is a capability (it authorizes a blob download), so it
/// stays out of access logs, exactly as the token of `/uploads/{token}` does.
String _maskPatchAssetSignature(String path) {
  final parts = path.split('/');
  final at = parts.indexOf('patch-assets');
  // patch-assets/{patch}/{platform}/{channel}/{exp}/{sig}/...
  if (at == -1 || parts.length <= at + 5) return path;
  parts[at + 5] = '{sig}';
  return parts.join('/');
}

/// The client's network identity: the socket [remoteIp], or a hop from
/// `X-Forwarded-For` when [isTrustedProxy] says the peer is one of our own
/// reverse proxies (`Config.trustsProxy`).
///
/// X-Forwarded-For is written by the client. Honoring it from an untrusted
/// peer means a caller gets a brand-new bucket for every request just by
/// rotating the header, which is indistinguishable from having no rate limit
/// at all — so it is read only when a proxy we control appended to it.
///
/// Which hop matters. Caddy's `reverse_proxy` (2.7+, once `trusted_proxies` is
/// set), nginx's
/// `$proxy_add_x_forwarded_for` and most cloud load balancers all *append* to
/// whatever the client sent, so the leftmost entry is again attacker-written.
/// Walking from the right and stopping at the first hop that isn't itself a
/// trusted proxy is correct for appending and replacing proxies alike, and for
/// a chain of them.
///
/// [trustAllHops] is the `TRUSTED_PROXIES=*` case: the operator has a proxy
/// they can't name (a dynamic or IPv6 load balancer) and is vouching for the
/// whole header, so the leftmost hop is the best available answer. It is the
/// weaker setting — a client that can reach the server directly can then
/// choose its own identity — which is why it is opt-in.
String clientIp({
  String? forwardedFor,
  String? remoteIp,
  bool Function(String ip)? isTrustedProxy,
  bool trustAllHops = false,
}) {
  if (forwardedFor != null && (trustAllHops || isTrustedProxy != null)) {
    final hops = forwardedFor
        .split(',')
        .map((h) => h.trim())
        .where(_looksLikeIp)
        .toList();
    if (hops.isNotEmpty) {
      if (trustAllHops) return hops.first;
      for (final hop in hops.reversed) {
        if (!isTrustedProxy!(hop)) return hop;
      }
    }
  }
  return remoteIp ?? 'unknown';
}

/// Cheap shape check on a forwarded hop before it becomes part of a bucket
/// key. The key is retained for the whole window and, with the Postgres
/// backend, written to an indexed column — so a hop is only ever taken from
/// the header if it is short and looks like an address, never verbatim.
bool _looksLikeIp(String s) =>
    s.isNotEmpty &&
    s.length <= 45 &&
    RegExp(r'^[0-9a-fA-F:.\[\]]+$').hasMatch(s);

/// The rate-limit bucket key for a request's *principal*: its bearer if one is
/// presented, else [ip] — the already-resolved [clientIp] for the request.
///
/// Taking the resolved address rather than re-deriving it keeps this from
/// drifting out of step with the hop resolution the caller already did.
///
/// The bearer is hashed rather than used verbatim: it is an unbounded,
/// unvalidated client-supplied header, and the key is retained for the whole
/// window (and, with the Postgres backend, written to an indexed column), so
/// keying on the raw value lets an unauthenticated caller pin megabytes per
/// request. Hashing also makes the key fixed-size and keeps credentials out of
/// the counter table.
///
/// This key alone is not a limit: a caller can rotate bearers freely. Every
/// request must also be charged against the un-rotatable per-IP bucket — see
/// `Api._rateLimit`.
String rateLimitKey({String? auth, required String ip}) {
  if (auth != null && auth.isNotEmpty) {
    return 'auth:${sha256.convert(utf8.encode(auth)).toString().substring(0, 32)}';
  }
  return 'ip:$ip';
}

/// Artifacts a release must carry, per platform, before that platform may be
/// activated.
///
/// Derived from every release this server has accepted (ids 1-6 as of
/// 2026-07-31): Android has always registered exactly these five and iOS exactly
/// these three. A platform absent from this map is not gated — see the
/// completeness check in `_updateRelease` for why unknown targets are left alone.
const _requiredArchs = <String, Set<String>>{
  // Android requires only the bundle. Everything else is conditional on how the
  // release was built, which the previous set got wrong by inducting from a
  // biased sample — every Android release this server had seen at the time was
  // both obfuscated and single-ABI:
  //
  //   * `android_supplement` is not tied to `--obfuscate`, but only an
  //     obfuscated release needs it: it is the obfuscation map's home (see
  //     `assembleSupplementDirectory`). The CLI
  //     does create the directory for a non-obfuscated build too (it writes
  //     `build_flags.json` and `split_debug_info.json` there), but the
  //     supplement's presence says nothing about obfuscation, so requiring it
  //     made a non-obfuscated Android release impossible to activate.
  //   * `arm` / `x86_64` exist only for a multi-ABI release. A
  //     `--target-platform android-arm64` build produces `aarch64` alone.
  //
  // Nor does Android *need* the supplement to be patchable: it applies a bidiff
  // against the release snapshot and never links, which is what the supplement
  // serves.
  'android': {'aab'},
  'ios': {'xcarchive', 'runner', 'ios_supplement'},
};

/// Platforms that must ship at least one executable-code artifact.
///
/// Separate from [_requiredArchs] because the requirement is "one of these",
/// not "all of these" — the ABI set depends on `--target-platform`. Without it
/// an Android release holding only an `aab` would activate, and no patch could
/// ever be built against it.
const _requiredAnyArchs = <String, Set<String>>{
  'android': {'aarch64', 'arm', 'x86_64'},
};

/// The HTTP surface: the Shorebird CLI/updater wire contract (translated to the
/// internal domain here), an OAuth auth service (`shorebird login`), and an
/// authenticated /admin surface (rollout, withdraw/rollback, provisioning).
class Api {
  Api(
    this.repo,
    this.store,
    this.config, {
    String? signingKeyJson,
    this.uploadClaimTimeout = const Duration(minutes: 15),
    this.inFlightWait = const Duration(seconds: 45),
  }) : oauth = OAuthService(config.jwtIssuer, keyJson: signingKeyJson),
       _signer = UrlSigner(config.urlSigningSecret),
       _patchSigner = switch (config.patchSigningKeySecret) {
         null => null,
         final secret => PatchSigner(secret),
       },
       _analytics = Analytics(repo.db),
       _symbolizer = Symbolizer(store: store),
       obs = Observability(json: config.logFormat == 'json');

  final Repository repo;
  final ArtifactStore store;
  final Config config;

  /// How long an artifact may stay `uploading` before the claim is presumed
  /// dead (the process holding it was killed) and handed back to `pending`.
  /// The holder restarts the clock after the store write, and the claim is fenced: a holder that is
  /// reclaimed while still alive loses every later change, so a timeout shorter
  /// than a very slow write costs that write a retry and nothing else. Age is
  /// measured on the database's clock.
  final Duration uploadClaimTimeout;

  /// How long a resumable status query waits for a commit that is still
  /// running before it answers 503 (which the client retries). Kept under the
  /// 60 s idle timeout so a proxy does not cut the wait first.
  final Duration inFlightWait;
  final OAuthService oauth;
  final UrlSigner _signer;
  final PatchSigner? _patchSigner;

  /// The managed-signing key wrapper, or a 503 naming the variable that
  /// enables it. Never falls back to another secret (see
  /// [Config.patchSigningKeySecret]).
  PatchSigner get _requirePatchSigner =>
      _patchSigner ??
      (throw DomainException(
        503,
        'signing_not_configured',
        'Managed patch signing is not configured on this server: set '
            'PATCH_SIGNING_KEY_SECRET (openssl rand -hex 32), back it up, and '
            'never rotate it without re-wrapping the stored keys.',
      ));

  /// Boot-time check that every stored managed signing key decrypts under the
  /// configured secret. Returns a problem to refuse to start with, naming the
  /// org whose key failed, or null when there are no keys or all decrypt.
  Future<String?> checkPatchSigningKeys() async {
    final stored = await repo.allSigningKeys();
    if (stored.isEmpty) return null;
    final signer = _patchSigner;
    if (signer == null) {
      return 'PATCH_SIGNING_KEY_SECRET is not set, but this database holds '
          'managed patch-signing keys encrypted under it. Set it to the value '
          'they were created with.';
    }
    for (final key in stored) {
      if (await signer.canDecrypt(key.privateKeyEncrypted)) continue;
      return 'PATCH_SIGNING_KEY_SECRET does not decrypt the stored managed '
          'patch-signing key of organization ${key.orgId} (key id '
          '${key.id}). It was changed, or the key was created under another '
          'secret (an older build fell back to URL_SIGNING_SECRET). Restore '
          'the original value; rotating it strands every key.';
    }
    return null;
  }

  final Analytics _analytics;
  final Symbolizer _symbolizer;

  /// Structured logging + Prometheus metrics (exposed at `GET /metrics`).
  final Observability obs;

  final _RateLimiter _rateLimiter = _RateLimiter();

  /// `shorebird doctor` runs the speed check a couple of times per invocation;
  /// a handful per minute per client is plenty and caps egress amplification.
  static const int _speedtestPerMinute = 6;

  /// When the untrusted-proxy warning was last emitted, so a proxied fleet
  /// doesn't log one line per request. Null until the first occurrence.
  DateTime? _untrustedProxyWarnedAt;

  /// How often to repeat that warning. Long enough to stay out of the way,
  /// short enough that an operator tailing logs sees it.
  static const Duration _untrustedProxyWarnInterval = Duration(minutes: 10);

  /// Warns, at most once per [_untrustedProxyWarnInterval], that an
  /// `X-Forwarded-For` arrived from a peer not listed in `TRUSTED_PROXIES` and
  /// was therefore ignored.
  ///
  /// This header used to be honored unconditionally. Tightening it is correct —
  /// otherwise any direct caller picks its own rate-limit bucket by writing the
  /// header — but it is silent on upgrade: behind an operator's own
  /// nginx/Caddy the peer is the Docker bridge gateway (e.g. `172.17.0.1`),
  /// not loopback, so every device in the fleet collapses into one bucket and
  /// starts seeing 429s on `/patches/check` with nothing in the logs to say
  /// why. Cheap to emit and it names the exact value to add.
  void _warnUntrustedProxy(String? peer) {
    // Counted on every occurrence — only the log line is rate limited, so a
    // dashboard still sees the true rate.
    obs.metrics.untrustedForwardedFor++;
    final now = DateTime.now();
    final last = _untrustedProxyWarnedAt;
    if (last != null && now.difference(last) < _untrustedProxyWarnInterval) {
      return;
    }
    _untrustedProxyWarnedAt = now;
    obs.info('WARNING: ignoring X-Forwarded-For from an untrusted peer', {
      'peer': peer ?? 'unknown',
      'trusted_proxies': config.trustedProxies.join(','),
      'hint':
          'every client behind this proxy shares one rate-limit bucket; '
          'add the proxy to TRUSTED_PROXIES (e.g. TRUSTED_PROXIES=$peer) '
          'if it is really your reverse proxy',
    });
  }

  Handler get handler => const Pipeline()
      .addMiddleware(_requestIds())
      .addMiddleware(_logRequests())
      // Outside `_rateLimit` and `_auth` on purpose: a mutation refused by
      // rate limiting or by a bad credential is exactly the attempt an
      // operator needs to see, and it never reaches a handler.
      .addMiddleware(_auditing())
      .addMiddleware(_rateLimit())
      .addMiddleware(_auth())
      .addHandler(_route);

  // ---- middleware ----

  /// Shelf context key holding this request's correlation id.
  static const String _requestIdKey = 'cps.request_id';

  /// This request's correlation id. Also returned to the caller in
  /// `X-Request-Id` and stored on any audit event the request writes.
  String _rid(Request req) => req.context[_requestIdKey] as String? ?? '';

  /// The audit accumulator for this request, or null when the route is not a
  /// mutation the audit trail covers (see [classifyMutation]).
  ///
  /// Handlers use it to attribute an event with what the PATH cannot say — a
  /// new patch's id and number, the release behind a promotion, the app behind
  /// an upload token. They never decide the OUTCOME: `_auditing` derives that
  /// from the response.
  AuditScope? _audit(Request req) =>
      req.context[AuditScope.contextKey] as AuditScope?;

  Middleware _requestIds() =>
      (inner) => (req) async {
        final id =
            adoptedRequestId(
              req.headers['x-request-id'],
              peerIsTrustedProxy: _peerIsTrustedProxy(req),
            ) ??
            newRequestId();
        final res = await inner(req.change(context: {_requestIdKey: id}));
        return res.change(headers: {'x-request-id': id});
      };

  /// Whether the socket peer is one of the reverse proxies we configured.
  /// Shared by `_requestIds` and `_rateLimit`, which must agree.
  bool _peerIsTrustedProxy(Request req) {
    if (config.trustsAnyProxy) return true;
    final conn = req.context['shelf.io.connection_info'];
    return conn is HttpConnectionInfo &&
        config.trustsProxy(conn.remoteAddress.address);
  }

  /// Writes exactly one audit event per mutating request, after the outcome is
  /// known.
  ///
  /// The structure is the guarantee. A handler cannot assert `success` — the
  /// result is [AuditResult.fromStatus] of the response the server actually
  /// sent — so a mutation that conflicts, is forbidden, or throws part-way
  /// cannot leave a success behind. And there is no code path that writes a
  /// request-outcome event for a route [classifyMutation] does not recognize,
  /// so a read can never masquerade as a mutation.
  Middleware _auditing() =>
      (inner) => (req) async {
        final route = classifyMutation(req.method, req.url.pathSegments);
        if (route == null) return inner(req);
        final scope = AuditScope(
          requestId: _rid(req),
          method: req.method,
          operation: route.operation,
          route: route.route,
          appId: route.appId,
          releaseId: route.releaseId,
          patchId: route.patchId,
          orgId: route.orgId,
          targetKind: route.targetKind,
          target: route.target,
        );
        try {
          final res = await inner(
            req.change(context: {AuditScope.contextKey: scope}),
          );
          await _writeAuditEvent(scope, res.statusCode);
          return res;
        } on Object {
          // `_route` turns every handler failure into a response, so reaching
          // here means a middleware faulted. Record the attempt as an error
          // outcome rather than losing it, then let it propagate.
          await _writeAuditEvent(scope, HttpStatus.internalServerError);
          rethrow;
        }
      };

  /// Persists [scope] as a request-outcome row and emits it to the log sink.
  Future<void> _writeAuditEvent(AuditScope scope, int status) async {
    final result = AuditResult.fromStatus(status);
    final event = scope.toEvent(
      result: result,
      httpStatus: status,
      at: DateTime.now(),
    );
    try {
      final id = await repo.audit(
        scope.operation,
        actor: event['actor'] as String?,
        actorId: scope.actorId,
        actorCredential: scope.credential,
        requestId: scope.requestId,
        route: scope.route,
        method: scope.method,
        appId: event['app_id'] as String?,
        releaseId: scope.releaseId,
        patchId: scope.patchId,
        patchNumber: scope.patchNumber,
        track: event['track'] as String?,
        orgId: scope.orgId,
        targetKind: scope.targetKind?.wireName,
        target: event['target'] as String?,
        result: result.name,
        httpStatus: status,
        detail: event['detail'] == null ? null : jsonEncode(event['detail']),
      );
      obs.audit({'audit_id': id, ...event});
    } on Object catch (e, st) {
      obs.auditWriteFailed(event, e, st);
    }
  }

  /// Writes a DETAIL row: a sub-fact of the request in [req], correlated to its
  /// request-outcome event by `request_id`.
  ///
  /// Detail rows carry no `result` — they are not the request's outcome, and
  /// conflating the two is how an audit trail starts lying. They exist because
  /// some facts are worth recording under their own name (`release.ready`,
  /// `artifact.superseded`) and were already recorded that way before this
  /// table became structured.
  Future<void> _auditDetail(
    Request req,
    String operation, {
    String? target,
    String? detail,
    String? appId,
    int? releaseId,
    int? patchId,
  }) async {
    final scope = _audit(req);
    try {
      await repo.audit(
        operation,
        actor: '${_uid(req)}',
        actorId: _uid(req),
        actorCredential: scope?.credential,
        target: target,
        detail: detail == null ? null : auditSafeText(detail),
        requestId: _rid(req),
        appId: appId ?? scope?.appId,
        releaseId: releaseId ?? scope?.releaseId,
        patchId: patchId ?? scope?.patchId,
      );
    } on Object catch (e, st) {
      obs.auditWriteFailed(
        {'request_id': _rid(req), 'operation': operation, 'target': target},
        e,
        st,
      );
    }
  }

  Middleware _logRequests() =>
      (inner) => (req) async {
        final sw = Stopwatch()..start();
        obs.metrics.inFlight++;
        try {
          final res = await inner(req);
          sw.stop();
          obs.request(
            req.method,
            loggedRequestPath(req.url),
            res.statusCode,
            sw.elapsedMilliseconds,
            requestId: _rid(req),
          );
          return res;
        } finally {
          obs.metrics.inFlight--;
        }
      };

  Middleware _rateLimit() =>
      (inner) => (req) async {
        final conn = req.context['shelf.io.connection_info'];
        final peer = conn is HttpConnectionInfo
            ? conn.remoteAddress.address
            : null;
        final forwardedFor = req.headers['x-forwarded-for'];
        // X-Forwarded-For is read only when the socket peer is a proxy we
        // configured; the same predicate then skips over any further trusted
        // hops inside the header. Under `TRUSTED_PROXIES=*` no hop can be
        // told apart from a proxy, so the header is taken at face value.
        final trustAllHops = config.trustsAnyProxy;
        final peerIsTrusted = trustAllHops || config.trustsProxy(peer);
        if (forwardedFor != null && !peerIsTrusted) {
          _warnUntrustedProxy(peer);
        }
        final isTrustedProxy = !trustAllHops && config.trustsProxy(peer)
            ? config.trustsProxy
            : null;
        final ip = clientIp(
          forwardedFor: forwardedFor,
          remoteIp: peer,
          isTrustedProxy: isTrustedProxy,
          trustAllHops: trustAllHops,
        );

        // The speedtest moves 16 MB per call from a public endpoint, so it
        // gets its own much tighter window rather than sharing the general
        // per-minute allowance. It is keyed on the peer alone: the endpoint is
        // unauthenticated, so a bearer here carries no identity and would only
        // hand the caller an unlimited supply of fresh buckets.
        final isSpeedtest =
            req.url.pathSegments.length == 2 &&
            req.url.pathSegments[0] == 'diagnostics' &&
            req.url.pathSegments[1] == 'speedtest';
        if (isSpeedtest) {
          // Its own key namespace, but through the same backend as everything
          // else: with RATE_LIMIT_BACKEND=postgres and N replicas, an
          // in-process counter would make the real cap 6xN per IP — on the one
          // endpoint whose cap exists specifically to bound egress.
          if (!await _withinLimit('speed:$ip', _speedtestPerMinute)) {
            return _err(429, 'rate_limited', 'Too many speedtest requests');
          }
          return inner(req);
        }

        // Two buckets, in separate key namespaces so both always apply:
        //
        //   host:<ip>  — the ceiling, at ipRateLimitPerMinute. The only key a
        //                caller cannot rotate out of.
        //   auth:<h> / ip:<ip> — the principal, at rateLimitPerMinute, so one
        //                busy API key can't spend a shared NAT's whole
        //                allowance. Anonymous traffic keys on the IP here too;
        //                the distinct `host:` prefix keeps that from
        //                collapsing into a single (looser) charge.
        if (!await _withinLimit('host:$ip', config.ipRateLimitPerMinute)) {
          return _err(429, 'rate_limited', 'Too many requests');
        }
        final principal = rateLimitKey(
          auth: req.headers['authorization'],
          ip: ip,
        );
        if (!await _withinLimit(principal, config.rateLimitPerMinute)) {
          return _err(429, 'rate_limited', 'Too many requests');
        }
        return inner(req);
      };

  /// Charges one request against [key] and reports whether it stayed within
  /// [perMinute], using the shared Postgres window when configured.
  Future<bool> _withinLimit(String key, int perMinute) async {
    if (config.rateLimitShared) {
      // Shared fixed window in Postgres — correct across restarts + nodes.
      final window = DateTime.now().millisecondsSinceEpoch ~/ 60000;
      return await repo.incrementRateWindow(key, window) <= perMinute;
    }
    return _rateLimiter.allow(key, perMinute);
  }

  bool _isPublic(List<String> seg) {
    if (seg.isEmpty) return true; // health
    if (seg.length == 1 &&
        (seg[0] == 'healthz' || seg[0] == 'readyz' || seg[0] == 'metrics')) {
      return true;
    }
    if (seg.length == 2 && seg[0] == 'admin' && seg[1] == 'ui') {
      return true; // static page
    }
    if (seg.length == 2 && seg[0] == 'diagnostics' && seg[1] == 'speedtest') {
      return true;
    }
    if (seg.isNotEmpty && seg[0] == 'console') return true; // static UI
    if (seg.first == 'download') return true;
    // Auth-service endpoints (no bearer yet at login time).
    if (seg.length == 1 &&
        (seg[0] == 'login' || seg[0] == 'token' || seg[0] == 'revoke')) {
      return true;
    }
    if (seg.length == 2 && seg[0] == 'oauth' && seg[1] == 'callback') {
      return true;
    }
    if (seg.length == 2 && seg[0] == 'cli' && seg[1] == 'login-result') {
      return true;
    }
    if (seg.length == 2 && seg[0] == 'api' && seg[1] == 'logout') return true;
    if (seg.length == 2 && seg[0] == '.well-known' && seg[1] == 'jwks.json') {
      return true;
    }
    final tail = seg.first == 'api' && seg.length > 2 ? seg.sublist(2) : seg;
    // The device surface carries no bearer: apps in the wild only know their
    // app_id. `assets` joins it for the same reason — it is asked by app-side
    // Dart on launch, which has no credential either, and it answers only for a
    // patch number the caller already names.
    if (tail.length == 1 && tail[0] == 'crashes') return true;
    // Patch-asset downloads carry their authority in the path signature.
    if (seg.first == 'api' && tail.isNotEmpty && tail[0] == 'patch-assets') {
      return true;
    }
    return tail.length == 2 &&
        tail[0] == 'patches' &&
        (tail[1] == 'check' ||
            tail[1] == 'events' ||
            tail[1] == 'assets' ||
            tail[1] == 'crashes');
  }

  Middleware _auth() =>
      (inner) => (req) async {
        if (_isPublic(req.url.pathSegments)) return inner(req);
        // The audit scope, when there is one, is a mutable object already in
        // the context — so this middleware can attribute the event even though
        // `_auditing` sits OUTSIDE it and may be about to record a refusal.
        final scope = _audit(req);
        final auth = req.headers['authorization'];
        final key = (auth != null && auth.startsWith('Bearer '))
            ? auth.substring('Bearer '.length)
            : null;
        if (key == null || key.isEmpty) {
          scope?.identify(kind: CredentialKind.anonymous);
          return _err(
            HttpStatus.forbidden,
            'forbidden',
            'Missing bearer token',
          );
        }
        int? userId;
        var kind = CredentialKind.rejected;
        String? email;
        if (key.split('.').length == 3) {
          // Looks like a JWT (OAuth login credential): verify and map to a user.
          final tokenEmail = await oauth.emailFromToken(key);
          if (tokenEmail != null) {
            final user =
                await repo.userByEmail(tokenEmail) ??
                await repo.upsertUser(tokenEmail, null);
            userId = user.id;
            email = user.email;
            kind = CredentialKind.oauth;
          }
        } else if (config.bootstrapApiKey.isNotEmpty &&
            key == config.bootstrapApiKey) {
          // Guarded on isNotEmpty: with API_KEY unset to "", a blank
          // `Authorization: Bearer ` header would otherwise match here and
          // authenticate the caller as the seeded owner.
          userId = 1;
          kind = CredentialKind.bootstrap;
        } else {
          userId = await repo.userIdForApiKey(key);
          if (userId != null) kind = CredentialKind.apiKey;
        }
        // Fingerprinted, never stored: `identify` keeps 12 hex characters of
        // SHA-256 so two keys on one account are distinguishable actors, and a
        // rejected bearer is still attributable to whoever keeps presenting it.
        if (scope != null) {
          if (email == null && userId != null) {
            email = (await repo.userById(userId))?.email;
          }
          scope.identify(userId: userId, email: email, kind: kind, bearer: key);
        }
        if (userId == null) {
          return _err(HttpStatus.forbidden, 'forbidden', 'Invalid credentials');
        }
        return inner(req.change(context: {'userId': userId}));
      };

  // ---- routing ----

  Future<Response> _route(Request req) async {
    try {
      return await _dispatch(req);
    } on DomainException catch (e) {
      return _err(e.statusCode, e.code, e.message);
    } catch (e, st) {
      final rid = _rid(req);
      obs.error(
        'unhandled request error: ${req.method} /${loggedRequestPath(req.url)} [$rid]',
        e,
        st,
      );
      // The detail (a store path, an S3 endpoint, a SQL error) is for the
      // server log above, not the caller. A 5xx is what makes the CLI retry.
      return _err(
        HttpStatus.internalServerError,
        'internal',
        rid.isEmpty
            ? 'Internal server error'
            : 'Internal server error (request id $rid)',
      );
    }
  }

  /// The authenticated caller. `_auth` puts this in the context for every
  /// non-public route, so its absence means a handler that needs an identity
  /// was reached without authentication. Defaulting to 1 here would silently
  /// run it as the root-org owner, turning any future `_isPublic` mistake into
  /// a full auth bypass; failing loudly keeps that a 500 instead.
  int _uid(Request req) {
    final id = req.context['userId'];
    if (id is! int) {
      throw StateError('handler requires authentication but _auth did not run');
    }
    return id;
  }

  /// Parses a numeric path segment. A non-numeric segment is a client error,
  /// so it becomes a 400 rather than escaping as an unhandled FormatException
  /// (a 500 plus a logged stack trace, which a client could trigger at will).
  static int _pathId(String segment, String what) {
    final n = int.tryParse(segment);
    if (n == null) throw badRequest('Invalid $what: "$segment"');
    return n;
  }

  /// Parses an optional ISO-8601 date query parameter. Absent is `null`;
  /// malformed is a 400, for the same reason as [_pathId] — `DateTime.parse`
  /// would otherwise throw a FormatException that escapes as a 500.
  ///
  /// With [utc], a timestamp with no offset is read as UTC rather than the
  /// server's local time, so a window does not depend on the server's zone.
  static DateTime? _dateParam(
    Map<String, String> query,
    String name, {
    bool utc = false,
  }) {
    final raw = query[name];
    if (raw == null) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw badRequest('Invalid $name: "$raw" (expected an ISO-8601 date)');
    }
    if (utc && !parsed.isUtc) {
      return DateTime.utc(
        parsed.year,
        parsed.month,
        parsed.day,
        parsed.hour,
        parsed.minute,
        parsed.second,
        parsed.millisecond,
        parsed.microsecond,
      );
    }
    return parsed;
  }

  /// The longest window, and the largest `window_days`, the CLI's metrics
  /// routes accept. Each query scans the events table over its window.
  static const _maxMetricsDays = 366;

  /// A whole number of days in `1.._maxMetricsDays`; absent is [fallback].
  static int _daysParam(Map<String, String> query, String name, int fallback) {
    final raw = query[name];
    if (raw == null) return fallback;
    final n = int.tryParse(raw);
    if (n == null || n < 1 || n > _maxMetricsDays) {
      throw badRequest(
        'Invalid $name: "$raw" (expected 1 to $_maxMetricsDays days)',
      );
    }
    return n;
  }

  Future<Response> _dispatch(Request req) async {
    var seg = req.url.pathSegments;
    final m = req.method;
    if (seg.isEmpty) return Response.ok('code_push_server ok');

    if (seg.length == 1 && seg[0] == 'healthz' && m == 'GET') {
      return Response.ok('ok');
    }
    if (seg.length == 2 && seg[0] == 'admin' && seg[1] == 'ui' && m == 'GET') {
      return Response.ok(
        _adminHtml,
        headers: {HttpHeaders.contentTypeHeader: 'text/html'},
      );
    }
    if (seg.length == 1 && seg[0] == 'metrics' && m == 'GET') {
      return Response.ok(
        obs.metrics.render(),
        headers: {
          HttpHeaders.contentTypeHeader:
              'text/plain; version=0.0.4; charset=utf-8',
        },
      );
    }
    if (seg.length == 1 && seg[0] == 'readyz' && m == 'GET') {
      final db = await repo.ping();
      final objectStore = await store.ping();
      return Response(
        db && objectStore ? HttpStatus.ok : HttpStatus.serviceUnavailable,
        body: jsonEncode({'db': db, 'object_store': objectStore}),
        headers: {HttpHeaders.contentTypeHeader: 'application/json'},
      );
    }

    if (seg.length == 2 && seg[0] == 'download' && m == 'GET') {
      return _download(req, seg[1]);
    }

    // `shorebird doctor` network check: a public byte source/sink.
    if (seg.length == 2 && seg[0] == 'diagnostics' && seg[1] == 'speedtest') {
      return _speedtest(req);
    }
    // Web console (static single-page app).
    if (seg.isNotEmpty && seg[0] == 'console' && m == 'GET') return _console();

    // OAuth auth service (shorebird login).
    if (seg.length == 2 &&
        seg[0] == 'cli' &&
        seg[1] == 'login-result' &&
        m == 'GET') {
      return _cliLoginResult(req);
    }
    if (seg.length == 1 && seg[0] == 'login' && m == 'GET') return _login(req);
    if (seg.length == 1 && seg[0] == 'login' && m == 'POST') {
      return _loginSubmit(req);
    }
    if (seg.length == 2 &&
        seg[0] == 'oauth' &&
        seg[1] == 'callback' &&
        m == 'GET') {
      return _oauthCallback(req);
    }
    if (seg.length == 1 && seg[0] == 'token' && m == 'POST') return _token(req);
    if (seg.length == 1 && seg[0] == 'revoke' && m == 'POST') {
      return _revoke(req);
    }
    if (seg.length == 2 &&
        seg[0] == 'api' &&
        seg[1] == 'logout' &&
        m == 'POST') {
      return _logout(req);
    }
    if (seg.length == 2 && seg[0] == '.well-known' && seg[1] == 'jwks.json') {
      return _json(oauth.jwks());
    }

    final devTail = seg.first == 'api' && seg.length > 2 ? seg.sublist(2) : seg;
    if (devTail.length == 2 && devTail[0] == 'patches' && m == 'POST') {
      if (devTail[1] == 'check') return _patchesCheck(req);
      if (devTail[1] == 'events') return _patchesEvents(req);
      if (devTail[1] == 'assets') return _patchesAssets(req);
      if (devTail[1] == 'crashes') return _patchesCrashesReport(req);
    }
    if (devTail.length == 1 && devTail[0] == 'crashes' && m == 'POST') {
      return _crashesReport(req);
    }

    if (seg.isNotEmpty && seg[0] == 'admin') return _admin(req, seg.sublist(1));

    if (seg.length < 2 || seg[0] != 'api' || seg[1] != 'v1') {
      return _err(
        HttpStatus.notFound,
        'not_found',
        'No route /${loggedRequestPath(req.url)}',
      );
    }
    seg = seg.sublist(2);

    if (seg.isNotEmpty && seg[0] == 'patch-assets' && m == 'GET') {
      return _patchAssetDownload(req, seg.sublist(1));
    }

    if (seg.length == 1 && seg[0] == 'organizations' && m == 'GET') {
      return _organizations(req);
    }
    if (seg.length == 3 &&
        seg[0] == 'organizations' &&
        seg[2] == 'apps' &&
        m == 'POST') {
      return _transferApp(req, _pathId(seg[1], 'organization id'));
    }
    if (seg.length == 2 && seg[0] == 'users' && seg[1] == 'me' && m == 'GET') {
      return _usersMe(req);
    }
    if (seg.length == 1 && seg[0] == 'plan' && m == 'GET') return _plan();
    if (seg.length == 1 && seg[0] == 'users' && m == 'POST') {
      return _createUser(req);
    }
    if (seg.length == 3 &&
        seg[0] == 'invitations' &&
        seg[2] == 'accept' &&
        m == 'POST') {
      return _acceptInvitation(req, seg[1]);
    }
    if (seg.length == 2 && seg[0] == 'diagnostics' && m == 'GET') {
      if (seg[1] == 'gcp_upload') {
        return _json({
          'upload_url': '${config.publicBaseUrl}/diagnostics/speedtest',
        });
      }
      if (seg[1] == 'gcp_download') {
        return _json({
          'download_url':
              '${config.publicBaseUrl}/diagnostics/speedtest'
              '?size=$_speedtestBytes',
        });
      }
    }
    if (seg.length == 1 && seg[0] == 'apps') {
      if (m == 'POST') return _createApp(req);
      if (m == 'GET') return _getApps(req);
    }
    if (seg.length == 2 && seg[0] == 'uploads' && m == 'POST') {
      return _upload(req, seg[1]);
    }
    if (seg.length == 2 && seg[0] == 'uploads' && m == 'PUT') {
      return _resumableUpload(req, seg[1]);
    }
    if (seg.length == 2 && seg[0] == 'symbol-uploads' && m == 'PUT') {
      return _symbolsUpload(req, seg[1]);
    }

    if (seg.length >= 2 && seg[0] == 'apps') {
      final appId = seg[1];
      final rest = seg.sublist(2);
      // Upstream 1.6.138 reads. An app the caller cannot see answers 404, the
      // same as one that does not exist, so a probe cannot learn which app ids
      // are real (every other app route predates this and answers 403).
      if (m == 'GET' &&
          (rest.isEmpty || (rest.length == 1 && rest[0] == 'signing-key'))) {
        if (!await repo.userCanAccessApp(_uid(req), appId)) {
          throw notFound('App not found');
        }
        return rest.isEmpty ? _getApp(appId) : _getSigningKey(appId);
      }
      await _authorizeApp(req, appId);
      if (rest.isEmpty && m == 'PATCH') return _renameApp(req, appId);
      if (rest.length == 1 && m == 'POST') {
        if (rest[0] == 'archive') return _archiveApp(req, appId, true);
        if (rest[0] == 'unarchive') return _archiveApp(req, appId, false);
      }
      if (rest.length == 1 && rest[0] == 'channels') {
        if (m == 'GET') return _getChannels(appId);
        if (m == 'POST') return _createChannel(req, appId);
      }
      if (rest.length == 2 && rest[0] == 'channels' && m == 'DELETE') {
        return _deleteChannel(req, appId, _pathId(rest[1], 'channel id'));
      }
      if (rest.length == 1 && rest[0] == 'metrics' && m == 'GET') {
        return _metrics(appId);
      }
      // `analytics/{name}` is what the console calls; `metrics/{name}` is what
      // `shorebird metrics` calls. Both reach the same handlers, but only the
      // metrics routes take `start`/`end` (and validate them): the console's
      // routes keep their old, lenient handling.
      if (rest.length == 2 &&
          (rest[0] == 'analytics' || rest[0] == 'metrics') &&
          m == 'GET') {
        final response = await _analyticsRoute(
          appId,
          rest[1],
          req.url.queryParameters,
          cli: rest[0] == 'metrics',
        );
        if (response != null) return response;
      }
      // `shorebird metrics ... --release`: patch installs / downloads scoped
      // to one release. The events table keys on the release version, so the
      // id is resolved to its version.
      if (rest.length == 4 &&
          rest[0] == 'releases' &&
          rest[2] == 'metrics' &&
          (rest[3] == 'patch-installs' || rest[3] == 'patch-downloads') &&
          m == 'GET') {
        final release = await repo.release(_pathId(rest[1], 'release id'));
        if (release == null || release.appId != appId) {
          throw notFound('Release not found');
        }
        return (await _analyticsRoute(
          appId,
          rest[3],
          req.url.queryParameters,
          releaseVersion: release.version,
          cli: true,
        ))!;
      }
      if (rest.length == 1 && rest[0] == 'patches' && m == 'POST') {
        return _createPatch(req, appId);
      }
      if (rest.length == 2 &&
          rest[0] == 'patches' &&
          rest[1] == 'promote' &&
          m == 'POST') {
        return _promotePatch(req, appId);
      }
      if (rest.length == 4 &&
          rest[0] == 'patches' &&
          rest[2] == 'assets' &&
          m == 'POST') {
        final id = _pathId(rest[1], 'patch id');
        if (rest[3] == 'uploads') return _patchAssetUploads(req, appId, id);
        if (rest[3] == 'commit') return _patchAssetCommit(req, appId, id);
      }
      if (rest.length == 3 &&
          rest[0] == 'patches' &&
          rest[2] == 'symbols' &&
          m == 'POST') {
        return _createSymbols(
          req,
          appId,
          ownerKind: 'patch',
          ownerId: _pathId(rest[1], 'patch id'),
        );
      }
      if (rest.length == 3 &&
          rest[0] == 'releases' &&
          rest[2] == 'symbols' &&
          m == 'POST') {
        return _createSymbols(
          req,
          appId,
          ownerKind: 'release',
          ownerId: _pathId(rest[1], 'release id'),
        );
      }
      if (rest.length == 3 &&
          rest[0] == 'patches' &&
          rest[2] == 'artifacts' &&
          m == 'POST') {
        return _createPatchArtifact(req, appId, _pathId(rest[1], 'patch id'));
      }
      // Fork addition: upstream exposes no way to write patch notes, even
      // though its own `Patch` DTO carries the field and `shorebird patches
      // info` prints it. Mirrors the shape of the release PATCH above.
      if (rest.length == 2 && rest[0] == 'patches' && m == 'PATCH') {
        return _updatePatch(req, appId, _pathId(rest[1], 'patch id'));
      }
      if (rest.length == 1 && rest[0] == 'crashes' && m == 'GET') {
        return _getCrashes(req, appId);
      }
      if (rest.length == 1 && rest[0] == 'releases') {
        if (m == 'POST') return _createRelease(req, appId);
        if (m == 'GET') return _getReleases(appId);
      }
      if (rest.length == 2 && rest[0] == 'releases' && m == 'PATCH') {
        return _updateRelease(req, appId, _pathId(rest[1], 'release id'));
      }
      if (rest.length == 2 && rest[0] == 'releases' && m == 'DELETE') {
        return _deleteRelease(req, appId, _pathId(rest[1], 'release id'));
      }
      if (rest.length == 3 && rest[0] == 'releases' && rest[2] == 'artifacts') {
        final releaseId = _pathId(rest[1], 'release id');
        if (m == 'DELETE') {
          return _deleteReleasePlatform(req, appId, releaseId);
        }
        if (m == 'POST') return _createReleaseArtifact(req, appId, releaseId);
        if (m == 'GET') return _getReleaseArtifacts(req, appId, releaseId);
      }
      if (rest.length >= 3 &&
          rest.length <= 4 &&
          rest[0] == 'releases' &&
          rest[2] == 'production') {
        final releaseId = _pathId(rest[1], 'release id');
        if (rest.length == 3 && m == 'GET') {
          return _getReleaseProduction(appId, releaseId);
        }
        if (rest.length == 4 && m == 'PUT') {
          return _setReleaseProduction(req, appId, releaseId, rest[3]);
        }
      }
      if (rest.length == 3 &&
          rest[0] == 'releases' &&
          rest[2] == 'patches' &&
          m == 'GET') {
        return _getReleasePatches(appId, _pathId(rest[1], 'release id'));
      }
      // Upstream 1.6.140 `shorebird patches rollout`.
      if (rest.length == 5 &&
          rest[0] == 'releases' &&
          rest[2] == 'patches' &&
          rest[4] == 'rollout' &&
          m == 'PUT') {
        return _setPatchRollout(
          req,
          appId,
          _pathId(rest[1], 'release id'),
          _pathId(rest[3], 'patch id'),
        );
      }
      // Upstream 1.6.140 build history: the CLI records each release and
      // patch run here.
      if (rest.length == 1 && rest[0] == 'runs') {
        if (m == 'POST') return _createBuildRun(req, appId);
        if (m == 'GET') return _getBuildRuns(req, appId);
      }
      // Upstream #4582: link a recorded release run to the release it made.
      if (rest.length == 2 && rest[0] == 'runs' && m == 'PATCH') {
        return _updateBuildRun(req, appId, _pathId(rest[1], 'build run id'));
      }
      // Upstream 1.6.123 `shorebird patches rollback` / `rollforward`.
      if (rest.length == 5 &&
          rest[0] == 'releases' &&
          rest[2] == 'patches' &&
          m == 'POST') {
        final releaseId = _pathId(rest[1], 'release id');
        final patchId = _pathId(rest[3], 'patch id');
        if (rest[4] == 'rollback') {
          return _rollbackPatch(req, appId, releaseId, patchId);
        }
        if (rest[4] == 'rollforward') {
          // Intentionally unsupported: a rolled-back patch is terminal here
          // (it is never restored, by a rollback or otherwise), and upstream's
          // rollforward reactivates a rolled-back patch. See
          // selfhost/upstream/ADOPTION-1.6.123.md §3.
          throw DomainException(
            HttpStatus.notImplemented,
            'unsupported',
            'Rollforward is not supported by this self-hosted server: a '
                'rolled-back patch is withdrawn permanently. Publish a new '
                'patch instead.',
          );
        }
      }
    }

    return _err(
      HttpStatus.notFound,
      'not_found',
      'No route $m /${loggedRequestPath(req.url)}',
    );
  }

  // ---- OAuth auth service ----

  /// GET `/login?continue=<loopback>`.
  ///
  /// Broker mode (an external IdP is configured) bounces to the IdP. Otherwise
  /// the server has no identity provider of its own, so it authenticates the
  /// operator against an API key: the browser gets a form, and only a correct
  /// key yields an auth code. The identity is then whatever that key is bound
  /// to — never anything supplied in the request.
  ///
  /// Two spellings of the same request are accepted. The older CLI sends
  /// `continue`. Upstream 1.6.138 sends a standard authorization-code request
  /// (RFC 6749 + PKCE, RFC 7636): `redirect_uri`, `state`, `code_challenge`
  /// and `code_challenge_method=S256`. `state` is echoed back on the redirect;
  /// the challenge is bound to the issued code and checked at `/token`.
  Future<Response> _login(Request req) async {
    final q = req.url.queryParameters;
    final cont = _loginContinue(q['continue'], q['redirect_uri'], q['state']);
    if (cont == null || !_safeContinue(cont)) {
      return _err(
        HttpStatus.badRequest,
        'bad_request',
        'A loopback `continue` or `redirect_uri` URL is required',
      );
    }
    final challenge = _codeChallenge(
      q['code_challenge'],
      q['code_challenge_method'],
    );
    // The `redirect_uri` spelling is the standard authorization-code request,
    // and PKCE is what binds its code to the login that asked for it, so it
    // is required there. Only the legacy `continue` spelling, which the
    // oldest CLIs send, may go without.
    if (q['continue'] == null && challenge == null) {
      throw badRequest(
        'code_challenge (PKCE, S256) is required with redirect_uri',
      );
    }

    // Broker mode: bounce to the external IdP; the real email arrives at
    // /oauth/callback, which then issues our own code back to `continue`.
    if (config.idpEnabled) {
      final state = OAuthService.randomToken('sb_state_');
      await repo.insertIdpState(
        state,
        cont,
        DateTime.now().add(const Duration(minutes: 10)),
        codeChallenge: challenge,
      );
      final authUri = Uri.parse(config.idpAuthorizeUrl).replace(
        queryParameters: {
          'response_type': 'code',
          'client_id': config.idpClientId,
          'redirect_uri': '${config.publicBaseUrl}/oauth/callback',
          'scope': config.idpScopes,
          'state': state,
        },
      );
      return Response.found(authUri.toString());
    }

    return _loginFormResponse(cont, challenge: challenge);
  }

  /// GET `/cli/login-result?status=success|failed`: where the CLI sends the
  /// browser once its loopback listener has seen the login finish. Public and
  /// static: only `status == success` is honoured, and nothing from the
  /// request is reflected into the page.
  Response _cliLoginResult(Request req) {
    final ok = req.url.queryParameters['status'] == 'success';
    final title = ok ? 'You are logged in' : 'Login did not complete';
    final detail = ok
        ? 'You are logged in. You can close this tab and return to your '
              'terminal.'
        : 'The login did not complete. Return to your terminal for the '
              'reason, then run <code>shorebird login</code> again.';
    return Response(
      HttpStatus.ok,
      body:
          '''
<!doctype html><html><head><meta charset="utf-8"><title>$title</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
 body{font:15px/1.5 system-ui,sans-serif;margin:0;display:grid;place-items:center;
      min-height:100vh;background:#f6f7f9;color:#222}
 main{background:#fff;padding:2rem;border-radius:12px;box-shadow:0 1px 4px #0002;width:min(26rem,90vw)}
 h1{font-size:1.15rem;margin:0 0 .5rem}
</style></head><body><main><h1>$title</h1><p>$detail</p></main></body></html>
''',
      headers: {
        HttpHeaders.contentTypeHeader: 'text/html; charset=utf-8',
        'cache-control': 'no-store',
      },
    );
  }

  /// POST `/login` (form-encoded `continue` + `api_key`): the self-consent
  /// flow's credential check. A valid key mints an auth code for the identity
  /// that key belongs to; anything else re-renders the form with an error.
  Future<Response> _loginSubmit(Request req) async {
    final form = Uri.splitQueryString(await _readText(req));
    final cont = form['continue'];
    final challenge = _codeChallenge(form['code_challenge'], 'S256');
    if (cont == null || !_safeContinue(cont)) {
      return _err(
        HttpStatus.badRequest,
        'bad_request',
        'A loopback `continue` URL is required',
      );
    }
    if (config.idpEnabled) {
      return _err(
        HttpStatus.badRequest,
        'bad_request',
        'An external IdP is configured; use GET /login',
      );
    }

    final email = await _identityForApiKey(form['api_key'] ?? '');
    if (email == null) {
      // Logged, not audited. `POST /login` is public, so an audit row per
      // failed attempt is an unauthenticated write into the one table with no
      // default retention — the same unbounded growth the housekeeping sweeps
      // exist to prevent. The structured log is where auth failures belong.
      obs.info('login denied', {'reason': 'invalid api key'});
      return _loginFormResponse(
        cont,
        challenge: challenge,
        error: 'That API key was not accepted.',
      );
    }

    final code = OAuthService.randomToken('sb_code_');
    await repo.insertAuthCode(
      code,
      email,
      DateTime.now().add(const Duration(minutes: 5)),
      codeChallenge: challenge,
    );
    await repo.audit('login.consent', actor: email, requestId: _rid(req));
    final sep = cont.contains('?') ? '&' : '?';
    return Response.found('$cont${sep}code=$code');
  }

  /// Resolves an API key to the email it authenticates as, or null if the key
  /// is unknown. The bootstrap key maps to the configured [Config.loginEmail].
  Future<String?> _identityForApiKey(String key) async {
    if (key.isEmpty) return null;
    if (config.bootstrapApiKey.isNotEmpty && key == config.bootstrapApiKey) {
      return config.loginEmail;
    }
    final userId = await repo.userIdForApiKey(key);
    if (userId == null) return null;
    return (await repo.userById(userId))?.email;
  }

  /// The CLI always passes a loopback `continue`; refusing anything else stops
  /// the login redirect being used to bounce a fresh auth code off-host.
  static bool _safeContinue(String cont) {
    // Header-safe characters first. `cont` is echoed into a `Location:` header,
    // and `Uri.tryParse` happily keeps a CR/LF — or any non-ASCII byte —
    // inside the path. dart:io then rejects the header value *while writing
    // the response*, so the request never completes and its socket stays open.
    // Both `/login` and `/oauth/callback` are public, so that is an
    // unauthenticated way to pin connections until the process runs out of
    // file descriptors. This mirrors dart:io's own validator: printable ASCII
    // only, which is all a percent-encoded loopback URL ever needs.
    if (cont.length > 2048) return false;
    if (cont.codeUnits.any((c) => c < 0x20 || c >= 0x7f)) return false;
    final uri = Uri.tryParse(cont);
    if (uri == null || !uri.hasScheme || !uri.isScheme('http')) return false;
    return uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1';
  }

  /// The loopback URL to send the browser back to: `continue` as the older CLI
  /// sends it, else `redirect_uri` with the caller's `state` appended, so the
  /// existing redirect code (which appends `code=`) echoes it unchanged.
  static String? _loginContinue(
    String? cont,
    String? redirectUri,
    String? state,
  ) {
    if (cont != null) return cont;
    if (redirectUri == null) return null;
    if (state == null || state.isEmpty) return redirectUri;
    if (state.length > 512) return null;
    final sep = redirectUri.contains('?') ? '&' : '?';
    return '$redirectUri${sep}state=${Uri.encodeQueryComponent(state)}';
  }

  static final _challengeShape = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Validates a PKCE `code_challenge`. Absent is fine (an older CLI): that
  /// login's code redeems without a verifier. Present means S256 only: `plain`
  /// protects nothing, since the challenge IS the verifier.
  static String? _codeChallenge(String? challenge, String? method) {
    if (challenge == null || challenge.isEmpty) return null;
    if (method != 'S256') {
      throw badRequest('code_challenge_method must be S256');
    }
    if (!_challengeShape.hasMatch(challenge)) {
      throw badRequest('code_challenge is not a base64url SHA-256 digest');
    }
    return challenge;
  }

  /// RFC 7636 section 4.6: BASE64URL(SHA256(verifier)) without padding must
  /// equal the challenge. Constant-time compare.
  static bool pkceVerifierMatches(String verifier, String challenge) {
    if (verifier.length < 43 || verifier.length > 128) return false;
    final actual = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    return UrlSigner.constTimeEq(actual, challenge);
  }

  Response _loginFormResponse(
    String cont, {
    String? challenge,
    String? error,
  }) => Response(
    error == null ? HttpStatus.ok : HttpStatus.unauthorized,
    body: _loginHtml(cont, error, challenge),
    headers: {HttpHeaders.contentTypeHeader: 'text/html; charset=utf-8'},
  );

  static String _loginHtml(String cont, String? error, String? challenge) {
    String esc(String s) => const HtmlEscape().convert(s);
    return '''
<!doctype html><html><head><meta charset="utf-8"><title>Sign in</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
 body{font:15px/1.5 system-ui,sans-serif;margin:0;display:grid;place-items:center;
      min-height:100vh;background:#f6f7f9;color:#222}
 form{background:#fff;padding:2rem;border-radius:12px;box-shadow:0 1px 4px #0002;width:min(26rem,90vw)}
 h1{font-size:1.15rem;margin:0 0 .25rem} p{margin:.25rem 0 1rem;color:#666;font-size:.9rem}
 input{width:100%;padding:.6rem;font:inherit;border:1px solid #ccc;border-radius:6px;box-sizing:border-box}
 button{margin-top:1rem;width:100%;padding:.6rem;font:inherit;border:0;border-radius:6px;
        background:#2f6feb;color:#fff;cursor:pointer}
 .err{background:#fdecec;color:#a11;padding:.5rem .75rem;border-radius:6px;font-size:.9rem;margin-bottom:1rem}
</style></head><body>
<!-- Empty action posts back to this exact URL, so the form survives being
     served under a reverse-proxy path prefix. -->
<form method="post" action="">
 <h1>Sign in to code_push_server</h1>
 <p>Paste an API key. <code>setup.sh</code> printed one; more can be issued with
    <code>POST /admin/users</code>.</p>
 ${error == null ? '' : '<div class="err">${esc(error)}</div>'}
 <input type="hidden" name="continue" value="${esc(cont)}">
 ${challenge == null ? '' : '<input type="hidden" name="code_challenge" value="${esc(challenge)}">'}
 <input type="password" name="api_key" placeholder="sb_api_…" autofocus
        autocomplete="off" spellcheck="false">
 <button type="submit">Sign in</button>
</form></body></html>
''';
  }

  /// External-IdP redirect target: exchange the IdP code for the user's email,
  /// then hand our own code back to the CLI's loopback (`continue`).
  Future<Response> _oauthCallback(Request req) async {
    final q = req.url.queryParameters;
    // Single-use and persisted, so the state survives a restart and is valid
    // on whichever replica the IdP redirects the browser back to.
    final pending = await repo.consumeIdpStateGrant(q['state'] ?? '');
    if (pending == null) {
      return _err(
        HttpStatus.badRequest,
        'bad_request',
        'Invalid or expired state',
      );
    }
    final cont = pending.continueUrl;
    // `_safeContinue` allows a loopback URL that already carries a query
    // string, so the separator has to be computed — and the IdP's `error` is
    // its text, not ours, so it has to be encoded before being pasted in.
    String back(String param, String value) {
      final sep = cont.contains('?') ? '&' : '?';
      return '$cont$sep$param=${Uri.encodeQueryComponent(value)}';
    }

    final idpError = q['error'];
    if (idpError != null) return Response.found(back('error', idpError));
    final idpCode = q['code'];
    if (idpCode == null) return Response.found(back('error', 'missing_code'));

    final tokenResp = await _idpTokenExchange(idpCode);
    final result = OAuthService.emailFromIdToken(
      tokenResp,
      clientId: config.idpClientId,
      issuer: config.idpIssuer,
      allowUnverifiedEmail: config.idpAllowUnverifiedEmail,
    );
    final email = result.email;
    if (email == null) {
      // The reason is a fixed code, never token contents.
      logInfo('WARNING: IdP login rejected', {'reason': result.reason});
      return Response.found(
        back(
          'error',
          result.reason == 'email_missing' ? 'no_email' : 'invalid_id_token',
        ),
      );
    }

    final code = OAuthService.randomToken('sb_code_');
    await repo.insertAuthCode(
      code,
      email,
      DateTime.now().add(const Duration(minutes: 5)),
      codeChallenge: pending.codeChallenge,
    );
    return Response.found(back('code', code));
  }

  /// POSTs the authorization code to the IdP token endpoint (form-encoded).
  Future<Map<String, dynamic>> _idpTokenExchange(String code) async {
    final body =
        {
              'grant_type': 'authorization_code',
              'code': code,
              'redirect_uri': '${config.publicBaseUrl}/oauth/callback',
              'client_id': config.idpClientId,
              'client_secret': config.idpClientSecret,
            }.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            )
            .join('&');
    final client = HttpClient();
    try {
      final r = await client.postUrl(Uri.parse(config.idpTokenUrl));
      r.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/x-www-form-urlencoded',
      );
      r.headers.set(HttpHeaders.acceptHeader, 'application/json');
      r.write(body);
      final resp = await r.close();
      final text = await resp.transform(utf8.decoder).join();
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  /// POST /token (form-encoded): authorization_code or refresh_token grant.
  /// Codes and refresh tokens are single-use and persisted in Postgres, so
  /// sessions survive restarts and a code/refresh cannot be replayed.
  Future<Response> _token(Request req) async {
    final form = Uri.splitQueryString(await _readText(req));
    final grant = form['grant_type'];
    String? email;
    if (grant == 'authorization_code') {
      // Consumed first, so a failed verifier burns the code: a guess cannot be
      // retried against the same code.
      final redeemed = await repo.consumeAuthCodeGrant(form['code'] ?? '');
      final challenge = redeemed?.codeChallenge;
      if (redeemed != null &&
          challenge != null &&
          !pkceVerifierMatches(form['code_verifier'] ?? '', challenge)) {
        return _err(
          HttpStatus.badRequest,
          'invalid_grant',
          'PKCE verification failed',
        );
      }
      email = redeemed?.email;
    } else if (grant == 'refresh_token') {
      email = await repo.consumeRefreshToken(form['refresh_token'] ?? '');
    } else {
      return _err(
        HttpStatus.badRequest,
        'unsupported_grant_type',
        'grant_type',
      );
    }
    if (email == null) {
      return _err(
        HttpStatus.badRequest,
        'invalid_grant',
        'Invalid code/refresh token',
      );
    }
    final refresh = OAuthService.randomToken('sb_rt_');
    await repo.insertRefreshToken(refresh, email);
    return _json({
      'access_token': oauth.mintAccessToken(email),
      'refresh_token': refresh,
      'token_type': 'Bearer',
      'expires_in': 900,
    });
  }

  /// POST /revoke (RFC 7009, form `token`): upstream 1.6.138's `shorebird
  /// logout`. Answers 200 whether or not the token was live, as the RFC says,
  /// so it cannot be used to probe for valid tokens.
  Future<Response> _revoke(Request req) async {
    final form = Uri.splitQueryString(await _readText(req));
    final token = form['token'];
    if (token != null && token.isNotEmpty) await repo.revokeRefreshToken(token);
    return Response.ok(
      '{}',
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
    );
  }

  /// POST /api/logout: bearer is the refresh token; revoke and 200.
  Future<Response> _logout(Request req) async {
    final auth = req.headers['authorization'];
    if (auth != null && auth.startsWith('Bearer ')) {
      await repo.revokeRefreshToken(auth.substring('Bearer '.length));
    }
    return Response.ok(
      '{}',
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
    );
  }

  Future<Response> _acceptInvitation(Request req, String token) async {
    final inv = await repo.invitation(token);
    if (inv == null) throw notFound('Unknown invitation');
    if (inv['accepted_at'] != null) {
      throw conflict('Invitation already accepted');
    }
    // `expired` is computed in SQL by `repo.invitation` — see the note there.
    // WAS: `exp is DateTime && …`, which on the SQLite backend (the default)
    // tested a String and so never fired: invitations never expired, and a
    // leaked accept link kept granting its role — up to `owner` — forever.
    if (asDbBool(inv['expired'])) {
      throw conflict('Invitation expired');
    }
    final user = await repo.userById(_uid(req));
    if (user == null) throw notFound('No user');
    if (user.email.toLowerCase() != (inv['email'] as String).toLowerCase()) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'Invitation is for a different email',
      );
    }
    // Noted before the write: the role being granted, and to whom, is the
    // interesting part whether or not the grant lands.
    _audit(req)?.note(
      orgId: inv['org_id'] as int,
      detail: {
        'role_after': inv['role'],
        'user_id': user.id,
        'email': user.email,
      },
    );
    await repo.acceptInvitation(
      token,
      user.id,
      inv['org_id'] as int,
      inv['role'] as String,
    );
    return _json({'joined_org': inv['org_id'], 'role': inv['role']});
  }

  /// Serves one analytics metric, or null when [name] is not one.
  ///
  /// With [cli] (the routes `shorebird metrics` calls) the window of the
  /// windowed metrics is `start`/`end`, read as UTC when they carry no offset:
  /// `end` defaults to now and `start` to 28 days before `end`, the span the
  /// CLI documents. The window must be positive and at most
  /// [_maxMetricsDays] long, else 400; `window_days` is validated the same
  /// way. The previous comparison window has the same length, just before.
  /// Without [cli] (the console) `window_days` defaults to 30, `start`/`end`
  /// are read only by patch-adoption, and nothing is validated.
  /// [releaseVersion] scopes patch installs / downloads to one release.
  Future<Response?> _analyticsRoute(
    String appId,
    String name,
    Map<String, String> q, {
    String? releaseVersion,
    bool cli = false,
  }) async {
    final gran = q['granularity'];
    int days(String param, int fallback) => cli
        ? _daysParam(q, param, fallback)
        : int.tryParse(q[param] ?? '') ?? fallback;

    DateTime? start;
    DateTime? end;
    final windowed = const {
      'patch-adoption',
      'unique-users',
      'patch-installs',
      'patch-downloads',
    }.contains(name);
    if (cli && windowed) {
      final windowDays = days('window_days', 28);
      end = _dateParam(q, 'end', utc: true) ?? DateTime.now().toUtc();
      start =
          _dateParam(q, 'start', utc: true) ??
          end.subtract(Duration(days: windowDays));
      if (!end.isAfter(start)) {
        throw badRequest('Invalid window: end must be after start');
      }
      if (end.difference(start) > const Duration(days: _maxMetricsDays)) {
        throw badRequest(
          'Invalid window: at most $_maxMetricsDays days between start and end',
        );
      }
    } else if (name == 'patch-adoption') {
      start = _dateParam(q, 'start');
      end = _dateParam(q, 'end');
    }
    switch (name) {
      case 'patch-adoption':
        return _json(
          await _analytics.patchAdoption(
            appId,
            releaseVersion: q['release_version'],
            granularity: gran,
            start: start,
            end: end,
          ),
        );
      case 'unique-users':
        return _json(
          await _analytics.uniqueUsers(
            appId,
            windowDays: days('window_days', 30),
            granularity: gran,
            groupBy: q['group_by'],
            start: start,
            end: end,
          ),
        );
      case 'version-distribution':
        return _json(
          await _analytics.versionDistribution(
            appId,
            activeWindowDays: days('active_window_days', 30),
          ),
        );
      case 'activity-heatmap':
        return _json(
          await _analytics.activityHeatmap(
            appId,
            lookbackDays: days('lookback_days', 28),
          ),
        );
      case 'active-hours':
        return _json(
          await _analytics.activeHours(
            appId,
            lookbackDays: days('lookback_days', 28),
          ),
        );
      case 'new-devices':
        return _json(
          await _analytics.newDevices(
            appId,
            windowDays: days('window_days', 30),
          ),
        );
      case 'patch-installs':
      case 'patch-downloads':
        return _json(
          await _analytics.patchMetric(
            appId,
            metric: name == 'patch-downloads' ? 'downloads' : 'installs',
            windowDays: days('window_days', 30),
            granularity: gran,
            groupBy: q['group_by'],
            releaseVersion: releaseVersion ?? q['release_version'],
            patchNumber: int.tryParse(q['patch_number'] ?? ''),
            start: start,
            end: end,
          ),
        );
    }
    return null;
  }

  /// `GET /api/v1/plan`. A self-hosted server has no billing and no plan
  /// limits, so every caller reports the level `self_hosted`, which
  /// `shorebird whoami` prints as the plan.
  Response _plan() => _json({'level': 'self_hosted'});

  Future<Response> _usersMe(Request req) async {
    final user = await repo.userById(_uid(req));
    if (user == null) return _err(HttpStatus.notFound, 'not_found', 'No user');
    return _json(_privateUser(user));
  }

  Future<Response> _createUser(Request req) async {
    // The CLI posts {name}; identity (email) comes from the authed JWT/user.
    final body = await _jsonBody(req);
    final current = await repo.userById(_uid(req));
    final user = await repo.upsertUser(
      current?.email ?? config.loginEmail,
      _optStringField(body, 'name'),
    );
    // `upsertUser` provisions a personal org with an owner membership the
    // first time it sees an address, so this is an identity mutation even
    // though the CLI treats it as a no-op registration call.
    _audit(req)?.note(
      target: user.email,
      detail: {
        'display_name_set': _optStringField(body, 'name') != null,
        'account_existed': current != null,
      },
    );
    return _json(_privateUser(user));
  }

  Map<String, Object?> _privateUser(UserRow u) => {
    'id': u.id,
    'email': u.email,
    'display_name': u.displayName,
    'has_active_subscription': true,
    'jwt_issuer': config.jwtIssuer,
    'stripe_customer_id': null,
    'patch_overage_limit': null,
  };

  // ---- CLI contract ----

  Future<Response> _organizations(Request req) async {
    final ms = await repo.memberships(_uid(req));
    return _json({
      'organizations': [
        for (final m in ms)
          {
            'organization': {
              'id': m.orgId,
              'name': m.orgName,
              'organization_type': m.orgType,
              'created_at': m.createdAt,
              'updated_at': m.updatedAt,
            },
            'role': m.role,
          },
      ],
    });
  }

  Future<Response> _createApp(Request req) async {
    final body = await _jsonBody(req);
    final orgId = _optIntField(body, 'organization_id') ?? _rootOrgId;
    if (!await repo.userInOrg(_uid(req), orgId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'Not a member of org $orgId',
      );
    }
    final app = await repo.createApp(
      _optStringField(body, 'display_name') ?? 'app',
      orgId,
    );
    _audit(req)?.note(appId: app.appId, detail: {'org_id': orgId});
    return _json({'id': app.appId, 'display_name': app.displayName});
  }

  /// Banks the subject and the role a grant REQUESTED, before authorization
  /// decides whether it happens.
  ///
  /// These values come from the query string, which is already parsed — so
  /// unlike a request body there is nothing to buffer and no cost to reading
  /// them early. Recording them before the gate is what makes a refusal
  /// actionable: "an outsider tried to grant themselves `owner` on this app"
  /// is the event worth seeing, and a bare 403 with no subject is not.
  ///
  /// `role_after` holds the RAW requested value here; a later note replaces it
  /// with the validated role on the paths that get that far, so the key means
  /// the same thing on every row: the role the request asked to end at.
  void _noteRequestedGrant(Request req, String? email) {
    final role = req.url.queryParameters['role'];
    _audit(
      req,
    )?.note(target: email, detail: {if (role != null) 'role_after': role});
  }

  /// Authorizes the caller for [appId] via org membership or collaboration.
  /// Enforces an org's email-domain allowlist before [email] is granted access
  /// to it (or to one of its apps).
  ///
  /// A no-op for orgs with no policy, which is the default. Existing members are
  /// never re-checked: setting a policy governs who can be added from then on,
  /// it does not evict anyone — evicting silently on the next request would be a
  /// far worse failure than refusing the add.
  Future<void> _requireEmailAllowedInOrg(int orgId, String email) async {
    final domains = await repo.orgAllowedDomains(orgId);
    if (emailAllowedByDomains(email, domains)) return;
    // Names the policy: the caller is an org admin who can change it, and
    // "forbidden" with no reason is the kind of thing that turns into a support
    // ticket.
    throw DomainException(
      HttpStatus.forbidden,
      'forbidden',
      'Organization $orgId only admits addresses at ${domains.join(', ')}',
    );
  }

  Future<void> _authorizeApp(Request req, String appId) async {
    if (!await repo.userCanAccessApp(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'No access to app $appId',
      );
    }
  }

  /// Authorizes the caller to administer [appId]: an owner/admin of the owning
  /// org, or an owner/admin collaborator. The app-scope half of the rule in
  /// selfhost/upstream/ADOPTION-1.6.123.md §5 — anything that changes an app's
  /// identity, structure or ownership needs admin at every scope it changes.
  /// [what] names the action in the refusal.
  Future<void> _authorizeAppAdmin(
    Request req,
    String appId, {
    String what = 'Managing collaborators',
  }) async {
    if (!await repo.userIsAppAdmin(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        '$what on $appId requires an admin role',
      );
    }
  }

  /// The roles a membership or collaboration may hold. Anything outside this
  /// set is a 400 rather than a stored string nobody interprets: authorization
  /// matches on exact values (`userIsOrgAdmin`, `userIsAppAdmin`), so a typo
  /// like `Admin` reads as "no privileges at all" wherever it lands.
  static const Set<String> _roles = {'owner', 'admin', 'developer'};

  /// The subset of [_roles] that confers administrative rights.
  static const Set<String> _adminRoles = {'owner', 'admin'};

  /// Validates a `role` query parameter. [orDefault] is the value to use when
  /// the parameter is absent — supplied only where "unspecified" has an
  /// obvious meaning (creating an invitation or a collaborator). On an update
  /// there is no such default: a mistyped parameter name would otherwise read
  /// as a silent demotion rather than an error.
  static String _validRole(String? role, {String? orDefault}) {
    final r = role ?? orDefault;
    if (r == null) throw badRequest('role required');
    if (!_roles.contains(r)) {
      throw badRequest('role must be one of ${_roles.join(', ')}');
    }
    return r;
  }

  /// The org `Repository._seed` creates, which the bootstrap API key's user is
  /// an owner of. Membership in it is what distinguishes an operator of this
  /// server from an ordinary tenant, who gets a personal org of their own.
  static const int _rootOrgId = 1;

  /// Authorizes the caller as an operator of this deployment: an owner/admin
  /// of the root org. This is the identity `setup.sh`'s bootstrap key maps to.
  Future<void> _authorizeServerAdmin(
    Request req, {
    String target = 'users',
    String what = 'Issuing API keys',
  }) async {
    if (!await repo.userIsOrgAdmin(_uid(req), _rootOrgId)) {
      // Kept as a DETAIL row even though every mutating admin route now
      // writes a typed refused event of its own. It is not redundant: this
      // also fires for denied READS of the operator surface — `GET
      // /admin/audit` above all — and a read writes no mutation event by
      // design. Someone probing the audit log itself would otherwise leave no
      // trace at all.
      await _auditDetail(req, 'admin.denied', target: target);
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        '$what requires an owner/admin of the root organization',
      );
    }
  }

  // ---- ownership resolution --------------------------------------------
  //
  // `_authorizeApp` only proves the caller may act on the app named in the
  // PATH. Every id taken from a body or a deeper path segment must then be
  // confirmed to belong to that same app, or a caller could operate on another
  // tenant's release/patch/channel by pairing their own app id with a foreign
  // numeric id. These resolvers are the only sanctioned way to load one.
  // They 404 rather than 403 on mismatch so they don't confirm the id exists.

  Future<ReleaseRow> _ownedRelease(String appId, int releaseId) async {
    final release = await repo.release(releaseId);
    if (release == null || release.appId != appId) {
      throw notFound('No release $releaseId on app $appId');
    }
    return release;
  }

  Future<PatchRow> _ownedPatch(String appId, int patchId) async {
    final patch = await repo.patch(patchId);
    if (patch == null || patch.appId != appId) {
      throw notFound('No patch $patchId on app $appId');
    }
    return patch;
  }

  Future<ChannelRow> _ownedChannel(String appId, int channelId) async {
    final channel = await repo.channelById(channelId);
    if (channel == null || channel.appId != appId) {
      throw notFound('No channel $channelId on app $appId');
    }
    return channel;
  }

  /// Upstream `GET /apps/{app}`: one `AppMetadata`. Cheaper and narrower than
  /// the list, and what `shorebird release`/`patch` call before building.
  /// `patch_signing_required` is an enterprise policy that has no counterpart
  /// here, so it is omitted (null to the client, meaning "not required").
  Future<Response> _getApp(String appId) async {
    final orgId = await repo.appOrgId(appId);
    final app = orgId == null
        ? null
        : (await repo.apps(
            orgIds: [orgId],
          )).where((a) => a.appId == appId).firstOrNull;
    if (app == null) throw notFound('App not found');
    return _json(await _appMetadata(app));
  }

  Future<Map<String, Object?>> _appMetadata(AppRow a) async {
    final rels = await repo.releases(a.appId);
    final platforms = <String>{};
    for (final r in rels) {
      platforms.addAll(r.platformStatuses.keys);
    }
    return {
      'app_id': a.appId,
      'organization_id': a.orgId,
      'display_name': a.displayName,
      'latest_release_version': rels.isEmpty ? null : rels.last.version,
      'latest_patch_number': await repo.latestPatchNumberForApp(a.appId),
      'created_at': a.createdAt,
      'updated_at': a.updatedAt,
      // Tells the CLI this server takes debug-symbols uploads. A server without
      // the routes omits it, and the CLI then skips the upload.
      'crash_reporting_enabled': true,
      if (a.archivedAt != null) 'archived_at': a.archivedAt,
      if (platforms.isNotEmpty) 'platforms': platforms.toList(),
    };
  }

  /// Upstream `GET /apps/{app}/signing-key`: the managed public key a new build
  /// embeds. The key belongs to the app's organization and is created on first
  /// fetch. Only the public half is ever returned.
  Future<Response> _getSigningKey(String appId) async {
    final orgId = await repo.appOrgId(appId);
    if (orgId == null) throw notFound('App not found');
    var key = await repo.signingKeyForOrg(orgId);
    if (key == null) {
      final fresh = _requirePatchSigner.generate();
      key = await repo.insertSigningKeyIfAbsent(
        orgId,
        fresh.publicKeyPem,
        fresh.privateKeyEncrypted,
      );
    }
    return _json({
      'signing_key': {'id': key.id, 'public_key_pem': key.publicKeyPem},
    });
  }

  Future<Response> _getApps(Request req) async {
    final orgIds = (await repo.memberships(
      _uid(req),
    )).map((m) => m.orgId).toList();
    // The upstream CLI sends `includeArchived=true`; `include_archived` is the
    // spelling this server's own docs and scripts use. Either one asks.
    final q = req.url.queryParameters;
    final includeArchived =
        q['includeArchived'] == 'true' || q['include_archived'] == 'true';
    final apps = await repo.apps(
      orgIds: orgIds,
      includeArchived: includeArchived,
    );
    final out = <Map<String, Object?>>[
      for (final a in apps) await _appMetadata(a),
    ];
    return _json({'apps': out});
  }

  Future<Response> _createRelease(Request req, String appId) async {
    await _requireNotArchived(appId);
    final body = await _jsonBody(req);
    final r = await repo.createRelease(
      appId: appId,
      version: _stringField(body, 'version'),
      flutterRevision: _optStringField(body, 'flutter_revision'),
      flutterVersion: _optStringField(body, 'flutter_version'),
      displayName: _optStringField(body, 'display_name'),
      notes: _optNotesField(body),
    );
    _audit(req)?.note(releaseId: r.id, detail: {'version': r.version});
    return _json({'release': await _releaseJson(r)});
  }

  Future<Response> _getReleases(String appId) async {
    final rels = await repo.releases(appId);
    return _json({
      'releases': [for (final r in rels) await _releaseJson(r)],
    });
  }

  Future<Response> _updateRelease(
    Request req,
    String appId,
    int releaseId,
  ) async {
    final body = await _jsonBody(req);
    // Recorded before the gates below, so a release activation REFUSED for
    // unverified or missing artifacts still says which platform and status
    // were asked for. A refusal with no subject is the shape of audit event
    // nobody can act on.
    _audit(req)?.note(
      detail: {
        if (_optStringField(body, 'status') != null)
          'status': _optStringField(body, 'status'),
        if (_optStringField(body, 'platform') != null)
          'platform': _optStringField(body, 'platform'),
        if (body['notes'] != null) 'notes': 'set',
      },
    );
    final release = await _ownedRelease(appId, releaseId);
    // Upstream's `UpdateReleaseRequest` documents `notes: null` as "leave
    // unchanged" — and it serializes the key on every request, including the
    // status updates the CLI sends mid-release — so only an explicitly present,
    // non-null value writes. An empty string is the clear signal.
    //
    // Validated here but written after the status handling below, so an
    // over-long value is a 400 before anything is touched and a status conflict
    // doesn't leave the notes changed by a request that failed.
    final writesNotes = body['notes'] != null;
    final notes = writesNotes ? _optNotesField(body) : null;
    // Build provenance: the CLI attaches this to every release status update.
    //
    // Written *before* the status handling below, unlike notes. The status gate
    // can fail closed with a 409 (activating before every artifact verified),
    // and that is exactly the case where knowing what built this release is
    // most useful — discarding the diagnostics attached to a failed deploy is
    // backwards. Metadata is also not a field anyone reads as state, so there's
    // no partial-update surprise in recording it.
    final metadata = _optMetadataField(body);
    if (metadata != null) await repo.setReleaseMetadata(releaseId, metadata);
    final status = _optStringField(body, 'status');
    final platform = _optStringField(body, 'platform');
    if (status != null && platform != null) {
      await repo.setReleasePlatformStatus(releaseId, platform, status);
      if (status == 'active') {
        // Scope the "all verified" gate to the platform being activated, so a
        // multi-platform release (or add-to-app sharing a platform) isn't gated
        // on other platforms' artifacts at the same version.
        final live = (await repo.releaseArtifacts(
          releaseId,
          platform: platform,
        )).where((a) => a.status != ArtifactStatus.failed).toList();
        final allVerified =
            live.isNotEmpty &&
            live.every((a) => a.status == ArtifactStatus.verified);
        if (!allVerified) {
          throw conflict(
            'Release $releaseId ($platform) has unverified artifacts',
          );
        }
        // `allVerified` only asserts that whatever is *present* is verified — not
        // that the platform's expected set is complete. An interrupted upload can
        // leave iOS holding a lone verified `xcarchive`, which sails through this
        // gate and publishes a release no patch can ever be built against (the
        // linker needs `runner` + `ios_supplement`). The failure then surfaces at
        // patch time, far from the cause.
        //
        // Unknown platforms are deliberately unchecked: gating a target this
        // server hasn't learned the artifact set for would break it outright,
        // which is worse than the hole being closed late.
        final present = live.map((a) => a.arch).toSet();
        final missing = _requiredArchs[platform]?.difference(present);
        if (missing != null && missing.isNotEmpty) {
          throw conflict(
            'Release $releaseId ($platform) is missing artifacts: '
            '${(missing.toList()..sort()).join(', ')}',
          );
        }
        // "At least one of" — the ABI set varies with --target-platform, so the
        // check is that *some* code shipped, not which.
        final anyOf = _requiredAnyArchs[platform];
        if (anyOf != null && anyOf.intersection(present).isEmpty) {
          throw conflict(
            'Release $releaseId ($platform) has no code artifact: expected at '
            'least one of ${(anyOf.toList()..sort()).join(', ')}',
          );
        }
        if (release.lifecycle != ReleaseLifecycle.ready) {
          await repo.setReleaseLifecycle(releaseId, ReleaseLifecycle.ready);
          await _auditDetail(req, 'release.ready', target: '$releaseId');
        }
      }
    }
    if (writesNotes) {
      await repo.setReleaseNotes(releaseId, notes);
      await _auditDetail(req, 'release.notes', target: '$releaseId');
    }
    return Response(HttpStatus.noContent);
  }

  Future<Response> _createPatch(Request req, String appId) async {
    await _requireNotArchived(appId);
    final body = await _jsonBody(req);
    final releaseId = _intField(body, 'release_id');
    // Attributed to the release BEFORE the ownership check, so a refused
    // attempt is still findable by "what happened to release N" — which is
    // the whole question this audit trail exists to answer.
    _audit(req)?.note(releaseId: releaseId);
    final release = await _ownedRelease(appId, releaseId);
    // The platforms whose asset plan is non-empty (a fork field): declared with
    // the patch so it cannot be promoted before its assets commit.
    final rawPlans = body['asset_platforms'];
    final assetPlans = <String>{};
    if (rawPlans != null) {
      if (rawPlans is! List) throw badRequest('asset_platforms must be a list');
      for (final p in rawPlans) {
        if (p is! String || !assetPlatforms.contains(p)) {
          throw badRequest(
            'asset_platforms must name platforms: '
            '${assetPlatforms.join(', ')}',
          );
        }
        assetPlans.add(p);
      }
    }
    if (assetPlans.isNotEmpty) {
      _requireAssetSupport(release, 'patch_asset_uploads');
      final onRelease = release.platformStatuses.keys.toSet();
      final stray = assetPlans.difference(onRelease);
      if (stray.isNotEmpty) {
        throw badRequest(
          'asset_platforms names platforms the release has no build for: '
          '${stray.join(', ')}',
        );
      }
    }
    // `notes` is optional and the pinned CLI never sends it; accepted here so a
    // script or the console can annotate a patch at creation time instead of
    // needing a follow-up PATCH.
    final p = await repo.createPatch(
      appId,
      releaseId,
      notes: _optNotesField(body),
      metadata: _optMetadataField(body),
      assetPlatforms: assetPlans,
    );
    _audit(req)?.note(patchId: p.id, patchNumber: p.number);
    return _json({
      'id': p.id,
      'number': p.number,
      'notes': p.notes,
      'supports_assets': config.supportsAssets(release.flutterRevision),
    });
  }

  /// The platforms a request body's `platforms` names, checked against what
  /// [patch] carries; null when it names none (every platform of the patch).
  /// A platform the patch has no artifacts for is a 400: there is nothing of
  /// the patch to act on for it.
  Future<Set<String>?> _requestedPlatforms(
    PatchRow patch,
    Map<String, dynamic> body,
  ) async {
    final v = body['platforms'];
    if (v == null) return null;
    if (v is! List || v.any((e) => e is! String)) {
      throw badRequest('platforms must be a list of platform names');
    }
    if (v.isEmpty) return null;
    final named = {for (final e in v) e as String};
    for (final n in named) {
      if (!_runPlatforms.contains(n)) {
        throw badRequest(
          'platforms: unknown platform "$n"; use '
          '${_runPlatforms.join(', ')}',
        );
      }
    }
    final carried = await repo.patchPlatforms(patch.id);
    final missing = named.difference(carried);
    if (missing.isNotEmpty) {
      throw badRequest(
        'Patch ${patch.number} has no ${missing.join(' or ')} artifacts, so '
        'it cannot be changed for ${missing.length == 1 ? 'that platform' : 'those platforms'}. '
        'It carries ${(carried.toList()..sort()).join(', ')}.',
      );
    }
    return named;
  }

  /// `PATCH /api/v1/apps/{appId}/patches/{patchId}` with `{"notes": "..."}`.
  ///
  /// Same null-means-unchanged / empty-means-clear semantics as the release
  /// endpoint. Returns the patch so a caller can confirm what was stored.
  /// Upstream's release-scoped rollback. It names no channel, so it rolls the
  /// patch back everywhere ([Repository.rollbackAndRestore], one transaction):
  /// on each channel where it is active it is withdrawn and the prior patch is
  /// restored, and on any other channel where it was withdrawn (superseded, or
  /// withdrawn without a rollback) it is marked rolled back so devices there
  /// are told to revert and it can never be restored.
  ///
  /// Restoring puts the newest earlier patch of the release that a promote
  /// superseded back on the channel, as upstream does: the devices that dropped
  /// it when the rolled-back patch booted download it again. Rolling back a
  /// patch that is active nowhere therefore changes what devices run on no
  /// channel.
  ///
  /// 200 when anything changed; 304 when the patch is already rolled back
  /// everywhere, which upstream's CLI reads as "nothing to do". A patch that
  /// was never promoted is a 409.
  ///
  /// `platforms` (optional) limits the rollback to those platforms of a patch
  /// that carries several: the others stay live. Omitted, it is every platform
  /// the patch carries. Naming one the patch has no artifacts for is a 400.
  Future<Response> _rollbackPatch(
    Request req,
    String appId,
    int releaseId,
    int patchId,
  ) async {
    final patch = await _ownedPatch(appId, patchId);
    if (patch.releaseId != releaseId) {
      throw notFound('No patch $patchId on release $releaseId');
    }
    _audit(req)?.note(releaseId: releaseId, patchNumber: patch.number);
    final requested = await _requestedPlatforms(patch, await _jsonBody(req));
    final outcome = await repo.rollbackAndRestore(
      patchId,
      platforms: requested,
    );
    if (!outcome.changed) {
      final done = await repo.rolledBackPlatforms(patchId);
      if (await repo.patchRolledBack(patchId) &&
          done.containsAll(requested ?? await repo.patchPlatforms(patchId))) {
        _audit(req)?.note(detail: {'rollback': true, 'changed': false});
        return Response.notModified();
      }
      throw conflict(
        'Patch $patchId was never promoted to a channel, so there is '
        'nothing to roll back',
      );
    }
    final channelNames = <String>[];
    for (final id in [
      ...outcome.activeChannelIds,
      ...outcome.markedChannelIds,
    ]) {
      final name = await _channelName(id);
      if (name != null && !channelNames.contains(name)) channelNames.add(name);
    }
    final restored = await _reportRestored(req, patch, outcome.restored);
    _audit(req)?.note(
      track: channelNames.length == 1 ? channelNames.single : null,
      detail: {
        'rollback': true,
        'changed': true,
        'was_active': outcome.activeChannelIds.isNotEmpty,
        if (requested != null) 'platforms': (requested.toList()..sort()),
        'channels': channelNames,
        if (restored.isNotEmpty) 'restored': restored,
      },
    );
    return _json({
      'withdrawn': true,
      'patch_id': patchId,
      'rolled_back': true,
      'rolled_back_platforms': (await repo.rolledBackPlatforms(
        patchId,
      )).toList()..sort(),
      'channels': channelNames,
      'restored': restored,
    });
  }

  /// A channel's name, including a soft-deleted one; null if it is gone.
  Future<String?> _channelName(int channelId) async =>
      (await repo.channelById(channelId, includeDeleted: true))?.name;

  /// Writes one `patch.restore` audit detail row per restored patch (after the
  /// restore committed; like every detail row, a failed write is logged and
  /// does not fail the request) and returns the response shape
  /// `{patch_id, number, channel, rollout}` for each.
  Future<List<Map<String, Object?>>> _reportRestored(
    Request req,
    PatchRow patch,
    List<RestoredPatch> restored,
  ) async {
    final out = <Map<String, Object?>>[];
    for (final r in restored) {
      final channel = await _channelName(r.channelId) ?? '${r.channelId}';
      out.add({
        'patch_id': r.patchId,
        'number': r.number,
        'channel': channel,
        'rollout': percentageOf(r.rolloutBps),
      });
      await _auditDetail(
        req,
        'patch.restore',
        target: '${r.patchId}',
        patchId: r.patchId,
        detail:
            'patch ${r.number} active again on $channel '
            '(rollout ${percentageOf(r.rolloutBps)}) after patch ${patch.number} was rolled back',
      );
    }
    return out;
  }

  Future<Response> _updatePatch(Request req, String appId, int patchId) async {
    final body = await _jsonBody(req);
    final patch = await _ownedPatch(appId, patchId);
    _audit(req)?.note(releaseId: patch.releaseId, patchNumber: patch.number);
    var notes = patch.notes;
    if (body['notes'] != null) {
      notes = _optNotesField(body);
      await repo.setPatchNotes(patchId, notes);
      await _auditDetail(req, 'patch.notes', target: '$patchId');
    }
    return _json({'id': patch.id, 'number': patch.number, 'notes': notes});
  }

  /// Reads and validates an optional freeform `notes` field.
  ///
  /// Absent/JSON-null means "leave unchanged", matching the documented
  /// `UpdateReleaseRequest.notes` contract. An explicitly empty string is the
  /// way to *clear* notes, and is normalized to null here so a cleared field
  /// reads back as null rather than `''`.
  static String? _optNotesField(Map<String, Object?> body) {
    final v = _optStringField(body, 'notes');
    if (v == null) return null;
    if (v.length > _maxNotesChars) {
      throw badRequest('notes must be at most $_maxNotesChars characters');
    }
    return v.isEmpty ? null : v;
  }

  /// Ceiling on stored notes. Generous for a changelog entry, small enough that
  /// the field can't be used to park bulk data in the control-plane database.
  static const int _maxNotesChars = 4096;

  /// Reads the optional build-provenance `metadata` object the CLI sends on
  /// release updates and patch creation.
  ///
  /// Anything that isn't a JSON object is ignored rather than rejected: this is
  /// diagnostic data the CLI attaches on its own, and its shape is upstream's to
  /// change. Failing a release because a future CLI sent a field we didn't
  /// expect would trade a working deploy for a blob we only read out-of-band.
  /// Oversized blobs are dropped for the same reason — see [_maxMetadataChars].
  static Map<String, Object?>? _optMetadataField(Map<String, Object?> body) {
    final v = body['metadata'];
    if (v is! Map) return null;
    final map = v.cast<String, Object?>();
    if (map.isEmpty) return null;
    if (jsonEncode(map).length > _maxMetadataChars) {
      logInfo('WARNING: dropping oversized metadata blob', {
        'limit': _maxMetadataChars,
      });
      return null;
    }
    return map;
  }

  /// Ceiling on a stored metadata blob. The CLI's own payload — versions, flags,
  /// and `BuildTraceSummary` counters — is a few KB; this leaves generous room
  /// while keeping one release row from holding megabytes.
  static const int _maxMetadataChars = 64 * 1024;

  Future<Response> _createReleaseArtifact(
    Request req,
    String appId,
    int releaseId,
  ) async {
    final release = await _ownedRelease(appId, releaseId);
    // Parse and validate before advancing the lifecycle, matching `_upload` and
    // `_createPatchArtifact`. Unlike those two this was not a dead end — the
    // release lifecycle has no transition guard, so a release left in
    // `uploading` still accepts artifacts and still finalizes — but there is no
    // reason for a rejected request to move it at all.
    final (fields, _) = await _parseMultipart(req);
    final arch = _requiredField(fields, 'arch');
    final platform = _requiredField(fields, 'platform');
    final hash = _requiredField(fields, 'hash');
    final signing = await _parseSigning(fields['signing'], appId);
    _audit(req)?.note(detail: {'arch': arch, 'platform': platform});
    // Upstream 1.6.144 builds Windows x64 and arm64 on separate machines and
    // adds the second to the release. Devices verify patches against the key
    // the platform's build embeds, and a patch is signed once per platform,
    // so an architecture signed differently from the live ones would leave
    // its patches unverifiable. Refused before anything is stored.
    if (signing != null && release.lifecycle == ReleaseLifecycle.ready) {
      final other = await repo.releaseSigningOf(
        releaseId,
        platform: platform,
        exceptArch: arch,
      );
      if (other != null &&
          (other.mode != signing.mode || other.keyId != signing.keyId)) {
        throw DomainException(
          409,
          'release_artifacts_create_conflicting_signing',
          'Release $releaseId is already active on $platform, signed '
              '${_signingLabel(other)}; the $arch build is signed '
              '${_signingLabel(signing)}. Every architecture of a platform must be '
              'signed the same way: build it with the same patch signing key.',
        );
      }
    }
    final existing = await repo.existingArtifact(
      'release',
      releaseId,
      arch,
      platform,
    );
    if (existing != null) {
      // Idempotent re-upload. `shorebird release` uploads a platform's artifacts
      // in a fixed order and has no resume: an interrupted run re-sends the ones
      // that already landed. 409ing on those aborts the retry *before* it reaches
      // the artifacts that are actually missing, which strands the release
      // permanently — this API exposes no DELETE, so nothing can clear the
      // blocker. Observed 2026-07-30 on release 2.0.0+1785465879, killed
      // mid-upload with `xcarchive` registered and `runner` + `ios_supplement`
      // missing; every retry died on `xcarchive` and iOS was unrecoverable.
      //
      // A byte-identical re-upload carries no new information, so return the
      // existing registration and let the run continue to what it still owes.
      if (existing.hash == hash) {
        return _json(_registerJson(existing, releaseKey: true));
      }
      // A *differing* hash while the release is still incomplete is a rebuild,
      // not a collision. `shorebird release` rebuilds on every invocation, so a
      // retry after an interruption arrives with fresh bytes — matching on hash
      // alone would 409 exactly the case this is meant to rescue. Supersede the
      // stale row (the lookup above skips `failed`) so the retry can register and
      // go on to the artifacts that are missing.
      //
      // Once the release is `ready` its artifacts are what installed apps
      // actually run, and patches are linked against them. Replacing one then
      // would silently invalidate every patch built from it, so from `ready`
      // onward a differing hash stays a hard conflict.
      if (release.lifecycle == ReleaseLifecycle.draft ||
          release.lifecycle == ReleaseLifecycle.uploading) {
        await repo.setArtifactStatus(existing.id, ArtifactStatus.failed);
        await _auditDetail(
          req,
          'artifact.superseded',
          target: '${existing.id}',
          detail: 'release $releaseId $platform/$arch re-registered on retry',
        );
      } else {
        throw conflict('Artifact already registered for $arch/$platform');
      }
    }
    if (release.lifecycle == ReleaseLifecycle.draft) {
      await repo.setReleaseLifecycle(releaseId, ReleaseLifecycle.uploading);
    }
    final art = await repo.createArtifact(
      ownerKind: 'release',
      ownerId: releaseId,
      arch: arch,
      platform: platform,
      hash: hash,
      size: int.tryParse(fields['size'] ?? '0') ?? 0,
      podfileLockHash: fields['podfile_lock_hash'],
      canSideload: fields['can_sideload'] == 'true',
      signingMode: signing?.mode,
      signingKeyId: signing?.keyId,
    );
    return _json(_registerJson(art, releaseKey: true));
  }

  /// The architectures `shorebird patch windows` builds a patch for.
  static const _windowsCodeArches = ['x86_64', 'aarch64'];

  Future<Response> _createPatchArtifact(
    Request req,
    String appId,
    int patchId,
  ) async {
    final patch = await _ownedPatch(appId, patchId);
    _audit(req)?.note(releaseId: patch.releaseId, patchNumber: patch.number);
    // A promoted patch's artifact set is frozen. Re-opening it to `uploading`
    // would stop `patches/check` serving it (it requires `ready`), silently
    // unserving every device mid-rollout until the new arch finished.
    //
    // The one exception is upstream 1.6.144's `shorebird patch windows
    // --add-to-patch`: another architecture's build of a live Windows patch
    // (x64 and arm64 are built on different machines, and share one patch
    // number). That keeps the patch `ready`, so devices already served stay
    // served, and the new arch is offered once its artifact verifies, at the
    // patch's own rollout (see below, after the body is parsed).
    final promoted = await repo.patchIsPromoted(patchId);
    if (promoted) {
      final onWindows = (await repo.patchArtifacts(patchId)).any(
        (a) => a.platform == 'windows' && a.status != ArtifactStatus.failed,
      );
      final live =
          patch.status == PatchStatus.ready &&
          _currentDeployment(await repo.patchDeployments(patchId)) != null;
      if (!onWindows || !live) {
        throw conflict(
          'Patch $patchId has already been promoted; artifacts can no longer '
          'be added. Create a new patch instead. (Only another architecture '
          'of a live Windows patch can be added, which is what '
          '`shorebird patch windows --add-to-patch` does.)',
        );
      }
    }
    if (!promoted) requirePatchTransition(patch.status, PatchStatus.uploading);
    // Parse and validate BEFORE moving the patch to `uploading`: a body that
    // turns out to be unusable would otherwise leave the patch parked in a
    // state `patches/check` won't serve, with no request left to finish it.
    final (fields, _) = await _parseMultipart(req);
    final arch = _requiredField(fields, 'arch');
    final platform = _requiredField(fields, 'platform');
    final hash = _requiredField(fields, 'hash');
    // The duplicate check belongs here too, above the transition. `_patchNext`
    // allows ready -> uploading, so a retried registration whose response was
    // lost (the CLI's last arch succeeded, the patch verified to `ready`, the
    // client didn't hear it) would flip the patch back to `uploading` and only
    // then 409. Nothing can move it forward from there — `patches/check` and
    // `_promotePatch` both require `ready` — so the patch is stranded for good.
    _audit(req)?.note(detail: {'arch': arch, 'platform': platform});
    if (await repo.existingArtifact('patch', patchId, arch, platform) != null) {
      throw conflict('Artifact already registered for $arch/$platform');
    }
    if (promoted &&
        (platform != 'windows' || !_windowsCodeArches.contains(arch))) {
      throw conflict(
        'Patch $patchId is live, so only the other Windows code architecture '
        '(${_windowsCodeArches.join(', ')}) can be added to it; $arch/$platform '
        'cannot, since devices would be served it mid-rollout. Create a new '
        'patch instead.',
      );
    }
    final hashSignature = await _patchHashSignature(
      patch,
      arch: arch,
      platform: platform,
      hash: hash,
      clientSignature: fields['hash_signature'],
    );
    if (!promoted) await repo.setPatchStatus(patchId, PatchStatus.uploading);
    final ArtifactRow art;
    try {
      art = await repo.createArtifact(
        ownerKind: 'patch',
        ownerId: patchId,
        arch: arch,
        platform: platform,
        hash: hash,
        size: int.tryParse(fields['size'] ?? '0') ?? 0,
        hashSignature: hashSignature,
        podfileLockHash: fields['podfile_lock_hash'],
      );
    } catch (e) {
      // A concurrent request registered the same architecture between the
      // check above and this insert; the unique index let only one in.
      if (!isUniqueViolation(e)) rethrow;
      throw conflict('Artifact already registered for $arch/$platform');
    }
    return _json(_registerJson(art, releaseKey: false));
  }

  /// Upstream `DELETE /apps/{app}/releases/{release}`: the release, every
  /// platform's artifacts and every patch of it. App-admin, like deleting a
  /// channel: it stops serving every patch of the release, and cannot be undone.
  ///
  /// Refused with 409 while any patch of the release is live on a channel,
  /// unless `?force=true`: deleting would silently stop serving it, and a
  /// device holding it installed would never be told to drop it. Rolling the
  /// patch back is the supported way out, though not an immediate one: a
  /// rolled-back row is no longer live, but the release stays undeletable
  /// without `force` for [releaseDeleteGrace] (7 days) after the rollback.
  /// That matters because upstream's client sends no `force`, so the message
  /// says what to do instead.
  Future<Response> _deleteRelease(
    Request req,
    String appId,
    int releaseId,
  ) async {
    await _authorizeAppAdmin(req, appId, what: 'Deleting a release');
    final release = await _ownedRelease(appId, releaseId);
    final force = const {
      'true',
      '1',
    }.contains(req.url.queryParameters['force']?.toLowerCase());
    if (!force && await repo.releaseHasLivePatch(releaseId)) {
      _audit(req)?.note(detail: {'version': release.version, 'force': false});
      throw conflict(
        'Release ${release.version} still has a patch live on a channel, and '
        'deleting it would stop serving that patch to devices. Roll the live '
        'patches back first (shorebird patches rollback); once none is live, '
        'and ${releaseDeleteGrace.inDays} days have passed since the last '
        'rollback, the release can be deleted. Or, if you are sure, delete it through '
        'the console or the API with ?force=true. The CLI cannot send force.',
      );
    }
    if (!force) {
      final withdrawn = await repo.releaseRecentWithdrawal(releaseId);
      if (withdrawn != null) {
        final deletable = withdrawn.add(releaseDeleteGrace).toUtc();
        _audit(req)?.note(detail: {'version': release.version, 'force': false});
        throw conflict(
          'Release ${release.version} had a patch rolled back or withdrawn '
          'on ${withdrawn.toIso8601String()}. Devices that have not checked '
          'in since learn to drop it only from the records deleting the '
          'release removes, so it can be deleted without force from '
          '${deletable.toIso8601String()} '
          '(${releaseDeleteGrace.inDays} days after). To delete it now, '
          'accept that, and send ?force=true through the console or the API. '
          'The CLI cannot send force.',
        );
      }
    }
    _audit(req)?.note(detail: {'version': release.version, 'force': force});
    await _deleteObjects(await repo.deleteRelease(releaseId));
    return Response(HttpStatus.noContent);
  }

  static const _productionSettings = {
    'automatic',
    'production',
    'not_production',
  };

  Map<String, dynamic> _productionJson(String? setting) => {
    'setting': setting ?? 'automatic',
    // This server has no App Store or Google Play integration, so the only
    // way a platform is production is that someone marked it so.
    if (setting == 'production') 'source': 'user',
  };

  /// Upstream `GET /apps/{app}/releases/{release}/production`: an entry for
  /// each of the release's iOS and Android platforms.
  Future<Response> _getReleaseProduction(String appId, int releaseId) async {
    final release = await _ownedRelease(appId, releaseId);
    final settings = await repo.releaseProductionSettings(releaseId);
    return _json({
      for (final p in const ['ios', 'android'])
        if (release.platformStatuses.containsKey(p))
          p: _productionJson(settings[p]),
    });
  }

  /// Upstream `PUT /apps/{app}/releases/{release}/production/{platform}`.
  Future<Response> _setReleaseProduction(
    Request req,
    String appId,
    int releaseId,
    String platform,
  ) async {
    final release = await _ownedRelease(appId, releaseId);
    if (platform != 'ios' && platform != 'android') {
      throw DomainException(
        HttpStatus.badRequest,
        'release_production_bad_platform',
        'The platform must be ios or android, not $platform',
      );
    }
    final body = await _jsonBody(req);
    final setting = _optStringField(body, 'setting');
    if (setting == null || !_productionSettings.contains(setting)) {
      throw DomainException(
        HttpStatus.badRequest,
        'release_production_bad_request',
        'setting must be one of ${_productionSettings.join(', ')}',
      );
    }
    if (!release.platformStatuses.containsKey(platform)) {
      throw DomainException(
        HttpStatus.notFound,
        'release_production_platform_not_found',
        'Release ${release.version} has no $platform platform',
      );
    }
    _audit(req)?.note(detail: {'platform': platform, 'setting': setting});
    await repo.setReleaseProductionSetting(releaseId, platform, setting);
    return _json(_productionJson(setting));
  }

  /// Upstream `DELETE /apps/{app}/releases/{release}/artifacts?platform=`:
  /// removes one platform from a release and leaves the rest.
  Future<Response> _deleteReleasePlatform(
    Request req,
    String appId,
    int releaseId,
  ) async {
    await _authorizeAppAdmin(req, appId, what: 'Deleting release artifacts');
    await _ownedRelease(appId, releaseId);
    final platform = req.url.queryParameters['platform'];
    if (platform == null || platform.isEmpty) {
      throw badRequest('platform is required');
    }
    _audit(req)?.note(detail: {'platform': platform});
    await _deleteObjects(await repo.deleteReleasePlatform(releaseId, platform));
    return Response(HttpStatus.noContent);
  }

  /// Best-effort: the rows are already gone, so an object that cannot be
  /// removed is an orphan to log, not a reason to fail the request.
  Future<void> _deleteObjects(List<String> keys) async {
    for (final key in keys) {
      try {
        await store.delete(key);
      } on Object catch (e) {
        obs.info('could not delete artifact object', {
          'key': key,
          'error': '$e',
        });
      }
    }
  }

  static String _signingLabel(({String mode, int? keyId}) s) =>
      s.keyId == null ? s.mode : '${s.mode} (key ${s.keyId})';

  static const _signingModes = {'managed', 'customer', 'unsigned'};

  /// Parses the `signing` multipart field (one JSON object, which is how
  /// upstream's `createReleaseArtifact` sends an object-valued field). Absent
  /// means an older CLI, which reports nothing; the artifact is then left
  /// unsigned-by-us. A managed key must exist and belong to the app's org: a
  /// key id is a bearer reference to a private key, so another tenant's must
  /// not be nameable.
  Future<({String mode, int? keyId})?> _parseSigning(
    String? raw,
    String appId,
  ) async {
    if (raw == null || raw.isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw badRequest('signing must be a JSON object');
    }
    if (decoded is! Map<String, dynamic>) {
      throw badRequest('signing must be a JSON object');
    }
    final mode = decoded['mode'];
    if (mode is! String || !_signingModes.contains(mode)) {
      throw badRequest(
        'signing.mode must be one of ${_signingModes.join(', ')}',
      );
    }
    if (mode != 'managed') return (mode: mode, keyId: null);
    final keyId = decoded['key_id'];
    if (keyId is! int) {
      throw badRequest('signing.key_id is required for managed signing');
    }
    final key = await repo.signingKeyById(keyId);
    if (key == null || key.orgId != await repo.appOrgId(appId)) {
      throw badRequest('Unknown signing key $keyId');
    }
    return (mode: mode, keyId: keyId);
  }

  /// The `hash_signature` to store for a patch artifact on [platform].
  ///
  /// By how the release's build on that platform was signed:
  ///  * `managed`: this server signs [hash]; a client-supplied signature is
  ///    refused (the CLI sends none, and a second signature could only
  ///    disagree with the embedded key).
  ///  * `customer`: devices verify against the customer's key, which the
  ///    server never sees, so the client must supply the signature.
  ///  * `unsigned` or unreported (every release made before managed signing):
  ///    stored as the client sent it, exactly as before. Never server-signed.
  ///
  /// [symbolsArch] is exempt from all of that: devices never download it, so
  /// it is never signed and never required to carry a signature (a signature a
  /// client does send is stored as sent). [assetsArch] is NOT exempt: devices
  /// install it as `dlc.assets` and, in Strict mode, verify its signature, so
  /// an assets-only patch needs one exactly like code does.
  Future<String?> _patchHashSignature(
    PatchRow patch, {
    required String arch,
    required String platform,
    required String hash,
    required String? clientSignature,
  }) async {
    final supplied = clientSignature == null || clientSignature.isEmpty
        ? null
        : clientSignature;
    if (arch == symbolsArch) return supplied;
    final signing = (await repo.releaseSigning(patch.releaseId))[platform];
    switch (signing?.mode) {
      case 'managed':
        if (supplied != null) {
          throw badRequest(
            'This release is signed with a Shorebird-managed key, and the '
            'server signs its patches; do not send hash_signature.',
          );
        }
        final key = await repo.signingKeyById(signing!.keyId!);
        if (key == null) {
          throw conflict('The release\'s signing key no longer exists.');
        }
        return _requirePatchSigner.signHash(key.privateKeyEncrypted, hash);
      case 'customer':
        if (supplied == null) {
          throw badRequest(
            'This release was signed with the customer\'s own key, so its '
            'patches must carry a hash_signature.',
          );
        }
        return supplied;
      default:
        return supplied;
    }
  }

  Future<Map<String, Object?>?> _signingJson(
    ArtifactRow a,
    Map<int, SigningKeyRow?> keys,
  ) async {
    final mode = a.signingMode;
    if (mode == null) return null;
    final keyId = a.signingKeyId;
    if (mode != 'managed' || keyId == null) return {'mode': mode};
    final key = keys[keyId] ??= await repo.signingKeyById(keyId);
    return {
      'mode': mode,
      'key_id': keyId,
      'public_key_pem': ?key?.publicKeyPem,
    };
  }

  Future<Response> _getReleaseArtifacts(
    Request req,
    String appId,
    int releaseId,
  ) async {
    await _ownedRelease(appId, releaseId);
    final arch = req.url.queryParameters['arch'];
    final platform = req.url.queryParameters['platform'];
    final arts = await repo.releaseArtifacts(
      releaseId,
      arch: arch,
      platform: platform,
    );
    final keys = <int, SigningKeyRow?>{};
    return _json({
      'artifacts': [
        for (final a in arts)
          {
            'signing': ?await _signingJson(a, keys),
            'id': a.id,
            'release_id': a.ownerId,
            'arch': a.arch,
            'platform': a.platform,
            'hash': a.hash,
            'size': a.size,
            'url': _signedUrl(a.token),
            'podfile_lock_hash': a.podfileLockHash,
            'can_sideload': a.canSideload,
          },
      ],
    });
  }

  Future<Response> _createChannel(Request req, String appId) async {
    final body = await _jsonBody(req);
    final name = _stringField(body, 'channel');
    final existing = await repo.channel(appId, name, includeDeleted: true);
    final channel = existing == null
        ? await repo.createChannel(appId, name)
        : existing.deleted
        ? await repo.restoreChannel(existing)
        : existing;
    _audit(req)?.note(
      track: channel.name,
      detail: {
        'channel_id': channel.id,
        if (existing?.deleted ?? false) 'restored': true,
      },
    );
    return _json({'id': channel.id, 'app_id': appId, 'name': channel.name});
  }

  /// The built-in tracks. Upstream's CLI refuses to delete them; the server
  /// refuses too, so a direct API call cannot either. `stable` is also what
  /// patch-check falls back to when a device names no channel.
  static const Set<String> _permanentChannels = {'stable', 'beta', 'staging'};

  /// Upstream 1.6.123 `shorebird channels delete`. A soft delete, for the
  /// reasons on migration 13: devices stop receiving patches, but still
  /// receive rollbacks. App-admin, per ADOPTION-1.6.123.md §5.
  Future<Response> _deleteChannel(
    Request req,
    String appId,
    int channelId,
  ) async {
    await _authorizeAppAdmin(req, appId, what: 'Deleting a channel');
    final channel = await _ownedChannel(appId, channelId);
    _audit(req)?.note(track: channel.name, detail: {'channel_id': channel.id});
    if (_permanentChannels.contains(channel.name)) {
      throw conflict('The ${channel.name} channel is permanent');
    }
    await repo.deleteChannel(channel.id);
    return Response(HttpStatus.noContent);
  }

  /// Refuses with 409 when [appId] is archived: an archived app takes no new
  /// release or patch until it is unarchived.
  Future<void> _requireNotArchived(String appId) async {
    if (await repo.appArchived(appId)) {
      throw conflict('App $appId is archived; unarchive it first');
    }
  }

  /// Upstream 1.6.149 `shorebird apps archive` and `unarchive`. App-admin, as
  /// for a rename: archiving stops the app serving patches to every device.
  /// Idempotent in both directions, so a call that failed partway can be
  /// repeated.
  Future<Response> _archiveApp(Request req, String appId, bool archive) async {
    await _authorizeAppAdmin(
      req,
      appId,
      what: archive ? 'Archiving an app' : 'Unarchiving an app',
    );
    if (archive) {
      await repo.archiveApp(appId);
    } else {
      await repo.unarchiveApp(appId);
    }
    return Response(HttpStatus.noContent);
  }

  /// Upstream 1.6.123 `shorebird apps rename`. App-admin, per
  /// ADOPTION-1.6.123.md §5: a rename changes what every collaborator sees.
  Future<Response> _renameApp(Request req, String appId) async {
    await _authorizeAppAdmin(req, appId, what: 'Renaming an app');
    final body = await _jsonBody(req);
    final name = _stringField(body, 'name').trim();
    if (name.isEmpty) throw badRequest('name must not be empty');
    _audit(req)?.note(detail: {'display_name': name});
    await repo.renameApp(appId, name);
    return Response(HttpStatus.noContent);
  }

  /// Upstream 1.6.123 `shorebird apps transfer`: moves an existing app into
  /// [orgId]. Org-admin of BOTH orgs, per ADOPTION-1.6.123.md §5 — a
  /// collaborator grant is app-scoped and never confers org authority, or an
  /// owner collaborator could move a company's app into their own org.
  ///
  /// Refused with 409 while the app carries collaborators the destination's
  /// email-domain allowlist would not admit: a transfer must not become a way
  /// around that policy.
  Future<Response> _transferApp(Request req, int orgId) async {
    final body = await _jsonBody(req);
    final appId = _stringField(body, 'app_id');
    _audit(req)?.note(appId: appId, orgId: orgId);
    await _authorizeApp(req, appId);
    final fromOrgId = (await repo.appOrgId(appId))!;
    _audit(req)?.note(detail: {'from_org_id': fromOrgId, 'to_org_id': orgId});
    final uid = _uid(req);
    if (!await repo.userIsOrgAdmin(uid, fromOrgId) ||
        !await repo.userIsOrgAdmin(uid, orgId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'Transferring an app requires an owner/admin role in both the source '
            'and destination organizations',
      );
    }
    if (fromOrgId == orgId) return Response(HttpStatus.noContent);
    final domains = await repo.orgAllowedDomains(orgId);
    if (domains.isNotEmpty) {
      final outside = [
        for (final c in await repo.appCollaborators(appId))
          if (!emailAllowedByDomains(c['email']! as String, domains))
            c['email']! as String,
      ];
      if (outside.isNotEmpty) {
        throw conflict(
          'Organization $orgId only admits addresses at '
          '${domains.join(', ')}; remove these collaborators first: '
          '${outside.join(', ')}',
        );
      }
    }
    await repo.transferApp(appId, orgId);
    return Response(HttpStatus.noContent);
  }

  Future<Response> _metrics(String appId) async {
    final app = await repo.appMetrics(appId);
    final patches = await repo.patchMetrics(appId);
    return _json({...app, 'patches': patches});
  }

  /// The channel a patch counts as being "in", for the CLI's singular `channel`
  /// field: the most recent deployment that is still active and not rolled
  /// back. Null when the patch was never promoted, or every promotion has since
  /// been withdrawn or reverted — in which case it genuinely has no track.
  ///
  /// [deployments] arrives newest-first from `Repository.patchDeployments`.
  static String? _currentTrack(List<Map<String, Object?>> deployments) =>
      _currentDeployment(deployments)?['channel'] as String?;

  /// The deployment [_currentTrack] names: its channel and rollout.
  static Map<String, Object?>? _currentDeployment(
    List<Map<String, Object?>> deployments,
  ) {
    for (final d in deployments) {
      if (d['status'] == ChannelPatchStatus.active.name &&
          d['rolled_back'] != true &&
          d['channel_deleted'] != true) {
        return d;
      }
    }
    return null;
  }

  /// `is_rolled_back` is true only when the patch is rolled back for every
  /// platform it carries; `rolled_back_platforms` (fork extension, absent when
  /// none) lists the ones that are.
  Map<String, Object?> _rollbackState({
    required bool anyRolledBack,
    required Set<String> rolledBack,
    required Set<String> carried,
  }) => {
    'is_rolled_back':
        anyRolledBack && (carried.isEmpty || rolledBack.containsAll(carried)),
    if (rolledBack.isNotEmpty)
      'rolled_back_platforms': (rolledBack.toList()..sort()),
  };

  Future<Response> _getReleasePatches(String appId, int releaseId) async {
    await _ownedRelease(appId, releaseId);
    final patches = await repo.patchesForRelease(releaseId);
    final out = <Map<String, Object?>>[];
    for (final p in patches) {
      final arts = await repo.patchArtifacts(p.id);
      final deployments = await repo.patchDeployments(p.id);
      out.add({
        'id': p.id,
        'number': p.number,
        'status': p.status.name,
        // The CLI's singular "track" for this patch: the newest deployment
        // that is still live. `deployments` (below) is the full per-channel
        // picture and stays authoritative — this is the one-line summary the
        // CLI reads.
        //
        // WAS hardcoded null, so `shorebird patches list` printed
        // "[no track]" and `patches info` never showed a Track at all, even
        // for a patch promoted seconds earlier. It also made `set-track`'s
        // "already in that track" check dead code, so it always re-promoted.
        'channel': _currentTrack(deployments),
        // The share of that channel's devices the patch is offered to. Absent
        // when the patch is on no channel, as the protocol says.
        'rollout_percentage': ?_currentDeployment(
          deployments,
        )?['rollout_percentage'],
        // A timed rollout's remaining steps and when the next applies, and
        // the schedule's weekend pause and zone. Absent off a channel.
        for (final k in const [
          'rollout_steps',
          'rollout_next_step_at',
          'rollout_pause_weekends',
          'rollout_timezone',
        ])
          if (_currentDeployment(deployments)?[k] case final v?) k: v,
        'deployments': deployments,
        'artifacts': [
          for (final a in arts)
            {
              'id': a.id,
              'patch_id': a.ownerId,
              'arch': a.arch,
              'platform': a.platform,
              'hash': a.hash,
              'size': a.size,
              // Required by the CLI's `PatchArtifact.fromJson`, which does an
              // unguarded `DateTime.parse(json['created_at'] as String)`.
              // Omitting it made every patch that HAS artifacts unparseable,
              // so `patches info`, `patches list` and `patches set-track` all
              // failed with a FormatException — only artifact-less patches,
              // which no real patch is, appeared to work.
              'created_at': a.createdAt,
            },
        ],
        'created_at': ?p.createdAt,
        ..._rollbackState(
          anyRolledBack: await repo.patchRolledBack(p.id),
          rolledBack: await repo.rolledBackPlatforms(p.id),
          carried: {for (final a in arts) a.platform},
        ),
        'notes': p.notes,
        'metadata': p.metadata,
      });
    }
    return _json({'patches': out});
  }

  /// The exact payload size `NetworkChecker.performGCPDownloadSpeedTest`
  /// expects; it errors on any other length. Also the response cap, so this
  /// public endpoint can't be used as a bandwidth amplifier.
  static const _speedtestBytes = 16000000;

  /// Byte source/sink for `shorebird doctor`'s network speed check. Public:
  /// the CLI fetches it with an unauthenticated client. Bucketed under its own
  /// tighter rate limit — see [_rateLimit].
  Future<Response> _speedtest(Request req) async {
    if (req.method == 'GET') {
      final size =
          (int.tryParse(req.url.queryParameters['size'] ?? '') ??
                  _speedtestBytes)
              .clamp(0, _speedtestBytes);
      return Response.ok(
        Stream<List<int>>.value(Uint8List(size)),
        headers: {
          HttpHeaders.contentTypeHeader: 'application/octet-stream',
          HttpHeaders.contentLengthHeader: '$size',
        },
      );
    }
    // Upload: count + discard, never buffer. `_collect` would hold the whole
    // payload in memory and only throw once the cap was already exceeded — on
    // a public, unauthenticated endpoint that is MAX_UPLOAD_BYTES (512 MiB by
    // default) of heap pinned per in-flight request, so a handful of concurrent
    // POSTs is an OOM. Nothing here reads the bytes, so streaming past them
    // costs O(1). The cap is the speedtest's own payload size, not the artifact
    // limit: the CLI uploads a fixed 5 MB probe.
    await _drain(req.read(), max: _speedtestBytes);
    return Response(HttpStatus.noContent);
  }

  /// Serves the self-contained web console (single-page app).
  Response _console() {
    final dir = Platform.environment['CONSOLE_DIR'] ?? 'console';
    final f = File('$dir/index.html');
    if (!f.existsSync()) {
      return _err(HttpStatus.notFound, 'not_found', 'console not available');
    }
    return Response.ok(
      f.readAsStringSync(),
      headers: {HttpHeaders.contentTypeHeader: 'text/html; charset=utf-8'},
    );
  }

  Future<Response> _getChannels(String appId) async {
    final chs = await repo.channels(appId);
    return _jsonRaw(
      jsonEncode([
        for (final c in chs) {'id': c.id, 'app_id': c.appId, 'name': c.name},
      ]),
    );
  }

  /// The rollout in force on [row], for a floor on a write. A timed row's
  /// write is also guarded in SQL by [_nextStepOf] (see `setRollout`), so a
  /// step boundary passing between this read and the UPDATE fails the write.
  Future<int> _rolloutFloor(ChannelPatchRow row) async {
    final schedule = RolloutSchedule.tryParse(row.rolloutSchedule);
    if (schedule == null) return row.rolloutBps;
    final now = schedule.positionAt(rolloutClock()).bps;
    return now > row.rolloutBps ? now : row.rolloutBps;
  }

  /// When the timed rollout on [row] next steps up, or null for a fixed or
  /// finished one: the instant a write that read the current step must beat.
  DateTime? _nextStepOf(ChannelPatchRow row) => RolloutSchedule.tryParse(
    row.rolloutSchedule,
  )?.positionAt(rolloutClock()).nextStepAt;

  /// The timed rollout schedule a request body asks for, or null when it has
  /// no `rollout_steps`. A body that sets the weekend pause or zone without
  /// steps, or steps beside any of [exclusiveWith], is refused: a rollout is
  /// either a fixed percentage or a schedule. Throws [FormatException].
  RolloutSchedule? _optSchedule(
    Map<String, Object?> body, {
    required List<String> exclusiveWith,
  }) {
    if (body['rollout_steps'] == null) {
      for (final key in const ['rollout_pause_weekends', 'rollout_timezone']) {
        if (body[key] != null) {
          throw FormatException('$key only applies with rollout_steps');
        }
      }
      return null;
    }
    for (final key in exclusiveWith) {
      if (body[key] != null) {
        throw FormatException(
          '$key and rollout_steps are mutually exclusive: a rollout is '
          'either a fixed percentage or a schedule',
        );
      }
    }
    return RolloutSchedule.fromRequest(body, now: rolloutClock());
  }

  /// Upstream `PUT /apps/{app}/releases/{release}/patches/{patch}/rollout`,
  /// behind `shorebird patches rollout`: raises the share of its channel's
  /// devices the patch is offered to, to a `rollout_percentage` (1.6.140) or
  /// onto a timed schedule of `rollout_steps` (1.6.144).
  ///
  /// Rollouts only go up. A lower percentage, or a schedule that starts lower
  /// than the rollout now in force, is a 409, and so is a patch that is on no
  /// channel; the same percentage again succeeds and changes nothing, except
  /// that on a timed rollout it holds the rollout at the step it has reached
  /// and ends the schedule. Raising never removes a device (see
  /// [eligibleForRolloutBps]).
  Future<Response> _setPatchRollout(
    Request req,
    String appId,
    int releaseId,
    int patchId,
  ) async {
    final body = await _jsonBody(req);
    final int bps;
    final RolloutSchedule? schedule;
    try {
      schedule = _optSchedule(
        body,
        exclusiveWith: const ['rollout_percentage'],
      );
      if (schedule != null) {
        bps = schedule.initialBps;
      } else if (body['rollout_percentage'] == null) {
        throw const FormatException(
          'send rollout_percentage, or rollout_steps for a timed rollout',
        );
      } else {
        bps = parseRolloutPercentage(
          body['rollout_percentage'],
          field: 'rollout_percentage',
        );
      }
    } on FormatException catch (e) {
      throw badRequest(e.message);
    }
    final patch = await _ownedPatch(appId, patchId);
    if (patch.releaseId != releaseId) {
      throw notFound('No patch $patchId on release $releaseId');
    }
    final requested = await _requestedPlatforms(patch, body);
    _audit(req)?.note(
      releaseId: releaseId,
      patchNumber: patch.number,
      detail: {
        'percent': percentageOf(bps),
        if (schedule != null) 'schedule_steps': schedule.steps.length,
        if (requested != null) 'platforms': (requested.toList()..sort()),
      },
    );
    final deployment = _currentDeployment(await repo.patchDeployments(patchId));
    final channel = deployment == null
        ? null
        : await repo.channel(appId, deployment['channel']! as String);
    final full = await repo.patchPlatforms(patchId);
    final target = requested ?? full;
    // The patch's active rows on the channel that serve a targeted platform.
    final rows = channel == null
        ? const <ChannelPatchRow>[]
        : [
            for (final r in await repo.activeChannelRowsForPatch(
              channel.id,
              patchId,
            ))
              if (target.isEmpty || (r.platforms ?? full).any(target.contains))
                r,
          ];
    if (channel == null || rows.isEmpty) {
      throw conflict(
        'Patch ${patch.number} is on no channel${requested == null ? '' : ' for ${(requested.toList()..sort()).join(', ')}'}, '
        'so it has no rollout to raise. Promote it first.',
      );
    }
    // Naming a platform with no live row on the channel is a 409, not a
    // silent success for the others.
    final served = {for (final r in rows) ...(r.platforms ?? full)};
    final notLive = requested == null
        ? const <String>{}
        : requested.difference(served);
    if (notLive.isNotEmpty) {
      throw conflict(
        'Patch ${patch.number} is not live on ${channel.name} for '
        '${(notLive.toList()..sort()).join(', ')}, so it has no rollout to '
        'raise there. Promote it first.',
      );
    }
    _audit(req)?.note(track: channel.name);
    // Every target's floor is checked before any is changed.
    for (final row in rows) {
      final rolling = await _rolloutFloor(row);
      if (bps < rolling) {
        final which = row.platforms == null
            ? ''
            : ' for ${(row.platforms!.toList()..sort()).join(', ')}';
        throw conflict(
          'Patch ${patch.number} is already rolling out to '
          '${percentageOf(rolling)}% of devices on ${channel.name}$which, '
          'and a rollout can only be raised.',
        );
      }
    }
    // A row at this percentage already, on a fixed rollout, needs no write.
    final writes = [
      for (final row in rows)
        if (schedule != null ||
            bps > row.rolloutBps ||
            row.rolloutSchedule != null)
          row,
    ];
    if (writes.isNotEmpty &&
        !await repo.setRolloutPlatforms(
          channel.id,
          patchId,
          bps,
          target,
          schedule: schedule,
          expected: {
            for (final row in writes)
              row.id: (stored: row.rolloutSchedule, before: _nextStepOf(row)),
          },
        )) {
      // The write is guarded in SQL: a schedule changed since the read, a
      // fixed rollout that would now be lowered, or a step that applied.
      throw conflict(
        'Patch ${patch.number} was changed on ${channel.name} by another '
        'request, or its next rollout step applied, while this one was '
        'applied, and a rollout can only be raised. Check its rollout and '
        'retry.',
      );
    }
    return Response(HttpStatus.noContent);
  }

  static const _runCommands = {'release', 'patch'};
  static const _runPlatforms = {'android', 'ios', 'linux', 'macos', 'windows'};
  static const _runOutcomes = {'succeeded', 'failed'};
  static const _runReasons = {
    'link_percentage',
    'asset_diffs',
    'native_diffs',
    'build_flag_diffs',
    'build_failed',
    'release_incompatible',
    'server_rejected',
    'upload_failed',
    'canceled',
    'other',
  };

  /// Upstream 1.6.140 `POST /apps/{app}/runs`: the CLI's build history, one
  /// record per platform when a `shorebird release` or `shorebird patch` run
  /// ends. Upstream shows it in its console (Enterprise); here it is stored
  /// and listed by `GET` on the same path, for every app.
  ///
  /// The CLI sends this best effort and ignores a failure, so strictness here
  /// costs nothing at the CLI and keeps garbage out of the table.
  ///
  /// `artifacts` and `share_debug_info` are accepted and ignored: a debug
  /// bundle is shared with Shorebird, the company, for its support to read,
  /// and a self-hosted server has nobody to share it with. The response
  /// carries no `artifact_uploads`, which the CLI reads as "nothing was
  /// accepted" (it warns only when the person passed `--share-debug-info`).
  Future<Response> _createBuildRun(Request req, String appId) async {
    final body = await _jsonBody(req);
    String oneOf(String key, Set<String> allowed) {
      final v = _stringField(body, key);
      if (!allowed.contains(v)) {
        throw badRequest('$key must be one of ${allowed.join(', ')}');
      }
      return v;
    }

    final runId = _stringField(body, 'run_id');
    if (runId.isEmpty || runId.length > 128) {
      throw badRequest('run_id must be 1 to 128 characters');
    }
    final command = oneOf('command', _runCommands);
    final platform = oneOf('platform', _runPlatforms);
    final outcome = oneOf('outcome', _runOutcomes);
    final reason = body['reason'] == null ? null : oneOf('reason', _runReasons);
    final startedAt = DateTime.tryParse(_stringField(body, 'started_at'));
    if (startedAt == null) {
      throw badRequest('started_at must be an ISO 8601 date-time');
    }
    final durationMs = _intField(body, 'duration_ms');
    if (durationMs < 0) throw badRequest('duration_ms must not be negative');
    final dryRun = body['dry_run'];
    if (dryRun is! bool) throw badRequest('dry_run must be a boolean');

    // Ids must be this app's own: a record may not point at another app's
    // release or patch.
    final releaseId = _optIntField(body, 'release_id');
    if (releaseId != null) {
      final release = await repo.release(releaseId);
      if (release == null || release.appId != appId) {
        throw badRequest('release_id is not a release of this app');
      }
    }
    final patchId = _optIntField(body, 'patch_id');
    if (patchId != null) {
      final patch = await repo.patch(patchId);
      if (patch == null || patch.appId != appId) {
        throw badRequest('patch_id is not a patch of this app');
      }
    }
    final flags = _optBuildFlags(body['build_flags']);
    final id = await repo.recordBuildRun(
      appId,
      runId: runId,
      command: command,
      platform: platform,
      outcome: outcome,
      reason: reason,
      releaseId: releaseId,
      patchId: patchId,
      startedAt: startedAt.toUtc().toIso8601String(),
      durationMs: durationMs,
      dryRun: dryRun,
      metadata: _optMetadataField(body),
      buildFlags: flags,
    );
    return Response(
      HttpStatus.created,
      body: jsonEncode({'id': id}),
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
    );
  }

  /// Upstream #4582 `PATCH /apps/{app}/runs/{id}`: a `shorebird release` run
  /// records itself when its build ends, before the release exists; publishing
  /// then links the record to the release it made. 204 on success, and on
  /// linking the release the record already names.
  Future<Response> _updateBuildRun(
    Request req,
    String appId,
    int buildRunId,
  ) async {
    final int releaseId;
    try {
      releaseId = _intField(await _jsonBody(req), 'release_id');
    } on DomainException {
      throw DomainException(
        HttpStatus.badRequest,
        'build_run_malformed_request_body',
        'The body must be {"release_id": <integer>}',
      );
    }
    // Before the checks, so a refused link is attributed with what it tried.
    _audit(
      req,
    )?.note(releaseId: releaseId, detail: {'build_run_id': buildRunId});
    final run = await repo.buildRun(appId, buildRunId);
    if (run == null) {
      throw DomainException(
        HttpStatus.notFound,
        'build_run_not_found',
        'This app has no such build run',
      );
    }
    final release = await repo.release(releaseId);
    if (release == null || release.appId != appId) {
      throw DomainException(
        HttpStatus.notFound,
        'build_run_release_not_found',
        'release_id is not a release of this app',
      );
    }
    if (run['command'] != 'release' ||
        run['outcome'] != 'succeeded' ||
        asDbBool(run['dry_run'])) {
      throw DomainException(
        HttpStatus.conflict,
        'build_run_not_linkable',
        'Only a release run that succeeded outside a dry run can be linked',
      );
    }
    if (!release.platformStatuses.containsKey(run['platform'])) {
      throw DomainException(
        HttpStatus.conflict,
        'build_run_platform_mismatch',
        'The release does not have the build run\'s platform',
      );
    }
    if (!await repo.linkBuildRun(appId, buildRunId, releaseId)) {
      throw DomainException(
        HttpStatus.conflict,
        'build_run_already_linked',
        'The build run already names another release',
      );
    }
    return Response(HttpStatus.noContent);
  }

  /// `GET /apps/{app}/runs?limit=`: the build history, newest first. Not an
  /// upstream route (upstream reads it in its console); it is how an operator
  /// reads what [_createBuildRun] stored. Summaries only (see below).
  Future<Response> _getBuildRuns(Request req, String appId) async {
    final raw = req.url.queryParameters['limit'];
    final limit = raw == null ? 50 : int.tryParse(raw);
    if (limit == null || limit < 1 || limit > 200) {
      throw badRequest('limit must be an integer from 1 to 200');
    }
    // Without `metadata` and `build_flags`, which can each hold tens of KB
    // per row: the list is a summary, and the response stays small.
    return _json({
      'runs': await repo.buildRuns(appId, limit: limit, withBlobs: false),
    });
  }

  /// The CLI's `BuildRunBuildFlags`: `{dart_define_count, dart_defines,
  /// target?}`. Absent stays absent; anything of another shape, or oversized,
  /// is dropped, as for `metadata`.
  static Map<String, Object?>? _optBuildFlags(Object? v) {
    if (v is! Map) return null;
    final count = v['dart_define_count'];
    final defines = v['dart_defines'];
    final target = v['target'];
    if (count is! int ||
        count < 0 ||
        defines is! Map ||
        defines.values.any((e) => e is! String) ||
        defines.keys.any((e) => e is! String) ||
        (target != null && target is! String)) {
      return null;
    }
    final out = <String, Object?>{
      'dart_define_count': count,
      'dart_defines': defines.cast<String, String>(),
      'target': ?target,
    };
    return jsonEncode(out).length <= _maxMetadataChars ? out : null;
  }

  Future<Response> _promotePatch(Request req, String appId) async {
    final body = await _jsonBody(req);
    final patchId = _intField(body, 'patch_id');
    final channelId = _intField(body, 'channel_id');
    // Upstream 1.6.140 sends `rollout_percentage`, a multiple of 0.01 from
    // 0.01 to 100. `rollout`, a whole percent from 0 to 100, is this server's
    // own older spelling and is still accepted; the new one wins if both are
    // sent. Neither means every device. Upstream 1.6.144 may instead send
    // `rollout_steps` (a timed schedule), which excludes both.
    final RolloutSchedule? schedule;
    final int rolloutBps;
    try {
      schedule = _optSchedule(
        body,
        exclusiveWith: const ['rollout_percentage', 'rollout'],
      );
    } on FormatException catch (e) {
      throw badRequest(e.message);
    }
    if (schedule != null) {
      rolloutBps = schedule.initialBps;
    } else if (body['rollout_percentage'] != null) {
      try {
        rolloutBps = parseRolloutPercentage(
          body['rollout_percentage'],
          field: 'rollout_percentage',
        );
      } on FormatException catch (e) {
        throw badRequest(e.message);
      }
    } else {
      final rollout = _optIntField(body, 'rollout') ?? 100;
      if (rollout < 0 || rollout > 100) {
        throw badRequest('rollout must be between 0 and 100');
      }
      rolloutBps = rollout * 100;
    }
    // Both ids come from the BODY on this route, so the path classification
    // could not supply them. Noted before the ownership and readiness gates so
    // a refused promotion is attributable to the patch someone tried to ship.
    _audit(req)?.note(
      patchId: patchId,
      detail: {
        'channel_id': channelId,
        'rollout': percentageOf(rolloutBps),
        if (schedule != null) 'schedule_steps': schedule.steps.length,
      },
    );
    final patch = await _ownedPatch(appId, patchId);
    final channel = await _ownedChannel(appId, channelId);
    _audit(req)?.note(
      releaseId: patch.releaseId,
      patchNumber: patch.number,
      track: channel.name,
    );
    if (patch.status != PatchStatus.ready) {
      throw conflict('Patch $patchId is ${patch.status.name}, not ready');
    }
    // Promoting a patch that is already live on the channel (the CLI's
    // set-track does) must not drop it to a lower share or leave two active
    // rows for it: it is refused with 409 below what is in force, and
    // otherwise changes the one row in place.
    final requested = await _requestedPlatforms(patch, body);
    if (requested != null) {
      _audit(req)?.note(detail: {'platforms': requested.toList()..sort()});
    }
    final full = await repo.patchPlatforms(patchId);
    final target = requested ?? full;
    final liveRows = await repo.activeChannelRowsForPatch(channelId, patchId);
    final overlapping = [
      for (final r in liveRows)
        if (target.isEmpty || (r.platforms ?? full).any(target.contains)) r,
    ];
    // Platforms of the request no active row of the patch serves yet.
    final covered = {for (final r in liveRows) ...(r.platforms ?? full)};
    final uncovered = target.difference(covered);
    for (final row in overlapping) {
      final floor = await _rolloutFloor(row);
      if (rolloutBps < floor) {
        throw conflict(
          'Patch ${patch.number} is already live on ${channel.name} at '
          '${percentageOf(floor)}% of devices, and a rollout can only be '
          'raised.',
        );
      }
    }
    // A row already at this percentage, on a fixed rollout, needs no write.
    final writes = [
      for (final row in overlapping)
        if (schedule != null ||
            rolloutBps > row.rolloutBps ||
            row.rolloutSchedule != null)
          row,
    ];
    final raise = {
      for (final row in writes)
        row.id: (stored: row.rolloutSchedule, before: _nextStepOf(row)),
    };
    // What to promote beside the raise. A patch live nowhere is promoted
    // whole. With `platforms`, the named ones it is not live for, and a
    // platform it was rolled back for on this channel comes back (see
    // [Repository.promote]). Without `platforms` a live patch is only raised
    // and nothing rolled back is touched, as before `platforms` existed.
    final promoteSet = liveRows.isEmpty
        ? (requested ?? const <String>{})
        : requested != null
        ? uncovered
        : const <String>{};
    final bool ok;
    if (liveRows.isEmpty || promoteSet.isNotEmpty) {
      try {
        ok = await repo.promote(
          channelId,
          patchId,
          rolloutBps: rolloutBps,
          schedule: schedule,
          platforms: liveRows.isEmpty && requested == null ? null : promoteSet,
          raise: raise,
          raisePlatforms: target,
          clearRolledBack: requested != null,
        );
      } on RolledBackElsewhere catch (e) {
        final where = [
          for (final c
              in e.channels.entries.toList()
                ..sort((a, b) => a.key.compareTo(b.key)))
            '${c.key} (${(c.value.toList()..sort()).join(', ')})',
        ].join('; ');
        throw conflict(
          'Patch ${patch.number} is rolled back on $where, so it cannot be '
          'promoted on ${channel.name}: its assets are withheld wherever a '
          'channel has it rolled back, and a promote cannot revive a '
          'platform rolled back on another channel. Publish a new patch.',
        );
      }
    } else if (raise.isNotEmpty) {
      ok = await repo.setRolloutPlatforms(
        channelId,
        patchId,
        rolloutBps,
        target,
        schedule: schedule,
        expected: raise,
      );
    } else {
      ok = true;
    }
    if (!ok) {
      throw conflict(
        'Patch ${patch.number} was changed on ${channel.name} by another '
        'request, or its next rollout step applied, meanwhile. Check its '
        'rollout and retry.',
      );
    }
    return Response(HttpStatus.noContent);
  }

  // ---- uploads / downloads ----

  /// Attributes an upload audit event to the app/release/patch behind an
  /// upload token.
  ///
  /// `/api/v1/uploads/{token}` names nothing else: the token IS the address,
  /// and it is a bearer capability, so it is never recorded. Without this an
  /// upload event would be unattributable — the one mutation in the patch
  /// lifecycle whose path says nothing about its subject.
  Future<void> _noteUploadTarget(Request req, ArtifactRow art) async {
    final scope = _audit(req);
    if (scope == null) return;
    scope.note(
      detail: {
        'artifact_id': art.id,
        'owner_kind': art.ownerKind,
        'arch': art.arch,
        'platform': art.platform,
      },
    );
    if (art.ownerKind == 'patch') {
      final patch = await repo.patch(art.ownerId);
      scope.note(
        appId: patch?.appId,
        patchId: art.ownerId,
        releaseId: patch?.releaseId,
        patchNumber: patch?.number,
      );
    } else {
      final release = await repo.release(art.ownerId);
      scope.note(appId: release?.appId, releaseId: art.ownerId);
    }
  }

  /// Hands [art] back to `pending` when it has been `uploading` longer than
  /// [uploadClaimTimeout]: its holder was killed mid-write, and nothing else
  /// would move it, so the token would be stuck. A compare-and-set, so a claim
  /// that is merely slow, or one another request reclaimed first, is left
  /// alone. Returns the artifact as it now stands.
  Future<ArtifactRow> _reclaimIfStale(ArtifactRow art) async {
    if (art.status != ArtifactStatus.uploading) return art;
    if (await repo.reclaimStaleUpload(art.id, uploadClaimTimeout)) {
      obs.info('stale upload claim reclaimed', {'artifact': art.id});
    }
    return await repo.artifactByToken(art.token) ?? art;
  }

  /// Upper bound on the multipart framing around a file part (boundary, part
  /// headers, other fields), for the cheap size check on a verified token.
  static const _multipartFramingSlack = 4096;

  Future<Response> _upload(Request req, String token) async {
    var art = await repo.artifactByToken(token);
    if (art == null) {
      if (await repo.assetBlobByToken(token) != null) {
        throw badRequest('Asset blobs are uploaded with a resumable PUT');
      }
      throw notFound('Unknown upload token');
    }
    await _noteUploadTarget(req, art);
    final appId = art.ownerKind == 'release'
        ? (await repo.release(art.ownerId))?.appId
        : (await repo.patch(art.ownerId))?.appId;
    if (appId == null || !await repo.userCanAccessApp(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'No access to this artifact',
      );
    }
    art = await _reclaimIfStale(art);
    // A verified release artifact is re-registered idempotently (the same
    // token comes back), and the client then re-sends the bytes. Answer 200
    // when they are the bytes already stored, as `_resumableUpload` does for a
    // verified token. Anything else stays a conflict. Only release artifacts
    // carry a checked hash, so patch artifacts are not covered.
    //
    // The size is compared before anything is buffered or hashed: a body that
    // cannot be the recorded size (multipart framing adds a few hundred bytes)
    // is the 409 without being read. A body over `maxUploadBytes` is left to
    // `_parseMultipart`, which answers 413 as it always has.
    if (art.status == ArtifactStatus.verified && art.ownerKind == 'release') {
      final declared = req.contentLength;
      if (declared == null || declared > config.maxUploadBytes) {
        // No usable length (chunked) or over the cap: parse as before.
      } else if (declared > art.size + _multipartFramingSlack) {
        throw conflict('Upload token not reusable (status verified)');
      }
      final (_, again) = await _parseMultipart(req);
      if (again != null &&
          again.bytes.length == art.size &&
          sha256.convert(again.bytes).toString() == art.hash.toLowerCase()) {
        return Response(HttpStatus.ok);
      }
    }
    if (art.status != ArtifactStatus.pending) {
      throw conflict('Upload token not reusable (status ${art.status.name})');
    }
    // Parse and validate BEFORE leaving `pending`, for the same reason as
    // `_createPatchArtifact`. Moving to `uploading` first made any body that
    // failed to parse — a part-count or aggregate-size cap in `_parseMultipart`,
    // or a body with no file part — permanently burn the upload token: the
    // retry hits the `status != pending` conflict above, and re-registering the
    // artifact hits the duplicate check in `_createPatchArtifact`. Nothing can
    // move the artifact forward from there, so the patch never reaches `ready`.
    final (_, file) = await _parseMultipart(req);
    if (file == null) throw badRequest('Missing file part');
    // Claim the token with a compare-and-set so only one request owns the write;
    // a concurrent request with the same token loses here, not later.
    final claim = await repo.claimArtifact(art.id);
    if (claim == null) {
      throw conflict('Upload token not reusable (already in use)');
    }
    try {
      await store.put(art.storageKey, file.bytes);
    } on Object catch (e, st) {
      // The write failed (object store down, disk full, timeout). Without this
      // the artifact stays `uploading` forever: the retry hits the
      // `status != pending` conflict above, and re-registering hits the
      // duplicate check in `_createPatchArtifact`, so the patch never reaches
      // `ready`. Remove whatever part of the object landed, so it cannot be
      // mistaken for the real thing, and hand the token back.
      obs.error('artifact store write failed (artifact ${art.id})', e, st);
      await _abandonWrite(art, claim);
      rethrow;
    }
    // Restart the staleness clock after the write, and learn whether the claim
    // was reclaimed meanwhile; verifying for a claim that is gone is pointless.
    if (!await repo.touchClaim(art.id, claim)) {
      throw conflict('Upload claim for artifact ${art.id} was lost');
    }

    final reason = await store.verify(
      art.storageKey,
      art.hash,
      art.size,
      checkHash: art.ownerKind == 'release',
    );
    if (reason != null) {
      await _failClaim(art, claim);
      await _auditDetail(
        req,
        'artifact.failed',
        target: '${art.id}',
        detail: reason,
      );
      obs.info('artifact verify failed', {
        'artifact': art.id,
        'reason': reason,
      });
      throw badRequest('Artifact verification failed: $reason');
    }
    await _markVerified(art, claim);
    obs.info('artifact verified', {
      'artifact': art.id,
      'owner': art.ownerKind,
      'arch': art.arch,
      'bytes': file.bytes.length,
    });
    await _maybeMarkPatchReady(art);
    return Response(HttpStatus.noContent);
  }

  /// Moves [art] `uploading -> verified` for the claim [claim]. Throws 409 if
  /// the claim is no longer current (reclaimed, or the artifact moved on).
  Future<void> _markVerified(ArtifactRow art, String claim) async {
    if (await repo.settleClaim(art.id, claim, ArtifactStatus.verified)) return;
    throw conflict('Artifact ${art.id} is no longer uploading');
  }

  /// Marks the artifact `failed` for the claim [claim], or throws 409 if the
  /// claim is no longer current: a stale holder must not fail (or un-verify)
  /// what the new owner is doing.
  Future<void> _failClaim(ArtifactRow art, String claim) async {
    if (await repo.settleClaim(art.id, claim, ArtifactStatus.failed)) return;
    throw conflict('Artifact ${art.id} is no longer uploading');
  }

  /// Undoes a failed store write for [art]: `uploading` -> `pending` so the same
  /// token can be retried, then best-effort removal of any partial object. Both
  /// are fenced by [claim]: if the claim is no longer current (reclaimed, or
  /// another request finished the artifact) nothing is reset and nothing is
  /// deleted, because the object at the shared key is the new owner's.
  Future<void> _abandonWrite(ArtifactRow art, String claim) async {
    try {
      final reset = await repo.settleClaim(
        art.id,
        claim,
        ArtifactStatus.pending,
      );
      if (!reset) {
        obs.info('artifact left as is after a failed write', {
          'artifact': art.id,
        });
        return;
      }
    } on Object catch (e, st) {
      // Stuck `uploading` until the claim ages out; say so loudly.
      obs.error('could not reset artifact ${art.id} to pending', e, st);
      return;
    }
    try {
      await store.delete(art.storageKey);
    } on Object catch (e, st) {
      obs.error('could not remove partial object for ${art.id}', e, st);
    }
  }

  static const _symbolFormats = {'sbsymbols'};
  static const _symbolCompressions = {'gzip', 'zstd'};

  /// `POST /apps/{app}/releases/{release}/symbols` and
  /// `POST /apps/{app}/patches/{patch}/symbols`: registers one debug-symbols
  /// (SBSY) file and opens its upload session. Upstream's CLI sends this after
  /// a release or patch is already published, best-effort, so nothing here
  /// touches the release's or patch's state.
  Future<Response> _createSymbols(
    Request req,
    String appId, {
    required String ownerKind,
    required int ownerId,
  }) async {
    if (ownerKind == 'release') {
      await _ownedRelease(appId, ownerId);
    } else {
      await _ownedPatch(appId, ownerId);
    }
    final body = await _jsonBody(req);
    String oneOf(String key, Set<String> allowed) {
      final v = _stringField(body, key);
      if (!allowed.contains(v)) {
        throw badRequest('$key must be one of ${allowed.join(', ')}');
      }
      return v;
    }

    final platform = oneOf('platform', _runPlatforms);
    final format = oneOf('format', _symbolFormats);
    final compression = oneOf('compression', _symbolCompressions);
    final arch = _stringField(body, 'arch');
    if (arch.isEmpty || arch.length > 64) {
      throw badRequest('arch must be 1 to 64 characters');
    }
    final size = _intField(body, 'size');
    if (size <= 0) throw badRequest('size must be positive');
    if (size > config.maxSymbolsBytes) {
      throw DomainException(
        HttpStatus.requestEntityTooLarge,
        'payload_too_large',
        'Symbols exceed the maximum size of ${config.maxSymbolsBytes} bytes',
      );
    }
    _audit(req)?.note(
      detail: {
        'platform': platform,
        'arch': arch,
        'format': format,
        'size': size,
      },
    );
    final row = await repo.registerSymbols(
      ownerKind: ownerKind,
      ownerId: ownerId,
      platform: platform,
      arch: arch,
      format: format,
      compression: compression,
      size: size,
    );
    return _json({
      'url': '${config.publicBaseUrl}/api/v1/symbol-uploads/${row.token}',
      'upload_method': config.uploadMethod,
    });
  }

  /// `PUT /symbol-uploads/{token}`: the GCS-style resumable upload of one
  /// symbols file, as [_resumableUpload] is for an artifact. The registered
  /// size is the whole contract: the file is verified when exactly that many
  /// bytes have arrived.
  Future<Response> _symbolsUpload(Request req, String token) async {
    final sym = await repo.symbolsByToken(token);
    if (sym == null) throw notFound('Unknown upload token');
    final appId = sym.ownerKind == 'release'
        ? (await repo.release(sym.ownerId))?.appId
        : (await repo.patch(sym.ownerId))?.appId;
    final scope = _audit(req);
    scope?.note(
      appId: appId,
      releaseId: sym.ownerKind == 'release' ? sym.ownerId : null,
      patchId: sym.ownerKind == 'patch' ? sym.ownerId : null,
      detail: {
        'symbols_id': sym.id,
        'platform': sym.platform,
        'arch': sym.arch,
        'format': sym.format,
      },
    );
    if (appId == null || !await repo.userCanAccessApp(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'No access to these symbols',
      );
    }
    final cr = parseContentRange(req.headers[HttpHeaders.contentRangeHeader]);
    if (cr == null) throw badRequest('Missing/invalid Content-Range');
    if (cr.total != sym.size) {
      throw badRequest(
        'Content-Range total ${cr.total} differs from the registered size '
        '${sym.size}',
      );
    }
    if (sym.verified) {
      await req.read().drain<void>();
      return Response(HttpStatus.ok);
    }
    if (cr.isQuery) {
      await req.read().drain<void>();
      return _resumeIncomplete(store.stagedSize(token));
    }
    // Bounded by the registered size, not the global ceiling: a chunk can
    // never legitimately be larger than the file.
    final chunk = await _collect(req.read(), max: sym.size);
    if (cr.start + chunk.length > sym.size) throw _tooLarge(sym.size);
    await store.stageChunk(token, cr.start, chunk);
    final received = store.stagedSize(token);
    if (received < sym.size) {
      scope?.note(detail: {'complete': false, 'staged_bytes': received});
      return _resumeIncomplete(received);
    }
    if (received > sym.size) {
      store.discardStaged(token);
      throw badRequest('Symbols are larger than the registered size');
    }
    await store.commitStaged(token, sym.storageKey);
    store.discardStaged(token);
    ({bool ok, List<String> replacedKeys}) swap;
    try {
      swap = await repo.verifySymbols(sym);
    } on Object catch (e) {
      // Another upload of the same target verified first.
      await _deleteObjects([sym.storageKey]);
      if (isUniqueViolation(e)) {
        throw conflict('Another upload of these symbols just finished');
      }
      rethrow;
    }
    if (!swap.ok) {
      // Replaced by a newer registration, or its release was deleted, while
      // the bytes were arriving. The object just written belongs to no row.
      await _deleteObjects([sym.storageKey]);
      throw conflict('These symbols were replaced or deleted during upload');
    }
    await _deleteObjects(swap.replacedKeys);
    scope?.note(detail: {'complete': true, 'staged_bytes': received});
    obs.info('symbols stored', {
      'symbols': sym.id,
      'owner': sym.ownerKind,
      'arch': sym.arch,
      'bytes': received,
    });
    return Response(HttpStatus.ok);
  }

  /// GCS-style resumable upload: chunked PUTs with `Content-Range`, `308` +
  /// `Range` on incomplete, `200` on complete. Mirrors the CLI's contract.
  Future<Response> _resumableUpload(Request req, String token) async {
    var art = await repo.artifactByToken(token);
    if (art == null) {
      final blob = await repo.assetBlobByToken(token);
      if (blob != null) return _assetBlobUpload(req, blob);
      throw notFound('Unknown upload token');
    }
    await _noteUploadTarget(req, art);
    final appId = art.ownerKind == 'release'
        ? (await repo.release(art.ownerId))?.appId
        : (await repo.patch(art.ownerId))?.appId;
    if (appId == null || !await repo.userCanAccessApp(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'No access to this artifact',
      );
    }

    final cr = parseContentRange(req.headers[HttpHeaders.contentRangeHeader]);
    if (cr == null) throw badRequest('Missing/invalid Content-Range');
    if (cr.total > config.maxUploadBytes) {
      throw DomainException(
        HttpStatus.requestEntityTooLarge,
        'payload_too_large',
        'Upload exceeds the maximum size of ${config.maxUploadBytes} bytes',
      );
    }

    // `uploading` means a commit is running (the claim is taken only when every
    // byte is staged, see below), so a request that finds it either waits for
    // that commit (a status query) or is turned away. Staging more bytes under
    // a running commit, or starting a second commit beside it, is what a
    // client whose final response was lost would otherwise do.
    art = await _reclaimIfStale(art);

    // Query the current offset: `Content-Range: bytes */TOTAL`.
    if (cr.isQuery) {
      await req.read().drain<void>();
      art = await _awaitInFlightCommit(art);
      if (art.status == ArtifactStatus.verified) return Response(HttpStatus.ok);
      _requirePending(art);
      final size = store.stagedSize(token);
      if (size > 0 && size >= cr.total) {
        // Every byte is staged but the artifact never verified: a commit
        // failed (or the process died before it ran). Answering 200 here would
        // make the client report success for an artifact that does not exist,
        // and dropping the staged bytes would make it re-upload everything, so
        // finish the commit now. A failure is the same 5xx as a failed commit;
        // the client's own status query then gets a non-200/308 answer and
        // aborts, which is what ends the retrying. Bad bytes get the verify
        // failure.
        final (claim, done) = await _claimCommit(art, token);
        if (done != null) return done;
        return _commitResumable(req, art, token, size, claim!);
      }
      return _resumeIncomplete(size);
    }

    if (art.status == ArtifactStatus.verified) return Response(HttpStatus.ok);
    _requirePending(art);
    final chunk = await _collect(req.read(), max: config.maxUploadBytes);
    // The body took a while to arrive; a commit may have started since the
    // status was read at the top. Staging now would truncate or extend the file
    // it is reading, or leave an orphan once it is gone. This narrows the
    // window to the gap between this read and the write below; the commit's
    // verify (size and hash) rejects bytes that still slip through.
    final current = await repo.artifactByToken(token);
    if (current?.status == ArtifactStatus.verified) {
      return Response(HttpStatus.ok);
    }
    if (current == null || current.status != ArtifactStatus.pending) {
      throw conflict('Upload token not reusable (a commit is running)');
    }
    await store.stageChunk(token, cr.start, chunk);
    final received = store.stagedSize(token);
    if (received < cr.total) {
      // 308 is a SUCCESSFUL chunk, not a finished upload. Said explicitly so a
      // reader of the trail does not mistake a resumable upload's many events
      // for many uploads.
      _audit(req)?.note(detail: {'complete': false, 'staged_bytes': received});
      return _resumeIncomplete(received);
    }
    _audit(req)?.note(detail: {'complete': true, 'staged_bytes': received});
    final (claim, done) = await _claimCommit(art, token);
    if (done != null) return done;
    return _commitResumable(req, art, token, received, claim!);
  }

  /// Throws 409 unless [art] is `pending`: a `failed` artifact cannot take
  /// bytes, and an `uploading` one has a commit running over the staged file.
  void _requirePending(ArtifactRow art) {
    if (art.status != ArtifactStatus.pending) {
      throw conflict('Upload token not reusable (status ${art.status.name})');
    }
  }

  /// For a status query that finds [art] `uploading`: waits up to
  /// [inFlightWait] for that commit to finish and returns the artifact as it
  /// then stands. Still `uploading` after that (a commit slower than the wait)
  /// is a 503, never a second commit and never a 308 with a full `Range` (the
  /// client would read that as a finished upload). The client retries a 5xx
  /// answer to its status query with backoff and asks again.
  Future<ArtifactRow> _awaitInFlightCommit(ArtifactRow art) async {
    // Read-only polling (one SELECT a second), and at most a few waiters per
    // token: the wait must not turn many queries into many writes. Staleness is
    // not checked in here; the client's next request does that at its start.
    final waiting = _waiters[art.token] ?? 0;
    if (waiting >= _maxWaitersPerToken) throw _commitInProgress();
    _waiters[art.token] = waiting + 1;
    try {
      final deadline = DateTime.now().add(inFlightWait);
      var cur = art;
      while (cur.status == ArtifactStatus.uploading) {
        final left = deadline.difference(DateTime.now());
        if (left <= Duration.zero) throw _commitInProgress();
        // Never sleep past the deadline.
        await Future<void>.delayed(
          left < const Duration(seconds: 1) ? left : const Duration(seconds: 1),
        );
        cur = await repo.artifactByToken(art.token) ?? cur;
      }
      return cur;
    } finally {
      final left = (_waiters[art.token] ?? 1) - 1;
      if (left <= 0) {
        _waiters.remove(art.token);
      } else {
        _waiters[art.token] = left;
      }
    }
  }

  static const _maxWaitersPerToken = 4;
  final Map<String, int> _waiters = {};

  /// How many status queries are waiting on [token]'s commit; for tests.
  int debugWaiters(String token) => _waiters[token] ?? 0;

  DomainException _commitInProgress() => DomainException(
    HttpStatus.serviceUnavailable,
    'upload_in_progress',
    'Upload is still being committed; retry',
  );

  /// Claims the commit of a fully staged, `pending` artifact with a
  /// compare-and-set, so only one request commits. Returns the claim to commit
  /// under, or a response to send instead (200 if another request already
  /// verified it). Throws 409 if another request holds the claim.
  Future<(String?, Response?)> _claimCommit(
    ArtifactRow art,
    String token,
  ) async {
    final claim = await repo.claimArtifact(art.id);
    if (claim != null) return (claim, null);
    if ((await repo.artifactByToken(token))?.status ==
        ArtifactStatus.verified) {
      return (null, Response(HttpStatus.ok));
    }
    throw conflict('Upload token not reusable (already in use)');
  }

  /// Commits the fully staged bytes for [token] to the store and verifies them.
  Future<Response> _commitResumable(
    Request req,
    ArtifactRow art,
    String token,
    int received,
    String claim,
  ) async {
    try {
      await store.commitStaged(token, art.storageKey);
    } on Object catch (e, st) {
      obs.error('artifact store commit failed (artifact ${art.id})', e, st);
      // Keep the staged bytes: they are complete, and the client's status
      // query re-runs this commit, so only the commit is retried, not the
      // whole upload. Hand the claim back, and remove the partial object only
      // if that reset won (the claim was still ours); otherwise the object at
      // this key belongs to whoever owns the artifact now.
      try {
        if (await repo.settleClaim(art.id, claim, ArtifactStatus.pending)) {
          await store.delete(art.storageKey);
        }
      } on Object catch (e2, st2) {
        obs.error('could not clean up failed commit of ${art.id}', e2, st2);
      }
      rethrow;
    }
    if (!await repo.touchClaim(art.id, claim)) {
      throw conflict('Upload claim for artifact ${art.id} was lost');
    }
    final reason = await store.verify(
      art.storageKey,
      art.hash,
      art.size,
      checkHash: art.ownerKind == 'release',
    );
    if (reason != null) {
      await _failClaim(art, claim);
      // The staged bytes are bad; drop them so a resume restarts cleanly. Only
      // the current owner gets here.
      store.discardStaged(token);
      await _auditDetail(
        req,
        'artifact.failed',
        target: '${art.id}',
        detail: reason,
      );
      throw badRequest('Artifact verification failed: $reason');
    }
    await _markVerified(art, claim);
    store.discardStaged(token);
    obs.info('artifact verified', {
      'artifact': art.id,
      'owner': art.ownerKind,
      'arch': art.arch,
      'bytes': received,
      'resumable': true,
    });
    await _maybeMarkPatchReady(art);
    return Response(HttpStatus.ok);
  }

  Response _resumeIncomplete(int received) => Response(
    308, // Resume Incomplete
    headers: {
      if (received > 0) HttpHeaders.rangeHeader: 'bytes=0-${received - 1}',
    },
  );

  Future<void> _maybeMarkPatchReady(ArtifactRow art) async {
    if (art.ownerKind != 'patch') return;
    final arts = await repo.patchArtifacts(art.ownerId);
    final allVerified =
        arts.isNotEmpty &&
        arts.every((a) => a.status == ArtifactStatus.verified);
    if (allVerified) {
      final p = (await repo.patch(art.ownerId))!;
      requirePatchTransition(p.status, PatchStatus.ready);
      await repo.setPatchStatus(p.id, PatchStatus.ready);
    }
  }

  /// Each `patches/check` mints a fresh signed URL, and a cached copy would
  /// outlive that URL's expiry (and a rollback), so no cache keeps the bytes.
  static const _downloadCacheControl = 'private, no-store';

  Future<Response> _download(Request req, String token) async {
    final q = req.url.queryParameters;
    if (!_validSignedUrl(token, q['exp'], q['sig'])) {
      return _err(
        HttpStatus.forbidden,
        'forbidden',
        'Invalid or expired URL',
      ).change(
        headers: {HttpHeaders.cacheControlHeader: _downloadCacheControl},
      );
    }
    final art = await repo.artifactByToken(token);
    if (art == null || !await store.exists(art.storageKey)) {
      throw notFound('No artifact for token');
    }
    final total = await store.size(art.storageKey);
    // Fault injection for the updater's resume/retry tests. Never honored in
    // production — it's a way to make a real download return truncated bytes.
    final failAfter = config.production
        ? null
        : int.tryParse(q['fail_after'] ?? '');

    final rangeHeader = req.headers[HttpHeaders.rangeHeader];
    // A header we can't honor falls through to the full 200 below, which is
    // what RFC 7233 asks for and what a CDN in front of /download expects.
    final parsed = rangeHeader == null
        ? const ParsedRange(RangeOutcome.ignore)
        : parseByteRange(rangeHeader, total);
    if (parsed.outcome == RangeOutcome.unsatisfiable) {
      return Response(
        HttpStatus.requestedRangeNotSatisfiable,
        headers: {
          HttpHeaders.contentRangeHeader: 'bytes */$total',
          HttpHeaders.cacheControlHeader: _downloadCacheControl,
        },
      );
    }
    if (parsed.outcome == RangeOutcome.partial) {
      final range = parsed.range!;
      final body = await store.openRead(
        art.storageKey,
        offset: range.start,
        length: range.length,
      );
      return Response(
        HttpStatus.partialContent,
        body: _maybeTruncate(body, failAfter),
        headers: {
          HttpHeaders.contentTypeHeader: 'application/octet-stream',
          HttpHeaders.acceptRangesHeader: 'bytes',
          HttpHeaders.cacheControlHeader: _downloadCacheControl,
          HttpHeaders.contentRangeHeader:
              'bytes ${range.start}-${range.end}/$total',
          HttpHeaders.contentLengthHeader: '${range.length}',
        },
      );
    }

    final body = await store.openRead(art.storageKey);
    return Response.ok(
      _maybeTruncate(body, failAfter),
      headers: {
        HttpHeaders.contentTypeHeader: 'application/octet-stream',
        HttpHeaders.acceptRangesHeader: 'bytes',
        HttpHeaders.cacheControlHeader: _downloadCacheControl,
        HttpHeaders.contentLengthHeader: '$total',
      },
    );
  }

  Stream<List<int>> _maybeTruncate(
    Stream<List<int>> src,
    int? failAfter,
  ) async* {
    if (failAfter == null) {
      yield* src;
      return;
    }
    var sent = 0;
    await for (final chunk in src) {
      if (sent + chunk.length >= failAfter) {
        yield chunk.sublist(0, failAfter - sent);
        obs.info('fault: truncated download', {'after_bytes': failAfter});
        return;
      }
      sent += chunk.length;
      yield chunk;
    }
  }

  // ---- device ----

  Future<Response> _patchesCheck(Request req) async {
    final body = await _jsonBody(req);
    // Deliberately tolerant, unlike the CLI-facing endpoints: this is the
    // updater's hot path, and a device that sends a wrong-typed field should
    // be told "no patch for you" rather than have the cast escape as a 500.
    String? str(String key) {
      final v = body[key];
      return v is String ? v : null;
    }

    int? integer(String key) {
      final v = body[key];
      return v is int ? v : null;
    }

    final appId = str('app_id');
    final version = str('release_version');
    final platform = str('platform');
    final arch = str('arch');
    final channelName = str('channel') ?? 'stable';
    final clientId = str('client_id');
    final clientPatch =
        integer('current_patch_number') ?? integer('patch_number') ?? 0;

    Map<String, Object?> resp({
      Map<String, Object?>? patch,
      List<int> rolledBack = const [],
    }) => {
      'patch_available': patch != null,
      'patch': patch,
      'rolled_back_patch_numbers': rolledBack,
    };

    if (appId == null || version == null || platform == null || arch == null) {
      return _json(resp());
    }
    final release = await repo.releaseByVersion(appId, version);
    if (release == null) return _json(resp());
    // An archived app serves nothing and reverts nothing: the device keeps the
    // patch it has, as if the check had found no new one.
    if (await repo.appArchived(appId)) return _json(resp());
    final channel = await repo.channel(
      appId,
      channelName,
      includeDeleted: true,
    );
    if (channel == null) return _json(resp());

    final rolledBack = await repo.rolledBackPatchNumbers(
      channel.id,
      release.id,
      platform: platform,
    );
    // A device running a patch this response rolls back reverts it as soon as
    // it reads the response, before it looks at the offer. Offering it the
    // restored earlier patch then needs the number-above-the-client's test to
    // be against the base release, or a device on patch 2 would be told "no
    // patch" for the restored patch 1 until its next check.
    final effectiveClientPatch = rolledBack.contains(clientPatch)
        ? 0
        : clientPatch;
    // A deleted channel offers nothing, but must keep telling its devices
    // which patches to revert — the reason channel delete is soft.
    if (channel.deleted) return _json(resp(rolledBack: rolledBack));

    // Platform-scoped: a channel can hold one active patch per platform, so an
    // Android device must not be handed the newest patch when that patch is
    // iOS-only (and vice versa).
    final active = await repo.activeChannelPatch(
      channel.id,
      releaseId: release.id,
      platform: platform,
    );
    if (active == null) return _json(resp(rolledBack: rolledBack));
    final patch = await repo.patch(active.patchId);
    if (patch == null || patch.releaseId != release.id) {
      return _json(resp(rolledBack: rolledBack));
    }
    if (patch.status != PatchStatus.ready) {
      return _json(resp(rolledBack: rolledBack));
    }
    if (patch.number <= effectiveClientPatch) {
      return _json(resp(rolledBack: rolledBack));
    }

    // Partial rollout: deterministic per-client bucketing. Fail closed when a
    // partial rollout has no stable client id.
    if (!eligibleForRolloutBps(
      appId: appId,
      channelId: channel.id,
      patchId: patch.id,
      rolloutBps: active.rolloutBps,
      clientId: clientId,
    )) {
      return _json(resp(rolledBack: rolledBack));
    }

    // Capability negotiation, and it has to be negotiation rather than a bare
    // response field. An assets-only patch has no code artifact, so a stock
    // updater handed one would try to inflate an asset archive as a binary diff
    // against the release snapshot, fail, and tombstone the patch as
    // permanently bad — it would never retry it for that release. Clients that
    // understand the kind say so; everyone else is only ever offered code.
    // Read the same tolerant way as every other field here: a wrong-typed
    // capability yields "no support", never a 500 the device has to interpret.
    final rawKinds = body['supported_patch_kinds'];
    final supportedKinds = <String>{
      if (rawKinds is List) ...rawKinds.whereType<String>(),
    };

    // A patch with a committed asset manifest is offered only to a release
    // that still supports asset patches: serving its code without the assets it
    // expects would run new code on the release's old assets. Support switched
    // off therefore withholds the patch, as a rollback would.
    final assetManifest = await repo.assetManifest(patch.id, platform);
    final assetsServable =
        assetManifest == null || config.supportsAssets(release.flutterRevision);

    var kind = codePatchKind;
    var artifact = await repo.patchArtifact(patch.id, arch, platform);
    if (artifact == null && supportedKinds.contains(assetsPatchKind)) {
      // No code for this arch. That is what an assets-only patch looks like,
      // so fall back to its bundle rather than reporting "no patch".
      artifact = await repo.patchArtifact(patch.id, assetsArch, platform);
      kind = assetsPatchKind;
    }

    if (artifact == null ||
        artifact.status != ArtifactStatus.verified ||
        !assetsServable) {
      // The active patch is unusable by *this* client — overwhelmingly because
      // it is assets-only and the client is a stock updater. Offering nothing
      // would strip a patch the device was already entitled to: a fresh install
      // would run unpatched code that the previous patch had fixed, silently.
      //
      // So fall back to the newest superseded patch this client *can* take.
      // Superseded is not the same as withdrawn-for-cause: those patches were
      // replaced, not pulled, and `supersededChannelPatches` excludes anything
      // rolled back. Each client class therefore runs the best patch available
      // to it, which is why different clients can legitimately sit on different
      // patch numbers.
      return _json(
        await _fallbackPatchResponse(
          channelId: channel.id,
          releaseId: release.id,
          appId: appId,
          arch: arch,
          platform: platform,
          clientId: clientId,
          clientPatch: effectiveClientPatch,
          rolledBack: rolledBack,
          resp: resp,
        ),
      );
    }
    return _json(
      resp(
        patch: {
          'number': patch.number,
          'download_url': _signedUrl(artifact.token),
          'hash': artifact.hash,
          'hash_signature': artifact.hashSignature,
          // Always present, including for code, so a client never has to infer
          // the kind from an absent field.
          'kind': kind,
          if (assetManifest != null && kind == codePatchKind)
            'asset_manifest': _assetManifestJson(assetManifest, channel.id),
        },
        rolledBack: rolledBack,
      ),
    );
  }

  /// The newest superseded patch this client can install, or "no patch".
  ///
  /// Only reached when the active patch cannot be served to the caller. Applies
  /// the same gates as the active path — same release, `ready`, newer than the
  /// client's, eligible under that patch's own rollout — because a fallback that
  /// skipped them would be a way to receive a patch the rollout excluded.
  ///
  /// Deliberately code-only: an assets patch that could not be served is one the
  /// client said it cannot install, so trying another of the same kind would
  /// fail the same way.
  Future<Map<String, Object?>> _fallbackPatchResponse({
    required int channelId,
    required int releaseId,
    required String appId,
    required String arch,
    required String platform,
    required String? clientId,
    required int clientPatch,
    required List<int> rolledBack,
    required Map<String, Object?> Function({
      Map<String, Object?>? patch,
      List<int> rolledBack,
    })
    resp,
  }) async {
    final candidates = await repo.supersededChannelPatches(
      channelId,
      releaseId: releaseId,
      platform: platform,
    );
    for (final candidate in candidates) {
      final patch = await repo.patch(candidate.patchId);
      if (patch == null ||
          patch.releaseId != releaseId ||
          patch.status != PatchStatus.ready ||
          patch.number <= clientPatch) {
        continue;
      }
      if (!eligibleForRolloutBps(
        appId: appId,
        channelId: channelId,
        patchId: patch.id,
        rolloutBps: candidate.rolloutBps,
        clientId: clientId,
      )) {
        continue;
      }
      final artifact = await repo.patchArtifact(patch.id, arch, platform);
      if (artifact == null || artifact.status != ArtifactStatus.verified) {
        continue;
      }
      // A superseded patch is no longer served on this channel, so the blob
      // route would refuse its manifest: only a patch with no assets can be
      // offered here.
      if (await repo.assetManifest(patch.id, platform) != null) continue;
      return resp(
        patch: {
          'number': patch.number,
          'download_url': _signedUrl(artifact.token),
          'hash': artifact.hash,
          'hash_signature': artifact.hashSignature,
          'kind': codePatchKind,
        },
        rolledBack: rolledBack,
      );
    }
    return resp(rolledBack: rolledBack);
  }

  /// `POST /patches/assets` — device-facing lookup for a patch's **asset
  /// bundle**, the payload behind asset support in patches.
  ///
  /// Why this exists as its own endpoint rather than a field on
  /// `patches/check`: that response is consumed by the native updater, which is
  /// the stock upstream binary and knows nothing about assets. The app-side Dart
  /// code never sees it. So the app asks here instead, and the updater stays
  /// untouched — which is what keeps this feature off the engine-build critical
  /// path and therefore working on iOS as well as Android.
  ///
  /// Same posture as `patches/check`: unauthenticated, scoped by `app_id`, and
  /// handing back a signed, expiring URL. It deliberately requires the caller to
  /// name a `patch_number` and only answers for that patch, so a client cannot
  /// be handed assets belonging to a patch it is not running.
  ///
  /// Body: `{app_id, release_version, platform, patch_number}`.
  /// Reply: `{assets_available, assets: {url, hash, size} | null}`.
  Future<Response> _patchesAssets(Request req) async {
    final body = await _jsonBody(req);
    String? str(String key) {
      final v = body[key];
      return v is String ? v : null;
    }

    final appId = str('app_id');
    final version = str('release_version');
    final platform = str('platform');
    final number = body['patch_number'];

    Map<String, Object?> resp({Map<String, Object?>? assets}) => {
      'assets_available': assets != null,
      'assets': assets,
    };

    // Malformed or unknown input answers "nothing here" rather than erroring:
    // this is polled by app code on launch, and a hard failure would be a
    // needless crash path for a purely additive feature.
    if (appId == null ||
        version == null ||
        platform == null ||
        number is! int) {
      return _json(resp());
    }
    final release = await repo.releaseByVersion(appId, version);
    if (release == null) return _json(resp());

    final patches = await repo.patchesForRelease(release.id);
    PatchRow? patch;
    for (final p in patches) {
      if (p.number == number) {
        patch = p;
        break;
      }
    }
    if (patch == null) return _json(resp());

    // Withdrawn/rolled-back patches must not keep serving their assets, or an
    // app that rolled back would go on using the newer bundle against older
    // code.
    // `rolledBackPlatforms` is patch-wide (any channel) by design: this route
    // names no channel.
    if ((await repo.rolledBackPlatforms(patch.id)).contains(platform)) {
      return _json(resp());
    }

    final artifact = await repo.patchArtifact(patch.id, assetsArch, platform);
    if (artifact == null || artifact.status != ArtifactStatus.verified) {
      return _json(resp());
    }
    return _json(
      resp(
        assets: {
          'url': _signedUrl(artifact.token),
          'hash': artifact.hash,
          'size': artifact.size,
        },
      ),
    );
  }

  /// `POST /crashes` — device-facing crash ingestion.
  ///
  /// Shorebird already detects a boot crash and rolls the patch back, but the
  /// stack trace explaining *why* never leaves the device: the CLI only emits
  /// symbols for third-party crash tools. This is the intake for that, so a
  /// self-hosted deployment gets crash visibility without bolting on a
  /// third-party SDK.
  ///
  /// Same posture as `patches/check` and `patches/events`: unauthenticated,
  /// `app_id`-scoped, and tolerant of anything malformed — a crashing app must
  /// never be made worse by its own reporter. Always answers 200 with
  /// `{stored: bool}`; `false` means the report deduped, which is the normal
  /// outcome for a retrying reporter or a crash loop.
  Future<Response> _crashesReport(Request req) async {
    final raw = await _readText(req);
    obs.info('crashes/report', {'bytes': raw.length});
    try {
      final decoded = jsonDecode(raw);
      final m = decoded is Map ? decoded : const {};
      final body = m['crash'] is Map ? m['crash'] as Map : m;
      String? str(String k) => body[k] is String ? body[k] as String : null;
      int? integer(String k) => body[k] is int ? body[k] as int : null;

      final appId = str('app_id');
      final clientId = str('client_id');
      final releaseVersion = str('release_version');
      final patchNumber = integer('patch_number');
      final stack = str('stack') ?? str('stack_trace');
      final ts = integer('timestamp') ?? integer('ts');

      // Dedupe on identity + the stack itself, so a loop collapses to one row
      // while genuinely different crashes from the same build still land.
      final dedupe = [
        clientId,
        appId,
        releaseVersion,
        patchNumber,
        str('kind'),
        // A whole stack makes an unwieldy key; its hash is enough.
        if (stack != null) sha256.convert(utf8.encode(stack)).toString(),
        ts,
      ].join('|');

      final stored = await repo.insertCrashReport(
        raw: raw,
        dedupeKey: dedupe,
        appId: appId,
        clientId: clientId,
        releaseVersion: releaseVersion,
        patchNumber: patchNumber,
        platform: str('platform'),
        arch: str('arch'),
        kind: str('kind'),
        message: str('message'),
        stack: stack,
        ts: ts,
      );
      return _json({'stored': stored});
    } on Object catch (e) {
      // Deliberately swallowed. An app in a crash loop retrying a malformed
      // report should not also be fighting 4xx/5xx responses.
      obs.info('crashes/report rejected', {'error': '$e'});
      return _json({'stored': false});
    }
  }

  /// Largest `POST /patches/crashes` body. The updater sends at most 16 frames
  /// (a few hundred bytes), so this is generous, and far under the 1 MiB that
  /// every other text endpoint allows an unauthenticated caller.
  static const int _maxCrashBodyBytes = 32 * 1024;

  /// Most frames accepted in one updater crash report (the updater sends 16).
  static const int _maxCrashFrames = 64;

  /// Most updater crash rows kept per app, release version and patch number.
  /// Past it a report answers 200 `stored: false` and nothing is inserted, so
  /// an unauthenticated caller who knows an `app_id` cannot grow the table
  /// without bound (retention is off by default).
  static const int _maxCrashRowsPerPatch = 1000;

  /// Backstop on updater crash rows per app, over all releases and patches.
  /// The per-patch cap is only as tight as the releases and patches that
  /// exist, so this bounds the whole app. Past it a report answers 200
  /// `stored: false, reason: capped`.
  static const int _maxCrashRowsPerApp = 20000;

  /// What the updater's `dedup_hash` is: lowercase hex SHA-256.
  static final RegExp _crashHashPattern = RegExp(r'^[0-9a-f]{64}$');

  static const Set<String> _crashImageKinds = {'release', 'vmcode', 'engine'};

  /// `POST /api/v1/patches/crashes` — the on-device updater's crash report.
  ///
  /// Unauthenticated, like `patches/check`, and bounded three ways: the global
  /// per-IP rate limits, a [_maxCrashBodyBytes] body cap with no raw body kept,
  /// at most [_maxCrashRowsPerPatch] stored rows per app, release version
  /// and patch number, and [_maxCrashRowsPerApp] per app. Unlike [_crashesReport] it answers
  /// honestly, because the updater tells the two kinds of failure apart: a
  /// 400, 413 or 422 makes it drop the report, anything else keeps it and
  /// retries. So a body that can never be stored (malformed, or for an app this
  /// server does not know) gets 422, and a stored or duplicate report gets 200
  /// `{stored: bool}`; `false` means it deduped.
  ///
  /// Body: `app_id`, `release_version`, `platform`, `arch`, `dedup_hash`
  /// (strings), `patch_number` (int), `frames` (`[{image_kind, pc_offset}]`,
  /// `image_kind` one of `release`, `vmcode`, `engine`), and optionally
  /// `exception_class_id`, `signal`, `timestamp` (ints). There is no
  /// `client_id`: the updater sends none, on purpose.
  Future<Response> _patchesCrashesReport(Request req) async {
    final raw = utf8.decode(
      await _collect(req.read(), max: _maxCrashBodyBytes),
      allowMalformed: true,
    );
    obs.info('patches/crashes', {'bytes': raw.length});

    Response refuse(String why) => _err(
      HttpStatus.unprocessableEntity,
      'unprocessable',
      'Crash report refused: $why',
    );

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return refuse('body is not JSON');
    }
    if (decoded is! Map) return refuse('body is not a JSON object');
    final Map<Object?, Object?> body = decoded;

    String? text(String k, {int max = 256}) {
      final v = body[k];
      return v is String && v.isNotEmpty && v.length <= max ? v : null;
    }

    int? integer(String k, {int min = 0, int max = 0x7fffffff}) {
      final v = body[k];
      return v is int && v >= min && v <= max ? v : null;
    }

    final appId = text('app_id');
    final releaseVersion = text('release_version');
    final platform = text('platform', max: 32);
    final arch = text('arch', max: 32);
    final dedupHash = text('dedup_hash', max: 64);
    final patchNumber = integer('patch_number');
    if (appId == null ||
        releaseVersion == null ||
        platform == null ||
        arch == null ||
        dedupHash == null ||
        patchNumber == null) {
      return refuse(
        'app_id, release_version, patch_number, platform, arch and '
        'dedup_hash are required',
      );
    }

    if (!_crashHashPattern.hasMatch(dedupHash)) {
      return refuse('dedup_hash must be 64 lowercase hex characters');
    }

    // Optional fields: absent or null is fine, present and wrong is not.
    bool bad(String k, int? parsed) => body[k] != null && parsed == null;
    final signal = integer('signal', max: 255);
    final exceptionClassId = integer('exception_class_id', min: -0x80000000);
    final timestamp = integer('timestamp', max: 0x7fffffffffffffff);
    if (bad('signal', signal) ||
        bad('exception_class_id', exceptionClassId) ||
        bad('timestamp', timestamp)) {
      return refuse('signal, exception_class_id or timestamp is out of range');
    }

    final frames = body['frames'];
    if (frames is! List || frames.length > _maxCrashFrames) {
      return refuse('frames must be a list of at most $_maxCrashFrames');
    }
    for (final f in frames) {
      if (f is! Map ||
          !_crashImageKinds.contains(f['image_kind']) ||
          f['pc_offset'] is! int ||
          (f['pc_offset'] as int) < 0) {
        return refuse('a frame needs image_kind and a non-negative pc_offset');
      }
    }

    if (await repo.appOrgId(appId) == null) return refuse('unknown app');
    // An archived app keeps nothing new; the report is not an error.
    if (await repo.appArchived(appId)) {
      return _json({'stored': false, 'reason': 'archived'});
    }
    // The release, and a non-zero patch on it, must exist: otherwise a caller
    // could multiply the caps below by inventing versions and patch numbers.
    // Patch number 0 is the unpatched release.
    final release = await repo.releaseByVersion(appId, releaseVersion);
    if (release == null) return refuse('unknown release');
    if (patchNumber != 0 &&
        !(await repo.patchesForRelease(
          release.id,
        )).any((p) => p.number == patchNumber)) {
      return refuse('unknown patch');
    }

    if (await repo.updaterCrashCount(appId, releaseVersion, patchNumber) >=
            _maxCrashRowsPerPatch ||
        await repo.updaterCrashCountForApp(appId) >= _maxCrashRowsPerApp) {
      return _json({'stored': false, 'reason': 'capped'});
    }

    final stored = await repo.insertCrashReport(
      // The structured columns hold everything; the body is not kept.
      raw: '',
      // Length-prefixed, so free text in one part cannot run into the next.
      dedupeKey: [
        'updater',
        appId,
        releaseVersion,
        '$patchNumber',
        // The updater's hash covers neither, so the same stack on another
        // platform or arch is a different crash.
        platform,
        arch,
        dedupHash,
      ].map((part) => '${part.length}:$part').join(),
      appId: appId,
      releaseVersion: releaseVersion,
      patchNumber: patchNumber,
      platform: platform,
      arch: arch,
      ts: timestamp,
      frames: jsonEncode([
        for (final f in frames.cast<Map>())
          {'image_kind': f['image_kind'], 'pc_offset': f['pc_offset']},
      ]),
      dedupHash: dedupHash,
      signal: signal,
      exceptionClassId: exceptionClassId,
    );
    return _json({'stored': stored, if (!stored) 'reason': 'duplicate'});
  }

  /// `GET /api/v1/apps/{appId}/crashes` — authenticated read for the console.
  ///
  /// `release_version` and `patch_number` narrow to the tuple a retained symbol
  /// set would be keyed by, which is how symbolication will find its inputs.
  Future<Response> _getCrashes(Request req, String appId) async {
    await _authorizeApp(req, appId);
    final q = req.url.queryParameters;
    final reports = await repo.crashReports(
      appId,
      releaseVersion: q['release_version'],
      patchNumber: int.tryParse(q['patch_number'] ?? ''),
      limit: int.tryParse(q['limit'] ?? '') ?? 100,
    );

    // Opt-in, because resolving means fetching, unzipping and DWARF-parsing a
    // symbol set per distinct patch in the page — fine for one crash, too slow
    // to impose on a list view that only wants counts and messages. Off by
    // default also keeps this response byte-identical to before.
    final wantSymbols = q['symbolicate'] == 'true';

    return _json({
      'crashes': [
        for (final r in reports)
          {
            'id': r['id'],
            'client_id': r['client_id'],
            'release_version': r['release_version'],
            'patch_number': r['patch_number'],
            'platform': r['platform'],
            'arch': r['arch'],
            'kind': r['kind'],
            'message': r['message'],
            'stack': r['stack'],
            // Set only on a report from the on-device updater
            // (`POST /patches/crashes`); null on one from `POST /crashes`.
            'frames': _crashFrames(r['frames']),
            'dedup_hash': r['dedup_hash'],
            'signal': r['signal'],
            'exception_class_id': r['exception_class_id'],
            if (wantSymbols)
              'stack_symbolicated': await _symbolicatedStack(appId, r),
            'ts': r['ts'],
            // Postgres hands back a DateTime here, SQLite a String. Normalize
            // so the wire shape does not depend on the backend.
            'received_at': r['received_at'] is DateTime
                ? (r['received_at']! as DateTime).toUtc().toIso8601String()
                : '${r['received_at']}',
          },
      ],
    });
  }

  /// A stored `frames` column as a list, or null when the report has none.
  static Object? _crashFrames(Object? stored) {
    if (stored is! String) return null;
    try {
      return jsonDecode(stored);
    } on FormatException {
      return null;
    }
  }

  /// The symbolicated form of one crash report's stack, or `null` when it
  /// cannot be resolved.
  ///
  /// Null is a normal outcome, not an error: a crash against a release (no
  /// patch number) has no retained symbol set, a patch built without
  /// `--split-debug-info` retained none, and symbols may simply not have been
  /// uploaded yet. The raw `stack` is always present alongside this, so the
  /// caller loses nothing when it is null.
  Future<String?> _symbolicatedStack(
    String appId,
    Map<String, Object?> report,
  ) async {
    final stack = report['stack'];
    final version = report['release_version'];
    final number = report['patch_number'];
    if (stack is! String || stack.isEmpty) return null;
    if (version is! String || number is! int) return null;

    final platform = report['platform'];
    if (platform is! String) return null;

    final release = await repo.releaseByVersion(appId, version);
    if (release == null) return null;

    final patches = await repo.patchesForRelease(release.id);
    PatchRow? patch;
    for (final p in patches) {
      if (p.number == number) {
        patch = p;
        break;
      }
    }
    if (patch == null) return null;

    final symbols = await repo.patchArtifact(patch.id, symbolsArch, platform);
    if (symbols == null || symbols.status != ArtifactStatus.verified) {
      return null;
    }

    return _symbolizer.symbolicate(
      stack: stack,
      symbols: symbols,
      arch: report['arch'] is String ? report['arch']! as String : null,
    );
  }

  Future<Response> _patchesEvents(Request req) async {
    final raw = await _readText(req);
    obs.info('patches/events', {'body': raw});
    try {
      final decoded = jsonDecode(raw);
      final e = (decoded is Map && decoded['event'] is Map)
          ? decoded['event'] as Map
          : (decoded as Map);
      final outcome = e['outcome'] as String?;
      final dedupe = eventDedupeKey(e);
      final inserted = await repo.insertEvent(
        raw: raw,
        dedupeKey: dedupe,
        appId: e['app_id'] as String?,
        clientId: e['client_id'] as String?,
        type: e['type'] as String?,
        patchNumber: e['patch_number'] as int?,
        platform: e['platform'] as String?,
        arch: e['arch'] as String?,
        releaseVersion: e['release_version'] as String?,
        ts: e['timestamp'] as int?,
        outcome: outcome,
        ambiguousAttemptCount: e['ambiguous_attempt_count'] as int?,
        bootFailureThreshold: e['boot_failure_threshold'] as int?,
        bootStartedAt: e['boot_started_at'] as int?,
        updaterRevision: e['updater_revision'] as String?,
      );
      if (!inserted) obs.info('duplicate event ignored');
    } catch (_) {
      // Malformed or unexpected events are still kept verbatim. If even that
      // fails (for example a NUL character in `raw` on Postgres), the event
      // can never be stored: refuse it permanently with 422. A 500 would make
      // the updater retry the same event forever and block its queue.
      try {
        await repo.insertEvent(raw: raw);
      } catch (error, st) {
        obs.error('patches/events: event could not be stored', error, st);
        return _err(
          HttpStatus.unprocessableEntity,
          'unprocessable',
          'Event could not be stored; do not retry it',
        );
      }
    }
    return Response(HttpStatus.noContent);
  }

  // ---- admin ----

  Future<Response> _admin(Request req, List<String> seg) async {
    // POST /admin/orgs/{orgId}/invitations?email=&role=  -> invite to an org
    if (req.method == 'POST' &&
        seg.length == 3 &&
        seg[0] == 'orgs' &&
        seg[2] == 'invitations') {
      final orgId = _pathId(seg[1], 'org id');
      _noteRequestedGrant(req, req.url.queryParameters['email']);
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      final email = req.url.queryParameters['email'];
      final role = _validRole(
        req.url.queryParameters['role'],
        orDefault: 'developer',
      );
      if (email == null) throw badRequest('email required');
      _audit(req)?.note(detail: {'role_after': role});
      await _requireEmailAllowedInOrg(orgId, email);
      final token = await repo.createInvitation(orgId, email, role);
      // `token` is deliberately absent from the audit event: presenting it
      // grants the role. The classifier fingerprints it on the accept and
      // revoke routes, which is what correlates the three rows.
      _audit(req)?.note(detail: {'invitation': credentialFingerprint(token)});
      // SMTP is optional in a self-host; return the accept link for delivery.
      return _json({
        'token': token,
        'email': email,
        'role': role,
        'accept_url':
            '${config.publicBaseUrl}/api/v1/invitations/$token/accept',
      });
    }
    // POST /admin/users?email=&name=  -> create user + issue an API key
    if (req.method == 'POST' && seg.length == 1 && seg[0] == 'users') {
      // Being authenticated is not enough. `upsertUser` returns the EXISTING
      // row on an email conflict, so this route hands the caller a working API
      // key for *any* address already registered — name the seeded owner and
      // you own the server. That escalation would undo every role and tenancy
      // check elsewhere in this file, so it is gated on being an operator.
      await _authorizeServerAdmin(req);
      final email = req.url.queryParameters['email'];
      if (email == null || email.isEmpty) throw badRequest('email required');
      final existing = await repo.userByEmail(email);
      final user = await repo.upsertUser(
        email,
        req.url.queryParameters['name'],
      );
      final key = await repo.createApiKey(user.id);
      // This route ISSUES A CREDENTIAL, and it returns the existing account on
      // an email conflict — so "was this a new account or a second key for one
      // that already existed?" is the question an incident asks first. The key
      // is recorded only as a fingerprint, which is enough to match a key
      // found in a CI config back to the request that issued it.
      _audit(req)?.note(
        target: email,
        detail: {
          'user_id': user.id,
          'account_existed': existing != null,
          'api_key_issued': credentialFingerprint(key),
        },
      );
      return _json({'user_id': user.id, 'email': user.email, 'api_key': key});
    }
    // POST /admin/apps/{appId}/collaborators?email=&role=
    if (req.method == 'POST' &&
        seg.length == 3 &&
        seg[0] == 'apps' &&
        seg[2] == 'collaborators') {
      final appId = seg[1];
      _noteRequestedGrant(req, req.url.queryParameters['email']);
      // Granting access is an admin action: a `developer` collaborator can
      // ship patches but must not be able to add or remove other people.
      await _authorizeAppAdmin(req, appId);
      final email = req.url.queryParameters['email'];
      final role = _validRole(
        req.url.queryParameters['role'],
        orDefault: 'developer',
      );
      if (email == null) throw badRequest('email required');
      _audit(req)?.note(detail: {'role_after': role});
      // The policy lives on the owning org, and a collaborator grant is a way
      // into that org's app — so it has to be checked here too, not just on the
      // invitation path. This is the case the upstream request is really about:
      // a personal account added straight onto a company app.
      final appOrgId = await repo.appOrgId(appId);
      if (appOrgId == null) throw notFound('No app $appId');
      _audit(req)?.note(orgId: appOrgId);
      await _requireEmailAllowedInOrg(appOrgId, email);
      final user = await repo.userByEmail(email);
      if (user == null) throw notFound('No user $email');
      // `addCollaborator` upserts, so this route silently CHANGES an existing
      // grant as well as creating one. Banking the previous role is what makes
      // a quiet privilege escalation legible after the fact.
      _audit(req)?.note(
        detail: {
          'user_id': user.id,
          'role_before': await repo.collaboratorRole(appId, user.id),
        },
      );
      await repo.addCollaborator(appId, user.id, role);
      return _json({'app_id': appId, 'user_id': user.id, 'role': role});
    }
    // POST /admin/apps/{appId}/patches/{patchId}/withdraw?channel=&rollback=
    // POST /admin/apps/{appId}/patches/{patchId}/rollout?channel=&percent=
    if (req.method == 'POST' &&
        seg.length == 5 &&
        seg[0] == 'apps' &&
        seg[2] == 'patches') {
      final appId = seg[1];
      final patchId = _pathId(seg[3], 'patch id');
      final action = seg[4];
      // /admin is dispatched outside the /api/v1/apps block, so it gets no
      // authorization for free — withdraw and rollout must check it here.
      await _authorizeApp(req, appId);
      final patch = await _ownedPatch(appId, patchId);
      final channelName = req.url.queryParameters['channel'] ?? 'stable';
      _audit(req)?.note(
        releaseId: patch.releaseId,
        patchNumber: patch.number,
        track: channelName,
      );
      final channel = await repo.channel(appId, channelName);
      if (channel == null) throw notFound('No channel $channelName');

      if (action == 'withdraw') {
        final rollback = req.url.queryParameters['rollback'] == 'true';
        final cp = await repo.activeChannelPatchForPatch(channel.id, patchId);
        if (cp == null) {
          throw conflict('Patch $patchId is not active on $channelName');
        }
        requireChannelPatchTransition(cp.status, ChannelPatchStatus.withdrawn);
        var restored = <Map<String, Object?>>[];
        // Every channel the rollback marked: the named one, then any other it
        // was withdrawn on.
        final channels = <String>[channel.name];
        if (rollback) {
          final outcome = await repo.withdrawRollbackAndRestore(
            channel.id,
            patchId,
          );
          for (final id in outcome.markedChannelIds) {
            final name = await _channelName(id);
            if (name != null && !channels.contains(name)) channels.add(name);
          }
          restored = await _reportRestored(req, patch, outcome.restored);
        } else {
          await repo.withdraw(channel.id, patchId, rollback: false);
        }
        _audit(req)?.note(
          detail: {
            'rollback': rollback,
            if (rollback) 'channels': channels,
            if (restored.isNotEmpty) 'restored': restored,
          },
        );
        return _json({
          'withdrawn': true,
          'patch_id': patchId,
          'rolled_back': rollback,
          if (rollback) 'channels': channels,
          'restored': restored,
        });
      }
      if (action == 'rollout') {
        // A whole percent from 0 to 100, or a multiple of 0.01 such as 12.5.
        final raw = req.url.queryParameters['percent'] ?? '100';
        final percent = num.tryParse(raw);
        // Range first: NaN, Infinity and 1e308 must be a 400, and `.round()`
        // of an infinite product throws.
        if (percent == null ||
            !(percent >= 0 && percent <= 100) ||
            (percent * 100 - (percent * 100).round()).abs() > 1e-6) {
          throw badRequest(
            'percent must be a number between 0 and 100, in steps of 0.01',
          );
        }
        final bps = (percent * 100).round();
        final cp = await repo.activeChannelPatchForPatch(channel.id, patchId);
        if (cp == null) {
          throw conflict('Patch $patchId is not active on $channelName');
        }
        await repo.setRollout(channel.id, patchId, bps);
        _audit(req)?.note(detail: {'percent': percentageOf(bps)});
        return _json({'patch_id': patchId, 'rollout': percentageOf(bps)});
      }
    }
    // ---- team read / manage ----

    // GET /admin/orgs/{orgId}/members
    if (req.method == 'GET' &&
        seg.length == 3 &&
        seg[0] == 'orgs' &&
        seg[2] == 'members') {
      final orgId = _pathId(seg[1], 'org id');
      if (!await repo.userInOrg(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org member',
        );
      }
      return _json({'members': await repo.orgMembers(orgId)});
    }
    // PATCH /admin/orgs/{orgId}/members/{userId}?role=
    if (req.method == 'PATCH' &&
        seg.length == 4 &&
        seg[0] == 'orgs' &&
        seg[2] == 'members') {
      final orgId = _pathId(seg[1], 'org id');
      final userId = _pathId(seg[3], 'user id');
      _noteRequestedGrant(req, null);
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      final role = _validRole(req.url.queryParameters['role']);
      // Both roles, banked before the gate below can refuse. "admin -> owner"
      // and "developer -> owner" are very different events, and the new value
      // alone cannot tell them apart.
      _audit(req)?.note(
        detail: {
          'role_before': await repo.memberRole(orgId, userId),
          'role_after': role,
        },
      );
      // Same "don't strand the org" rule the DELETE below enforces: demoting
      // the last owner/admin leaves nobody who can invite, manage members, or
      // (for the root org) issue API keys, with no recovery short of the
      // database. A near-miss like `Admin` or `ownr` used to be written
      // straight through, which is exactly how that happened.
      if (!_adminRoles.contains(role) &&
          await repo.userIsOrgAdmin(userId, orgId) &&
          await repo.orgAdminCount(orgId) <= 1) {
        throw conflict('Cannot demote the last owner/admin of the org');
      }
      await repo.setMemberRole(orgId, userId, role);
      return _json({'org_id': orgId, 'user_id': userId, 'role': role});
    }
    // DELETE /admin/orgs/{orgId}/members/{userId}
    if (req.method == 'DELETE' &&
        seg.length == 4 &&
        seg[0] == 'orgs' &&
        seg[2] == 'members') {
      final orgId = _pathId(seg[1], 'org id');
      final userId = _pathId(seg[3], 'user id');
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      // Don't strand the org: refuse to remove its last owner/admin.
      Map<String, Object?>? target;
      for (final x in await repo.orgMembers(orgId)) {
        if (x['user_id'] == userId) {
          target = x;
          break;
        }
      }
      final r = target?['role'];
      _audit(req)?.note(
        detail: {
          'role_before': r,
          if (target?['email'] case final String email) 'email': email,
        },
      );
      if (r is String &&
          _adminRoles.contains(r) &&
          await repo.orgAdminCount(orgId) <= 1) {
        throw conflict('Cannot remove the last owner/admin of the org');
      }
      await repo.removeMember(orgId, userId);
      return _json({'removed': true, 'org_id': orgId, 'user_id': userId});
    }
    // GET /admin/orgs/{orgId}/invitations
    if (req.method == 'GET' &&
        seg.length == 3 &&
        seg[0] == 'orgs' &&
        seg[2] == 'invitations') {
      final orgId = _pathId(seg[1], 'org id');
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      return _json({'invitations': await repo.orgInvitations(orgId)});
    }
    // GET  /admin/orgs/{orgId}/domains
    // PUT  /admin/orgs/{orgId}/domains?domains=example.com,example.org
    //
    // The org's email-domain allowlist. An empty `domains` clears the policy.
    if (seg.length == 3 &&
        seg[0] == 'orgs' &&
        seg[2] == 'domains' &&
        (req.method == 'GET' || req.method == 'PUT')) {
      final orgId = _pathId(seg[1], 'org id');
      // A no-op on the GET: that route is not a classified mutation, so there
      // is no scope to note onto.
      _audit(req)?.note(
        detail: {'domains_after': req.url.queryParameters['domains'] ?? ''},
      );
      // Reading is admin-only too: the allowlist names the company's mail
      // domains, which is not something a `developer` needs.
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      if (req.method == 'GET') {
        return _json({'domains': await repo.orgAllowedDomains(orgId)});
      }
      final raw = req.url.queryParameters['domains'] ?? '';
      final domains = parseDomainList(raw);
      // Before and after, banked ahead of the two gates below. This policy
      // governs who may be added to the org from then on, so a REFUSED change
      // is as worth seeing as an applied one.
      _audit(req)?.note(
        detail: {
          'domains_before': (await repo.orgAllowedDomains(orgId)).join(','),
          'domains_after': domains.join(','),
        },
      );
      // Refuse a policy that would lock out every current owner/admin: nobody
      // left could invite, and it is only ever a typo. Existing members keep
      // access either way, so this is about not stranding administration.
      if (domains.isNotEmpty) {
        final admins = (await repo.orgMembers(orgId))
            .where((m) => _adminRoles.contains(m['role']))
            .map((m) => (m['email'] as String?) ?? '')
            .toList();
        if (admins.isNotEmpty &&
            !admins.any((e) => emailAllowedByDomains(e, domains))) {
          throw conflict(
            'That policy would exclude every owner/admin of the org '
            '(${admins.join(', ')})',
          );
        }
      }
      // A non-empty request that parses to nothing is a malformed list, not a
      // request to clear — clearing is `?domains=`.
      if (domains.isEmpty && raw.trim().isNotEmpty) {
        throw badRequest('No valid domains in "$raw"');
      }
      await repo.setOrgAllowedDomains(orgId, domains);
      return _json({'org_id': orgId, 'domains': domains});
    }
    // DELETE /admin/orgs/{orgId}/invitations/{token}
    if (req.method == 'DELETE' &&
        seg.length == 4 &&
        seg[0] == 'orgs' &&
        seg[2] == 'invitations') {
      final orgId = _pathId(seg[1], 'org id');
      if (!await repo.userIsOrgAdmin(_uid(req), orgId)) {
        throw DomainException(
          HttpStatus.forbidden,
          'forbidden',
          'Not an org admin',
        );
      }
      // The invitation's own details, so a revocation says WHAT was revoked
      // rather than only that something was. Read before the delete; absent
      // when the token is unknown, which is itself worth seeing.
      final inv = await repo.invitation(seg[3]);
      _audit(req)?.note(
        detail: {
          if (inv?['email'] case final String email) 'email': email,
          if (inv?['role'] case final String role) 'role_before': role,
          'invitation_existed': inv != null,
        },
      );
      await repo.revokeInvitation(orgId, seg[3]);
      return _json({'revoked': true});
    }
    // GET /admin/apps/{appId}/collaborators
    if (req.method == 'GET' &&
        seg.length == 3 &&
        seg[0] == 'apps' &&
        seg[2] == 'collaborators') {
      final appId = seg[1];
      await _authorizeApp(req, appId);
      // `can_manage` mirrors what _authorizeAppAdmin will allow, so the
      // console can hide the add/remove controls instead of offering everyone
      // buttons that answer 403.
      return _json({
        'collaborators': await repo.appCollaborators(appId),
        'can_manage': await repo.userIsAppAdmin(_uid(req), appId),
      });
    }
    // DELETE /admin/apps/{appId}/collaborators/{userId}
    if (req.method == 'DELETE' &&
        seg.length == 4 &&
        seg[0] == 'apps' &&
        seg[2] == 'collaborators') {
      final appId = seg[1];
      await _authorizeAppAdmin(req, appId);
      final userId = _pathId(seg[3], 'user id');
      // Both the id the request named and the address behind it, so an
      // access-change history for an app reads as people rather than numbers.
      _audit(req)?.note(
        detail: {
          'user_id': userId,
          if ((await repo.userById(userId))?.email case final String email)
            'email': email,
          'role_before': await repo.collaboratorRole(appId, userId),
        },
      );
      await repo.removeCollaborator(appId, userId);
      return _json({'removed': true, 'user_id': userId});
    }

    // GET /admin/audit — the operator's read of the mutation trail.
    if (req.method == 'GET' && seg.length == 1 && seg[0] == 'audit') {
      return _auditQuery(req);
    }

    return _err(
      HttpStatus.notFound,
      'not_found',
      'No admin route /${loggedRequestPath(req.url)}',
    );
  }

  /// `GET /admin/audit` — reads the control-plane mutation trail.
  ///
  /// This endpoint is the acceptance criterion for the audit work: another
  /// operator must be able to answer "did anyone attempt to create, promote or
  /// withdraw a patch for release 142, and what happened?" without inferring it
  /// from database side effects. That is one call:
  ///
  ///     GET /admin/audit?release_id=142&operation=patch.create,patch.promote,patch.withdraw
  ///
  /// That query is the PRECISE one. The COMPLETE one is app-scoped:
  ///
  ///     GET /admin/audit?app_id=<app>&operation=patch.create,patch.promote,patch.withdraw
  ///
  /// because `release_id` and `patch_id` arrive in the request BODY on
  /// `patch.create` and `patch.promote`, and a request refused by
  /// authentication is never parsed — deliberately: buffering an
  /// unauthenticated body to decorate an audit event would be a
  /// denial-of-service surface on the one route that can reject at the header.
  /// Such an attempt still carries its operation and its app id, both taken
  /// from the path, so the app-scoped query sees it and the release-scoped one
  /// does not. Ask both.
  ///
  /// `ceiling` is always the current `MAX(id)` of the whole table, so a caller
  /// can snapshot it, run something it expects to write nothing, and then ask
  /// `?after=<ceiling>&operation=patch.create` — a claim that can be falsified,
  /// unlike "I looked and saw nothing".
  ///
  /// The identity and tenancy mutations are in the same trail, and answer the
  /// question that precedes "who shipped this?" — who was ALLOWED to:
  ///
  ///     GET /admin/audit?app_id=<app>&operation=app.collaborator.add,app.collaborator.remove
  ///     GET /admin/audit?org_id=1&operation=org.member.role,org.member.remove,org.invite
  ///     GET /admin/audit?target_kind=user&target=someone@example.com
  ///
  /// Role and policy changes bank both sides in `detail` (`role_before` /
  /// `role_after`, `domains_before` / `domains_after`), so a quiet privilege
  /// escalation is legible rather than merely present.
  ///
  /// Server-admin only. The trail names who shipped what, and a `developer`
  /// collaborator on one app has no business reading the whole deployment's.
  Future<Response> _auditQuery(Request req) async {
    await _authorizeServerAdmin(
      req,
      target: 'audit',
      what: 'Reading the audit log',
    );
    final q = req.url.queryParameters;
    final result = q['result'];
    if (result != null && !AuditResult.values.any((r) => r.name == result)) {
      throw badRequest(
        'result must be one of ${AuditResult.values.map((r) => r.name).join(', ')}',
      );
    }
    final targetKind = q['target_kind'];
    if (targetKind != null &&
        !AuditTargetKind.values.any((k) => k.wireName == targetKind)) {
      throw badRequest(
        'target_kind must be one of '
        '${AuditTargetKind.values.map((k) => k.wireName).join(', ')}',
      );
    }
    final events = await repo.auditEvents(
      appId: q['app_id'],
      releaseId: q['release_id'] == null
          ? null
          : _pathId(q['release_id']!, 'release_id'),
      patchId: q['patch_id'] == null
          ? null
          : _pathId(q['patch_id']!, 'patch_id'),
      orgId: q['org_id'] == null ? null : _pathId(q['org_id']!, 'org_id'),
      targetKind: targetKind,
      target: q['target'],
      requestId: q['request_id'],
      operations: (q['operation'] ?? '')
          .split(',')
          .map((o) => o.trim())
          .where((o) => o.isNotEmpty)
          .toList(),
      result: result,
      after: q['after'] == null ? null : _pathId(q['after']!, 'after'),
      since: _dateParam(q, 'since'),
      limit: int.tryParse(q['limit'] ?? '') ?? 100,
    );
    return _json({
      // Read AFTER the rows, so `ceiling` can never sit below an event this
      // same response already returned.
      'ceiling': await repo.auditCeiling(),
      'count': events.length,
      'events': events,
    });
  }

  // ---- patch assets (selfhost/ASSET_PATCHING.md) ----

  /// Refuses with 403 `app_archived` when [appId] is archived.
  Future<void> _requireAssetAppActive(String appId) async {
    if (await repo.appArchived(appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'app_archived',
        'App $appId is archived; unarchive it first',
      );
    }
  }

  /// The `supports_assets` gate of [release] for the asset route whose error
  /// codes start with [prefix] (`patch_asset_uploads` or `patch_asset_commit`):
  /// 403 `_not_enabled` for the global switch, 409
  /// `_unsupported_flutter_revision` for a revision not on the list.
  void _requireAssetSupport(ReleaseRow release, String prefix) {
    if (!config.patchAssetPatching) {
      throw DomainException(
        HttpStatus.forbidden,
        '${prefix}_not_enabled',
        'Asset patching is switched off on this server.',
      );
    }
    if (!config.supportsAssets(release.flutterRevision)) {
      throw DomainException(
        HttpStatus.conflict,
        '${prefix}_unsupported_flutter_revision',
        'Release ${release.version} was built with Flutter revision '
            '${release.flutterRevision ?? '(unrecorded)'}, which this server '
            'does not list as supporting asset patches.',
      );
    }
  }

  /// A JSON body whose parse failure is reported as [code] instead of the
  /// generic `bad_request`.
  Future<Map<String, dynamic>> _assetJsonBody(Request req, String code) async {
    try {
      return await _jsonBody(req);
    } on DomainException catch (e) {
      throw DomainException(HttpStatus.badRequest, code, e.message);
    }
  }

  /// `POST /apps/{app}/patches/{patch}/assets/uploads`: declares the blobs of a
  /// patch and opens one resumable session for each.
  Future<Response> _patchAssetUploads(
    Request req,
    String appId,
    int patchId,
  ) async {
    await _requireAssetAppActive(appId);
    const malformed = 'patch_asset_uploads_malformed_request_body';
    final body = await _assetJsonBody(req, malformed);
    DomainException bad(String message) =>
        DomainException(HttpStatus.badRequest, malformed, message);
    final raw = body['blobs'];
    if (raw is! List) throw bad('blobs must be a list');
    if (raw.length > config.patchAssetMaxEntries) {
      throw bad('At most ${config.patchAssetMaxEntries} blobs per patch');
    }
    final blobs = <({String hash, int size})>[];
    final largest = config.patchAssetMaxBytes < config.maxUploadBytes
        ? config.patchAssetMaxBytes
        : config.maxUploadBytes;
    for (final b in raw) {
      if (b is! Map) throw bad('Each blob must be an object');
      final hash = b['hash'];
      final size = b['size'];
      if (hash is! String || !isAssetHash(hash)) {
        throw bad('hash must be a lowercase SHA-256 hex string');
      }
      if (size is! int || size < 0) {
        throw bad('size must be a non-negative integer');
      }
      if (size == 0 && hash != emptyBlobHash) {
        throw bad('A 0-byte blob must have the SHA-256 of the empty string');
      }
      if (size > largest) {
        throw DomainException(
          HttpStatus.requestEntityTooLarge,
          'patch_asset_limit_exceeded',
          'Blob $hash is $size bytes, over the limit of $largest.',
        );
      }
      blobs.add((hash: hash, size: size));
    }
    final patch = await repo.patch(patchId);
    if (patch == null || patch.appId != appId) {
      throw DomainException(
        HttpStatus.notFound,
        'patch_asset_uploads_patch_not_found',
        'No patch $patchId on app $appId',
      );
    }
    final release = (await repo.release(patch.releaseId))!;
    _audit(req)?.note(
      releaseId: patch.releaseId,
      patchNumber: patch.number,
      detail: {'blobs': blobs.length},
    );
    _requireAssetSupport(release, 'patch_asset_uploads');
    final rows = await repo.declareAssetBlobs(
      patch,
      blobs,
      perPlatformCap: config.patchAssetMaxBytes,
      perPlatformBlobs: config.patchAssetMaxEntries,
    );
    return _json({
      'uploads': [
        for (final row in rows)
          {
            'hash': row.hash,
            'url': '${config.publicBaseUrl}/api/v1/uploads/${row.token}',
            'upload_method': 'resumable',
          },
      ],
    });
  }

  /// `POST /apps/{app}/patches/{patch}/assets/commit`: validates the manifest of
  /// one platform, builds its canonical bytes and stores them.
  Future<Response> _patchAssetCommit(
    Request req,
    String appId,
    int patchId,
  ) async {
    await _requireAssetAppActive(appId);
    const invalid = 'patch_asset_manifest_invalid';
    final body = await _assetJsonBody(req, invalid);
    DomainException bad(String message, [String code = invalid]) =>
        DomainException(HttpStatus.badRequest, code, message);
    DomainException tooMany(String code, String message) =>
        DomainException(HttpStatus.requestEntityTooLarge, code, message);

    final rawAssets = body['assets'];
    if (rawAssets is! Map || rawAssets.isEmpty) {
      throw bad('assets must be a non-empty object');
    }
    if (rawAssets.length > config.patchAssetMaxEntries) {
      throw tooMany(
        'patch_asset_entries_exceeded',
        '${rawAssets.length} assets, over the limit of '
            '${config.patchAssetMaxEntries}.',
      );
    }
    final rawSignature = body['hash_signature'];
    if (rawSignature != null && rawSignature is! String) {
      throw bad('hash_signature must be a string');
    }
    final supplied = (rawSignature as String?)?.isEmpty ?? true
        ? null
        : rawSignature as String;
    final rawPlatform = body['platform'];
    if (supplied != null && supplied.length > assetMaxSignatureLength) {
      throw bad('hash_signature is longer than $assetMaxSignatureLength');
    }
    if (rawPlatform != null && rawPlatform is! String) {
      throw bad('platform must be a string');
    }

    final entries = <String, AssetEntry>{};
    final folded = <String>{};
    final sizes = <String, int>{};
    for (final MapEntry(:key, :value) in rawAssets.entries) {
      if (key is! String) throw bad('Asset keys must be strings');
      final problem = assetKeyProblem(key);
      if (problem != null) throw bad('Asset key "$key": $problem');
      if (!folded.add(key.toLowerCase())) {
        throw bad(
          'Asset key "$key" collides with another key when case is '
          'ignored',
        );
      }
      if (value is! Map) throw bad('Asset "$key" must be an object');
      final hash = value['hash'];
      final size = value['size'];
      final encoding = value['encoding'] ?? assetEncodingWhole;
      if (hash is! String || !isAssetHash(hash)) {
        throw bad('Asset "$key": hash must be a lowercase SHA-256 hex string');
      }
      if (size is! int || size < 0) {
        throw bad('Asset "$key": size must be a non-negative integer');
      }
      if (encoding != assetEncodingWhole) {
        throw bad('Asset "$key": encoding must be "$assetEncodingWhole"');
      }
      if (sizes.putIfAbsent(hash, () => size) != size) {
        throw bad('Blob $hash is listed with two different sizes');
      }
      entries[key] = AssetEntry(
        hash: hash,
        size: size,
        encoding: encoding as String,
      );
    }

    final patch = await repo.patch(patchId);
    if (patch == null || patch.appId != appId) {
      throw DomainException(
        HttpStatus.notFound,
        'patch_asset_commit_patch_not_found',
        'No patch $patchId on app $appId',
      );
    }
    final release = (await repo.release(patch.releaseId))!;
    _audit(req)?.note(
      releaseId: patch.releaseId,
      patchNumber: patch.number,
      detail: {'assets': entries.length},
    );
    _requireAssetSupport(release, 'patch_asset_commit');

    // Which platform this manifest is for.
    final platforms = await repo.patchPlatforms(patchId);
    final String platform;
    if (rawPlatform != null) {
      if (!assetPlatforms.contains(rawPlatform) ||
          !platforms.contains(rawPlatform)) {
        throw bad(
          'Patch $patchId has no $rawPlatform artifacts.',
          'patch_asset_commit_platform_unknown',
        );
      }
      platform = rawPlatform as String;
    } else if (platforms.length == 1) {
      platform = platforms.single;
    } else {
      throw bad(
        platforms.isEmpty
            ? 'Patch $patchId has no artifacts yet; upload them first.'
            : 'Patch $patchId carries ${(platforms.toList()..sort()).join(', ')}; '
                  'name the platform.',
        'patch_asset_commit_platform_required',
      );
    }
    _audit(req)?.note(detail: {'platform': platform});

    final manifest = buildCanonicalManifest(entries);
    if (manifest.assetBytes > config.patchAssetMaxBytes) {
      throw tooMany(
        'patch_asset_limit_exceeded',
        'The unique blobs total ${manifest.assetBytes} bytes, over the limit '
            'of ${config.patchAssetMaxBytes}.',
      );
    }
    if (manifest.deviceBytes > config.patchAssetDeviceMaxBytes) {
      throw tooMany(
        'patch_asset_device_bytes_exceeded',
        'The assets total ${manifest.deviceBytes} bytes on the device, over '
            'the limit of ${config.patchAssetDeviceMaxBytes}.',
      );
    }

    final hashSignature = await _assetManifestSignature(
      patch,
      platform,
      manifest.hash,
      supplied,
    );
    final row = await repo.commitAssetManifest(
      patch,
      platform,
      entries,
      manifest,
      hashSignature: hashSignature,
      putObject: store.put,
      deleteObject: store.delete,
      objectSize: (key) async {
        try {
          return await store.size(key);
        } on Object {
          return null;
        }
      },
    );
    return _json({
      'hash': row.hash,
      'hash_signature': row.hashSignature,
      'asset_bytes': row.assetBytes,
      'platform': row.platform,
    });
  }

  /// The signature stored with a manifest of [platform], by how the release's
  /// build on that platform was signed (see [_patchHashSignature]). The
  /// customer's own key is never on the server, so a supplied signature of a
  /// customer-signed release is stored as sent, not verified.
  Future<String?> _assetManifestSignature(
    PatchRow patch,
    String platform,
    String hash,
    String? supplied,
  ) async {
    final signing = (await repo.releaseSigning(patch.releaseId))[platform];
    switch (signing?.mode) {
      case 'managed':
        if (supplied != null) {
          throw badRequestCode(
            'patch_asset_commit_signature_on_managed_release',
            'This release is signed with a Shorebird-managed key, and the '
                'server signs its patches; do not send hash_signature.',
          );
        }
        final signer = _patchSigner;
        if (signer == null) {
          throw DomainException(
            HttpStatus.serviceUnavailable,
            'patch_asset_commit_signing_unavailable',
            'Managed patch signing is not configured on this server: set '
                'PATCH_SIGNING_KEY_SECRET.',
          );
        }
        try {
          final key = await repo.signingKeyById(signing!.keyId!);
          if (key == null) {
            throw StateError('signing key ${signing.keyId} gone');
          }
          return await signer.signHash(key.privateKeyEncrypted, hash);
        } on Object catch (e, st) {
          obs.error('asset manifest signing failed (patch ${patch.id})', e, st);
          throw DomainException(
            HttpStatus.failedDependency,
            'patch_asset_commit_signing_error',
            'The server could not sign the asset manifest.',
          );
        }
      case 'customer':
        if (supplied == null) {
          throw badRequestCode(
            'patch_signature_missing',
            'This release was signed with the customer\'s own key, so its '
                'asset manifest must carry a hash_signature.',
          );
        }
        return supplied;
      default:
        // A release built without signing stores no signature, whatever the
        // client sent.
        return null;
    }
  }

  static DomainException badRequestCode(String code, String message) =>
      DomainException(HttpStatus.badRequest, code, message);

  /// The `PUT /uploads/{token}` of a patch-asset blob: the same resumable
  /// contract as an artifact's, over a blob row. The declared size is the whole
  /// contract, and the blob is verified against its hash when every byte is in.
  /// A `bytes */0` query (an empty blob) completes the upload.
  Future<Response> _assetBlobUpload(Request req, AssetBlobRow blob) async {
    final patch = await repo.patch(blob.patchId);
    final appId = patch?.appId;
    _audit(req)?.note(
      appId: appId,
      patchId: blob.patchId,
      detail: {'blob_hash': blob.hash, 'size': blob.size},
    );
    if (appId == null || !await repo.userCanAccessApp(_uid(req), appId)) {
      throw DomainException(
        HttpStatus.forbidden,
        'forbidden',
        'No access to this blob',
      );
    }
    final cr = parseContentRange(req.headers[HttpHeaders.contentRangeHeader]);
    if (cr == null) throw badRequest('Missing/invalid Content-Range');
    if (cr.total != blob.size) {
      throw badRequest(
        'Content-Range total ${cr.total} differs from the declared size '
        '${blob.size}',
      );
    }
    var cur = blob;
    if (cur.verified) {
      await req.read().drain<void>();
      return Response(HttpStatus.ok);
    }

    if (cr.isQuery) {
      await req.read().drain<void>();
      // A commit is running: wait for it, never start a second one.
      final deadline = DateTime.now().add(inFlightWait);
      while (cur.status == 'uploading') {
        if (!DateTime.now().isBefore(deadline)) throw _commitInProgress();
        await Future<void>.delayed(const Duration(milliseconds: 250));
        cur = await repo.assetBlobByToken(blob.token) ?? cur;
      }
      if (cur.verified) return Response(HttpStatus.ok);
      _requireBlobPending(cur);
      final staged = store.stagedSize(blob.token);
      // Nothing to wait for: an empty blob completes on its query, and so does
      // one whose bytes are all staged but whose commit never ran.
      if (cur.size == 0 || (staged > 0 && staged >= cur.size)) {
        return _commitAssetBlob(cur, staged);
      }
      return _resumeIncomplete(staged);
    }

    _requireBlobPending(cur);
    // Spooled to a scratch file as it arrives: memory stays at one read chunk
    // whatever the blob's size. The scratch file joins the staged bytes only
    // after the row is re-read, as the buffered body used to.
    final SpooledChunk chunk;
    try {
      chunk = await store.spoolChunk(
        req.read(),
        max: blob.size > cr.start ? blob.size - cr.start : 0,
      );
    } on SpoolLimitExceeded {
      throw _tooLarge(blob.size);
    } on TimeoutException {
      throw DomainException(
        HttpStatus.requestTimeout,
        'upload_stalled',
        'The upload body stopped arriving',
      );
    }
    try {
      if (cr.start + chunk.length > blob.size) throw _tooLarge(blob.size);
      final again = await repo.assetBlobByToken(blob.token);
      if (again != null && again.verified) {
        await chunk.discard();
        return Response(HttpStatus.ok);
      }
      if (again == null || again.status != 'pending') {
        throw conflict('Upload token not reusable (a commit is running)');
      }
    } on Object {
      await chunk.discard();
      rethrow;
    }
    try {
      await store.stageSpooled(blob.token, cr.start, chunk);
    } on StagingBusy {
      throw conflict('Upload token not reusable (a commit is running)');
    }
    final received = store.stagedSize(blob.token);
    if (received < blob.size) {
      _audit(req)?.note(detail: {'complete': false, 'staged_bytes': received});
      return _resumeIncomplete(received);
    }
    if (received > blob.size) {
      store.discardStaged(blob.token);
      throw badRequest('Blob is larger than the declared size');
    }
    _audit(req)?.note(detail: {'complete': true, 'staged_bytes': received});
    return _commitAssetBlob(blob, received);
  }

  void _requireBlobPending(AssetBlobRow blob) {
    if (blob.status != 'pending') {
      throw conflict(
        'Upload token not reusable (status ${blob.status}); request a new '
        'session from assets/uploads',
      );
    }
  }

  /// Commits the staged bytes of [blob] to the store and verifies them against
  /// the declared hash and size.
  Future<Response> _commitAssetBlob(AssetBlobRow blob, int received) async {
    if (!await repo.claimAssetBlob(blob.id)) {
      if ((await repo.assetBlobByToken(blob.token))?.verified ?? false) {
        return Response(HttpStatus.ok);
      }
      throw conflict('Upload token not reusable (already in use)');
    }
    try {
      if (blob.size == 0) {
        await store.put(blob.storageKey, const <int>[]);
      } else {
        await store.commitStaged(blob.token, blob.storageKey);
      }
    } on Object catch (e, st) {
      obs.error('asset blob store write failed (blob ${blob.id})', e, st);
      // The staged bytes are complete and stay, so a status query retries only
      // the commit.
      await repo.settleAssetBlob(blob.id, 'pending');
      rethrow;
    }
    final reason = await store.verify(
      blob.storageKey,
      blob.hash,
      blob.size,
      checkHash: true,
    );
    if (reason != null) {
      if (await repo.settleAssetBlob(blob.id, 'failed')) {
        await _deleteObjects([blob.storageKey]);
      }
      store.discardStaged(blob.token);
      throw badRequest('Blob verification failed: $reason');
    }
    if (!await repo.settleAssetBlob(blob.id, 'verified')) {
      // A declare reopened the row (this commit looked crashed) while it ran.
      // The object is verified, so say so only after the row agrees.
      if (!((await repo.assetBlobByToken(blob.token))?.verified ?? false)) {
        throw conflict('The upload was reset while it was committing; retry');
      }
    }
    store.discardStaged(blob.token);
    obs.info('asset blob verified', {'blob': blob.id, 'bytes': received});
    return Response(HttpStatus.ok);
  }

  Response _assetNotFound() => _err(
    HttpStatus.notFound,
    'not_found',
    'Not found',
  ).change(headers: {HttpHeaders.cacheControlHeader: _downloadCacheControl});

  static final _digits = RegExp(r'^\d{1,18}$');

  /// `GET /patch-assets/{patch}/{platform}/{channel}/{exp}/{sig}/blobs/{hash}`
  /// and `.../manifest.json`. [rest] is the path after `patch-assets`.
  ///
  /// Every segment is validated before it reaches a lookup, a storage key or a
  /// file path. The signature proves the URL was minted by this server for that
  /// patch, platform and channel; the deployment is then re-checked on every
  /// request, so a rollback, a switched-off revision or an archived app stops
  /// serving at once.
  Future<Response> _patchAssetDownload(Request req, List<String> rest) async {
    final isBlob = rest.length == 7 && rest[5] == 'blobs';
    final isManifest = rest.length == 6 && rest[5] == 'manifest.json';
    if (!isBlob && !isManifest) return _assetNotFound();
    final platform = rest[1];
    final hash = isBlob ? rest[6] : null;
    if (!_digits.hasMatch(rest[0]) ||
        !assetPlatforms.contains(platform) ||
        !_digits.hasMatch(rest[2]) ||
        !_digits.hasMatch(rest[3]) ||
        (isBlob && !isAssetHash(hash!))) {
      return _assetNotFound();
    }
    final patchId = int.parse(rest[0]);
    final channelId = int.parse(rest[2]);
    final exp = int.parse(rest[3]);
    if (!_signer.validPatchAssets(patchId, platform, channelId, exp, rest[4])) {
      return _err(
        HttpStatus.forbidden,
        'forbidden',
        'Invalid or expired URL',
      ).change(
        headers: {HttpHeaders.cacheControlHeader: _downloadCacheControl},
      );
    }
    final patch = await repo.patch(patchId);
    if (patch == null || patch.status != PatchStatus.ready) {
      return _assetNotFound();
    }
    if (await repo.appArchived(patch.appId)) return _assetNotFound();
    final channel = await repo.channelById(channelId);
    if (channel == null || channel.deleted || channel.appId != patch.appId) {
      return _assetNotFound();
    }
    final release = await repo.release(patch.releaseId);
    if (release == null || !config.supportsAssets(release.flutterRevision)) {
      return _assetNotFound();
    }
    if (!await repo.channelServesPatchPlatform(channelId, patchId, platform)) {
      return _assetNotFound();
    }
    final manifest = await repo.assetManifest(patchId, platform);
    if (manifest == null) return _assetNotFound();
    final key = isBlob
        ? await repo.manifestBlobKey(patchId, platform, hash!)
        : manifest.storageKey;
    if (key == null) return _assetNotFound();

    final presigned = store.presignGet(key, config.downloadUrlTtl);
    if (presigned != null) {
      return Response.found(
        presigned,
        headers: {HttpHeaders.cacheControlHeader: _downloadCacheControl},
      );
    }
    return _streamObject(
      req,
      key,
      isBlob ? 'application/octet-stream' : 'application/json',
    );
  }

  /// Streams the object at [key] with `Range` support and no caching.
  Future<Response> _streamObject(
    Request req,
    String key,
    String contentType,
  ) async {
    if (!await store.exists(key)) return _assetNotFound();
    final total = await store.size(key);
    final rangeHeader = req.headers[HttpHeaders.rangeHeader];
    final parsed = rangeHeader == null
        ? const ParsedRange(RangeOutcome.ignore)
        : parseByteRange(rangeHeader, total);
    if (parsed.outcome == RangeOutcome.unsatisfiable) {
      return Response(
        HttpStatus.requestedRangeNotSatisfiable,
        headers: {
          HttpHeaders.contentRangeHeader: 'bytes */$total',
          HttpHeaders.cacheControlHeader: _downloadCacheControl,
        },
      );
    }
    if (parsed.outcome == RangeOutcome.partial) {
      final range = parsed.range!;
      return Response(
        HttpStatus.partialContent,
        body: await store.openRead(
          key,
          offset: range.start,
          length: range.length,
        ),
        headers: {
          HttpHeaders.contentTypeHeader: contentType,
          HttpHeaders.acceptRangesHeader: 'bytes',
          HttpHeaders.cacheControlHeader: _downloadCacheControl,
          HttpHeaders.contentRangeHeader:
              'bytes ${range.start}-${range.end}/$total',
          HttpHeaders.contentLengthHeader: '${range.length}',
        },
      );
    }
    return Response.ok(
      await store.openRead(key),
      headers: {
        HttpHeaders.contentTypeHeader: contentType,
        HttpHeaders.acceptRangesHeader: 'bytes',
        HttpHeaders.cacheControlHeader: _downloadCacheControl,
        HttpHeaders.contentLengthHeader: '$total',
      },
    );
  }

  /// The `asset_manifest` a patch check offers for [platform]: the manifest's
  /// hash and signature, and URLs signed for this patch, platform and channel.
  Map<String, Object?> _assetManifestJson(
    AssetManifestRow manifest,
    int channelId,
  ) {
    final s = _signer.signPatchAssets(
      manifest.patchId,
      manifest.platform,
      channelId,
      DateTime.now().add(config.patchAssetUrlTtl),
    );
    final prefix =
        '${config.publicBaseUrl}/api/v1/patch-assets/${manifest.patchId}/'
        '${manifest.platform}/$channelId/${s.exp}/${s.sig}';
    return {
      'manifest_url':
          store
              .presignGet(manifest.storageKey, config.downloadUrlTtl)
              ?.toString() ??
          '$prefix/manifest.json',
      'blob_base_url': '$prefix/blobs',
      'hash': manifest.hash,
      'hash_signature': manifest.hashSignature,
    };
  }

  // ---- signed URLs ----

  String _signedUrl(String token) {
    final s = _signer.sign(token, DateTime.now().add(config.downloadUrlTtl));
    return '${config.publicBaseUrl}/download/$token?exp=${s.exp}&sig=${s.sig}';
  }

  bool _validSignedUrl(String token, String? exp, String? sig) =>
      _signer.valid(token, exp, sig);

  // ---- helpers ----

  Map<String, Object?> _registerJson(
    ArtifactRow art, {
    required bool releaseKey,
  }) => {
    'id': art.id,
    if (releaseKey) 'release_id': art.ownerId else 'patch_id': art.ownerId,
    'arch': art.arch,
    'platform': art.platform,
    'hash': art.hash,
    'size': art.size,
    'url': '${config.publicBaseUrl}/api/v1/uploads/${art.token}',
    'upload_method': config.uploadMethod,
  };

  /// A release as upstream's `Release.fromJson` reads it: `platforms` is
  /// required there (a non-null map), `platform_statuses` is the deprecated
  /// form older CLIs still read. `signing_mode` is reported only for a platform
  /// whose artifacts said how they were signed.
  Future<Map<String, Object?>> _releaseJson(ReleaseRow r) async {
    final signing = await repo.releaseSigning(r.id);
    return {
      'platforms': {
        for (final e in r.platformStatuses.entries)
          e.key: {
            'status': e.value,
            if (signing[e.key] != null) 'signing_mode': signing[e.key]!.mode,
          },
      },
      'id': r.id,
      'app_id': r.appId,
      'version': r.version,
      'flutter_revision': r.flutterRevision,
      'flutter_version': r.flutterVersion,
      'display_name': r.displayName,
      'platform_statuses': r.platformStatuses,
      'created_at': r.createdAt,
      'updated_at': r.updatedAt,
      'notes': r.notes,
      // Extra key the pinned CLI ignores (its DTOs parse field by field), so the
      // console and any operator tooling can read build provenance without a
      // second round trip.
      'metadata': r.metadata,
      // Computed at read time from the server's config, never stored.
      'supports_assets': config.supportsAssets(r.flutterRevision),
      'asset_max_bytes': config.patchAssetMaxBytes,
    };
  }

  /// Ceiling on any body we turn into a String. Every payload at these
  /// endpoints is a small control-plane document; `readAsString` on its own has
  /// no ceiling at all, and several of these routes are public, so an
  /// unauthenticated POST could pin arbitrary heap (worse than the raw bytes:
  /// UTF-8 decoding to a Dart String roughly doubles it).
  static const int _maxTextBodyBytes = 1 << 20; // 1 MiB

  /// Artifact registration sends a handful of fields plus one file.
  static const int _maxMultipartParts = 32;

  /// `allowMalformed` because strict UTF-8 decoding throws a FormatException
  /// on bytes the client chose — another client-triggerable 500. Invalid
  /// sequences become U+FFFD, and the JSON/form parse downstream then fails
  /// with a 400 like any other bad body.
  Future<String> _readText(Request req) async => utf8.decode(
    await _collect(req.read(), max: _maxTextBodyBytes),
    allowMalformed: true,
  );

  Future<Map<String, dynamic>> _jsonBody(Request req) async {
    final s = await _readText(req);
    if (s.isEmpty) return {};
    final Object? decoded;
    try {
      decoded = jsonDecode(s);
    } on FormatException {
      throw badRequest('Body is not valid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw badRequest('Body must be a JSON object');
    }
    return decoded;
  }

  // Body-field readers. These values arrive straight off the wire, so a
  // missing or wrong-typed one is a client error. A raw `as` cast instead
  // throws a TypeError that escapes as a 500 plus a logged stack trace — which
  // any caller could trigger at will with `{"release_id": "1"}`. Same defect
  // class as the non-numeric path segments [_pathId] handles.

  static int _intField(Map<String, dynamic> body, String key) =>
      _optIntField(body, key) ?? (throw badRequest('$key is required'));

  static int? _optIntField(Map<String, dynamic> body, String key) {
    final v = body[key];
    if (v == null) return null;
    if (v is int) return v;
    throw badRequest('$key must be an integer');
  }

  static String _stringField(Map<String, dynamic> body, String key) =>
      _optStringField(body, key) ?? (throw badRequest('$key is required'));

  /// The multipart equivalent of [_stringField]. A bare `fields['arch']!` is
  /// the same client-triggerable 500 as a raw body cast: post an artifact
  /// registration without the part and the null-check throws.
  static String _requiredField(Map<String, String> fields, String key) =>
      fields[key] ?? (throw badRequest('Missing form field "$key"'));

  static String? _optStringField(Map<String, dynamic> body, String key) {
    final v = body[key];
    if (v == null) return null;
    if (v is String) return v;
    throw badRequest('$key must be a string');
  }

  Response _json(Object data) => _jsonRaw(jsonEncode(data));

  Response _jsonRaw(String body) => Response.ok(
    body,
    headers: {HttpHeaders.contentTypeHeader: 'application/json'},
  );

  Response _err(int status, String code, String message) => Response(
    status,
    body: jsonEncode({'code': code, 'message': message}),
    headers: {HttpHeaders.contentTypeHeader: 'application/json'},
  );

  Future<(Map<String, String>, ({String name, List<int> bytes})?)>
  _parseMultipart(Request req) async {
    final contentType = req.headers['content-type'] ?? '';
    final boundary = _boundary(contentType);
    final fields = <String, String>{};
    ({String name, List<int> bytes})? file;
    if (boundary == null) return (fields, file);
    // Per-part caps alone bound nothing: a body of many parts, or many small
    // fields, is unbounded in aggregate. Every real request here is a handful
    // of fields plus one file.
    var remaining = config.maxUploadBytes;
    var parts = 0;
    await for (final part in MimeMultipartTransformer(
      boundary,
    ).bind(req.read())) {
      if (++parts > _maxMultipartParts) {
        throw badRequest('Too many multipart parts (max $_maxMultipartParts)');
      }
      final disposition = part.headers['content-disposition'] ?? '';
      final name = _dispositionParam(disposition, 'name');
      final filename = _dispositionParam(disposition, 'filename');
      final bytes = await _collect(part, max: remaining);
      remaining -= bytes.length;
      if (filename != null) {
        file = (name: name ?? 'file', bytes: bytes);
      } else if (name != null) {
        // Lenient for the same reason as [_readText]: a malformed byte in a
        // form field is a 400 from whatever consumes it, not a 500 here.
        fields[name] = utf8.decode(bytes, allowMalformed: true);
      }
    }
    return (fields, file);
  }

  String? _boundary(String contentType) {
    final idx = contentType.indexOf('boundary=');
    if (idx == -1) return null;
    var b = contentType.substring(idx + 'boundary='.length);
    final semi = b.indexOf(';');
    if (semi != -1) b = b.substring(0, semi);
    if (b.length >= 2 && b.startsWith('"') && b.endsWith('"')) {
      b = b.substring(1, b.length - 1);
    }
    return b;
  }

  String? _dispositionParam(String disposition, String key) =>
      RegExp('$key="([^"]*)"').firstMatch(disposition)?.group(1);

  Future<List<int>> _collect(Stream<List<int>> s, {int? max}) async {
    final b = BytesBuilder();
    await for (final chunk in s) {
      b.add(chunk);
      // Cap mid-stream so an oversized (or dishonestly-sized) upload can't
      // exhaust memory before a Content-Length check would catch it.
      if (max != null && b.length > max) throw _tooLarge(max);
    }
    return b.takeBytes();
  }

  /// Consumes and discards [s], enforcing [max] without retaining a byte of
  /// it. Use wherever the payload is unwanted; [_collect] buffers first, which
  /// makes the cap a memory *reservation* rather than a limit.
  Future<int> _drain(Stream<List<int>> s, {required int max}) async {
    var received = 0;
    await for (final chunk in s) {
      received += chunk.length;
      if (received > max) throw _tooLarge(max);
    }
    return received;
  }

  static DomainException _tooLarge(int max) => DomainException(
    HttpStatus.requestEntityTooLarge,
    'payload_too_large',
    'Upload exceeds the maximum size of $max bytes',
  );
}

/// A thin, self-contained admin page. Public HTML (no secrets embedded); the
/// operator pastes an API key which the page sends as a bearer to the JSON API.
const _adminHtml = r'''
<!doctype html><html><head><meta charset="utf-8"><title>code_push_server admin</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
 body{font:14px/1.5 system-ui,sans-serif;margin:2rem;max-width:900px;color:#222}
 h1{font-size:1.3rem} input{padding:.4rem;font:inherit} button{padding:.4rem .8rem;font:inherit;cursor:pointer}
 table{border-collapse:collapse;width:100%;margin:.5rem 0} th,td{border:1px solid #ddd;padding:.3rem .5rem;text-align:left}
 .app{border:1px solid #ccc;border-radius:8px;padding:1rem;margin:1rem 0} .muted{color:#888} code{background:#f4f4f4;padding:.1rem .3rem;border-radius:4px}
</style></head><body>
<h1>code_push_server — admin</h1>
<p>API key: <input id="key" size="60" placeholder="sb_api_..."> <button onclick="load()">Load</button></p>
<div id="out" class="muted">Enter an API key and click Load.</div>
<script>
async function api(p){const r=await fetch(p,{headers:{Authorization:'Bearer '+document.getElementById('key').value}});if(!r.ok)throw new Error(p+' -> '+r.status);return r.json();}
function esc(s){return String(s).replace(/[&<>]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;'}[c]));}
async function load(){
 const out=document.getElementById('out'); out.textContent='Loading...';
 try{
  const {apps}=await api('/api/v1/apps');
  if(!apps.length){out.textContent='No apps.';return;}
  let html='';
  for(const a of apps){
   const m=await api('/api/v1/apps/'+a.app_id+'/metrics');
   html+='<div class="app"><b>'+esc(a.display_name)+'</b> <code>'+esc(a.app_id)+'</code>'
    +'<div class="muted">latest release '+esc(a.latest_release_version||'—')+', latest patch '+esc(a.latest_patch_number??'—')+'</div>'
    +'<div>events: '+esc(m.total_events)+' · unique clients: '+esc(m.unique_clients)+'</div>';
   if(m.patches&&m.patches.length){
    html+='<table><tr><th>patch</th><th>downloads</th><th>installs</th><th>unique clients</th></tr>';
    for(const p of m.patches){html+='<tr><td>'+esc(p.patch_number)+'</td><td>'+esc(p.downloads)+'</td><td>'+esc(p.installs)+'</td><td>'+esc(p.unique_clients)+'</td></tr>';}
    html+='</table>';
   } else { html+='<div class="muted">no patch events yet</div>'; }
   html+='</div>';
  }
  out.innerHTML=html;
 }catch(e){out.textContent='Error: '+e.message;}
}
</script></body></html>
''';

/// Fixed-window in-memory rate limiter, keyed by bearer token or client IP.
///
/// Buckets from closed windows are swept as the window rolls over. Without
/// that the map grows one entry per distinct IP forever, which is unbounded
/// memory driven entirely by unauthenticated traffic.
class _RateLimiter {
  final Map<String, (int windowStart, int count)> _buckets = {};
  int _lastSweptWindow = 0;

  bool allow(String key, int perMinute) {
    final nowMin = DateTime.now().millisecondsSinceEpoch ~/ 60000;
    if (nowMin != _lastSweptWindow) {
      _lastSweptWindow = nowMin;
      _buckets.removeWhere((_, v) => v.$1 < nowMin);
    }
    final entry = _buckets[key];
    if (entry == null || entry.$1 != nowMin) {
      _buckets[key] = (nowMin, 1);
      return true;
    }
    if (entry.$2 >= perMinute) return false;
    _buckets[key] = (nowMin, entry.$2 + 1);
    return true;
  }
}

/// Builds the dedupe key for a device event.
///
/// Extracted and public so the collision rule below can be tested directly —
/// asserting it through a repository call would only prove the database keeps
/// two rows with two different keys, not that this function PRODUCES two
/// different keys, which is the actual regression.
String eventDedupeKey(Map<dynamic, dynamic> e) {
  final outcome = e['outcome'] as String?;
  return [
    e['client_id'],
    e['app_id'],
    e['release_version'],
    e['patch_number'],
    e['type'],
    e['timestamp'],
    // Boot-lifecycle events carry SEVERAL distinct outcomes for one patch, and
    // two can legitimately land in the same second — an `ambiguous_boot_retry`
    // at init and the `recovered_after_ambiguity` from that same launch's
    // success. Without `outcome` in the key those collide and the RECOVERY is
    // dropped as a duplicate, biasing P(recovery | first ambiguity) downward:
    // the one metric the retry threshold is meant to be judged on.
    //
    // Appended only when present, so every pre-existing event type keeps a
    // byte-identical key and nothing is re-accepted on upgrade.
    if (outcome != null) outcome,
  ].join('|');
}
