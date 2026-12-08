// cspell:words xcarchive
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/asset_patching/asset_extractor.dart';
import 'package:shorebird_cli/src/release_type.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  useTempWorkingDirectory();
  group('maxExtractedBytesFor', () {
    test('is 64 times the stated cap', () {
      expect(maxExtractedBytesFor(5 * 1024 * 1024), 320 * 1024 * 1024);
      expect(maxExtractedBytesFor(20 * 1024 * 1024), 1280 * 1024 * 1024);
    });

    test('is a fixed 320 MiB when the server states no cap', () {
      expect(maxExtractedBytesFor(null), 320 * 1024 * 1024);
      expect(defaultMaxExtractedBytes, 320 * 1024 * 1024);
    });
  });

  group(AssetExtractor, () {
    const extractor = AssetExtractor();
    late Directory tempDir;

    File writeZip(
      String name,
      Map<String, List<int>> files, {
      List<String> dirs = const [],
      Map<String, String> symlinks = const {},
    }) {
      final archive = Archive();
      for (final d in dirs) {
        archive.addFile(ArchiveFile.directory(d));
      }
      files.forEach((k, v) => archive.addFile(ArchiveFile(k, v.length, v)));
      symlinks.forEach((k, v) => archive.addFile(ArchiveFile.symlink(k, v)));
      return File(p.join(tempDir.path, name))
        ..writeAsBytesSync(ZipEncoder().encode(archive));
    }

    setUp(() => tempDir = Directory.systemTemp.createTempSync());
    tearDown(() => tempDir.deleteSync(recursive: true));

    test('resolves via scoped ref and checks supported release types', () {
      expect(
        runScoped(() => assetExtractor, values: {assetExtractorRef}),
        isA<AssetExtractor>(),
      );
      const ok = {ReleaseType.android, ReleaseType.ios, ReleaseType.macos};
      for (final type in ReleaseType.values) {
        expect(AssetExtractor.supportsReleaseType(type), ok.contains(type));
      }
    });

    group('when releaseType is android', () {
      test('extracts base/assets/flutter_assets/ and real fixture', () async {
        final aab = writeZip(
          'app.aab',
          {
            'base/assets/flutter_assets/assets/logo.png': [1, 2, 3],
            'base/assets/other.txt': [9],
          },
          dirs: const ['base/assets/flutter_assets/assets/'],
        );
        final out = await extractor.extractFlutterAssets(
          archive: aab,
          releaseType: ReleaseType.android,
        );
        expect(out, {
          'assets/logo.png': [1, 2, 3],
        });
        expect(() => out['assets/logo.png']![0] = 9, throwsUnsupportedError);

        final baseAab = File(p.join(fixturesDirectory, 'aabs', 'base.aab'));
        final fixture = await extractor.extractFlutterAssets(
          archive: baseAab,
          releaseType: ReleaseType.android,
        );
        expect(fixture.keys, containsAll(['AssetManifest.bin', 'NOTICES.Z']));
      });
    });

    group('when releaseType is ios', () {
      test(
        'extracts Runner.app and xcarchive while skipping sidecars',
        () async {
          const ext = 'Runner.app/PlugIns/Ext.appex/Frameworks/App.framework';
          final appZip = writeZip('ios.zip', {
            'Runner.app/Frameworks/App.framework/flutter_assets/c.json': [123],
            '$ext/flutter_assets/ignored.json': [1],
          });
          final appOut = await extractor.extractFlutterAssets(
            archive: appZip,
            releaseType: ReleaseType.ios,
          );
          expect(appOut.keys, ['c.json']);

          const xc =
              'Products/Applications/App.app/Frameworks/App.framework/'
              'flutter_assets';
          final xcZip = writeZip('xc.zip', {
            '$xc/img/hero.png': [10, 20],
            '$xc/img/._hero.png': [0x00, 0x05, 0x16, 0x07, 0x01],
            '$xc/img/._short': [0x00, 0x05],
          });
          final xcOut = await extractor.extractFlutterAssets(
            archive: xcZip,
            releaseType: ReleaseType.ios,
          );
          expect(xcOut.keys, ['img/._short', 'img/hero.png']);
        },
      );
    });

    group('when releaseType is macos', () {
      test(
        'extracts Versions/A/Resources/flutter_assets/ and .app root',
        () async {
          const root =
              'Contents/Frameworks/App.framework/Versions/A/Resources/'
              'flutter_assets';
          final zip = writeZip(
            'macos.zip',
            {
              '$root/data/cfg.json': utf8.encode('{}'),
              'Contents/Frameworks/App.framework/Resources/flutter_assets/x': [
                1,
              ],
            },
            symlinks: const {'$root/link.json': 'data/cfg.json'},
          );
          final out = await extractor.extractFlutterAssets(
            archive: zip,
            releaseType: ReleaseType.macos,
          );
          expect(out.keys, ['data/cfg.json']);

          final wrapped = writeZip('w.zip', {
            'App.app/$root/f.ttf': [9, 8],
          });
          final wOut = await extractor.extractFlutterAssets(
            archive: wrapped,
            releaseType: ReleaseType.macos,
          );
          expect(wOut['f.ttf'], [9, 8]);
        },
      );
    });

    group('safety limits', () {
      const prefix = 'base/assets/flutter_assets';

      test('fails once the entry count passes maxEntries', () async {
        final zip = writeZip('many.aab', {
          for (var i = 0; i < 4; i++) '$prefix/f$i': [i],
        });
        await expectLater(
          extractor.extractFlutterAssets(
            archive: zip,
            releaseType: ReleaseType.android,
            maxEntries: 3,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('More than 3'),
            ),
          ),
        );
        final ok = await extractor.extractFlutterAssets(
          archive: zip,
          releaseType: ReleaseType.android,
          maxEntries: 4,
        );
        expect(ok, hasLength(4));
      });

      test('fails a zip bomb on decompressed size, not archive size', () async {
        // 1 MiB of zeros deflates to about a kilobyte.
        final bomb = writeZip('bomb.aab', {
          '$prefix/zeros.bin': List.filled(1024 * 1024, 0),
        });
        expect(bomb.lengthSync(), lessThan(10 * 1024));
        await expectLater(
          extractor.extractFlutterAssets(
            archive: bomb,
            releaseType: ReleaseType.android,
            maxBytes: 1024 * 1024 - 1,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('decompressed'),
            ),
          ),
        );
        final ok = await extractor.extractFlutterAssets(
          archive: bomb,
          releaseType: ReleaseType.android,
          maxBytes: 1024 * 1024,
        );
        expect(ok['zeros.bin'], hasLength(1024 * 1024));
      });

      File writeDuplicateZip() {
        // Archive and ZipEncoder both keep one entry per name, so write two
        // distinct names of equal length and rename one in the raw bytes.
        final archive = Archive()
          ..addFile(ArchiveFile('$prefix/a.png', 1, [1]))
          ..addFile(ArchiveFile('$prefix/b.png', 1, [2]))
          ..addFile(ArchiveFile('$prefix/ok.png', 1, [3]));
        final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
        final from = utf8.encode('$prefix/b.png');
        final to = utf8.encode('$prefix/a.png');
        var renamed = 0;
        for (var i = 0; i + from.length <= bytes.length; i++) {
          var match = true;
          for (var j = 0; j < from.length && match; j++) {
            match = bytes[i + j] == from[j];
          }
          if (match) {
            bytes.setRange(i, i + to.length, to);
            renamed++;
          }
        }
        // The local header and the central directory entry.
        expect(renamed, 2);
        return File(p.join(tempDir.path, 'dup.aab'))..writeAsBytesSync(bytes);
      }

      test('fails on a repeated entry name', () async {
        await expectLater(
          extractor.extractFlutterAssets(
            archive: writeDuplicateZip(),
            releaseType: ReleaseType.android,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('Duplicate'),
            ),
          ),
        );
      });

      test('leaves out repeated and non-canonical entries with '
          'skipInvalid', () async {
        final out = await extractor.extractFlutterAssets(
          archive: writeDuplicateZip(),
          releaseType: ReleaseType.android,
          skipInvalid: true,
        );
        expect(out.keys, ['ok.png']);
        final colon = writeZip('colon.aab', {
          '$prefix/a:b.png': [1],
          '$prefix/fine.png': [2],
        });
        final colonOut = await extractor.extractFlutterAssets(
          archive: colon,
          releaseType: ReleaseType.android,
          skipInvalid: true,
        );
        expect(colonOut.keys, ['fine.png']);
      });

      test('refuses declared sizes over maxBytes before inflating', () async {
        final zip = writeZip('declared.aab', {
          '$prefix/a.bin': List.filled(100, 0),
          '$prefix/b.bin': List.filled(100, 0),
        });
        await expectLater(
          extractor.extractFlutterAssets(
            archive: zip,
            releaseType: ReleaseType.android,
            maxBytes: 150,
          ),
          throwsA(isA<FormatException>()),
        );
      });

      test('rejects a colon or NUL in a path', () async {
        for (final bad in ['a:b.png', 'a\x00b.png']) {
          final zip = writeZip('c_${bad.hashCode}.aab', {
            '$prefix/$bad': [1],
          });
          await expectLater(
            extractor.extractFlutterAssets(
              archive: zip,
              releaseType: ReleaseType.android,
            ),
            throwsFormatException,
          );
        }
      });

      test('yields nothing for an APK, which has no base/assets', () async {
        final apk = writeZip('app.apk', {
          'assets/flutter_assets/assets/logo.png': [1],
        });
        final out = await extractor.extractFlutterAssets(
          archive: apk,
          releaseType: ReleaseType.android,
        );
        expect(out, isEmpty);
      });
    });

    group('validation', () {
      test('rejects unsupported types, bad paths, and corrupt zips', () async {
        final empty = writeZip('empty.zip', const {});
        expect(
          () => extractor.extractFlutterAssets(
            archive: empty,
            releaseType: ReleaseType.linux,
          ),
          throwsUnsupportedError,
        );
        for (final bad in ['../x', 'a//b', './c', '/d']) {
          final z = writeZip('b_${bad.hashCode}.aab', {
            'base/assets/flutter_assets/$bad': [1],
          });
          await expectLater(
            extractor.extractFlutterAssets(
              archive: z,
              releaseType: ReleaseType.android,
            ),
            throwsFormatException,
          );
        }
        final corrupt = File(p.join(tempDir.path, 'bad.aab'))
          ..writeAsBytesSync([1, 2, 3]);
        await expectLater(
          extractor.extractFlutterAssets(
            archive: corrupt,
            releaseType: ReleaseType.android,
          ),
          throwsA(isA<ArchiveException>()),
        );
      });
    });
  });
}
