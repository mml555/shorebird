// cspell:words movz cstring
import 'dart:convert';

import 'package:macho/macho.dart';
import 'package:shorebird_cli/src/archive_analysis/archive_analysis.dart';
import 'package:shorebird_cli/src/config/config.dart';
import 'package:shorebird_cli/src/metadata/metadata.dart';
import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';
import 'package:test/test.dart';
import '../helpers.dart';

void main() {
  useTempWorkingDirectory();
  const environment = BuildEnvironmentMetadata(
    flutterRevision: '853d13d954df3b6e9c2f07b72062f33c52a9a64b',
    operatingSystem: 'macos',
    operatingSystemVersion: '1.2.3',
    shorebirdVersion: '4.5.6',
    shorebirdYaml: ShorebirdYaml(appId: 'app-id'),
    usesShorebirdCodePushPackage: false,
    xcodeVersion: '15.0',
  );

  group(CreatePatchPlatformMetadata, () {
    test('can be (de)serialized', () {
      const metadata = CreatePatchPlatformMetadata(
        hasAssetChanges: true,
        hasNativeChanges: false,
        linkPercentage: 99.9,
        linkMetadata: {'link': 'metadata'},
        buildTraceSummary: {'total_ms': 1234},
      );
      expect(
        CreatePatchPlatformMetadata.fromJson(metadata.toJson()).toJson(),
        equals(metadata.toJson()),
      );
    });

    test('serializes attemptedAssetBytes only when set', () {
      const none = CreatePatchPlatformMetadata(
        hasAssetChanges: true,
        hasNativeChanges: false,
      );
      expect(none.toJson(), isNot(contains('attempted_asset_bytes')));
      const some = CreatePatchPlatformMetadata(
        hasAssetChanges: true,
        hasNativeChanges: false,
        attemptedAssetBytes: 42,
      );
      expect(some.toJson()['attempted_asset_bytes'], 42);
      expect(
        CreatePatchPlatformMetadata.fromJson(some.toJson()).attemptedAssetBytes,
        42,
      );
      expect(some.copyWith().attemptedAssetBytes, 42);
    });

    test(
      'serializes privacy-safe native_diff_summary when Mach-O diffs occur '
      'and excludes symbols, strings, sections, and paths',
      () {
        const secretPath =
            'Products/Applications/SecretApp.app/Frameworks/'
            'ProprietarySDK.framework/ProprietarySDK';
        const secretSymbol = '_SuperSecretPaymentHandler';
        const secretCString = 'sk_live_secret_token_12345';
        const secretSection = '__DATA,__secret_sect';

        const diff = AppleFileSetDiff(
          addedPaths: {},
          removedPaths: {},
          changedPaths: {secretPath},
          machODiffResults: {
            secretPath: MachODiffResult(
              differences: [
                MachODifference(
                  kind: MachODifferenceKind.functionCodeChanged,
                  description: 'Function code changed in $secretSymbol',
                  codeDiff: MachOCodeDiff(
                    oldRegion: [
                      MachOCanonicalInstruction(
                        address: 0,
                        tokens: 'movz,x0,#0x1,',
                      ),
                    ],
                    newRegion: [
                      MachOCanonicalInstruction(
                        address: 0,
                        tokens: 'movz,x0,#0x2,',
                      ),
                    ],
                  ),
                ),
                MachODifference(
                  kind: MachODifferenceKind.cstringLiteralChanged,
                  description:
                      'C string literal changed in $secretSection: '
                      '$secretCString',
                ),
                MachODifference(
                  kind: MachODifferenceKind.dataChanged,
                  description: 'Data section payload changed: $secretSection',
                ),
                MachODifference(
                  kind: MachODifferenceKind.debugPathChanged,
                  description: 'Debug path changed: /Users/secret/src/app.m',
                ),
                MachODifference(
                  kind: MachODifferenceKind.uuidChanged,
                  description: 'UUID changed: 0000 -> 1111',
                ),
              ],
            ),
          },
        );

        const emptyDiff = AppleFileSetDiff(
          addedPaths: {},
          removedPaths: {},
          changedPaths: {secretPath},
        );
        expect(
          emptyDiff.nativeDiffSummary(nativeDiff: emptyDiff, warnedOnly: false),
          isNull,
        );

        final summary = diff.nativeDiffSummary(
          nativeDiff: diff,
          warnedOnly: true,
        );
        expect(summary, isNotNull);

        final metadata = CreatePatchPlatformMetadata.forTest(
          hasNativeChanges: true,
          nativeDiffSummary: summary,
        );

        final json = metadata.toJson();
        expect(
          CreatePatchPlatformMetadata.fromJson(json).toJson(),
          equals(json),
        );

        final encoded = jsonEncode(json);
        final serializedSummary = json['native_diff_summary'] as Json;
        expect(
          serializedSummary.keys.toSet(),
          equals({
            'breaking_counts',
            'safe_counts',
            'is_layout_noise_only',
            'warned_only',
          }),
        );
        expect(serializedSummary['is_layout_noise_only'], isA<bool>());
        expect(serializedSummary['is_layout_noise_only'], isFalse);
        expect(serializedSummary['warned_only'], isA<bool>());
        expect(serializedSummary['warned_only'], isTrue);

        final validKindNames = MachODifferenceKind.values
            .map((k) => k.name)
            .toSet();
        final breakingCounts = serializedSummary['breaking_counts'] as Json;
        final safeCounts = serializedSummary['safe_counts'] as Json;
        expect(
          breakingCounts,
          equals({
            'functionCodeChanged': 1,
            'cstringLiteralChanged': 1,
            'dataChanged': 1,
          }),
        );
        expect(
          safeCounts,
          equals({'debugPathChanged': 1, 'uuidChanged': 1}),
        );
        for (final counts in [breakingCounts, safeCounts]) {
          for (final entry in counts.entries) {
            expect(validKindNames, contains(entry.key));
            expect(entry.value, isA<int>());
          }
        }

        expect(encoded, isNot(contains(secretPath)));
        expect(encoded, isNot(contains('ProprietarySDK')));
        expect(encoded, isNot(contains(secretSymbol)));
        expect(encoded, isNot(contains(secretCString)));
        expect(encoded, isNot(contains(secretSection)));
      },
    );

    test('omits native_diff_summary when unset', () {
      expect(
        const CreatePatchPlatformMetadata(
          hasAssetChanges: false,
          hasNativeChanges: false,
        ).toJson(),
        isNot(contains('native_diff_summary')),
      );
    });

    group('copyWith', () {
      test('creates a copy with the same fields', () {
        const metadata = CreatePatchPlatformMetadata(
          hasAssetChanges: true,
          hasNativeChanges: false,
          linkPercentage: 99.9,
        );

        expect(metadata.copyWith(), equals(metadata));
      });

      test('creates a copy with the given fields replaced', () {
        const metadata = CreatePatchPlatformMetadata(
          hasAssetChanges: false,
          hasNativeChanges: false,
          linkPercentage: 99.9,
        );

        expect(
          metadata.copyWith(hasNativeChanges: true, linkPercentage: 99.8),
          equals(
            const CreatePatchPlatformMetadata(
              hasAssetChanges: false,
              hasNativeChanges: true,
              linkPercentage: 99.8,
            ),
          ),
        );
      });
    });
  });

  useTempWorkingDirectory();
  group(CreatePatchMetadata, () {
    const androidMetadata = CreatePatchPlatformMetadata(
      hasAssetChanges: false,
      hasNativeChanges: false,
    );
    const iosMetadata = CreatePatchPlatformMetadata(
      hasAssetChanges: false,
      hasNativeChanges: false,
      linkPercentage: 99.9,
    );

    test('can be (de)serialized', () {
      const metadata = CreatePatchMetadata(
        platforms: {
          ReleasePlatform.android: androidMetadata,
          ReleasePlatform.ios: iosMetadata,
        },
        usedIgnoreAssetChangesFlag: false,
        usedIgnoreNativeChangesFlag: false,
        inferredReleaseVersion: false,
        isSigned: false,
        environment: environment,
      );
      expect(
        CreatePatchMetadata.fromJson(metadata.toJson()).toJson(),
        equals(metadata.toJson()),
      );
    });

    test('keys serialized platforms by their wire value', () {
      const metadata = CreatePatchMetadata(
        platforms: {
          ReleasePlatform.android: androidMetadata,
          ReleasePlatform.ios: iosMetadata,
        },
        usedIgnoreAssetChangesFlag: false,
        usedIgnoreNativeChangesFlag: false,
        inferredReleaseVersion: false,
        isSigned: false,
        environment: environment,
      );

      expect(
        (metadata.toJson()['platforms']! as Map).keys,
        containsAll(<String>['android', 'ios']),
      );
    });

    test('round-trips a patch covering a single platform', () {
      const metadata = CreatePatchMetadata(
        platforms: {ReleasePlatform.android: androidMetadata},
        usedIgnoreAssetChangesFlag: true,
        usedIgnoreNativeChangesFlag: true,
        inferredReleaseVersion: true,
        isSigned: true,
        environment: environment,
      );

      // Compared as JSON rather than as objects: ShorebirdYaml has no ==, so
      // a deserialized BuildEnvironmentMetadata never equals the original.
      expect(
        CreatePatchMetadata.fromJson(metadata.toJson()).toJson(),
        equals(metadata.toJson()),
      );
    });

    group('copyWith', () {
      const metadata = CreatePatchMetadata(
        platforms: {ReleasePlatform.android: androidMetadata},
        usedIgnoreAssetChangesFlag: false,
        usedIgnoreNativeChangesFlag: false,
        inferredReleaseVersion: false,
        isSigned: false,
        environment: environment,
      );

      test('creates a copy with the same fields', () {
        expect(metadata.copyWith(), equals(metadata));
      });

      test('creates a copy with the given fields replaced', () {
        final newMetadata = metadata.copyWith(
          platforms: {ReleasePlatform.ios: iosMetadata},
          usedIgnoreAssetChangesFlag: true,
          usedIgnoreNativeChangesFlag: true,
          isSigned: true,
        );

        expect(
          newMetadata,
          equals(
            const CreatePatchMetadata(
              platforms: {ReleasePlatform.ios: iosMetadata},
              usedIgnoreAssetChangesFlag: true,
              usedIgnoreNativeChangesFlag: true,
              inferredReleaseVersion: false,
              isSigned: true,
              environment: environment,
            ),
          ),
        );
      });
    });

    group('withPlatform', () {
      test('adds a platform without disturbing the others', () {
        const metadata = CreatePatchMetadata(
          platforms: {ReleasePlatform.android: androidMetadata},
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: false,
          environment: environment,
        );

        expect(
          metadata.withPlatform(ReleasePlatform.ios, iosMetadata).platforms,
          equals({
            ReleasePlatform.android: androidMetadata,
            ReleasePlatform.ios: iosMetadata,
          }),
        );
      });

      test('replaces an existing platform', () {
        const metadata = CreatePatchMetadata(
          platforms: {ReleasePlatform.ios: androidMetadata},
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: false,
          environment: environment,
        );

        expect(
          metadata.withPlatform(ReleasePlatform.ios, iosMetadata).platforms,
          equals({ReleasePlatform.ios: iosMetadata}),
        );
      });
    });

    group('equatable', () {
      test('two metadatas with the same properties are equal', () {
        const metadata = CreatePatchMetadata(
          platforms: {ReleasePlatform.android: androidMetadata},
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: true,
          environment: environment,
        );
        const otherMetadata = CreatePatchMetadata(
          platforms: {ReleasePlatform.android: androidMetadata},
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: true,
          environment: environment,
        );
        expect(metadata, equals(otherMetadata));
      });

      test('metadatas covering different platforms are not equal', () {
        const metadata = CreatePatchMetadata(
          platforms: {ReleasePlatform.android: androidMetadata},
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: true,
          environment: environment,
        );
        const otherMetadata = CreatePatchMetadata(
          platforms: {
            ReleasePlatform.android: androidMetadata,
            ReleasePlatform.ios: iosMetadata,
          },
          usedIgnoreAssetChangesFlag: false,
          usedIgnoreNativeChangesFlag: false,
          inferredReleaseVersion: false,
          isSigned: true,
          environment: environment,
        );
        expect(metadata, isNot(equals(otherMetadata)));
      });
    });
  });
}
