import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Where Shorebird puts Dart program symbols when it adds `--split-debug-info`
/// on the user's behalf.
final defaultSplitDebugInfoPath = p.join('build', 'shorebird', 'symbols');

/// The `--split-debug-info` argument to add to a Flutter build, or null if
/// none is needed.
///
/// Flutter requires `--split-debug-info` with `--obfuscate`, so when
/// [obfuscate] is true and the user hasn't set it ([hasSplitDebugInfo]), this
/// returns one pointing at [defaultSplitDebugInfoPath]. Releases and patches
/// both use this, so a patch's symbols land where its release's did.
String? splitDebugInfoDefault({
  required bool obfuscate,
  required bool hasSplitDebugInfo,
}) {
  if (!obfuscate || hasSplitDebugInfo) return null;
  return '--split-debug-info=$defaultSplitDebugInfoPath';
}

/// The directory [args] pass to `--split-debug-info`, as either
/// `--split-debug-info=<dir>` or `--split-debug-info <dir>`, or null if they
/// don't pass one. Flutter honors the last one given.
String? splitDebugInfoDirectory(List<String> args) {
  const name = '--split-debug-info';
  String? directory;
  for (var i = 0; i < args.length; i++) {
    if (args[i].startsWith('$name=')) {
      directory = args[i].substring(name.length + 1);
    } else if (args[i] == name && i + 1 < args.length) {
      directory = args[i + 1];
    }
  }
  return directory;
}

/// The file in a release's supplement that says whether the release was built
/// with `--split-debug-info`.
///
/// `--split-debug-info` makes Flutter pass `--dwarf-stack-traces` and
/// `--save-debugging-info` to gen_snapshot, which changes the AOT snapshot, and
/// a patch must be compiled like its release. A patch therefore only adds a
/// temporary `--split-debug-info` of its own when this says the release had
/// one. A release without the file (every release cut before it existed) was
/// built without it as far as a patch is concerned.
const splitDebugInfoRecordFileName = 'split_debug_info.json';

/// The contents of the [splitDebugInfoRecordFileName] record for a release
/// that was ([builtWithSplitDebugInfo]) or was not built with
/// `--split-debug-info`.
String encodeSplitDebugInfoRecord({required bool builtWithSplitDebugInfo}) =>
    jsonEncode({'splitDebugInfo': builtWithSplitDebugInfo});

/// Whether the release whose supplement is [supplementDirectory] recorded that
/// it was built with `--split-debug-info`. False when there is no supplement,
/// no record, or one this CLI cannot read.
bool releaseRecordedSplitDebugInfo(Directory? supplementDirectory) {
  if (supplementDirectory == null) return false;
  final file = File(
    p.join(supplementDirectory.path, splitDebugInfoRecordFileName),
  );
  if (!file.existsSync()) return false;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    return decoded is Map && decoded['splitDebugInfo'] == true;
  } on Object {
    return false;
  }
}
