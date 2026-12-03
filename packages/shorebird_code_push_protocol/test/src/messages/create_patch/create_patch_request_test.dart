import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';
import 'package:test/test.dart';

void main() {
  group(CreatePatchRequest, () {
    test('can be (de)serialized', () {
      const request = CreatePatchRequest(
        releaseId: 1234,
        metadata: {'foo': 'bar'},
      );
      expect(
        CreatePatchRequest.fromJson(request.toJson()).toJson(),
        equals(request.toJson()),
      );
    });

    test('serializes asset_platforms only when set', () {
      const none = CreatePatchRequest(releaseId: 1, metadata: {});
      expect(none.toJson(), isNot(contains('asset_platforms')));
      const request = CreatePatchRequest(
        releaseId: 1,
        metadata: {},
        assetPlatforms: [ReleasePlatform.android, ReleasePlatform.ios],
      );
      expect(request.toJson()['asset_platforms'], ['android', 'ios']);
      final parsed = CreatePatchRequest.fromJson(request.toJson());
      expect(parsed.assetPlatforms, request.assetPlatforms);
      expect(parsed, equals(request));
      expect(parsed, isNot(equals(none)));
    });

    test('can be (de)serialized without metadata', () {
      const request = CreatePatchRequest(
        releaseId: 1234,
        metadata: {'foo': 'bar'},
      );
      expect(
        CreatePatchRequest.fromJson(request.toJson()).toJson(),
        equals(request.toJson()),
      );
    });
  });
}
