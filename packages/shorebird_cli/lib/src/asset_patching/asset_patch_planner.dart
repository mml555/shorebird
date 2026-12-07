import 'dart:collection';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:scoped_deps/scoped_deps.dart';

/// Default per-patch asset upload cap in bytes, equal to 100 MiB.
const int defaultMaxAssetBytes = 100 * 1024 * 1024;

/// Default cap on manifest keys per platform, matching the server's
/// `PATCH_ASSET_MAX_ENTRIES`.
const int defaultMaxAssetEntries = 5000;

/// How many times [defaultMaxAssetBytes] the sum over a manifest's entries may
/// reach. The updater writes one file per key, so keys that share a blob take
/// that blob's size once each on the device (`PATCH_ASSET_DEVICE_MAX_BYTES`).
const int assetDeviceBytesMultiple = 4;

/// Global Flutter asset registry keys that cannot be overridden by a patch.
const Set<String> poisonAssetKeys = {
  'AssetManifest.json',
  'AssetManifest.bin',
  'AssetManifest.bin.json',
  'FontManifest.json',
  'NOTICES.Z',
  'NOTICES',
};

/// The compiled `shorebird.yaml` (app_id, base_url, patch_public_key). It
/// always comes from the release bundle: the engine and updater read it from
/// there, and newer engines ignore a patched copy. So it is never uploaded. A
/// real change to it is reported by the archive differ's asset-change check,
/// not here.
const String bundledShorebirdYamlKey = 'shorebird.yaml';

/// Whether [key] is a canonical `flutter_assets`-relative POSIX path.
///
/// Besides `\`, empty segments, `.` and `..`, a key may not contain NUL (the
/// updater rejects it) or `:` (the engine rejects it, and one bad key fails
/// the whole manifest read).
bool isCanonicalAssetKey(String key) =>
    !key.contains(r'\') &&
    !key.contains('\x00') &&
    !key.contains(':') &&
    !key.split('/').any((s) => s.isEmpty || s == '.' || s == '..');

/// Throws a [FormatException] if two of [keys] are equal after case folding.
///
/// `A.png` and `a.png` overwrite each other on case-insensitive file systems
/// (APFS on iOS and macOS) and both would pass their hash checks.
void assertNoCaseFoldCollisions(Iterable<String> keys) {
  final seen = <String, String>{};
  for (final key in keys) {
    final folded = key.toLowerCase();
    final other = seen[folded];
    if (other != null && other != key) {
      throw FormatException(
        'flutter_assets paths that differ only by case: "$other" and "$key"',
        key,
      );
    }
    seen[folded] = key;
  }
}

/// A reference to an [AssetPatchPlanner] instance.
final assetPatchPlannerRef = create(AssetPatchPlanner.new);

/// The [AssetPatchPlanner] instance available in the current zone.
AssetPatchPlanner get assetPatchPlanner => read(assetPatchPlannerRef);

/// Metadata for one changed or added `flutter_assets` entry in a patch.
typedef AssetManifestEntry = ({String key, String sha256, int size});

/// A unique content-addressed asset blob to upload for a patch.
typedef AssetUploadBlob = ({String sha256, int size, Uint8List bytes});

/// Result of diffing patch `flutter_assets` against release `flutter_assets`.
typedef AssetPatchPlan = ({
  Map<String, AssetManifestEntry> entries,
  List<AssetUploadBlob> blobs,
  Set<String> poisonKeys,
  int totalBytes,
  int maxBytes,
  bool exceedsMaxBytes,
  // Sum over entries: what the device writes, one file per key. Larger than
  // [totalBytes] when several keys share a blob.
  int deviceBytes,
  int maxDeviceBytes,
  bool exceedsMaxDeviceBytes,
  int maxEntries,
  bool exceedsMaxEntries,
  // Keys in the release that the patch no longer has. A manifest cannot
  // express removal, so these stay available on the device.
  Set<String> removedKeys,
});

/// Computes content-addressed asset upload plans from `flutter_assets` maps.
class AssetPatchPlanner {
  /// Creates an [AssetPatchPlanner].
  const AssetPatchPlanner();

  static const _bytesEqual = ListEquality<int>();

  /// Computes an [AssetPatchPlan] from [releaseAssets] and [patchAssets],
  /// splitting changed [poisonAssetKeys] into `poisonKeys` and deduplicating
  /// changed upload blobs by SHA-256 against [maxBytes].
  AssetPatchPlan plan({
    required Map<String, Uint8List> releaseAssets,
    required Map<String, Uint8List> patchAssets,
    int maxBytes = defaultMaxAssetBytes,
    int? maxDeviceBytes,
    int maxEntries = defaultMaxAssetEntries,
  }) {
    if (maxBytes < 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be non-negative.');
    }
    final deviceCap = maxDeviceBytes ?? maxBytes * assetDeviceBytesMultiple;
    assertNoCaseFoldCollisions(patchAssets.keys);
    final entries = SplayTreeMap<String, AssetManifestEntry>();
    final blobs = SplayTreeMap<String, AssetUploadBlob>();
    final poisonKeys = SplayTreeSet<String>();
    var totalBytes = 0;
    var deviceBytes = 0;

    for (final MapEntry(key: key, value: patchBytes) in patchAssets.entries) {
      if (!isCanonicalAssetKey(key)) {
        throw FormatException('Non-canonical flutter_assets key', key);
      }
      final releaseBytes = releaseAssets[key];
      if (releaseBytes != null &&
          _bytesEqual.equals(releaseBytes, patchBytes)) {
        continue;
      }
      if (key == bundledShorebirdYamlKey) continue;
      if (poisonAssetKeys.contains(key)) {
        poisonKeys.add(key);
        continue;
      }
      final copied = Uint8List.fromList(patchBytes).asUnmodifiableView();
      final digest = crypto.sha256.convert(copied).toString();
      entries[key] = (key: key, sha256: digest, size: copied.length);
      deviceBytes += copied.length;
      blobs.putIfAbsent(digest, () {
        totalBytes += copied.length;
        return (sha256: digest, size: copied.length, bytes: copied);
      });
    }

    return (
      entries: Map<String, AssetManifestEntry>.unmodifiable(entries),
      blobs: List<AssetUploadBlob>.unmodifiable(blobs.values),
      poisonKeys: Set<String>.unmodifiable(poisonKeys),
      totalBytes: totalBytes,
      maxBytes: maxBytes,
      exceedsMaxBytes: totalBytes > maxBytes,
      deviceBytes: deviceBytes,
      maxDeviceBytes: deviceCap,
      exceedsMaxDeviceBytes: deviceBytes > deviceCap,
      maxEntries: maxEntries,
      exceedsMaxEntries: entries.length > maxEntries,
      removedKeys: Set<String>.unmodifiable(
        SplayTreeSet<String>.of(
          releaseAssets.keys.where((k) => !patchAssets.containsKey(k)),
        ),
      ),
    );
  }
}
