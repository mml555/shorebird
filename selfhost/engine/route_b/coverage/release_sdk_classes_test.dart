// Tests for the analysis version 26 report of the release kernel's `dart:`
// classes by abstractness (`releaseSdkClassesOf`). Compiles a small program
// with the host Dart, then reads the kernel back. It needs the engine's Dart
// and a standalone Dart as HOST_DART, like `await_references_test.dart` (see
// its header for the command line). CI does not run it.
import 'dart:io';

import 'package:kernel/ast.dart';
import 'package:kernel/binary/ast_from_binary.dart';

import 'analyze_coverage.dart';

var _failures = 0;

void check(bool ok, String what) {
  if (!ok) {
    _failures++;
    stderr.writeln('FAIL: $what');
  } else {
    stdout.writeln('ok: $what');
  }
}

void main() {
  final host = Platform.environment['HOST_DART'];
  if (host == null) {
    stderr.writeln('set HOST_DART to the host dart, see the header');
    exit(2);
  }
  final dir = Directory.systemTemp.createTempSync('release_sdk_classes_test');
  try {
    File('${dir.path}/app.dart').writeAsStringSync('void main() {}\n');
    final r = Process.runSync(host, [
      'compile',
      'kernel',
      '${dir.path}/app.dart',
      '-o',
      '${dir.path}/app.dill',
    ]);
    if (r.exitCode != 0) {
      stderr.writeln(r.stderr);
      exit(2);
    }
    final c = Component();
    BinaryBuilder(
      File('${dir.path}/app.dill').readAsBytesSync(),
    ).readComponent(c);

    check(analysisVersion == 26, 'analysis version is 26');
    final kinds = releaseSdkClassesOf(c);
    check(kinds != null, 'a linked kernel reports its dart: classes');
    final abstract = (kinds!['abstract']! as List).cast<String>();
    final concrete = (kinds['concrete']! as List).cast<String>();
    check(
      abstract.contains('dart:core#Iterable') &&
          abstract.contains('dart:core#num') &&
          abstract.contains('dart:core#_StringBase'),
      'abstract and sealed classes are abstract',
    );
    check(
      concrete.contains('dart:core#_GrowableList') &&
          concrete.contains('dart:core#_OneByteString') &&
          concrete.contains('dart:core#Object'),
      'concrete classes are concrete',
    );
    check(
      abstract.toSet().intersection(concrete.toSet()).isEmpty,
      'no class is both',
    );
    check(
      [...abstract, ...concrete].every((k) => k.startsWith('dart:')),
      'only dart: libraries are listed',
    );
    check(
      abstract.any((k) => k.contains('&')),
      'an anonymous mixin application is abstract',
    );
    check(
      abstract.toString() == (List.of(abstract)..sort()).toString(),
      'the lists are sorted',
    );

    // A kernel without its platform: dart:core names no classes.
    c.libraries
        .firstWhere((l) => l.importUri.toString() == 'dart:core')
        .classes
        .clear();
    check(
      releaseSdkClassesOf(c) == null,
      'a platformless kernel is not measured, rather than all-concrete',
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
  if (_failures > 0) exit(1);
  stdout.writeln('all passed');
}
