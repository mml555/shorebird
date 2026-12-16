// cspell:words hdrs
// The server side of asset patching (selfhost/ASSET_PATCHING.md): blob uploads,
// manifest commit, the promote guard, the device check and blob downloads.
import 'dart:convert';
import 'dart:io';

import 'package:code_push_server/src/api.dart';
import 'package:code_push_server/src/artifact_store.dart';
import 'package:code_push_server/src/asset_patching.dart';
import 'package:code_push_server/src/config.dart';
import 'package:code_push_server/src/domain.dart';
import 'package:code_push_server/src/observability.dart';
import 'package:code_push_server/src/patch_signing.dart';
import 'package:code_push_server/src/repository.dart';
import 'package:code_push_server/src/s3_client.dart';
import 'package:code_push_server/src/signing.dart';
import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'support.dart';

const _key = 'sb_api_selfhost_dev';
final _rev = 'a' * 40;

/// A filesystem store that, like S3, hands out direct URLs.
class _PresigningStore extends FilesystemArtifactStore {
  _PresigningStore(super.root, super.staging);

  @override
  Uri? presignGet(String key, Duration ttl) =>
      Uri.parse('https://objects.example.com/bucket/$key?X-Amz-Expires=300');
}

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

class _BoomRepo extends Repository {
  _BoomRepo(super.db);

  @override
  Future<bool> channelServesPatchPlatform(int c, int p, String platform) =>
      throw StateError('injected failure');
}

typedef _Seed = ({String appId, int releaseId, int stable, int beta});

void main() {
  late Directory tmp;
  late Repository repo;
  late Config config;
  late Api api;
  late ArtifactStore store;

  Future<void> boot({Config? override, bool presign = false}) async {
    tmp = Directory.systemTemp.createTempSync('cps_assets');
    config = override ?? sqliteConfig(tmp.path, assetRevisions: {_rev});
    repo = await Repository.open(config);
    if (presign) {
      store = _PresigningStore(
        Directory('${tmp.path}/artifacts')..createSync(),
        Directory('${tmp.path}/staging')..createSync(),
      );
    } else {
      store = await ArtifactStore.open(config);
    }
    api = Api(repo, store, config);
  }

  Future<void> reboot({Config? override, bool presign = false}) async {
    await repo.close();
    tmp.deleteSync(recursive: true);
    await boot(override: override, presign: presign);
  }

  setUp(boot);

  tearDown(() async {
    await repo.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<Response> send(
    String method,
    String path, {
    Object? json,
    List<int>? bytes,
    Map<String, String> headers = const {},
    bool auth = true,
    String key = _key,
    Api? via,
  }) => Future.sync(
    () => (via ?? api).handler(
      Request(
        method,
        Uri.parse('http://localhost:8080$path'),
        headers: {
          if (auth) HttpHeaders.authorizationHeader: 'Bearer $key',
          ...headers,
        },
        body: bytes ?? (json == null ? null : jsonEncode(json)),
      ),
    ),
  );

  Future<Map<String, dynamic>> jsonOf(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<String> codeOf(Response r) async =>
      (await jsonOf(r))['code']! as String;

  Future<List<int>> bodyOf(Response r) async =>
      (await r.read().toList()).expand((c) => c).toList();

  /// An app with a release on [revision] and two channels.
  Future<_Seed> seed({String? revision}) async {
    final app = await jsonOf(
      await send('POST', '/api/v1/apps', json: {'display_name': 'app'}),
    );
    final appId = app['id'] as String;
    final release = await repo.createRelease(
      appId: appId,
      version: '1.0.0',
      flutterRevision: revision ?? _rev,
    );
    await repo.setReleasePlatformStatus(release.id, 'android', 'active');
    await repo.setReleasePlatformStatus(release.id, 'ios', 'active');
    final stable = await repo.createChannel(appId, 'stable');
    final beta = await repo.createChannel(appId, 'beta');
    return (
      appId: appId,
      releaseId: release.id,
      stable: stable.id,
      beta: beta.id,
    );
  }

  /// A `ready` patch with verified code for each of [platforms].
  Future<int> makePatch(
    _Seed s, {
    Set<String> platforms = const {'android'},
    List<String>? assetPlatforms,
  }) async {
    final res = await send(
      'POST',
      '/api/v1/apps/${s.appId}/patches',
      json: {'release_id': s.releaseId, 'asset_platforms': ?assetPlatforms},
    );
    final created = await res.readAsString();
    expect(res.statusCode, 200, reason: created);
    final id = (jsonDecode(created) as Map<String, dynamic>)['id']! as int;
    for (final platform in platforms) {
      final art = await repo.createArtifact(
        ownerKind: 'patch',
        ownerId: id,
        arch: 'aarch64',
        platform: platform,
        hash: 'h$platform',
        size: 3,
      );
      await repo.setArtifactStatus(art.id, ArtifactStatus.verified);
    }
    await repo.setPatchStatus(id, PatchStatus.ready);
    return id;
  }

  Future<Response> declare(
    String appId,
    int patchId,
    Iterable<List<int>> blobs,
  ) => send(
    'POST',
    '/api/v1/apps/$appId/patches/$patchId/assets/uploads',
    json: {
      'blobs': [
        for (final b in blobs) {'hash': _sha(b), 'size': b.length},
      ],
    },
  );

  Future<Response> put(String url, List<int> body) => send(
    'PUT',
    Uri.parse(url).path,
    bytes: body,
    headers: {
      HttpHeaders.contentRangeHeader: body.isEmpty
          ? 'bytes */0'
          : 'bytes 0-${body.length - 1}/${body.length}',
    },
  );

  /// Declares and uploads [blobs]; every PUT must answer 200.
  Future<void> uploadBlobs(
    String appId,
    int patchId,
    Iterable<List<int>> blobs,
  ) async {
    final res = await declare(appId, patchId, blobs);
    final text = await res.readAsString();
    expect(res.statusCode, 200, reason: text);
    final uploads =
        (jsonDecode(text) as Map<String, dynamic>)['uploads']! as List;
    final byHash = {for (final b in blobs) _sha(b): b};
    for (final u in uploads.cast<Map<String, dynamic>>()) {
      final r = await put(u['url'] as String, byHash[u['hash']]!);
      expect(r.statusCode, 200, reason: await r.readAsString());
    }
  }

  Map<String, Object?> entries(Map<String, List<int>> assets) => {
    for (final e in assets.entries)
      e.key: {
        'hash': _sha(e.value),
        'size': e.value.length,
        'encoding': 'whole',
      },
  };

  Future<Response> commit(
    String appId,
    int patchId,
    Map<String, Object?> assets, {
    String? platform,
    String? signature,
    Api? via,
  }) => send(
    'POST',
    '/api/v1/apps/$appId/patches/$patchId/assets/commit',
    via: via,
    json: {
      'assets': assets,
      'platform': ?platform,
      'hash_signature': ?signature,
    },
  );

  Future<Response> promote(
    String appId,
    int patchId,
    int channelId, {
    List<String>? platforms,
  }) => send(
    'POST',
    '/api/v1/apps/$appId/patches/promote',
    json: {
      'patch_id': patchId,
      'channel_id': channelId,
      'platforms': ?platforms,
    },
  );

  Future<Map<String, dynamic>> check(
    String appId, {
    String platform = 'android',
    String channel = 'stable',
    Api? via,
  }) async => jsonOf(
    await send(
      'POST',
      '/api/v1/patches/check',
      auth: false,
      via: via,
      json: {
        'app_id': appId,
        'release_version': '1.0.0',
        'platform': platform,
        'arch': 'aarch64',
        'channel': channel,
        'client_id': 'device-1',
      },
    ),
  );

  final logo = utf8.encode('logo-bytes');
  final icon = utf8.encode('icon');

  group('canonical manifest', () {
    test('golden bytes and hash (shared with the CLI test)', () {
      final m = buildCanonicalManifest({
        'assets/b.png': AssetEntry(hash: 'b' * 64, size: 3, encoding: 'whole'),
        'assets/a/logo.png': AssetEntry(
          hash: 'a' * 64,
          size: 128,
          encoding: 'whole',
        ),
      });
      expect(
        m.json,
        '{"version":1,"assets":{"assets/a/logo.png":{"hash":"${'a' * 64}",'
        '"size":128,"encoding":"whole"},"assets/b.png":{"hash":"${'b' * 64}",'
        '"size":3,"encoding":"whole"}}}',
      );
      expect(
        m.hash,
        '4311f1847f0040aeab1bc6d75259f2cc2ac1f6ce73015bb0fe3bd35ceec76269',
      );
      expect(m.assetBytes, 131);
      expect(m.deviceBytes, 131);
    });

    test('a shared blob counts once for upload and per key for the device', () {
      final e = AssetEntry(hash: 'c' * 64, size: 10, encoding: 'whole');
      final m = buildCanonicalManifest({'a': e, 'b': e});
      expect(m.assetBytes, 10);
      expect(m.deviceBytes, 20);
    });

    test('assetKeyProblem', () {
      expect(assetKeyProblem('assets/logo.png'), isNull);
      for (final bad in [
        '',
        '/abs',
        'a\\b',
        'a//b',
        'a/./b',
        'a/../b',
        'a\u0000b',
        'AssetManifest.json',
        'FontManifest.json',
        'shorebird.yaml',
      ]) {
        expect(assetKeyProblem(bad), isNotNull, reason: '"$bad"');
      }
      expect(assetKeyProblem('assets/shorebird.yaml'), isNull);
    });
  });

  group('releases and patches', () {
    test('release JSON carries supports_assets and asset_max_bytes', () async {
      final s = await seed();
      final res = await jsonOf(
        await send('GET', '/api/v1/apps/${s.appId}/releases'),
      );
      final release = (res['releases'] as List).first as Map;
      expect(release['supports_assets'], isTrue);
      expect(release['asset_max_bytes'], Config.defaultPatchAssetMaxBytes);
    });

    test(
      'is false for a revision off the list and with the kill switch',
      () async {
        final other = await seed(revision: 'b' * 40);
        final r = await jsonOf(
          await send('GET', '/api/v1/apps/${other.appId}/releases'),
        );
        expect(
          ((r['releases'] as List).first as Map)['supports_assets'],
          false,
        );

        await reboot(
          override: sqliteConfig(
            Directory.systemTemp.createTempSync('cps_assets_off').path,
            assetRevisions: {_rev},
            assetPatching: false,
          ),
        );
        final s = await seed();
        final r2 = await jsonOf(
          await send('GET', '/api/v1/apps/${s.appId}/releases'),
        );
        expect(
          ((r2['releases'] as List).first as Map)['supports_assets'],
          false,
        );
      },
    );

    test(
      'create-patch answers supports_assets and checks asset_platforms',
      () async {
        final s = await seed();
        final ok = await jsonOf(
          await send(
            'POST',
            '/api/v1/apps/${s.appId}/patches',
            json: {'release_id': s.releaseId},
          ),
        );
        expect(ok['supports_assets'], isTrue);
        final bad = await send(
          'POST',
          '/api/v1/apps/${s.appId}/patches',
          json: {
            'release_id': s.releaseId,
            'asset_platforms': ['web'],
          },
        );
        expect(bad.statusCode, 400);

        final off = await seed(revision: 'c' * 40);
        final refused = await send(
          'POST',
          '/api/v1/apps/${off.appId}/patches',
          json: {
            'release_id': off.releaseId,
            'asset_platforms': ['android'],
          },
        );
        expect(refused.statusCode, 409);
        expect(
          await codeOf(refused),
          'patch_asset_uploads_unsupported_flutter_revision',
        );
      },
    );
  });

  group('uploads', () {
    test('opens one resumable session per blob', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final res = await declare(s.appId, patch, [logo, icon]);
      expect(res.statusCode, 200);
      final uploads = (await jsonOf(res))['uploads'] as List;
      expect(uploads, hasLength(2));
      for (final u in uploads.cast<Map<String, dynamic>>()) {
        expect(u['upload_method'], 'resumable');
        expect(u['url'], startsWith('http://localhost:8080/api/v1/uploads/'));
      }
    });

    test(
      'a verified blob still gets a session; repeats are idempotent',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        await uploadBlobs(s.appId, patch, [logo]);
        final again = await declare(s.appId, patch, [logo]);
        expect(again.statusCode, 200);
        final u = ((await jsonOf(again))['uploads'] as List).single as Map;
        expect((await put(u['url'] as String, logo)).statusCode, 200);
      },
    );

    test('request errors', () async {
      final s = await seed();
      final patch = await makePatch(s);
      Future<String> codeFor(Object body, {int? patchId}) async => codeOf(
        await send(
          'POST',
          '/api/v1/apps/${s.appId}/patches/${patchId ?? patch}/assets/uploads',
          json: body,
        ),
      );
      expect(
        await codeFor({'blobs': 'x'}),
        'patch_asset_uploads_malformed_request_body',
      );
      expect(
        await codeFor({
          'blobs': [
            {'hash': 'nope', 'size': 1},
          ],
        }),
        'patch_asset_uploads_malformed_request_body',
      );
      expect(
        await codeFor({'blobs': [], 'x': 1}, patchId: 99999),
        'patch_asset_uploads_patch_not_found',
      );
      expect(
        await codeFor({
          'blobs': [
            {'hash': 'a' * 64, 'size': Config.defaultPatchAssetMaxBytes + 1},
          ],
        }),
        'patch_asset_limit_exceeded',
      );
      await declare(s.appId, patch, [logo]);
      expect(
        await codeFor({
          'blobs': [
            {'hash': _sha(logo), 'size': logo.length + 1},
          ],
        }),
        'patch_asset_uploads_malformed_request_body',
      );
    });

    test('an unsupported revision and the kill switch refuse', () async {
      final off = await seed(revision: 'd' * 40);
      final patch = await makePatch(off);
      final res = await declare(off.appId, patch, [logo]);
      expect(res.statusCode, 409);
      expect(
        await codeOf(res),
        'patch_asset_uploads_unsupported_flutter_revision',
      );

      final switchedOff = Api(
        repo,
        store,
        sqliteConfig(tmp.path, assetRevisions: {_rev}, assetPatching: false),
      );
      final s = await seed();
      final p2 = await makePatch(s);
      final res2 = await send(
        'POST',
        '/api/v1/apps/${s.appId}/patches/$p2/assets/uploads',
        json: {'blobs': []},
        via: switchedOff,
      );
      expect(res2.statusCode, 403);
      expect(await codeOf(res2), 'patch_asset_uploads_not_enabled');
    });

    test('an archived app is refused with app_archived', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await repo.archiveApp(s.appId);
      final res = await declare(s.appId, patch, [logo]);
      expect(res.statusCode, 403);
      expect(await codeOf(res), 'app_archived');
    });

    test('the patch total is capped across several calls', () async {
      await reboot(
        override: sqliteConfig(
          Directory.systemTemp.createTempSync('cps_assets_cap').path,
          assetRevisions: {_rev},
          assetMaxBytes: 12,
        ),
      );
      final s = await seed();
      final patch = await makePatch(s);
      expect(
        (await declare(s.appId, patch, [utf8.encode('aaaaaa')])).statusCode,
        200,
      );
      final over = await declare(s.appId, patch, [utf8.encode('bbbbbbbbb')]);
      expect(over.statusCode, 413);
      expect(await codeOf(over), 'patch_asset_limit_exceeded');
    });
  });

  group('blob upload', () {
    Future<(String, String)> open(_Seed s, int patch, List<int> bytes) async {
      final res = await declare(s.appId, patch, [bytes]);
      final u = ((await jsonOf(res))['uploads'] as List).single as Map;
      return (u['url'] as String, (u['url'] as String).split('/').last);
    }

    test(
      'verifies the bytes against the declared hash, then re-opens',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        final (url, token) = await open(s, patch, logo);
        final bad = await put(url, utf8.encode('logo-byteX'));
        expect(bad.statusCode, 400);
        expect((await repo.assetBlobByToken(token))!.status, 'failed');
        final (url2, _) = await open(s, patch, logo);
        expect(url2, url);
        expect((await put(url2, logo)).statusCode, 200);
        expect((await repo.assetBlobByToken(token))!.verified, isTrue);
      },
    );

    test('a body longer than the declared size is a 413, not staged', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final (url, token) = await open(s, patch, logo);
      final r = await send(
        'PUT',
        Uri.parse(url).path,
        bytes: [...logo, 1],
        headers: {
          HttpHeaders.contentRangeHeader:
              'bytes 0-${logo.length - 1}/${logo.length}',
        },
      );
      expect(r.statusCode, 413);
      expect(await codeOf(r), 'payload_too_large');
      expect((await repo.assetBlobByToken(token))!.status, 'pending');
      expect(store.stagedSize(token), 0);
    });

    test('a chunk is limited to the bytes left after its offset', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final (url, token) = await open(s, patch, logo);
      final left = logo.length - 4;
      final r = await send(
        'PUT',
        Uri.parse(url).path,
        bytes: List<int>.filled(left + 1, 1),
        headers: {
          HttpHeaders.contentRangeHeader:
              'bytes 4-${logo.length}/${logo.length}',
        },
      );
      expect(r.statusCode, 413);
      expect(store.stagedSize(token), 0);
      expect((await repo.assetBlobByToken(token))!.status, 'pending');
    });

    test('a body shorter than the declared size waits for the rest', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final (url, token) = await open(s, patch, logo);
      final r = await send(
        'PUT',
        Uri.parse(url).path,
        bytes: logo.sublist(0, logo.length - 1),
        headers: {
          HttpHeaders.contentRangeHeader:
              'bytes 0-${logo.length - 2}/${logo.length}',
        },
      );
      expect(r.statusCode, 308);
      expect(store.stagedSize(token), logo.length - 1);
      expect((await repo.assetBlobByToken(token))!.status, 'pending');
    });

    test(
      'a Content-Range total other than the declared size is refused',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        final (url, _) = await open(s, patch, logo);
        final r = await send(
          'PUT',
          Uri.parse(url).path,
          bytes: logo,
          headers: {
            HttpHeaders.contentRangeHeader:
                'bytes 0-${logo.length - 1}/${logo.length + 1}',
          },
        );
        expect(r.statusCode, 400);
      },
    );

    test('resumes in chunks and answers 308 with the staged range', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final (url, _) = await open(s, patch, logo);
      final path = Uri.parse(url).path;
      final first = await send(
        'PUT',
        path,
        bytes: logo.sublist(0, 4),
        headers: {HttpHeaders.contentRangeHeader: 'bytes 0-3/${logo.length}'},
      );
      expect(first.statusCode, 308);
      expect(first.headers[HttpHeaders.rangeHeader], 'bytes=0-3');
      final query = await send(
        'PUT',
        path,
        headers: {HttpHeaders.contentRangeHeader: 'bytes */${logo.length}'},
      );
      expect(query.statusCode, 308);
      final rest = await send(
        'PUT',
        path,
        bytes: logo.sublist(4),
        headers: {
          HttpHeaders.contentRangeHeader:
              'bytes 4-${logo.length - 1}/${logo.length}',
        },
      );
      expect(rest.statusCode, 200);
    });

    test('a 0-byte blob completes on its bytes */0 query', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [const <int>[]]);
      expect(emptyBlobHash, _sha(const <int>[]));
      final key = assetBlobKey(s.appId, patch, emptyBlobHash);
      expect(await store.exists(key), isTrue);
      expect(await store.size(key), 0);
    });

    test('a 0-byte blob works through a store that presigns too', () async {
      await reboot(presign: true);
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [const <int>[]]);
      final c = await commit(s.appId, patch, entries({'.keep': const <int>[]}));
      expect(c.statusCode, 200, reason: await c.readAsString());
    });

    test('a multipart POST on a blob token is refused', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final (url, _) = await open(s, patch, logo);
      final r = await send('POST', Uri.parse(url).path, bytes: logo);
      expect(r.statusCode, 400);
    });
  });

  group('commit', () {
    test('stores the canonical manifest, not the request', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final assets = {'assets/logo.png': logo, 'assets/icon.png': icon};
      await uploadBlobs(s.appId, patch, assets.values);
      final res = await commit(s.appId, patch, entries(assets));
      final text = await res.readAsString();
      expect(res.statusCode, 200, reason: text);
      final body = jsonDecode(text) as Map<String, dynamic>;
      final expected = buildCanonicalManifest({
        for (final e in assets.entries)
          e.key: AssetEntry(
            hash: _sha(e.value),
            size: e.value.length,
            encoding: 'whole',
          ),
      });
      expect(body['hash'], expected.hash);
      expect(body['asset_bytes'], logo.length + icon.length);
      expect(body['platform'], 'android');
      expect(body['hash_signature'], isNull);
      final stored = await store.openRead(
        assetManifestKey(s.appId, patch, 'android'),
      );
      expect(
        utf8.decode(await stored.expand((c) => c).toList()),
        expected.json,
      );
    });

    test('platform resolution', () async {
      final s = await seed();
      final patch = await makePatch(s, platforms: {'android', 'ios'});
      await uploadBlobs(s.appId, patch, [logo]);
      final assets = entries({'a.png': logo});
      final missing = await commit(s.appId, patch, assets);
      expect(missing.statusCode, 400);
      expect(await codeOf(missing), 'patch_asset_commit_platform_required');
      final unknown = await commit(s.appId, patch, assets, platform: 'linux');
      expect(await codeOf(unknown), 'patch_asset_commit_platform_unknown');
      final ios = await commit(s.appId, patch, assets, platform: 'ios');
      expect(ios.statusCode, 200);
      expect(await repo.assetManifest(patch, 'android'), isNull);
      expect(await repo.assetManifest(patch, 'ios'), isNotNull);
    });

    test('idempotent for the same manifest, 409 for a different one', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo, icon]);
      final first = await commit(s.appId, patch, entries({'a.png': logo}));
      final again = await commit(s.appId, patch, entries({'a.png': logo}));
      expect(again.statusCode, 200);
      expect((await jsonOf(again))['hash'], (await jsonOf(first))['hash']);
      final other = await commit(s.appId, patch, entries({'a.png': icon}));
      expect(other.statusCode, 409);
      expect(await codeOf(other), 'patch_asset_commit_already_committed');
    });

    test('a blob that was not uploaded, or has another size', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final missing = await commit(s.appId, patch, entries({'a.png': logo}));
      expect(missing.statusCode, 409);
      expect(await codeOf(missing), 'patch_asset_blob_missing');
      await declare(s.appId, patch, [logo]);
      expect(
        await codeOf(await commit(s.appId, patch, entries({'a.png': logo}))),
        'patch_asset_blob_missing',
      );
      await uploadBlobs(s.appId, patch, [logo]);
      final wrongSize = await commit(s.appId, patch, {
        'a.png': {
          'hash': _sha(logo),
          'size': logo.length + 1,
          'encoding': 'whole',
        },
      });
      expect(wrongSize.statusCode, 400);
      expect(await codeOf(wrongSize), 'patch_asset_blob_size_mismatch');
    });

    test('manifest validation', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo]);
      Future<String> codeFor(Map<String, Object?> assets) async =>
          codeOf(await commit(s.appId, patch, assets));
      final e = entries({'x': logo})['x'];
      for (final bad in [
        'a\u0000b.png',
        'a\\b.png',
        '/abs.png',
        'a/../b.png',
        'AssetManifest.json',
      ]) {
        expect(
          await codeFor({bad: e}),
          'patch_asset_manifest_invalid',
          reason: bad,
        );
      }
      expect(await codeFor({}), 'patch_asset_manifest_invalid');
      expect(
        await codeFor({
          'x': {'hash': _sha(logo), 'size': logo.length, 'encoding': 'delta'},
        }),
        'patch_asset_manifest_invalid',
      );
      expect(
        await codeFor({
          'x': {'hash': 'ABC', 'size': 1, 'encoding': 'whole'},
        }),
        'patch_asset_manifest_invalid',
      );
    });

    test('entry, byte and device-byte limits', () async {
      await reboot(
        override: sqliteConfig(
          Directory.systemTemp.createTempSync('cps_assets_lim').path,
          assetRevisions: {_rev},
          assetMaxBytes: 25,
          assetMaxEntries: 3,
          assetDeviceMaxBytes: 30,
        ),
      );
      final s = await seed();
      final patch = await makePatch(s);
      final ten = utf8.encode('0123456789');
      final twelve = utf8.encode('0123456789ab');
      await uploadBlobs(s.appId, patch, [ten, twelve]);
      final e10 = entries({'x': ten})['x'];
      final tooMany = await commit(s.appId, patch, {
        '1': e10,
        '2': e10,
        '3': e10,
        '4': e10,
      });
      expect(tooMany.statusCode, 413);
      expect(await codeOf(tooMany), 'patch_asset_entries_exceeded');
      final device = await commit(
        s.appId,
        patch,
        entries({'1': twelve, '2': twelve, '3': twelve}),
      );
      expect(device.statusCode, 413);
      expect(await codeOf(device), 'patch_asset_device_bytes_exceeded');
    });

    test('an unsupported revision and an unknown patch', () async {
      final off = await seed(revision: 'e' * 40);
      final patch = await makePatch(off);
      final res = await commit(off.appId, patch, entries({'a': logo}));
      expect(res.statusCode, 409);
      expect(
        await codeOf(res),
        'patch_asset_commit_unsupported_flutter_revision',
      );
      final s = await seed();
      expect(
        await codeOf(await commit(s.appId, 99999, entries({'a': logo}))),
        'patch_asset_commit_patch_not_found',
      );
      expect(
        await codeOf(await commit(s.appId, patch, entries({'a': logo}))),
        'patch_asset_commit_patch_not_found',
        reason: 'a patch of another app',
      );
    });

    test(
      'refused once the platform is live; the other platform is not',
      () async {
        final s = await seed();
        final patch = await makePatch(s, platforms: {'android', 'ios'});
        expect(
          (await promote(
            s.appId,
            patch,
            s.stable,
            platforms: ['android'],
          )).statusCode,
          204,
        );
        await uploadBlobs(s.appId, patch, [logo]);
        final live = await commit(
          s.appId,
          patch,
          entries({'a': logo}),
          platform: 'android',
        );
        expect(live.statusCode, 409);
        expect(await codeOf(live), 'patch_asset_commit_platform_live');
        final ios = await commit(
          s.appId,
          patch,
          entries({'a': logo}),
          platform: 'ios',
        );
        expect(ios.statusCode, 200);
      },
    );
  });

  group('signing', () {
    Future<({String appId, int patch, int keyId})> managedSetup() async {
      final s = await seed();
      final patch = await makePatch(s);
      final orgId = (await repo.db.query('SELECT id FROM organizations')).first;
      final gen = PatchSigner(testPatchSigningKeySecret).generate();
      final key = await repo.insertSigningKeyIfAbsent(
        (orgId['id']! as num).toInt(),
        gen.publicKeyPem,
        gen.privateKeyEncrypted,
      );
      await repo.createArtifact(
        ownerKind: 'release',
        ownerId: s.releaseId,
        arch: 'aarch64',
        platform: 'android',
        hash: 'x',
        size: 1,
        signingMode: 'managed',
        signingKeyId: key.id,
      );
      await uploadBlobs(s.appId, patch, [logo]);
      return (appId: s.appId, patch: patch, keyId: key.id);
    }

    test('a managed release is signed by the server', () async {
      final m = await managedSetup();
      final res = await commit(m.appId, m.patch, entries({'a': logo}));
      final text = await res.readAsString();
      expect(res.statusCode, 200, reason: text);
      final body = jsonDecode(text) as Map<String, dynamic>;
      final key = (await repo.signingKeyById(m.keyId))!;
      expect(
        body['hash_signature'],
        await PatchSigner(
          testPatchSigningKeySecret,
        ).signHash(key.privateKeyEncrypted, body['hash']! as String),
      );
      expect(
        (await repo.assetManifest(m.patch, 'android'))!.hashSignature,
        body['hash_signature'],
      );
    });

    test('a signature on a managed release is refused', () async {
      final m = await managedSetup();
      final res = await commit(
        m.appId,
        m.patch,
        entries({'a': logo}),
        signature: 'AAAA',
      );
      expect(res.statusCode, 400);
      expect(
        await codeOf(res),
        'patch_asset_commit_signature_on_managed_release',
      );
    });

    test('no key secret is 503', () async {
      final m = await managedSetup();
      final noSecret = Api(
        repo,
        store,
        sqliteConfig(
          tmp.path,
          assetRevisions: {_rev},
          patchSigningKeySecret: null,
        ),
      );
      final res = await commit(
        m.appId,
        m.patch,
        entries({'a': logo}),
        via: noSecret,
      );
      expect(res.statusCode, 503);
      expect(await codeOf(res), 'patch_asset_commit_signing_unavailable');
    });

    test('a signer failure is 424 and commits nothing', () async {
      final m = await managedSetup();
      await repo.db.query(
        'UPDATE signing_keys SET private_key_enc = @p WHERE id = @id',
        {'p': 'garbage', 'id': m.keyId},
      );
      final res = await commit(m.appId, m.patch, entries({'a': logo}));
      expect(res.statusCode, 424);
      expect(await codeOf(res), 'patch_asset_commit_signing_error');
      expect(await repo.assetManifest(m.patch, 'android'), isNull);
    });

    test(
      'a customer-signed release needs its signature; it is stored',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        await repo.createArtifact(
          ownerKind: 'release',
          ownerId: s.releaseId,
          arch: 'aarch64',
          platform: 'android',
          hash: 'x',
          size: 1,
          signingMode: 'customer',
        );
        await uploadBlobs(s.appId, patch, [logo]);
        final missing = await commit(s.appId, patch, entries({'a': logo}));
        expect(missing.statusCode, 400);
        expect(await codeOf(missing), 'patch_signature_missing');
        final ok = await commit(
          s.appId,
          patch,
          entries({'a': logo}),
          signature: 'c2ln',
        );
        expect(ok.statusCode, 200);
        expect((await jsonOf(ok))['hash_signature'], 'c2ln');
      },
    );
  });

  group('promote guard', () {
    test(
      'a plan declared at creation blocks promote until committed',
      () async {
        final s = await seed();
        final patch = await makePatch(s, assetPlatforms: ['android']);
        final blocked = await promote(s.appId, patch, s.stable);
        expect(blocked.statusCode, 409);
        expect(await codeOf(blocked), 'patch_asset_commit_pending');
        await uploadBlobs(s.appId, patch, [logo]);
        expect((await promote(s.appId, patch, s.stable)).statusCode, 409);
        expect(
          (await commit(s.appId, patch, entries({'a': logo}))).statusCode,
          200,
        );
        expect((await promote(s.appId, patch, s.stable)).statusCode, 204);
      },
    );

    test('the first uploads call declares every platform of an undeclared '
        'patch', () async {
      final s = await seed();
      final free = await makePatch(s, platforms: {'android', 'ios'});
      expect((await promote(s.appId, free, s.stable)).statusCode, 204);
      final s2 = await seed();
      final p2 = await makePatch(s2, platforms: {'android', 'ios'});
      await uploadBlobs(s2.appId, p2, [logo]);
      final blocked = await promote(s2.appId, p2, s2.stable);
      final body = await jsonOf(blocked);
      expect(body['code'], 'patch_asset_commit_pending');
      expect(body['message'], allOf(contains('android'), contains('ios')));
    });

    test(
      'a promote of one platform ignores another platform\'s plan',
      () async {
        final s = await seed();
        final patch = await makePatch(
          s,
          platforms: {'android', 'ios'},
          assetPlatforms: ['android', 'ios'],
        );
        await uploadBlobs(s.appId, patch, [logo]);
        final a = entries({'a': logo});
        expect(
          (await commit(s.appId, patch, a, platform: 'android')).statusCode,
          200,
        );
        expect((await promote(s.appId, patch, s.stable)).statusCode, 409);
        expect(
          (await promote(
            s.appId,
            patch,
            s.stable,
            platforms: ['ios'],
          )).statusCode,
          409,
        );
        expect(
          (await promote(
            s.appId,
            patch,
            s.stable,
            platforms: ['android'],
          )).statusCode,
          204,
        );
      },
    );

    test('a plan never expires', () async {
      final s = await seed();
      final patch = await makePatch(s, assetPlatforms: ['android']);
      await repo.db.query('UPDATE patch_asset_plans SET declared_at = @t', {
        't': DateTime.utc(2000),
      });
      await repo.purgeStaleAssetBlobs(
        Duration.zero,
        deleteObject: store.delete,
      );
      expect(
        await codeOf(await promote(s.appId, patch, s.stable)),
        'patch_asset_commit_pending',
      );
    });
  });

  group('device check', () {
    Future<({String appId, int patch})> live() async {
      final s = await seed();
      final patch = await makePatch(s, assetPlatforms: ['android']);
      await uploadBlobs(s.appId, patch, [logo]);
      expect(
        (await commit(
          s.appId,
          patch,
          entries({'assets/logo.png': logo}),
        )).statusCode,
        200,
      );
      expect((await promote(s.appId, patch, s.stable)).statusCode, 204);
      return (appId: s.appId, patch: patch);
    }

    test('offers asset_manifest for the requesting platform', () async {
      final l = await live();
      final res = await check(l.appId);
      expect(res['patch_available'], isTrue);
      final m = (res['patch'] as Map)['asset_manifest'] as Map;
      final stored = (await repo.assetManifest(l.patch, 'android'))!;
      expect(m['hash'], stored.hash);
      expect(m['hash_signature'], isNull);
      expect(
        m['blob_base_url'],
        allOf(
          startsWith('http://localhost:8080/api/v1/patch-assets/${l.patch}/'),
          endsWith('/blobs'),
        ),
      );
      expect(m['manifest_url'], endsWith('/manifest.json'));
    });

    test('a patch without a manifest has no asset_manifest', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await promote(s.appId, patch, s.stable);
      final res = await check(s.appId);
      expect((res['patch'] as Map).containsKey('asset_manifest'), isFalse);
    });

    test('support off withholds a patch that has a manifest', () async {
      final l = await live();
      final off = Api(repo, store, sqliteConfig(tmp.path));
      expect((await check(l.appId, via: off))['patch_available'], isFalse);
      expect((await check(l.appId))['patch_available'], isTrue);
    });
  });

  group('downloads', () {
    late String appId;
    late int patchId;
    late int stable;
    late int beta;
    late String blobUrl;
    late String manifestUrl;

    Future<void> setUpLive({bool presign = false}) async {
      if (presign) await reboot(presign: true);
      final s = await seed();
      final patch = await makePatch(s, assetPlatforms: ['android']);
      await uploadBlobs(s.appId, patch, [logo]);
      await commit(s.appId, patch, entries({'assets/logo.png': logo}));
      await promote(s.appId, patch, s.stable);
      await promote(s.appId, patch, s.beta);
      appId = s.appId;
      patchId = patch;
      stable = s.stable;
      beta = s.beta;
      final m =
          ((await check(s.appId))['patch'] as Map)['asset_manifest'] as Map;
      blobUrl = '${Uri.parse(m['blob_base_url'] as String).path}/${_sha(logo)}';
      manifestUrl = presign
          ? m['manifest_url'] as String
          : Uri.parse(m['manifest_url'] as String).path;
    }

    Future<Response> get(String path, {Map<String, String> hdrs = const {}}) =>
        send('GET', path, auth: false, headers: hdrs);

    // /api/v1/patch-assets/{patch}/{platform}/{channel}/{exp}/{sig}/blobs/{h}
    // splits to: '', api, v1, patch-assets, patch(4), platform(5),
    // channel(6), exp(7), sig(8), blobs(9), hash(10).
    String swap(int index, String value) =>
        ([...blobUrl.split('/')]..[index] = value).join('/');

    test('streams the blob on the filesystem backend, with ranges', () async {
      await setUpLive();
      final res = await get(blobUrl);
      expect(res.statusCode, 200);
      expect(res.headers[HttpHeaders.cacheControlHeader], 'private, no-store');
      expect(await bodyOf(res), logo);
      final part = await get(
        blobUrl,
        hdrs: {HttpHeaders.rangeHeader: 'bytes=2-4'},
      );
      expect(part.statusCode, 206);
      expect(utf8.decode(await bodyOf(part)), 'go-');
      expect(
        part.headers[HttpHeaders.contentRangeHeader],
        'bytes 2-4/${logo.length}',
      );
      final bad = await get(
        blobUrl,
        hdrs: {HttpHeaders.rangeHeader: 'bytes=99-100'},
      );
      expect(bad.statusCode, 416);
    });

    test('serves the manifest on the filesystem backend', () async {
      await setUpLive();
      final res = await get(manifestUrl);
      expect(res.statusCode, 200);
      expect(res.headers[HttpHeaders.cacheControlHeader], 'private, no-store');
      final stored = (await repo.assetManifest(patchId, 'android'))!;
      expect(_sha(await bodyOf(res)), stored.hash);
    });

    test('302s to a presigned URL with no-store on an object store', () async {
      await setUpLive(presign: true);
      final res = await get(blobUrl);
      expect(res.statusCode, 302);
      expect(res.headers[HttpHeaders.cacheControlHeader], 'private, no-store');
      expect(
        res.headers[HttpHeaders.locationHeader],
        startsWith(
          'https://objects.example.com/bucket/'
          '${assetBlobKey(appId, patchId, _sha(logo))}',
        ),
      );
      expect(manifestUrl, startsWith('https://objects.example.com/bucket/'));
    });

    test('malformed segments are 404', () async {
      await setUpLive();
      final prefix = blobUrl.substring(0, blobUrl.lastIndexOf('/blobs/'));
      for (final path in [
        '$prefix/blobs/${'A' * 64}',
        '$prefix/blobs/${'a' * 63}',
        '$prefix/blobs/${_sha(logo)}/extra',
        '$prefix/other/${_sha(logo)}',
        swap(5, 'web'),
        swap(6, 'x'),
        swap(7, '-1'),
        swap(4, 'x'),
      ]) {
        expect((await get(path)).statusCode, 404, reason: path);
      }
    });

    test('a tampered, expired or foreign signature is 403', () async {
      await setUpLive();
      expect((await get(swap(6, '$beta'))).statusCode, 403);
      final sig = blobUrl.split('/')[8];
      expect(
        (await get(
          swap(8, '${sig.substring(0, 63)}${sig[63] == '0' ? '1' : '0'}'),
        )).statusCode,
        403,
      );
      final signer = UrlSigner(config.urlSigningSecret);
      final exp = int.parse(blobUrl.split('/')[7]);
      final dl = signer.sign(
        '$patchId',
        DateTime.fromMillisecondsSinceEpoch(exp * 1000),
      );
      expect((await get(swap(8, dl.sig))).statusCode, 403);
      final past = signer.signPatchAssets(
        patchId,
        'android',
        stable,
        DateTime.now().subtract(const Duration(minutes: 1)),
      );
      final expired = swap(7, '${past.exp}').split('/')..[8] = past.sig;
      final res = await get(expired.join('/'));
      expect(res.statusCode, 403);
      expect(res.headers[HttpHeaders.cacheControlHeader], 'private, no-store');
    });

    test('a hash outside the manifest is 404', () async {
      await setUpLive();
      final stray = utf8.encode('stray');
      await declare(appId, patchId, [stray]);
      final prefix = blobUrl.substring(0, blobUrl.lastIndexOf('/'));
      expect((await get('$prefix/${_sha(stray)}')).statusCode, 404);
      expect((await get('$prefix/${'f' * 64}')).statusCode, 404);
    });

    test('a rollback on one channel stops that channel only', () async {
      await setUpLive();
      expect((await get(blobUrl)).statusCode, 200);
      await repo.withdraw(stable, patchId, rollback: true);
      expect((await get(blobUrl)).statusCode, 404);
      expect((await get(manifestUrl)).statusCode, 404);
      final m =
          ((await check(appId, channel: 'beta'))['patch']
                  as Map)['asset_manifest']
              as Map;
      final betaUrl =
          '${Uri.parse(m['blob_base_url'] as String).path}/${_sha(logo)}';
      expect((await get(betaUrl)).statusCode, 200);
    });

    test('a platform the channel does not serve is 404', () async {
      final s = await seed();
      final patch = await makePatch(
        s,
        platforms: {'android', 'ios'},
        assetPlatforms: ['android', 'ios'],
      );
      await uploadBlobs(s.appId, patch, [logo]);
      final a = entries({'a': logo});
      await commit(s.appId, patch, a, platform: 'android');
      await commit(s.appId, patch, a, platform: 'ios');
      expect(
        (await promote(
          s.appId,
          patch,
          s.stable,
          platforms: ['android'],
        )).statusCode,
        204,
      );
      final signer = UrlSigner(config.urlSigningSecret);
      String url(String platform) {
        final sig = signer.signPatchAssets(
          patch,
          platform,
          s.stable,
          DateTime.now().add(const Duration(hours: 1)),
        );
        return '/api/v1/patch-assets/$patch/$platform/${s.stable}/${sig.exp}/'
            '${sig.sig}/blobs/${_sha(logo)}';
      }

      expect((await get(url('android'))).statusCode, 200);
      expect((await get(url('ios'))).statusCode, 404);
    });

    test(
      'support off, a deleted channel and an archived app are 404',
      () async {
        await setUpLive();
        final off = Api(repo, store, sqliteConfig(tmp.path));
        expect(
          (await send('GET', blobUrl, auth: false, via: off)).statusCode,
          404,
        );
        expect((await get(blobUrl)).statusCode, 200);
        await repo.archiveApp(appId);
        expect((await get(blobUrl)).statusCode, 404);
      },
    );
  });

  group('logs', () {
    test('the signature segment is masked in the request log', () {
      final sig = 'f' * 64;
      expect(
        loggedRequestPath(
          Uri.parse('api/v1/patch-assets/7/android/3/1767312000/$sig/blobs/x'),
        ),
        'api/v1/patch-assets/7/android/3/1767312000/{sig}/blobs/x',
      );
      expect(loggedRequestPath(Uri.parse('api/v1/apps')), 'api/v1/apps');
    });
  });

  group('deletion and janitor', () {
    test('deleting a release removes blobs, manifests and rows', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo]);
      await commit(s.appId, patch, entries({'a': logo}));
      final blobKey = assetBlobKey(s.appId, patch, _sha(logo));
      final manifestKey = assetManifestKey(s.appId, patch, 'android');
      expect(await store.exists(blobKey), isTrue);
      expect(await store.exists(manifestKey), isTrue);
      final res = await send(
        'DELETE',
        '/api/v1/apps/${s.appId}/releases/${s.releaseId}?force=true',
      );
      expect(res.statusCode, 204, reason: await res.readAsString());
      expect(await store.exists(blobKey), isFalse);
      expect(await store.exists(manifestKey), isFalse);
      for (final table in [
        'patch_asset_blobs',
        'patch_asset_plans',
        'patch_asset_manifests',
        'patch_asset_manifest_entries',
      ]) {
        expect(
          await repo.db.query('SELECT 1 FROM $table'),
          isEmpty,
          reason: table,
        );
      }
    });

    Future<int> purge(Duration ttl) =>
        repo.purgeStaleAssetBlobs(ttl, deleteObject: store.delete);

    Future<void> backdate(int patch, {bool touched = false}) => repo.db.query(
      'UPDATE patch_asset_blobs SET created_at = @t'
      '${touched ? ', updated_at = @t' : ''} WHERE patch_id = @p',
      {
        't': DateTime.now().toUtc().subtract(const Duration(hours: 5)),
        'p': patch,
      },
    );

    test(
      'removes unreferenced blobs, keeps referenced and young ones',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        final stray = utf8.encode('stray');
        await uploadBlobs(s.appId, patch, [logo, stray]);
        await commit(s.appId, patch, entries({'a': logo}));
        expect(await purge(const Duration(hours: 1)), 0);
        await backdate(patch);
        expect(await purge(const Duration(hours: 1)), 1);
        final strayKey = assetBlobKey(s.appId, patch, _sha(stray));
        expect(await store.exists(strayKey), isFalse);
        expect(
          await store.exists(assetBlobKey(s.appId, patch, _sha(logo))),
          isTrue,
        );
        final left = await repo.db.query('SELECT hash FROM patch_asset_blobs');
        expect(left.single['hash'], _sha(logo));
      },
    );

    test(
      'a re-declare restarts the clock, so the janitor keeps the blob',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        await uploadBlobs(s.appId, patch, [logo]);
        await backdate(patch);
        expect((await declare(s.appId, patch, [logo])).statusCode, 200);
        expect(await purge(const Duration(hours: 1)), 0);
        expect(
          await store.exists(assetBlobKey(s.appId, patch, _sha(logo))),
          isTrue,
        );
      },
    );

    test(
      'a blob purged and declared again verifies with its object present',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        await uploadBlobs(s.appId, patch, [logo]);
        await backdate(patch);
        expect(await purge(const Duration(hours: 1)), 1);
        // The retrying client: the same blob, after the janitor ran.
        await uploadBlobs(s.appId, patch, [logo]);
        final c = await commit(s.appId, patch, entries({'a': logo}));
        expect(c.statusCode, 200, reason: await c.readAsString());
        expect(
          await store.exists(assetBlobKey(s.appId, patch, _sha(logo))),
          isTrue,
        );
      },
    );

    test('a commit mid-flight is not purged until it looks crashed', () async {
      final s = await seed();
      final patch = await makePatch(s);
      final res = await declare(s.appId, patch, [logo]);
      final token =
          (((await jsonOf(res))['uploads'] as List).single as Map)['url']
              .toString()
              .split('/')
              .last;
      final blob = (await repo.assetBlobByToken(token))!;
      expect(await repo.claimAssetBlob(blob.id), isTrue);
      await backdate(patch);
      expect(await purge(const Duration(hours: 1)), 0);
      // Declared again inside the window: stays uploading.
      await declare(s.appId, patch, [logo]);
      expect((await repo.assetBlobByToken(token))!.status, 'uploading');
      // Untouched past the window: reclaimed, then removable.
      await backdate(patch, touched: true);
      await declare(s.appId, patch, [logo]);
      expect((await repo.assetBlobByToken(token))!.status, 'pending');
      await backdate(patch, touched: true);
      expect(await purge(const Duration(hours: 1)), 1);
    });

    test('a commit refuses a blob whose object is gone', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo]);
      await store.delete(assetBlobKey(s.appId, patch, _sha(logo)));
      final c = await commit(s.appId, patch, entries({'a': logo}));
      expect(c.statusCode, 409);
      expect(await codeOf(c), 'patch_asset_blob_missing');
    });
  });

  group('more checks', () {
    test('an unsigned release stores no supplied signature', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo]);
      final res = await commit(
        s.appId,
        patch,
        entries({'a': logo}),
        signature: 'c2ln',
      );
      expect((await jsonOf(res))['hash_signature'], isNull);
      expect(
        (await repo.assetManifest(patch, 'android'))!.hashSignature,
        isNull,
      );
    });

    test('an oversized signature is refused', () async {
      final s = await seed();
      final patch = await makePatch(s);
      await uploadBlobs(s.appId, patch, [logo]);
      final res = await commit(
        s.appId,
        patch,
        entries({'a': logo}),
        signature: 'A' * (assetMaxSignatureLength + 1),
      );
      expect(res.statusCode, 400);
    });

    test('the blob count is capped across calls', () async {
      await reboot(
        override: sqliteConfig(
          Directory.systemTemp.createTempSync('cps_assets_cnt').path,
          assetRevisions: {_rev},
          assetMaxEntries: 2,
        ),
      );
      final s = await seed();
      final patch = await makePatch(s);
      expect(
        (await declare(s.appId, patch, [
          utf8.encode('a'),
          utf8.encode('b'),
        ])).statusCode,
        200,
      );
      final over = await declare(s.appId, patch, [utf8.encode('c')]);
      expect(over.statusCode, 413);
      expect(await codeOf(over), 'patch_asset_limit_exceeded');
    });

    test('asset_platforms must be platforms the release has', () async {
      final s = await seed();
      await repo.db.query(
        'DELETE FROM release_platform_status WHERE release_id = @r AND platform = @p',
        {'r': s.releaseId, 'p': 'ios'},
      );
      final res = await send(
        'POST',
        '/api/v1/apps/${s.appId}/patches',
        json: {
          'release_id': s.releaseId,
          'asset_platforms': ['ios'],
        },
      );
      expect(res.statusCode, 400);
    });

    test(
      'promote and commit race: no live platform without its manifest',
      () async {
        final s = await seed();
        final patch = await makePatch(s, assetPlatforms: ['android']);
        await uploadBlobs(s.appId, patch, [logo]);
        final results = await Future.wait([
          promote(s.appId, patch, s.stable),
          commit(s.appId, patch, entries({'a': logo})),
        ]);
        final promoted = results[0].statusCode == 204;
        final committed = results[1].statusCode == 200;
        expect(promoted && !committed, isFalse);
        expect(await repo.assetManifest(patch, 'android') != null, committed);
      },
    );

    test('a 0-byte blob downloads as an empty 200', () async {
      final s = await seed();
      final patch = await makePatch(s, assetPlatforms: ['android']);
      await uploadBlobs(s.appId, patch, [const <int>[]]);
      await commit(s.appId, patch, entries({'.keep': const <int>[]}));
      await promote(s.appId, patch, s.stable);
      final m =
          ((await check(s.appId))['patch'] as Map)['asset_manifest'] as Map;
      final url =
          '${Uri.parse(m['blob_base_url'] as String).path}/$emptyBlobHash';
      final res = await send('GET', url, auth: false);
      expect(res.statusCode, 200);
      expect(await bodyOf(res), isEmpty);
    });

    test(
      'a user without access cannot PUT a blob; another app cannot declare',
      () async {
        final s = await seed();
        final patch = await makePatch(s);
        final res = await declare(s.appId, patch, [logo]);
        final u = ((await jsonOf(res))['uploads'] as List).single as Map;
        final other = await repo.upsertUser('mallory@evil.test', 'M');
        final otherKey = await repo.createApiKey(other.id);
        final r = await send(
          'PUT',
          Uri.parse(u['url'] as String).path,
          bytes: logo,
          key: otherKey,
          headers: {
            HttpHeaders.contentRangeHeader:
                'bytes 0-${logo.length - 1}/${logo.length}',
          },
        );
        expect(r.statusCode, 403);

        final s2 = await seed();
        final cross = await declare(s2.appId, patch, [logo]);
        expect(cross.statusCode, 404);
        expect(await codeOf(cross), 'patch_asset_uploads_patch_not_found');
      },
    );

    test(
      'a 500 on the download route logs the path without its signature',
      () async {
        final s = await seed();
        final patch = await makePatch(s, assetPlatforms: ['android']);
        await uploadBlobs(s.appId, patch, [logo]);
        await commit(s.appId, patch, entries({'a': logo}));
        await promote(s.appId, patch, s.stable);
        final m =
            ((await check(s.appId))['patch'] as Map)['asset_manifest'] as Map;
        final url =
            '${Uri.parse(m['blob_base_url'] as String).path}/${_sha(logo)}';
        final sig = url.split('/')[8];
        final lines = <String>[];
        final saved = logSink;
        logSink = lines.add;
        addTearDown(() => logSink = saved);
        final boom = Api(_BoomRepo(repo.db), store, config);
        final res = await send('GET', url, auth: false, via: boom);
        expect(res.statusCode, 500);
        final log = lines.join('\n');
        expect(log, contains('unhandled request error'));
        expect(log, contains('{sig}'));
        expect(log, isNot(contains(sig)));
        final nf = await send(
          'GET',
          '/api/v1/patch-assets/1/android/2/3/$sig/x/y/z/w',
          auth: false,
        );
        expect(await nf.readAsString(), isNot(contains(sig)));
      },
    );
  });

  group('S3 presigning', () {
    // AWS's published example, "Authenticating Requests: Using Query
    // Parameters" (docs.aws.amazon.com).
    test('presignUrl matches the AWS query-string example', () {
      final url = presignUrl(
        method: 'GET',
        url: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
        now: DateTime.utc(2013, 5, 24),
        ttl: const Duration(seconds: 86400),
        accessKey: 'AKIAIOSFODNN7EXAMPLE',
        secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
        region: 'us-east-1',
      );
      expect(
        url.toString(),
        'https://examplebucket.s3.amazonaws.com/test.txt'
        '?X-Amz-Algorithm=AWS4-HMAC-SHA256'
        '&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2F'
        'aws4_request'
        '&X-Amz-Date=20130524T000000Z'
        '&X-Amz-Expires=86400'
        '&X-Amz-SignedHeaders=host'
        '&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404',
      );
    });

    test('presignGet signs for the public endpoint, not the internal one', () {
      final client = S3Client(
        endpoint: Uri.parse('http://minio:9000'),
        publicEndpoint: Uri.parse('https://objects.example.com'),
        region: 'us-east-1',
        accessKey: 'AKIAIOSFODNN7EXAMPLE',
        secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
        bucket: 'artifacts',
        clock: () => DateTime.utc(2026, 12, 2, 10),
      );
      final url = client.presignGet(
        'patch-assets/app/7/blobs/abc',
        const Duration(seconds: 300),
      );
      expect(url.host, 'objects.example.com');
      expect(url.path, '/artifacts/patch-assets/app/7/blobs/abc');
      expect(url.queryParameters['X-Amz-Expires'], '300');
      expect(url.queryParameters['X-Amz-Date'], '20261202T100000Z');
      client.close();
    });

    test('a ttl over a week is clamped to what S3 accepts', () {
      final url = presignUrl(
        method: 'GET',
        url: Uri.parse('https://b.s3.amazonaws.com/k'),
        now: DateTime.utc(2026),
        ttl: const Duration(days: 30),
        accessKey: 'a',
        secretKey: 'b',
        region: 'us-east-1',
      );
      expect(url.queryParameters['X-Amz-Expires'], '604800');
    });
  });

  group('config', () {
    Map<String, String> env([Map<String, String> extra = const {}]) => {
      'STORAGE_BACKEND': 's3',
      'S3_ENDPOINT': 'http://minio:9000',
      ...extra,
    };

    group('default revision list', () {
      const defaultRev = '928dcecd110aef5dc0bf7618cd3d0b0c0954f0a3';
      const defaultRev2 = '31f6e6c4a296ff8459ef0256289a37c31870c010';
      const defaultRev3 = '273720bac6c184009837cd4376f41b93a76ae7a1';
      const defaultRev4 = '0fcf42b4b1d0b2f010ea016365e0d80e1c57845c';
      const defaultRev5 = '6dd819cb2e27cd98eaf1fd88480f41d2fe5268bc';
      const defaultRev6 = '54173d77e989dd09b5164f8393a10b88f7002ee4';
      const publicEndpoint = {
        'S3_PUBLIC_ENDPOINT': 'https://objects.example.com',
      };

      test('unset: on for the six listed revisions only', () {
        final c = Config.fromEnv({});
        expect(c.patchAssetFlutterRevisions, {
          defaultRev,
          defaultRev2,
          defaultRev3,
          defaultRev4,
          defaultRev5,
          defaultRev6,
        });
        expect(c.supportsAssets(defaultRev), isTrue);
        expect(c.supportsAssets(defaultRev2), isTrue);
        expect(c.supportsAssets(defaultRev3), isTrue);
        expect(c.supportsAssets(defaultRev4), isTrue);
        expect(c.supportsAssets(defaultRev5), isTrue);
        expect(c.supportsAssets(defaultRev6), isTrue);
        expect(c.supportsAssets('654a8fe2${'a' * 32}'), isFalse);
        expect(c.startupWarnings, isEmpty);
      });

      test('an explicit list replaces the default exactly', () {
        final c = Config.fromEnv({'PATCH_ASSET_FLUTTER_REVISIONS': 'x, y'});
        expect(c.patchAssetFlutterRevisions, {'x', 'y'});
        expect(c.supportsAssets(defaultRev), isFalse);
        expect(c.supportsAssets(defaultRev2), isFalse);
        expect(c.supportsAssets(defaultRev3), isFalse);
        expect(c.supportsAssets(defaultRev4), isFalse);
        expect(c.supportsAssets(defaultRev5), isFalse);
        expect(c.supportsAssets(defaultRev6), isFalse);
      });

      test('an explicit empty value turns it off', () {
        final c = Config.fromEnv({'PATCH_ASSET_FLUTTER_REVISIONS': ''});
        expect(c.patchAssetFlutterRevisions, isEmpty);
        expect(c.supportsAssets(defaultRev), isFalse);
        expect(c.patchAssetPatchingEnabled, isFalse);
      });

      test('PATCH_ASSET_PATCHING=off still wins over the default', () {
        final c = Config.fromEnv({'PATCH_ASSET_PATCHING': 'off'});
        expect(c.supportsAssets(defaultRev), isFalse);
        final withList = Config.fromEnv({
          'PATCH_ASSET_PATCHING': 'off',
          'PATCH_ASSET_FLUTTER_REVISIONS': defaultRev,
        });
        expect(withList.supportsAssets(defaultRev), isFalse);
      });

      test('s3, default list, usable public endpoint: on, no warning', () {
        final c = Config.fromEnv(env(publicEndpoint));
        expect(c.supportsAssets(defaultRev), isTrue);
        expect(c.validate().join(), isNot(contains('S3_PUBLIC_ENDPOINT')));
        expect(c.startupWarnings, isEmpty);
      });

      test('s3, default list, no public endpoint: starts, off, warns once', () {
        final c = Config.fromEnv(env());
        expect(c.patchAssetFlutterRevisions, isEmpty);
        expect(c.supportsAssets(defaultRev), isFalse);
        expect(c.validate().join(), isNot(contains('S3_PUBLIC_ENDPOINT')));
        expect(c.startupWarnings, hasLength(1));
        expect(c.startupWarnings.single, contains('S3_PUBLIC_ENDPOINT'));
      });

      test('s3, default list, empty public endpoint: starts, off, warns', () {
        final c = Config.fromEnv(env({'S3_PUBLIC_ENDPOINT': ''}));
        expect(c.supportsAssets(defaultRev), isFalse);
        expect(c.startupWarnings, hasLength(1));
      });

      test('s3, default list, set but invalid public endpoint: refused', () {
        for (final bad in [
          'http://localhost:9000',
          'http://minio:9000',
          'https://objects.example.com/bucket',
          'ftp://objects.example.com',
        ]) {
          final c = Config.fromEnv(env({'S3_PUBLIC_ENDPOINT': bad}));
          expect(c.supportsAssets(defaultRev), isTrue, reason: bad);
          expect(c.validate().join(), contains('S3_PUBLIC_ENDPOINT'));
          expect(c.startupWarnings, isEmpty, reason: bad);
        }
      });

      test(
        'S3_ENDPOINT alone infers s3 and also stays off, with a warning',
        () {
          final c = Config.fromEnv({'S3_ENDPOINT': 'http://minio:9000'});
          expect(c.storageBackend, 's3');
          expect(c.patchAssetFlutterRevisions, isEmpty);
          expect(c.startupWarnings, hasLength(1));
        },
      );

      test('STORAGE_BACKEND=file with S3_ENDPOINT set: on, no warning', () {
        final c = Config.fromEnv({
          'STORAGE_BACKEND': 'file',
          'S3_ENDPOINT': 'http://minio:9000',
        });
        expect(c.supportsAssets(defaultRev), isTrue);
        expect(c.startupWarnings, isEmpty);
        expect(c.validate().join(), isNot(contains('S3_PUBLIC_ENDPOINT')));
      });

      test('STORAGE_BACKEND=s3 without S3_ENDPOINT: off, warns', () {
        final c = Config.fromEnv({'STORAGE_BACKEND': 's3'});
        expect(c.supportsAssets(defaultRev), isFalse);
        expect(c.startupWarnings, hasLength(1));
      });

      test('s3, explicit list, no public endpoint: still refused', () {
        final c = Config.fromEnv(
          env({'PATCH_ASSET_FLUTTER_REVISIONS': defaultRev}),
        );
        expect(c.validate().join(), contains('S3_PUBLIC_ENDPOINT is required'));
        expect(c.startupWarnings, isEmpty);
      });

      test('s3, kill switch, no public endpoint: no warning', () {
        final c = Config.fromEnv(env({'PATCH_ASSET_PATCHING': 'off'}));
        expect(c.startupWarnings, isEmpty);
      });
    });

    test('S3_PUBLIC_ENDPOINT is required when the feature is on, on s3', () {
      final on = {'PATCH_ASSET_FLUTTER_REVISIONS': _rev};
      expect(
        Config.fromEnv(env()).validate().join(),
        isNot(contains('S3_PUBLIC_ENDPOINT')),
      );
      expect(
        Config.fromEnv(env(on)).validate().join(),
        contains('S3_PUBLIC_ENDPOINT is required'),
      );
      for (final bad in [
        'http://localhost:9000',
        'http://minio:9000',
        'ftp://objects.example.com',
      ]) {
        expect(
          Config.fromEnv(
            env({...on, 'S3_PUBLIC_ENDPOINT': bad}),
          ).validate().join(),
          contains('S3_PUBLIC_ENDPOINT'),
          reason: bad,
        );
      }
      expect(
        Config.fromEnv(
          env({...on, 'S3_PUBLIC_ENDPOINT': 'https://objects.example.com'}),
        ).validate().join(),
        isNot(contains('S3_PUBLIC_ENDPOINT')),
      );
      expect(
        Config.fromEnv(
          env({...on, 'PATCH_ASSET_PATCHING': 'off'}),
        ).validate().join(),
        isNot(contains('S3_PUBLIC_ENDPOINT')),
      );
    });

    test('S3_PUBLIC_ENDPOINT shape: path, loopback by address, warnings', () {
      final on = {'PATCH_ASSET_FLUTTER_REVISIONS': _rev};
      String problems(String endpoint) => Config.fromEnv(
        env({...on, 'S3_PUBLIC_ENDPOINT': endpoint}),
      ).validate().join();
      expect(problems('https://cdn.example.com/x'), contains('bare origin'));
      expect(problems('http://127.0.0.1:9000'), contains('S3_PUBLIC_ENDPOINT'));
      expect(problems('http://[::1]:9000'), contains('S3_PUBLIC_ENDPOINT'));
      expect(problems('https://127.example.com'), isNot(contains('S3_PUBLIC')));
      expect(
        problems('https://[2001:db8::1]:9000'),
        isNot(contains('S3_PUBLIC')),
      );
      List<String> warnings(String endpoint) => Config.fromEnv(
        env({...on, 'S3_PUBLIC_ENDPOINT': endpoint}),
      ).productionWarnings.where((w) => w.contains('S3_PUBLIC')).toList();
      expect(warnings('https://objects.example.com'), isEmpty);
      expect(warnings('http://objects.example.com'), hasLength(1));
      expect(warnings('https://10.1.2.3'), hasLength(1));
      expect(warnings('https://192.168.1.5'), hasLength(1));
    });

    test('PATCH_ASSET_* values are range-checked', () {
      for (final bad in [
        {'PATCH_ASSET_MAX_BYTES': '0'},
        {'PATCH_ASSET_MAX_ENTRIES': '0'},
        {'PATCH_ASSET_URL_TTL': '0'},
        {'PATCH_ASSET_URL_TTL': '604801'},
        {'PATCH_ASSET_PENDING_TTL': '0'},
        {'PATCH_ASSET_DEVICE_MAX_BYTES': '-1'},
      ]) {
        final c = Config.fromEnv({
          'PATCH_ASSET_FLUTTER_REVISIONS': _rev,
          ...bad,
        });
        expect(c.validate().join(), contains(bad.keys.single), reason: '$bad');
      }
      expect(
        () => Config.fromEnv({'PATCH_ASSET_DEVICE_MAX_BYTES': 'lots'}),
        throwsFormatException,
      );
    });

    test('limits parse; supportsAssets reads the revision list', () {
      final c = Config.fromEnv({
        'PATCH_ASSET_MAX_BYTES': '100',
        'PATCH_ASSET_MAX_ENTRIES': '7',
      });
      expect(c.patchAssetMaxBytes, 100);
      expect(c.patchAssetMaxEntries, 7);
      expect(c.supportsAssets('x'), isFalse);
      final on = Config.fromEnv({'PATCH_ASSET_FLUTTER_REVISIONS': 'x, y'});
      expect(on.supportsAssets('y'), isTrue);
      expect(on.supportsAssets(null), isFalse);
    });
  });
}
