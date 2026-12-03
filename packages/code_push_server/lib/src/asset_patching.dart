// cspell:words presign presigned presigns
import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The only `version` the manifest format has.
const assetManifestVersion = 1;

/// How long an `uploading` blob may go untouched before a declare treats its
/// commit as crashed and reopens it, and the janitor as stale.
const assetInflightWindow = Duration(minutes: 10);

/// The longest `hash_signature` a commit accepts (an RSA-4096 signature in
/// base64 is under 700 characters).
const assetMaxSignatureLength = 4096;

/// The only blob `encoding` the manifest format has.
const assetEncodingWhole = 'whole';

/// Platforms a manifest can be committed for (`ReleasePlatform`).
const assetPlatforms = {'android', 'ios', 'linux', 'macos', 'windows'};

/// Keys the engine and the updater treat as the release's own registries.
/// A patch cannot replace them: the device skips them, so a manifest naming
/// one would only look like it worked.
const assetPoisonKeys = {
  'AssetManifest.json',
  'AssetManifest.bin',
  'AssetManifest.bin.json',
  'FontManifest.json',
  'NOTICES.Z',
  'NOTICES',
};

/// The generated (bundled) shorebird.yaml (app_id, base_url,
/// patch_public_key). The engine and the updater read it from the release
/// bundle, so a patched copy would only look like it worked; the CLI never
/// uploads it (upstream #4587), and the server refuses it from any client.
const bundledShorebirdYamlKey = 'shorebird.yaml';

final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

/// Whether [s] is a lowercase 64-character hex SHA-256 digest.
bool isAssetHash(String s) => _hashPattern.hasMatch(s);

/// SHA-256 of zero bytes: the hash of an empty asset.
const emptyBlobHash =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

/// Why [key] is not a canonical relative POSIX key under `flutter_assets`, or
/// null when it is. The same rules as the CLI's, checked again here because
/// the server is the boundary: a key with a `:` fails the engine's whole
/// manifest read, one with a NUL fails the updater's, and a leading or
/// repeated `/`, a `.` or a `..` segment would let a name escape its
/// directory on the device.
String? assetKeyProblem(String key) {
  if (key.isEmpty) return 'an asset key is empty';
  if (key.startsWith('/')) return 'asset key "$key" starts with /';
  if (key.contains('\\')) return 'asset key "$key" contains a backslash';
  if (key.contains('\u0000')) return 'asset key "$key" contains a NUL';
  if (key.contains(':')) return 'asset key "$key" contains a colon';
  for (final part in key.split('/')) {
    if (part.isEmpty) return 'asset key "$key" has an empty path segment';
    if (part == '.' || part == '..') {
      return 'asset key "$key" has a "$part" path segment';
    }
  }
  if (assetPoisonKeys.contains(key)) {
    return '"$key" is a registry file of the release and cannot be patched';
  }
  if (key == bundledShorebirdYamlKey) {
    return '"$key" is the release\'s configuration and cannot be patched';
  }
  return null;
}

/// One entry of a manifest, as committed.
class AssetEntry {
  const AssetEntry({
    required this.hash,
    required this.size,
    required this.encoding,
  });

  final String hash;
  final int size;
  final String encoding;
}

/// The manifest a commit builds: the exact bytes devices download, and the
/// numbers the limits and the tables record.
class CanonicalManifest {
  const CanonicalManifest({
    required this.json,
    required this.hash,
    required this.assetBytes,
    required this.deviceBytes,
    required this.blobs,
  });

  /// The file's contents: `jsonEncode` of `{version, assets}` with the keys
  /// sorted and no whitespace, and each entry's keys in the order `hash`,
  /// `size`, `encoding`.
  final String json;

  /// Lowercase hex SHA-256 of [json]'s UTF-8 bytes. What the device compares
  /// to `asset_manifest.hash`, and what a signature covers.
  final String hash;

  /// Sum of the sizes of the unique blobs: what is uploaded, and the number
  /// `PATCH_ASSET_MAX_BYTES` caps.
  final int assetBytes;

  /// Sum over the entries: what the device writes (one file per key).
  final int deviceBytes;

  /// The unique blobs, hash to size.
  final Map<String, int> blobs;
}

/// Builds the canonical manifest for [entries]. Assumes the entries passed
/// validation ([assetKeyProblem], hash and size shape). The CLI builds the same
/// bytes, and a golden test pins both to one string.
CanonicalManifest buildCanonicalManifest(Map<String, AssetEntry> entries) {
  final keys = entries.keys.toList()..sort();
  final assets = <String, Object?>{};
  final blobs = SplayTreeMap<String, int>();
  var deviceBytes = 0;
  for (final k in keys) {
    final e = entries[k]!;
    assets[k] = {'hash': e.hash, 'size': e.size, 'encoding': e.encoding};
    blobs[e.hash] = e.size;
    deviceBytes += e.size;
  }
  final json = jsonEncode({'version': assetManifestVersion, 'assets': assets});
  return CanonicalManifest(
    json: json,
    hash: sha256.convert(utf8.encode(json)).toString(),
    assetBytes: blobs.values.fold(0, (a, b) => a + b),
    deviceBytes: deviceBytes,
    blobs: blobs,
  );
}

/// The object-store key of blob [hash] of patch [patchId] of app [appId].
String assetBlobKey(String appId, int patchId, String hash) =>
    'patch-assets/$appId/$patchId/blobs/$hash';

/// The object-store key of [platform]'s manifest of a patch.
String assetManifestKey(String appId, int patchId, String platform) =>
    'patch-assets/$appId/$patchId/$platform/manifest.json';
