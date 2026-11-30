import 'package:shorebird_cli/src/extensions/release_patch.dart';
import 'package:shorebird_code_push_client/shorebird_code_push_client.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  useTempWorkingDirectory();
  group('ReleasePatchPlatform', () {
    PatchArtifact artifact(ReleasePlatform platform, {String arch = 'arm64'}) =>
        PatchArtifact(
          id: 1,
          patchId: 1,
          arch: arch,
          platform: platform,
          hash: '#',
          size: 1,
          createdAt: DateTime(2023),
        );

    test('prefers the platform the server recorded', () {
      final patch = ReleasePatch(
        id: 1,
        number: 1,
        artifacts: [artifact(ReleasePlatform.android)],
        isRolledBack: false,
        platform: ReleasePlatform.ios,
      );
      expect(patch.platforms, equals([ReleasePlatform.ios]));
    });

    test('is every platform its artifacts are for, once each', () {
      final patch = ReleasePatch(
        id: 1,
        number: 1,
        artifacts: [
          artifact(ReleasePlatform.android),
          artifact(ReleasePlatform.android, arch: 'x86_64'),
          artifact(ReleasePlatform.ios),
        ],
        isRolledBack: false,
      );
      expect(
        patch.platforms,
        equals([ReleasePlatform.android, ReleasePlatform.ios]),
      );
    });

    test('is empty when neither says', () {
      const patch = ReleasePatch(
        id: 1,
        number: 1,
        artifacts: [],
        isRolledBack: false,
      );
      expect(patch.platforms, isEmpty);
    });
  });
}
