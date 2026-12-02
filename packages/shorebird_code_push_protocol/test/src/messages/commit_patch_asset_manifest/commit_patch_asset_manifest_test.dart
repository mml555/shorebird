import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';
import 'package:test/test.dart';

void main() {
  const entry = PatchAssetManifestEntry(
    hash: 'abc',
    size: 3,
    encoding: 'whole',
  );

  group(CommitPatchAssetManifestRequest, () {
    test('serializes exactly the upstream shape without a platform', () {
      const request = CommitPatchAssetManifestRequest(
        assets: {'a.png': entry},
        hashSignature: 'sig',
      );
      expect(request.toJson(), {
        'assets': {
          'a.png': {'hash': 'abc', 'size': 3, 'encoding': 'whole'},
        },
        'hash_signature': 'sig',
      });
    });

    test('round-trips a platform', () {
      const request = CommitPatchAssetManifestRequest(
        assets: {'a.png': entry},
        platform: ReleasePlatform.android,
      );
      expect(request.toJson()['platform'], equals('android'));
      expect(
        CommitPatchAssetManifestRequest.fromJson(request.toJson()),
        equals(request),
      );
    });

    test('a request without a platform parses with a null platform', () {
      final json = <String, dynamic>{
        'assets': {
          'a.png': {'hash': 'abc', 'size': 3, 'encoding': 'whole'},
        },
      };
      final parsed = CommitPatchAssetManifestRequest.fromJson(json);
      expect(parsed.platform, isNull);
    });

    test('differs when only the platform differs', () {
      const a = CommitPatchAssetManifestRequest(
        assets: {'a.png': entry},
        platform: ReleasePlatform.ios,
      );
      const b = CommitPatchAssetManifestRequest(
        assets: {'a.png': entry},
        platform: ReleasePlatform.android,
      );
      expect(a, isNot(equals(b)));
    });
  });

  group(CommitPatchAssetManifestResponse, () {
    test('round-trips a platform and omits it when null', () {
      const withPlatform = CommitPatchAssetManifestResponse(
        hash: 'h',
        assetBytes: 3,
        platform: 'macos',
      );
      expect(
        CommitPatchAssetManifestResponse.fromJson(withPlatform.toJson()),
        equals(withPlatform),
      );
      const without = CommitPatchAssetManifestResponse(
        hash: 'h',
        assetBytes: 3,
      );
      expect(without.toJson().containsKey('platform'), isFalse);
    });

    test('an unknown platform parses instead of throwing', () {
      final json = <String, dynamic>{
        'hash': 'h',
        'asset_bytes': 3,
        'platform': 'web',
      };
      final parsed = CommitPatchAssetManifestResponse.fromJson(json);
      expect(parsed.platform, equals('web'));
    });
  });
}
