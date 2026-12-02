// cspell:words xcarchive
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/asset_patching/asset_patch_planner.dart';
import 'package:shorebird_cli/src/release_type.dart';

/// Default ceiling on `flutter_assets` entries read from one archive: eight
/// times the per-platform manifest cap, since the archive holds the whole
/// bundle and the manifest only what changed.
const int defaultMaxExtractedEntries = defaultMaxAssetEntries * 8;

/// Default ceiling on the decompressed `flutter_assets` bytes read from one
/// archive: 64 times the default per-patch cap (320 MiB).
const int defaultMaxExtractedBytes = defaultMaxAssetBytes * 64;

/// A reference to an [AssetExtractor] instance.
final assetExtractorRef = create(AssetExtractor.new);

/// The [AssetExtractor] instance available in the current zone.
AssetExtractor get assetExtractor => read(assetExtractorRef);

/// Extracts `flutter_assets` files from Android, iOS, and macOS archives.
class AssetExtractor {
  /// Creates an [AssetExtractor].
  const AssetExtractor();

  static final _androidPath = RegExp(r'^base/assets/flutter_assets/(.+)$');
  static final _iosPath = RegExp(
    r'^(?:Products/Applications/)?[^/]+\.app/Frameworks/App\.framework/flutter_assets/(.+)$',
  );
  static final _macosPath = RegExp(
    r'^(?:[^/]+\.app/)?Contents/Frameworks/App\.framework/Versions/A/Resources/flutter_assets/(.+)$',
  );

  static RegExp? _pathPattern(ReleaseType type) => switch (type) {
    ReleaseType.android => _androidPath,
    ReleaseType.ios => _iosPath,
    ReleaseType.macos => _macosPath,
    _ => null,
  };

  /// Whether [releaseType] supports `flutter_assets` extraction.
  static bool supportsReleaseType(ReleaseType releaseType) =>
      _pathPattern(releaseType) != null;

  // Apple ditto archives emit `._*` AppleDouble resource-fork entries.
  static bool _isSidecar(String key, Uint8List b) =>
      p.posix.basename(key).startsWith('._') &&
      b.length >= 4 &&
      (b[0] == 0 && b[1] == 5 && b[2] == 0x16 && b[3] == 7);

  /// Reads regular `flutter_assets` files from [archive] for [releaseType],
  /// keyed by canonical `flutter_assets`-relative POSIX path.
  ///
  /// Fails on the first entry that takes the running count past [maxEntries]
  /// or the running decompressed total past [maxBytes] (a zip bomb), and on a
  /// repeated entry name. Case-fold collisions are the planner's check.
  Future<Map<String, Uint8List>> extractFlutterAssets({
    required File archive,
    required ReleaseType releaseType,
    int maxEntries = defaultMaxExtractedEntries,
    int maxBytes = defaultMaxExtractedBytes,
  }) {
    final pattern = _pathPattern(releaseType);
    if (pattern == null) {
      throw UnsupportedError('Unsupported release type: $releaseType');
    }
    final archivePath = archive.path;
    return Isolate.run(() {
      final assets = SplayTreeMap<String, Uint8List>();
      var entryCount = 0;
      var totalBytes = 0;
      final input = InputFileStream(archivePath);
      try {
        final decoder = ZipDecoder();
        final decoded = decoder.decodeStream(input, verify: true);
        // Archive keeps only the last of several same-named entries, so
        // repeats are looked for in the central directory.
        final names = <String>{};
        for (final header in decoder.directory.fileHeaders) {
          final key = pattern.firstMatch(header.filename)?.group(1);
          if (key != null && !names.add(header.filename)) {
            throw FormatException('Duplicate flutter_assets entry', key);
          }
        }
        for (final entry in decoded) {
          if (!entry.isFile || entry.isSymbolicLink) continue;
          final key = pattern.firstMatch(entry.name)?.group(1);
          if (key == null) continue;
          if (!isCanonicalAssetKey(key)) {
            throw FormatException('Non-canonical flutter_assets path', key);
          }
          if (++entryCount > maxEntries) {
            throw FormatException(
              'More than $maxEntries flutter_assets entries in the archive',
              key,
            );
          }
          // The declared size is checked first so a lying header is refused
          // before its content is inflated; the real size is checked after.
          if (totalBytes + entry.size > maxBytes) {
            throw FormatException(
              'The flutter_assets in the archive exceed $maxBytes bytes '
              'decompressed',
              key,
            );
          }
          final bytes = Uint8List.fromList(entry.content).asUnmodifiableView();
          totalBytes += bytes.length;
          if (totalBytes > maxBytes) {
            throw FormatException(
              'The flutter_assets in the archive exceed $maxBytes bytes '
              'decompressed',
              key,
            );
          }
          if (_isSidecar(key, bytes)) continue;
          if (assets.containsKey(key)) {
            throw FormatException('Duplicate flutter_assets entry', key);
          }
          assets[key] = bytes;
        }
      } finally {
        input.closeSync();
      }
      return Map<String, Uint8List>.unmodifiable(assets);
    });
  }
}
