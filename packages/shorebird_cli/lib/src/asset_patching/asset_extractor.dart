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

/// How many times the server's stated per-patch cap the decompressed
/// `flutter_assets` bytes read from one archive may total, since the archive
/// holds the whole bundle and the cap only what changed.
const int assetExtractionCapMultiple = 64;

/// Ceiling on the decompressed `flutter_assets` bytes read from one archive
/// when the server states no cap: 320 MiB. Deliberately not derived from
/// [defaultMaxAssetBytes], so that fallback's 100 MiB (upstream #4618) does not
/// make it 6.4 GiB, all held in memory.
const int defaultMaxExtractedBytes = 320 * 1024 * 1024;

/// The decompressed-bytes ceiling for one archive: [assetExtractionCapMultiple]
/// times the server's stated cap [assetMaxBytes], or
/// [defaultMaxExtractedBytes] when it states none.
int maxExtractedBytesFor(int? assetMaxBytes) => assetMaxBytes == null
    ? defaultMaxExtractedBytes
    : assetMaxBytes * assetExtractionCapMultiple;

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
  /// Fails when the entries the central directory declares exceed [maxEntries]
  /// or [maxBytes] decompressed (checked before anything is inflated), when an
  /// entry inflates to a size other than its declared one (a lying header), or
  /// when the running decompressed total passes [maxBytes]. Case-fold
  /// collisions are the planner's check.
  ///
  /// By default a non-canonical key or a repeated entry name is an error. With
  /// [skipInvalid], such entries are left out instead, for an archive (the
  /// release's) whose oddities must not block patching: a key left out reads as
  /// absent, so the patch's copy of it ships.
  Future<Map<String, Uint8List>> extractFlutterAssets({
    required File archive,
    required ReleaseType releaseType,
    int maxEntries = defaultMaxExtractedEntries,
    int maxBytes = defaultMaxExtractedBytes,
    bool skipInvalid = false,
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
        // repeats are looked for in the central directory, along with the
        // declared totals, before any entry is inflated.
        final names = <String>{};
        final repeated = <String>{};
        var declaredCount = 0;
        var declaredBytes = 0;
        for (final header in decoder.directory.fileHeaders) {
          final name = header.filename;
          final key = pattern.firstMatch(name)?.group(1);
          if (key == null || name.endsWith('/')) continue;
          if (!names.add(name) && repeated.add(name) && !skipInvalid) {
            throw FormatException('Duplicate flutter_assets entry', key);
          }
          declaredCount++;
          declaredBytes += header.uncompressedSize;
          if (declaredCount > maxEntries) {
            throw FormatException(
              'More than $maxEntries flutter_assets entries in the archive',
              key,
            );
          }
          if (declaredBytes > maxBytes) {
            throw FormatException(
              'The flutter_assets in the archive exceed $maxBytes bytes '
              'decompressed',
              key,
            );
          }
        }
        for (final entry in decoded) {
          if (!entry.isFile || entry.isSymbolicLink) continue;
          final key = pattern.firstMatch(entry.name)?.group(1);
          if (key == null || repeated.contains(entry.name)) continue;
          if (!isCanonicalAssetKey(key)) {
            if (skipInvalid) continue;
            throw FormatException('Non-canonical flutter_assets path', key);
          }
          if (++entryCount > maxEntries) {
            throw FormatException(
              'More than $maxEntries flutter_assets entries in the archive',
              key,
            );
          }
          final bytes = Uint8List.fromList(entry.content).asUnmodifiableView();
          // A header that understates its entry would let it inflate past the
          // declared totals checked above.
          if (bytes.length != entry.size) {
            throw FormatException(
              'A flutter_assets entry inflates to ${bytes.length} bytes, not '
              'the ${entry.size} its header declares',
              key,
            );
          }
          totalBytes += bytes.length;
          if (totalBytes > maxBytes) {
            throw FormatException(
              'The flutter_assets in the archive exceed $maxBytes bytes '
              'decompressed',
              key,
            );
          }
          if (_isSidecar(key, bytes)) continue;
          assets[key] = bytes;
        }
      } finally {
        input.closeSync();
      }
      return Map<String, Uint8List>.unmodifiable(assets);
    });
  }
}
