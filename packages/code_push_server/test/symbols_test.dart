// Debug-symbols (SBSY) upload routes: register, resumable PUT, auth, limits,
// replacement and cleanup.
import 'dart:convert';
import 'dart:io';

import 'package:code_push_server/src/api.dart';
import 'package:code_push_server/src/artifact_store.dart';
import 'package:code_push_server/src/config.dart';
import 'package:code_push_server/src/repository.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'support.dart';

const _key = 'sb_api_selfhost_dev';

void main() {
  late Directory tmp;
  late Repository repo;
  late Config config;
  late Api api;
  late ArtifactStore store;

  Future<void> boot({int? maxSymbolsBytes}) async {
    tmp = Directory.systemTemp.createTempSync('cps_symbols');
    final base = sqliteConfig(tmp.path);
    config = maxSymbolsBytes == null
        ? base
        : Config(
            port: base.port,
            publicBaseUrl: base.publicBaseUrl,
            bootstrapApiKey: base.bootstrapApiKey,
            dbHost: base.dbHost,
            dbPort: base.dbPort,
            dbName: base.dbName,
            dbUser: base.dbUser,
            dbPassword: base.dbPassword,
            s3Endpoint: base.s3Endpoint,
            s3Port: base.s3Port,
            s3AccessKey: base.s3AccessKey,
            s3SecretKey: base.s3SecretKey,
            s3Bucket: base.s3Bucket,
            s3UseSsl: base.s3UseSsl,
            urlSigningSecret: base.urlSigningSecret,
            jwtIssuer: base.jwtIssuer,
            downloadUrlTtl: base.downloadUrlTtl,
            rateLimitPerMinute: base.rateLimitPerMinute,
            rateLimitIpPerMinute: base.rateLimitIpPerMinute,
            trustedProxies: base.trustedProxies,
            rateLimitShared: base.rateLimitShared,
            uploadMethod: base.uploadMethod,
            idpClientId: base.idpClientId,
            idpClientSecret: base.idpClientSecret,
            idpAuthorizeUrl: base.idpAuthorizeUrl,
            idpTokenUrl: base.idpTokenUrl,
            idpScopes: base.idpScopes,
            production: base.production,
            dbBackend: base.dbBackend,
            storageBackend: base.storageBackend,
            dataDir: base.dataDir,
            maxUploadBytes: base.maxUploadBytes,
            maxSymbolsBytes: maxSymbolsBytes,
            logFormat: base.logFormat,
            dbSslMode: base.dbSslMode,
            loginEmail: base.loginEmail,
          );
    repo = await Repository.open(config);
    store = await ArtifactStore.open(config);
    api = Api(repo, store, config);
  }

  setUp(boot);

  tearDown(() async {
    await repo.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<Response> send(
    String method,
    String path, {
    String? bearer = _key,
    Object? json,
    List<int>? bytes,
    Map<String, String> headers = const {},
  }) => Future.sync(
    () => api.handler(
      Request(
        method,
        Uri.parse('http://localhost:8080$path'),
        headers: {
          if (bearer != null) HttpHeaders.authorizationHeader: 'Bearer $bearer',
          ...headers,
        },
        body: bytes ?? (json == null ? null : jsonEncode(json)),
      ),
    ),
  );

  Future<Map<String, dynamic>> jsonOf(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<({String appId, int releaseId, int patchId})> seed() async {
    final app = await jsonOf(
      await send('POST', '/api/v1/apps', json: {'display_name': 'app'}),
    );
    final appId = app['id'] as String;
    final rel = await jsonOf(
      await send(
        'POST',
        '/api/v1/apps/$appId/releases',
        json: {'version': '1.0.0'},
      ),
    );
    final releaseId = (rel['release'] as Map)['id'] as int;
    final patch = await jsonOf(
      await send(
        'POST',
        '/api/v1/apps/$appId/patches',
        json: {'release_id': releaseId},
      ),
    );
    return (appId: appId, releaseId: releaseId, patchId: patch['id'] as int);
  }

  Map<String, Object?> request({
    int size = 6,
    String platform = 'ios',
    String arch = 'aarch64',
  }) => {
    'platform': platform,
    'arch': arch,
    'format': 'sbsymbols',
    'compression': 'zstd',
    'size': size,
  };

  String tokenOf(Map<String, dynamic> registered) =>
      (registered['url'] as String).split('/').last;

  Future<Response> put(
    String token,
    List<int> bytes,
    int start,
    int total, {
    String? bearer = _key,
  }) => send(
    'PUT',
    '/api/v1/symbol-uploads/$token',
    bearer: bearer,
    bytes: bytes,
    headers: {
      HttpHeaders.contentRangeHeader:
          'bytes $start-${start + bytes.length - 1}/$total',
    },
  );

  group('registering', () {
    test('a release answers with a session url under symbol-uploads', () async {
      final s = await seed();
      final r = await send(
        'POST',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
        json: request(),
      );
      expect(r.statusCode, HttpStatus.ok);
      final body = await jsonOf(r);
      expect(
        body['url'],
        startsWith('${config.publicBaseUrl}/api/v1/symbol-uploads/'),
      );
      expect(body['upload_method'], isNotNull);
      final rows = await repo.symbolsFor('release', s.releaseId);
      expect(rows.single.verified, isFalse);
      expect(rows.single.arch, 'aarch64');
    });

    test('a patch registers the same way', () async {
      final s = await seed();
      final r = await send(
        'POST',
        '/api/v1/apps/${s.appId}/patches/${s.patchId}/symbols',
        json: request(),
      );
      expect(r.statusCode, HttpStatus.ok);
      expect((await repo.symbolsFor('patch', s.patchId)).length, 1);
    });

    test('it does not move the release or patch lifecycle', () async {
      final s = await seed();
      final before = (await repo.release(s.releaseId))!.lifecycle;
      await send(
        'POST',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
        json: request(),
      );
      expect((await repo.release(s.releaseId))!.lifecycle, before);
    });

    test('rejects an unknown format, platform or compression', () async {
      final s = await seed();
      for (final bad in [
        {...request(), 'format': 'dwarf'},
        {...request(), 'platform': 'web'},
        {...request(), 'compression': 'bzip2'},
        {...request(), 'size': 0},
      ]) {
        final r = await send(
          'POST',
          '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
          json: bad,
        );
        expect(r.statusCode, HttpStatus.badRequest, reason: '$bad');
      }
    });

    test('refuses a size over MAX_SYMBOLS_BYTES with 413', () async {
      await repo.close();
      tmp.deleteSync(recursive: true);
      await boot(maxSymbolsBytes: 10);
      final s = await seed();
      final r = await send(
        'POST',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
        json: request(size: 11),
      );
      expect(r.statusCode, HttpStatus.requestEntityTooLarge);
    });

    test('404s a release that belongs to another app', () async {
      final s = await seed();
      final other = await jsonOf(
        await send('POST', '/api/v1/apps', json: {'display_name': 'two'}),
      );
      final r = await send(
        'POST',
        '/api/v1/apps/${other['id']}/releases/${s.releaseId}/symbols',
        json: request(),
      );
      expect(r.statusCode, HttpStatus.notFound);
    });

    test('needs a credential', () async {
      final s = await seed();
      final r = await send(
        'POST',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
        bearer: null,
        json: request(),
      );
      expect(r.statusCode, HttpStatus.forbidden);
    });

    test(
      'a re-upload keeps the verified file until its own verifies',
      () async {
        final s = await seed();
        final path = '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols';
        final first = tokenOf(
          await jsonOf(await send('POST', path, json: request())),
        );
        expect((await put(first, utf8.encode('abcdef'), 0, 6)).statusCode, 200);
        final oldKey = (await repo.symbolsFor(
          'release',
          s.releaseId,
        )).single.storageKey;

        // Registered and half uploaded: the old file is still the verified one.
        final second = tokenOf(
          await jsonOf(await send('POST', path, json: request())),
        );
        expect(second, isNot(first));
        expect((await put(second, utf8.encode('ghi'), 0, 6)).statusCode, 308);
        expect(await store.exists(oldKey), isTrue);
        var rows = await repo.symbolsFor('release', s.releaseId);
        expect(rows.where((r) => r.verified).single.storageKey, oldKey);

        // Verified: the swap happens and the old object goes.
        expect((await put(second, utf8.encode('jkl'), 3, 6)).statusCode, 200);
        expect(await store.exists(oldKey), isFalse);
        rows = await repo.symbolsFor('release', s.releaseId);
        expect(rows.single.verified, isTrue);
        expect(rows.single.token, second);
      },
    );

    test(
      'registering again drops an earlier unfinished registration',
      () async {
        final s = await seed();
        final path = '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols';
        final first = tokenOf(
          await jsonOf(await send('POST', path, json: request())),
        );
        await send('POST', path, json: request());
        expect((await repo.symbolsFor('release', s.releaseId)).length, 1);
        expect((await put(first, utf8.encode('abcdef'), 0, 6)).statusCode, 404);
      },
    );

    test(
      'an upload replaced mid-flight is a 409 and leaves no object',
      () async {
        final s = await seed();
        final path = '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols';
        final token = tokenOf(
          await jsonOf(await send('POST', path, json: request())),
        );
        final key = (await repo.symbolsFor(
          'release',
          s.releaseId,
        )).single.storageKey;
        // The row is removed after the bytes are committed and before the swap.
        api = Api(_DropRowBeforeVerify(repo.db), store, config);
        final r = await put(token, utf8.encode('abcdef'), 0, 6);
        expect(r.statusCode, HttpStatus.conflict);
        expect(await store.exists(key), isFalse);
      },
    );

    test('a concurrent verify of one target is a 409, not a 500', () async {
      final s = await seed();
      final path = '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols';
      final token = tokenOf(
        await jsonOf(await send('POST', path, json: request())),
      );
      final key = (await repo.symbolsFor(
        'release',
        s.releaseId,
      )).single.storageKey;
      api = Api(_VerifyRacesAnother(repo.db), store, config);
      final r = await put(token, utf8.encode('abcdef'), 0, 6);
      expect(r.statusCode, HttpStatus.conflict);
      expect(await store.exists(key), isFalse);
    });

    test('verifySymbols says no for a row that is no longer pending', () async {
      final s = await seed();
      Future<SymbolsRow> reg() => repo.registerSymbols(
        ownerKind: 'release',
        ownerId: s.releaseId,
        platform: 'ios',
        arch: 'aarch64',
        format: 'sbsymbols',
        compression: 'zstd',
        size: 6,
      );
      final old = await reg();
      await reg();
      final result = await repo.verifySymbols(old);
      expect(result.ok, isFalse);
      expect(result.replacedKeys, isEmpty);
    });

    test('other archs and platforms are kept side by side', () async {
      final s = await seed();
      final path = '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols';
      await send('POST', path, json: request());
      await send('POST', path, json: request(arch: 'x86_64'));
      await send('POST', path, json: request(platform: 'macos'));
      expect((await repo.symbolsFor('release', s.releaseId)).length, 3);
    });
  });

  group('uploading', () {
    Future<String> register(
      ({String appId, int releaseId, int patchId}) s, {
      int size = 6,
    }) async => tokenOf(
      await jsonOf(
        await send(
          'POST',
          '/api/v1/apps/${s.appId}/releases/${s.releaseId}/symbols',
          json: request(size: size),
        ),
      ),
    );

    test('one PUT stores the bytes and verifies the row', () async {
      final s = await seed();
      final token = await register(s);
      final r = await put(token, utf8.encode('abcdef'), 0, 6);
      expect(r.statusCode, HttpStatus.ok);
      final row = (await repo.symbolsFor('release', s.releaseId)).single;
      expect(row.verified, isTrue);
      expect(await store.exists(row.storageKey), isTrue);
    });

    test('chunks answer 308 with the received range, then 200', () async {
      final s = await seed();
      final token = await register(s);
      final first = await put(token, utf8.encode('abc'), 0, 6);
      expect(first.statusCode, 308);
      expect(first.headers[HttpHeaders.rangeHeader], 'bytes=0-2');
      final query = await send(
        'PUT',
        '/api/v1/symbol-uploads/$token',
        headers: {HttpHeaders.contentRangeHeader: 'bytes */6'},
      );
      expect(query.statusCode, 308);
      expect(query.headers[HttpHeaders.rangeHeader], 'bytes=0-2');
      expect((await put(token, utf8.encode('def'), 3, 6)).statusCode, 200);
      expect(
        (await repo.symbolsFor('release', s.releaseId)).single.verified,
        isTrue,
      );
    });

    test('a repeat after completion is a 200 and changes nothing', () async {
      final s = await seed();
      final token = await register(s);
      await put(token, utf8.encode('abcdef'), 0, 6);
      expect((await put(token, utf8.encode('abcdef'), 0, 6)).statusCode, 200);
    });

    test('a total that differs from the registered size is a 400', () async {
      final s = await seed();
      final token = await register(s);
      final r = await put(token, utf8.encode('abcdefg'), 0, 7);
      expect(r.statusCode, HttpStatus.badRequest);
    });

    test('a body larger than the registered size is a 413', () async {
      final s = await seed();
      final token = await register(s);
      final r = await send(
        'PUT',
        '/api/v1/symbol-uploads/$token',
        bytes: utf8.encode('abcdefghij'),
        headers: {HttpHeaders.contentRangeHeader: 'bytes 0-5/6'},
      );
      expect(r.statusCode, HttpStatus.requestEntityTooLarge);
      expect(store.stagedSize(token), 0);
    });

    test('a chunk that runs past the registered size is a 413', () async {
      final s = await seed();
      final token = await register(s);
      final r = await put(token, utf8.encode('abcd'), 4, 6);
      expect(r.statusCode, HttpStatus.requestEntityTooLarge);
    });

    test('a missing Content-Range is a 400', () async {
      final s = await seed();
      final token = await register(s);
      final r = await send(
        'PUT',
        '/api/v1/symbol-uploads/$token',
        bytes: utf8.encode('abcdef'),
      );
      expect(r.statusCode, HttpStatus.badRequest);
    });

    test('an unknown token is a 404', () async {
      final r = await put('nope', utf8.encode('abcdef'), 0, 6);
      expect(r.statusCode, HttpStatus.notFound);
    });

    test('a caller without access to the app gets 403', () async {
      final s = await seed();
      final token = await register(s);
      final stranger = await repo.upsertUser('stranger@example.test', 'S');
      final strangerKey = await repo.createApiKey(stranger.id);
      final r = await put(
        token,
        utf8.encode('abcdef'),
        0,
        6,
        bearer: strangerKey,
      );
      expect(r.statusCode, HttpStatus.forbidden);
    });

    test('a collaborator can upload', () async {
      final s = await seed();
      final token = await register(s);
      final dev = await repo.upsertUser('dev@example.test', 'Dev');
      final devKey = await repo.createApiKey(dev.id);
      await repo.addCollaborator(s.appId, dev.id, 'developer');
      expect(
        (await put(
          token,
          utf8.encode('abcdef'),
          0,
          6,
          bearer: devKey,
        )).statusCode,
        200,
      );
    });
  });

  group('cleanup', () {
    Future<(int, String)> uploaded(
      ({String appId, int releaseId, int patchId}) s, {
      String platform = 'ios',
      String kind = 'releases',
      int? id,
    }) async {
      final reg = await jsonOf(
        await send(
          'POST',
          '/api/v1/apps/${s.appId}/$kind/${id ?? s.releaseId}/symbols',
          json: request(platform: platform),
        ),
      );
      await put(tokenOf(reg), utf8.encode('abcdef'), 0, 6);
      final owner = kind == 'releases' ? 'release' : 'patch';
      final row = (await repo.symbolsFor(
        owner,
        id ?? s.releaseId,
      )).firstWhere((r) => r.platform == platform);
      return (row.id, row.storageKey);
    }

    test('deleting a release removes its and its patches symbols', () async {
      final s = await seed();
      final (_, relKey) = await uploaded(s);
      final (_, patchKey) = await uploaded(s, kind: 'patches', id: s.patchId);
      final r = await send(
        'DELETE',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}?force=true',
      );
      expect(r.statusCode, HttpStatus.noContent);
      expect(await repo.symbolsFor('release', s.releaseId), isEmpty);
      expect(await repo.symbolsFor('patch', s.patchId), isEmpty);
      expect(await store.exists(relKey), isFalse);
      expect(await store.exists(patchKey), isFalse);
    });

    test('deleting one platform keeps the others symbols', () async {
      final s = await seed();
      final (_, iosKey) = await uploaded(s);
      final (_, macKey) = await uploaded(s, platform: 'macos');
      final r = await send(
        'DELETE',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}/artifacts?platform=ios',
      );
      expect(r.statusCode, HttpStatus.noContent);
      expect(await store.exists(iosKey), isFalse);
      expect(await store.exists(macKey), isTrue);
      expect(
        (await repo.symbolsFor('release', s.releaseId)).single.platform,
        'macos',
      );
    });
  });

  test('app metadata advertises crash_reporting_enabled', () async {
    final s = await seed();
    final app = await jsonOf(await send('GET', '/api/v1/apps/${s.appId}'));
    expect(app['crash_reporting_enabled'], isTrue);
  });
}

/// Removes the pending row once the bytes are committed, as a newer
/// registration or a release deletion would between commit and verify.
class _DropRowBeforeVerify extends Repository {
  _DropRowBeforeVerify(super.db);

  @override
  Future<({bool ok, List<String> replacedKeys})> verifySymbols(
    SymbolsRow row,
  ) async {
    await db.query('DELETE FROM symbols WHERE id = @i', {'i': row.id});
    return super.verifySymbols(row);
  }
}

/// Another upload of the same target verifies first. Under concurrency on
/// Postgres this is what the one-verified-per-target index reports; here the
/// same violation is provoked by writing two verified rows.
class _VerifyRacesAnother extends Repository {
  _VerifyRacesAnother(super.db);

  @override
  Future<({bool ok, List<String> replacedKeys})> verifySymbols(
    SymbolsRow row,
  ) async {
    Future<void> verified(String token) => db.query(
      'INSERT INTO symbols(token, owner_kind, owner_id, platform, arch, '
      'format, compression, size, status, storage_key) '
      "VALUES (@t, @ok, @oi, @pl, @ar, @f, 'zstd', 6, 'verified', 'k')",
      {
        't': token,
        'ok': row.ownerKind,
        'oi': row.ownerId,
        'pl': row.platform,
        'ar': row.arch,
        'f': row.format,
      },
    );
    await verified('rival-1');
    await verified('rival-2');
    throw StateError('unreachable');
  }
}
