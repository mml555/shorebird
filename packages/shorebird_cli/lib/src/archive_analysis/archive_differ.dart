// cspell:words arsc
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:shorebird_cli/src/archive_analysis/archive_analysis.dart';
import 'package:yaml/yaml.dart';

/// {@template archive_differ}
/// Computes content differences between two archives.
/// {@endtemplate}
abstract class ArchiveDiffer {
  /// {@macro archive_differ}
  const ArchiveDiffer();

  /// Asset files that are not considered to be breaking changes.
  static const assetFileNamesToIgnore = {
    'AssetManifest.bin',
    'AssetManifest.json',
    'NOTICES.Z',
  };

  /// Whether there are asset differences between the archives that may cause
  /// issues when patching a release.
  ///
  /// When [excludeFlutterAssets] is true, changes under `flutter_assets` are
  /// excluded because they are bundled into the patch.
  bool containsPotentiallyBreakingAssetDiffs(
    FileSetDiff fileSetDiff, {
    bool excludeFlutterAssets = false,
  }) {
    final assetsDiff = assetsFileSetDiff(
      fileSetDiff,
      excludeFlutterAssets: excludeFlutterAssets,
    );

    // If assets were added, we need to warn the user about asset differences.
    // We don't care about removed assets, as they can't be removed by patch
    // and won't cause issues.
    if (assetsDiff.addedPaths.isNotEmpty) {
      return true;
    }

    return assetsDiff.changedPaths
        .whereNot(
          (path) =>
              ArchiveDiffer.assetFileNamesToIgnore.contains(p.basename(path)),
        )
        .isNotEmpty;
  }

  /// Whether there are native code differences between the archives that may
  /// cause issues when patching a release.
  bool containsPotentiallyBreakingNativeDiffs(FileSetDiff fileSetDiff) =>
      nativeFileSetDiff(fileSetDiff).isNotEmpty;

  /// Whether the provided file path represents a changed asset.
  bool isAssetFilePath(String filePath);

  /// Whether [filePath] is a Flutter asset under `flutter_assets` that can be
  /// bundled into an asset-capable patch (as opposed to platform-native asset
  /// catalogs such as `Assets.car` or Android `res/`).
  bool isFlutterAssetFilePath(String filePath) =>
      isAssetFilePath(filePath) && p.split(filePath).contains('flutter_assets');

  /// Whether the provided file path represents changed Dart code.
  bool isDartFilePath(String filePath);

  /// Whether the provided file path represents changed Native code.
  bool isNativeFilePath(String filePath);

  /// The subset of [fileSetDiff] that contains only changes that result from
  /// edited assets.
  ///
  /// When [excludeFlutterAssets] is true, paths under `flutter_assets` are
  /// excluded because they are bundled into the patch.
  FileSetDiff assetsFileSetDiff(
    FileSetDiff fileSetDiff, {
    bool excludeFlutterAssets = false,
  }) => fileSetDiff.where(
    (path) =>
        isAssetFilePath(path) &&
        (!excludeFlutterAssets || !isFlutterAssetFilePath(path)),
  );

  /// The subset of [fileSetDiff] that contains only changes that result from
  /// edited Dart code.
  FileSetDiff dartFileSetDiff(FileSetDiff fileSetDiff) =>
      fileSetDiff.where(isDartFilePath);

  /// The subset of [fileSetDiff] that contains only changes that result from
  /// edited native code.
  FileSetDiff nativeFileSetDiff(FileSetDiff fileSetDiff) =>
      fileSetDiff.where(isNativeFilePath);

  /// The subset of [fileSetDiff] matching none of [isAssetFilePath],
  /// [isDartFilePath] or [isNativeFilePath].
  ///
  /// These are changes no warning covers. `Info.plist` is the case that
  /// motivated surfacing them: it lives in the built app, so it *is* in the
  /// diff, but it is not an asset, not Dart, and does not match the Apple
  /// native regex (`[\w\- ]+$` excludes the dot), so a change to it used to
  /// vanish silently. Android has the same hole for `AndroidManifest.xml` and
  /// `resources.arsc`.
  FileSetDiff unclassifiedFileSetDiff(FileSetDiff fileSetDiff) {
    bool unclassified(String path) =>
        !isAssetFilePath(path) &&
        !isDartFilePath(path) &&
        !isNativeFilePath(path);
    return FileSetDiff(
      addedPaths: fileSetDiff.addedPaths.where(unclassified).toSet(),
      removedPaths: fileSetDiff.removedPaths.where(unclassified).toSet(),
      changedPaths: fileSetDiff.changedPaths.where(unclassified).toSet(),
    );
  }

  /// The asset key Dart would use to load [archivePath], or `null` if
  /// [archivePath] is not a `flutter_assets` entry.
  ///
  /// Archive layouts bury the key at different depths — an AAB has
  /// `base/assets/flutter_assets/<key>`, an APK `assets/flutter_assets/<key>`,
  /// an iOS app `…/App.framework/flutter_assets/<key>` — but the key Dart sees
  /// is always what follows `flutter_assets/`. Entries outside that tree
  /// (Android `res/`, `Assets.car`) are not addressed by key and yield `null`.
  static String? assetKeyForArchivePath(String archivePath) {
    const marker = 'flutter_assets/';
    final index = archivePath.indexOf(marker);
    if (index < 0) return null;
    final key = archivePath.substring(index + marker.length);
    return key.isEmpty ? null : key;
  }

  /// Which of [assetKeys] appear verbatim in the compiled Dart inside
  /// [archivePath].
  ///
  /// Answers the question `--allow-asset-diffs` leaves open: the flag drops
  /// added assets from the patch, but says nothing about whether the patched
  /// Dart still asks for them. A hit means code this patch ships references an
  /// asset the patch does not carry, which fails at runtime — an empty box for
  /// `Image.asset`, not a crash, so it is easy to ship unnoticed.
  ///
  /// Works by substring search over the snapshot, which is sound because
  /// obfuscation renames identifiers and not string literals, so asset keys
  /// survive `--obfuscate` intact.
  ///
  /// Deliberately conservative in both directions. A key built at runtime
  /// (`'assets/images/$name.png'`) is never found, so this can miss; and a key
  /// that merely appears as a substring is reported without proof it is
  /// reached, so this can over-report. It warns rather than fails for exactly
  /// that reason.
  Future<Set<String>> assetKeysReferencedByDart({
    required String archivePath,
    required Set<String> assetKeys,
  }) async {
    if (assetKeys.isEmpty) return {};
    return Isolate.run(() {
      final referenced = <String>{};
      // The stream is closed in `finally`, not after the loop: an archive that
      // throws mid-parse must still release the handle. On POSIX a leaked
      // handle is invisible — the file can be unlinked while open — so this
      // only ever fails on Windows, where the OS refuses to delete it
      // (`errno 32`). The bug is cross-platform; the observation is not.
      final stream = InputFileStream(archivePath);
      try {
        final archive = ZipDecoder().decodeStream(stream);
        for (final file in archive.files) {
          if (!file.isFile || !isDartFilePath(file.name)) continue;
          final content = file.readBytes();
          if (content == null) continue;
          // latin1 maps each byte to one code unit, so indexOf over the decoded
          // string is an exact byte search. Asset keys are ASCII, so no key can
          // be mangled by the decode.
          final haystack = latin1.decode(content, allowInvalid: true);
          for (final key in assetKeys) {
            if (haystack.contains(key)) referenced.add(key);
          }
        }
      } finally {
        stream.closeSync();
      }
      return referenced;
    });
  }

  /// Files that have been added, removed, or that have changed between the
  /// archives at the two provided paths.
  Future<FileSetDiff> changedFiles(
    String oldArchivePath,
    String newArchivePath,
  ) async {
    return FileSetDiff.fromPathHashes(
      oldPathHashes: await fileHashes(File(oldArchivePath)),
      newPathHashes: await fileHashes(File(newArchivePath)),
    );
  }

  /// The checksum of a generated (bundled) shorebird.yaml's [content],
  /// leaving out its `release_version` key.
  ///
  /// Flutter bakes an add-to-app module's release version into that file. A
  /// patch can't change the release's shorebird.yaml, and the key only
  /// differs when the release and the patch were built by different CLI
  /// versions (one passed the module's release version to Flutter and the
  /// other didn't), so it is not a change worth warning about. The YAML is
  /// compared parsed, so quoting, line endings and a trailing newline don't
  /// count as changes either.
  @visibleForTesting
  static String shorebirdYamlHash(List<int> content) {
    Object? parsed;
    try {
      parsed = loadYaml(utf8.decode(content));
    } on Exception {
      parsed = null;
    }
    if (parsed is! Map) return getCrc32(content).toString();
    final canonical = jsonEncode({
      for (final key in parsed.keys.map((k) => '$k').toList()..sort())
        if (key != 'release_version') key: parsed[key],
    });
    return getCrc32(utf8.encode(canonical)).toString();
  }

  /// Whether [path] is the generated (bundled) shorebird.yaml, which sits
  /// directly in `flutter_assets`, not a project asset of the same name.
  static bool _isBundledShorebirdYaml(String path) {
    final parts = p.posix.split(path);
    return parts.length >= 2 &&
        parts.last == 'shorebird.yaml' &&
        parts[parts.length - 2] == 'flutter_assets';
  }

  static String _headerHash(ZipFileHeader header) {
    final file = header.file;
    if (file != null && _isBundledShorebirdYaml(header.filename)) {
      return shorebirdYamlHash(file.readBytes());
    }
    // Zip files contain an (optional) crc32 checksum for a file. IPAs and AARs
    // seem to always include this for files, so a quick way for us to tell if
    // file contents differ is if their checksums differ.
    return header.crc32.toString();
  }

  /// Returns a map of file paths to their respective checksums.
  ///
  /// Throws an [ArchiveException] if [archive] is not a readable zip, such as
  /// one cut short, rather than returning no paths, which would read as every
  /// file having been added.
  Future<PathHashes> fileHashes(File archive) async {
    return Isolate.run(() {
      final input = InputFileStream(archive.path);
      try {
        final zipDirectory = ZipDirectory()..read(input, verify: true);
        // A zip cut short, or a file that is not a zip, has no end of
        // central directory record; `read` then finds no entries rather than
        // throwing.
        if (zipDirectory.filePosition < 0) {
          throw ArchiveException('zip: end of central directory not found');
        }
        return {
          for (final header in zipDirectory.fileHeaders)
            header.filename: _headerHash(header),
        };
      } finally {
        input.closeSync();
      }
    });
  }

  /// Prints the diffs of the changed files to the console.
  Future<String> availableAssetDiffs({
    required FileSetDiff fileSetDiff,
    required String oldArchivePath,
    required String newArchivePath,
  }) async {
    return '';
  }
}
