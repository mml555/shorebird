import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('Release asset fields', () {
    Map<String, dynamic> baseJson() => {
      'id': 1,
      'app_id': 'app',
      'version': '1.0.0',
      'flutter_revision': 'rev',
      'flutter_version': '3.50.1',
      'display_name': null,
      'platforms': {
        'android': {'status': 'active'},
      },
      'created_at': DateTime(2022).toIso8601String(),
      'updated_at': DateTime(2022).toIso8601String(),
    };

    test('default to unsupported with no limit', () {
      final release = Release.fromJson(baseJson());
      expect(release.supportsAssets, isFalse);
      expect(release.assetMaxBytes, isNull);
      expect(release.toJson().containsKey('asset_max_bytes'), isFalse);
    });

    test('round-trip supports_assets and asset_max_bytes', () {
      final release = Release.fromJson({
        ...baseJson(),
        'supports_assets': true,
        'asset_max_bytes': 1048576,
      });
      expect(release.supportsAssets, isTrue);
      expect(release.assetMaxBytes, equals(1048576));
      final again = Release.fromJson(release.toJson());
      expect(again.supportsAssets, isTrue);
      expect(again.assetMaxBytes, equals(1048576));
    });
  });
}
