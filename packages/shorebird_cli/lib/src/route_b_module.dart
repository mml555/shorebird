import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// What the name of a replacement function starts with. The bytecode compiler
/// (`routeBReplacementPrefix`) and the runtime (`kRouteBReplacementPrefix`, in
/// `runtime/lib/object.cc`) each hold the same prefix.
const routeBReplacementPrefix = r'rb$$';

/// The name of the function that replaces [selector] of [library], which is
/// how the runtime finds it in a module that holds every replacement.
///
/// Letters, digits and `_` stay; each other byte is `$` and two hex digits.
/// `RouteBReplacementName` in `runtime/lib/object.cc` computes the same.
String routeBReplacementName(String library, String selector) {
  final out = StringBuffer(routeBReplacementPrefix);
  for (final b in utf8.encode('$library#$selector')) {
    final kept =
        (b >= 0x61 && b <= 0x7a) ||
        (b >= 0x41 && b <= 0x5a) ||
        (b >= 0x30 && b <= 0x39) ||
        b == 0x5f;
    out.write(
      kept
          ? String.fromCharCode(b)
          : '\$${b.toRadixString(16).padLeft(2, '0')}',
    );
  }
  return out.toString();
}

/// What holds the value of a field the patch adds to a release class, beside
/// the object: a box, so that a null is a value too.
const routeBAddedStateSource = r'''
class rb$Box<T> {
  rb$Box(this.value);
  final T value;
}
''';

/// {@template route_b_module_library}
/// The replacement for what a patch changes in, and adds to, one library.
/// {@endtemplate}
class RouteBModuleLibrary {
  /// {@macro route_b_module_library}
  RouteBModuleLibrary(
    this.uri,
    this.index,
    this.imports, {
    this.dropped = false,
  });

  /// Import URI of the release's library.
  final String uri;

  /// Whether the release kept nothing of it. There is then nothing to import,
  /// and no library on the device whose private names these could be.
  final bool dropped;

  /// Numbers the file.
  final int index;

  /// The library's own import directives.
  final List<String> imports;

  /// Declarations the lowering needs, each once.
  final preambles = <String>{};

  /// What is declared, with the member each text is for.
  final declarations = <(String key, String text)>[];

  /// The file's name.
  String get fileName => 'replacement_$index.dart';

  final _lines = <(int line, String key)>[];

  /// Which member the text at [line] (from 1) was written for.
  String? keyAt(int line) {
    String? key;
    for (final (start, k) in _lines) {
      if (start > line) break;
      key = k;
    }
    return key;
  }
}

/// {@template route_b_module}
/// All the replacements of a patch, as the sources of one bytecode module: a
/// library for each library the patch touches, and a root that imports them.
///
/// ONE MODULE, because a new class must be one class. Compiled apart, two
/// patched functions that both use a class the patch adds would each carry
/// their own copy of it, and an instance one made would fail the other's type
/// test.
/// {@endtemplate}
class RouteBModule {
  /// {@macro route_b_module}
  RouteBModule(this.directory);

  /// Where the sources go.
  final Directory directory;

  /// By the import URI of the release's library.
  final libraries = <String, RouteBModuleLibrary>{};

  /// Whether any replacement lowers a `super.` call.
  bool needsSuperVerification = false;

  /// The file the compiler is given.
  File get root => File(p.join(directory.path, 'module.dart'));

  /// `--resolve-private-names-in-library` values: each file's private names
  /// are those of the library it stands for.
  List<String> get privateNameOrigins => [
    for (final l in libraries.values)
      if (!l.dropped)
        '${File(p.join(directory.path, l.fileName)).absolute.uri}=${l.uri}',
  ];

  /// Writes the sources. [newLibraries] are compiled into the module from
  /// their own files. [names] are the new names a library sees in another.
  void write({
    required List<String> newLibraries,
    required Iterable<
      ({String library, String from, String? prefix, List<String> names})
    >
    names,
  }) {
    for (final library in libraries.values) {
      final own = names.where((n) => n.library == library.uri).toList();
      // The release's copy of a library may hold a declaration of that name
      // that its snapshot dropped, and two imports of one name is an error.
      String hiding(String directive, String? prefix) {
        final hidden = {
          for (final n in own)
            if (n.prefix == prefix) ...n.names,
        }.toList()..sort();
        return hidden.isEmpty
            ? directive
            : '${directive.substring(0, directive.length - 1)} '
                  'hide ${hidden.join(', ')};';
      }

      final buffer = StringBuffer();
      for (final directive in library.imports) {
        buffer.writeln(
          directive.contains(RegExp(r'''import\s+['"]dart:'''))
              ? directive
              : hiding(
                  directive,
                  RegExp(r'\bas\s+([\w$]+)').firstMatch(directive)?.group(1),
                ),
        );
      }
      if (!library.dropped) {
        buffer.writeln(hiding("import '${library.uri}';", null));
      }
      final seen = <String>{};
      for (final n in own) {
        final target = libraries[n.from]?.fileName ?? n.from;
        final directive =
            "import '$target'${n.prefix == null ? '' : ' as ${n.prefix}'} "
            'show ${n.names.join(', ')};';
        if (seen.add(directive)) buffer.writeln(directive);
      }
      buffer.writeln();
      library.preambles.forEach(buffer.writeln);
      library._lines.clear();
      for (final (key, text) in library.declarations) {
        library._lines.add((
          '\n'.allMatches(buffer.toString()).length + 1,
          key,
        ));
        buffer
          ..writeln(text)
          ..writeln();
      }
      File(
        p.join(directory.path, library.fileName),
      ).writeAsStringSync(buffer.toString());
    }
    root.writeAsStringSync(
      [
        for (final l in libraries.values) "import '${l.fileName}';\n",
        for (final uri in newLibraries) "import '$uri';\n",
      ].join(),
    );
  }

  /// The member the first error in the compiler's [output] is about.
  String? keyOfError(String output) {
    for (final m in RegExp(
      r'replacement_(\d+)\.dart:(\d+)(?::\d+)?: Error',
    ).allMatches(output)) {
      final index = int.parse(m.group(1)!);
      for (final l in libraries.values) {
        if (l.index == index) return l.keyAt(int.parse(m.group(2)!));
      }
    }
    return null;
  }
}

/// The import directives of the library in [source], for its replacement to
/// reuse, each a whole directive.
///
/// [library] is its import URI. A relative import is rewritten against it, so
/// that the compiler sees the release's library and not a second one read from
/// the file: `import 'badge.dart' as b;` in `package:app/home.dart` becomes
/// `import 'package:app/badge.dart' as b;`. Prefixes and combinators are part of
/// the resolution the code was written against, and are copied as written.
/// Returns null for a directive that cannot be rewritten, through [onProblem].
List<String> routeBInheritedImports(
  String library,
  String source, {
  required void Function(String directive) onProblem,
}) {
  final base = Uri.parse(library);
  final out = <String>[];
  for (final match in _importOrSkipped.allMatches(source)) {
    if (match.group(1) == null) continue;
    final written = match.group(0)!;
    var resolvable = true;
    // The URI, and those of a conditional import: `if (dart.library.io) '...'`.
    final directive = written.replaceAllMapped(_importUri, (m) {
      final uri = m.group(3)!;
      if (uri.startsWith('dart:') || uri.startsWith('package:')) {
        return m.group(0)!;
      }
      final resolved = base.scheme == 'package' ? base.resolve(uri) : null;
      if (resolved == null ||
          resolved.scheme != 'package' ||
          resolved.pathSegments.first != base.pathSegments.first) {
        resolvable = false;
        return m.group(0)!;
      }
      return '${m.group(1)}${m.group(2)}$resolved${m.group(2)}';
    });
    if (resolvable) {
      out.add(directive);
    } else {
      onProblem(written);
    }
  }
  return out;
}

/// An import directive (group 1 is its opening quote), or a comment or string,
/// which is matched so that an `import` written inside one is passed over.
final _importOrSkipped = RegExp(
  r'//[^\n]*|/\*[\s\S]*?\*/'
  r"|'''[\s\S]*?'''"
  r'|"""[\s\S]*?"""'
  r'''|(?<![\w$.])import\s+(['"])[^'"]+\1[^;]*;'''
  r"|'(?:\\.|[^'\\\n])*'"
  r'|"(?:\\.|[^"\\\n])*"',
);

/// A URI in an import directive: the first, or one after a condition.
final _importUri = RegExp(r'''(^import\s+|\)\s*)(['"])([^'"]+)\2''');
