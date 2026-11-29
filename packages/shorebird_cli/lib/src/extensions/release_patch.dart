import 'package:shorebird_code_push_client/shorebird_code_push_client.dart';

/// Reads a [ReleasePatch]'s platforms.
///
/// Upstream builds one patch per platform, each with a [ReleasePatch.platform].
/// This fork publishes one patch spanning every platform of a run, which the
/// server does not tag with a platform: its platforms are those of its
/// artifacts.
extension ReleasePatchPlatform on ReleasePatch {
  /// The platforms the patch serves: [ReleasePatch.platform] when the server
  /// says, else every platform its artifacts are for (in artifact order, once
  /// each). Empty when neither says.
  List<ReleasePlatform> get platforms {
    if (platform case final platform?) return [platform];
    return {for (final a in artifacts) a.platform}.toList();
  }
}
