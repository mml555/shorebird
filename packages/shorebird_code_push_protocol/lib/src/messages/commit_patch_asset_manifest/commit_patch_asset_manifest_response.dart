import 'package:meta/meta.dart';
import 'package:shorebird_code_push_protocol/model_helpers.dart';

/// {@template commit_patch_asset_manifest_response}
/// Committed patch asset manifest metadata.
/// {@endtemplate}
@immutable
class CommitPatchAssetManifestResponse {
  /// {@macro commit_patch_asset_manifest_response}
  const CommitPatchAssetManifestResponse({
    required this.hash,
    required this.assetBytes,
    this.hashSignature,
    this.platform,
  });

  /// Converts a `Map<String, dynamic>` to a [CommitPatchAssetManifestResponse].
  factory CommitPatchAssetManifestResponse.fromJson(Map<String, dynamic> json) {
    return parseFromJson(
      'CommitPatchAssetManifestResponse',
      json,
      () => CommitPatchAssetManifestResponse(
        hash: json['hash'] as String,
        hashSignature: json['hash_signature'] as String?,
        assetBytes: json['asset_bytes'] as int,
        platform: json['platform'] as String?,
      ),
    );
  }

  /// Convenience to create a nullable type from a nullable json object.
  /// Useful when parsing optional fields.
  static CommitPatchAssetManifestResponse? maybeFromJson(
    Map<String, dynamic>? json,
  ) {
    if (json == null) {
      return null;
    }
    return CommitPatchAssetManifestResponse.fromJson(json);
  }

  /// Lowercase 64-character hex SHA-256 digest of the canonical manifest
  /// JSON.
  final String hash;

  /// Signature over `hash`, when signed by a customer or managed key.
  final String? hashSignature;

  /// Total unique asset blob bytes committed for this patch.
  final int assetBytes;

  /// Self-hosted extension. The platform the manifest was committed
  /// for, as the server spells it. A plain string on purpose: the
  /// client only echoes it, so a platform this client does not know
  /// must not fail a commit that succeeded. Absent from the Shorebird
  /// service.
  final String? platform;

  /// Converts a [CommitPatchAssetManifestResponse] to a `Map<String, dynamic>`.
  Map<String, dynamic> toJson() {
    return {
      'hash': hash,
      'hash_signature': ?hashSignature,
      'asset_bytes': assetBytes,
      'platform': ?platform,
    };
  }

  @override
  int get hashCode => Object.hashAll([
    hash,
    hashSignature,
    assetBytes,
    platform,
  ]);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CommitPatchAssetManifestResponse &&
        hash == other.hash &&
        hashSignature == other.hashSignature &&
        assetBytes == other.assetBytes &&
        platform == other.platform;
  }
}
