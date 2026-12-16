import 'dart:io';

import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/dart_sdk_compatibility.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';
import 'package:test/test.dart';

import 'helpers.dart';
import 'mocks.dart';

void main() {
  useTempWorkingDirectory();
  group(DartSdkCompatibility, () {
    // The iOS pairing from selfhost/cdn/experimental_hashes.map, at the
    // full length both files actually record.
    const knownEngine = '70974f811d448da19a927c581678ef1dbd33605c';
    const matchingSdk = '6b58bb3a72e293e27ff920a61c007bf2e405071e';
    const stockEngine = '69f9831c360d9152862ec3897c67fb09ae843f3b';
    const foreignSdk = 'db98bdaa9d8f8e2250ff83d24abcaf775807244c';

    late Directory flutterDirectory;
    late Directory shorebirdRoot;
    late ShorebirdEnv shorebirdEnv;
    late DartSdkCompatibility compatibility;

    R runWithOverrides<R>(R Function() body) {
      return runScoped(
        () => body(),
        values: {shorebirdEnvRef.overrideWith(() => shorebirdEnv)},
      );
    }

    void writeSdkRevision(String revision) {
      File(
          p.join(
            flutterDirectory.path,
            'bin',
            'cache',
            'dart-sdk',
            'revision',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync('$revision\n');
    }

    setUp(() {
      shorebirdRoot = Directory.systemTemp.createTempSync();
      flutterDirectory = Directory(
        p.join(shorebirdRoot.path, 'bin', 'cache', 'flutter', 'rev'),
      )..createSync(recursive: true);
      shorebirdEnv = MockShorebirdEnv();
      compatibility = DartSdkCompatibility();
      when(() => shorebirdEnv.flutterDirectory).thenReturn(flutterDirectory);
      when(() => shorebirdEnv.shorebirdRoot).thenReturn(shorebirdRoot);
    });

    tearDown(() => shorebirdRoot.deleteSync(recursive: true));

    group('hasSnapshotOrdering', () {
      bool has(String engine) {
        when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(engine);
        return runWithOverrides(() => compatibility.hasSnapshotOrdering);
      }

      test('is true for the engines and cells with Dart 07733a14', () {
        for (final engine in [
          'bbe9ed8e',
          '70f295fa',
          '8aaf1a53',
          '314f80c5',
          'bd6f1282',
          '96785ad1',
        ]) {
          expect(has('${engine}0000000000000000000000000000000'), isTrue);
        }
      });

      test('is true for the engines and cells with Dart 52375874', () {
        for (final engine in ['c15dd1de', '992d30f0', '6940024c', '213c9dfe']) {
          expect(has('${engine}0000000000000000000000000000000'), isTrue);
        }
      });

      test('is true for the engine and cell with Dart c98d121f', () {
        for (final engine in ['ba2cd5ea', 'ce959aa4']) {
          expect(has('${engine}0000000000000000000000000000000'), isTrue);
        }
      });

      test('is true for the engine and cell with Dart 2167182d', () {
        for (final engine in ['b3bb1e29', 'f14e16e4']) {
          expect(has('${engine}0000000000000000000000000000000'), isTrue);
        }
      });

      test('is false for Dart f4d110d2, whose ordering is not fixed', () {
        expect(has('7db2878e0000000000000000000000000000000a'), isFalse);
        expect(has('e6e7c3340000000000000000000000000000000a'), isFalse);
      });

      test('is false for a revision that is too short to name an engine', () {
        expect(has(''), isFalse);
      });

      test('is false for an engine we do not know', () {
        expect(has(stockEngine), isFalse);
      });
    });

    group('validate', () {
      test('does nothing when the engine is not one of ours', () {
        when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
          stockEngine,
        );
        // Deliberately not written: an unlisted engine must not even be
        // required to have a readable revision file.
        expect(() => runWithOverrides(compatibility.validate), returnsNormally);
      });

      group('withdrawn engines', () {
        const withdrawn = <String>[
          'c9a5421ce57c8f9091462400fbc606ea0f7364ac',
          '04e5ef97bb563da87cf32dc1380bc632a14d7bd3',
          '64abe347da9ba3901b8c235aaf1f97dcda7f28eb',
          '97f91aff85e1db8b724afb51ff0e91466b78764c',
        ];
        test('the refusal names the newest cell', () {
          // A new cell is added at the end of the map. Three went in without
          // this constant following them.
          expect(
            WithdrawnEngineException.supportedCell,
            DartSdkCompatibility.expectedDartSdkRevisions.keys.last,
            reason:
                'Set WithdrawnEngineException.supportedCell to the cell this '
                'change supports, and keep that cell last in the map.',
          );
        });

        for (final hash in withdrawn) {
          for (final revision in [hash, hash.substring(0, 8)]) {
            test('refuses $revision', () {
              when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
                revision,
              );
              // No Dart SDK revision file: the refusal comes first.
              expect(
                () => runWithOverrides(compatibility.validate),
                throwsA(
                  isA<WithdrawnEngineException>()
                      .having((e) => e.engineRevision, 'engine', revision)
                      .having(
                        (e) => '$e',
                        'message',
                        allOf(
                          contains(revision),
                          contains(WithdrawnEngineException.supportedCell),
                          contains('selfhost-v'),
                        ),
                      ),
                ),
              );
            });
          }
        }

        for (final revision in [
          '83198f598d638fb2b5848f64bb377f504185a3da',
          '83198f59',
          '88a7bf8c',
          'c920825972cdc7e096fa114bbb616b306914c4c7',
          'c9208259',
          'e987fc45b94a695ca7033d2957064b5bb0ecb11a',
          'e987fc45',
          '93adf4fb',
          'e6e7c33421330e22480048899a7bb83d2bf7305f',
          'e6e7c334',
          '70f295fa4a87e61d40876bceb5a69e8bf96c1bd0',
          '70f295fa',
          'bbe9ed8e',
          '314f80c580a9029cbe0c558eaad58602eca926c1',
          '314f80c5',
          '8aaf1a53',
          '96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe',
          '96785ad1',
          'bd6f1282',
          '992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a',
          '992d30f0',
          'c15dd1de',
          '213c9dfe0c66a2a78f845686ac85998ec7c9d903',
          '213c9dfe',
          '6940024c',
          'ce959aa4a15befaa042051b4ad849cb790004ced',
          'ce959aa4',
          'ba2cd5ea',
          '7db2878e',
          '1234567890abcdef1234567890abcdef12345678',
        ]) {
          test('does not refuse $revision', () {
            when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
              revision,
            );
            writeSdkRevision('a42323e3');
            expect(
              () => runWithOverrides(compatibility.validate),
              isNot(throwsA(isA<WithdrawnEngineException>())),
            );
          });
        }
      });

      test('does nothing when the Dart SDK matches the engine', () {
        when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
          knownEngine,
        );
        writeSdkRevision(matchingSdk);
        expect(() => runWithOverrides(compatibility.validate), returnsNormally);
      });

      test('throws when the Dart SDK is from a different tree', () {
        when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
          knownEngine,
        );
        writeSdkRevision(foreignSdk);
        expect(
          () => runWithOverrides(compatibility.validate),
          throwsA(isA<DartSdkMismatchException>()),
        );
      });

      test('throws when the revision file cannot be read', () {
        when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(
          knownEngine,
        );
        // Not written at all: unable to confirm is treated as a mismatch.
        expect(
          () => runWithOverrides(compatibility.validate),
          throwsA(
            isA<DartSdkMismatchException>().having(
              (e) => e.actualDartSdkRevision,
              'actualDartSdkRevision',
              isNull,
            ),
          ),
        );
      });

      test('pairs the Flutter 3.50.2 engines and cells with Dart 52375874', () {
        for (final engine in [
          'c15dd1de258307af4f5c6523bf9f0b11ea33cc32',
          '992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a',
          '6940024c4aecd33c3818ba7c1880d23ad62f92de',
          '213c9dfe0c66a2a78f845686ac85998ec7c9d903',
        ]) {
          when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(engine);
          writeSdkRevision('52375874b0e4074147b0bdf08f499f2cb5ec51bd');
          expect(
            () => runWithOverrides(compatibility.validate),
            returnsNormally,
            reason: engine,
          );
          // The 3.50.1 cells' Dart, which this engine was not built with.
          writeSdkRevision('07733a14');
          expect(
            () => runWithOverrides(compatibility.validate),
            throwsA(isA<DartSdkMismatchException>()),
            reason: engine,
          );
        }
      });

      test('pairs the Flutter 3.50.3 engine and cell with Dart c98d121f', () {
        for (final engine in [
          'ba2cd5ea102580a25144f170e216d4b83d2966d2',
          'ce959aa4a15befaa042051b4ad849cb790004ced',
        ]) {
          when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(engine);
          writeSdkRevision('c98d121f5b75b355939f4d761f4da6d77a21cd68');
          expect(
            () => runWithOverrides(compatibility.validate),
            returnsNormally,
            reason: engine,
          );
          // The 3.50.2 cells' Dart, which this engine was not built with.
          writeSdkRevision('52375874');
          expect(
            () => runWithOverrides(compatibility.validate),
            throwsA(isA<DartSdkMismatchException>()),
            reason: engine,
          );
        }
      });

      test(
        'pairs the wider iOS patches engine and cell with Dart 2167182d',
        () {
          for (final engine in [
            'b3bb1e29883b1207e9f7bb619711e988092177e2',
            'f14e16e432f8c69d3784bafdf0df4fc682e21a8a',
          ]) {
            when(() => shorebirdEnv.shorebirdEngineRevision).thenReturn(engine);
            writeSdkRevision('2167182d3f7576c66b7457305b24a86e147b8d41');
            expect(
              () => runWithOverrides(compatibility.validate),
              returnsNormally,
              reason: engine,
            );
            // The Dart of the other Flutter 3.50.3 engine and cell.
            writeSdkRevision('c98d121f');
            expect(
              () => runWithOverrides(compatibility.validate),
              throwsA(isA<DartSdkMismatchException>()),
              reason: engine,
            );
          }
        },
      );

      test('checks every engine in the table', () {
        for (final entry
            in DartSdkCompatibility.expectedDartSdkRevisions.entries) {
          // Refused outright; covered by 'withdrawn engines'.
          if (DartSdkCompatibility.withdrawnRevisions.containsKey(entry.key)) {
            continue;
          }
          when(
            () => shorebirdEnv.shorebirdEngineRevision,
          ).thenReturn(entry.key);
          writeSdkRevision(foreignSdk);
          expect(
            () => runWithOverrides(compatibility.validate),
            throwsA(isA<DartSdkMismatchException>()),
            reason: 'engine ${entry.key} should be checked',
          );
          writeSdkRevision(entry.value);
          expect(
            () => runWithOverrides(compatibility.validate),
            returnsNormally,
            reason: 'engine ${entry.key} should accept ${entry.value}',
          );
        }
      });
    });

    group(DartSdkMismatchException, () {
      late DartSdkMismatchException exception;

      setUp(() {
        exception = DartSdkMismatchException(
          engineRevision: knownEngine,
          expectedDartSdkRevision: matchingSdk,
          actualDartSdkRevision: foreignSdk,
          flutterDirectory: '/flutter',
          shorebirdRoot: '/shorebird',
        );
      });

      test('names the engine, both revisions, and how to fix it', () {
        expect(
          exception.toString(),
          allOf(
            contains(knownEngine),
            contains(matchingSdk),
            contains(foreignSdk),
            contains('/flutter/bin/internal/engine.version'),
            contains('/flutter/bin/cache/flutter_tools.stamp'),
            contains('/flutter/bin/cache/engine-dart-sdk.stamp'),
            contains('/shorebird/bin/cache/shorebird.stamp'),
          ),
        );
      });

      test('says the build would otherwise succeed', () {
        // The whole reason this check exists: "it compiled" is not evidence.
        expect(exception.toString(), contains('SUCCEEDS'));
      });

      test('reports an unreadable revision rather than an empty one', () {
        expect(
          DartSdkMismatchException(
            engineRevision: knownEngine,
            expectedDartSdkRevision: matchingSdk,
            actualDartSdkRevision: null,
            flutterDirectory: '/flutter',
            shorebirdRoot: '/shorebird',
          ).toString(),
          contains('<unreadable>'),
        );
      });
    });
  });
}
