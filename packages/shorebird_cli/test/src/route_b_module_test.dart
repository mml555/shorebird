// cspell:words aapp fmain edart eget atitle
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/route_b_additions.dart';
import 'package:shorebird_cli/src/route_b_capabilities.dart';
import 'package:shorebird_cli/src/route_b_compiler.dart';
import 'package:shorebird_cli/src/route_b_container.dart';
import 'package:shorebird_cli/src/route_b_coverage.dart';
import 'package:shorebird_cli/src/route_b_module.dart';
import 'package:shorebird_cli/src/route_b_producer.dart';
import 'package:shorebird_cli/src/route_b_retention.dart';
import 'package:test/test.dart';

import 'helpers.dart';
import 'mocks.dart';

void main() {
  useTempWorkingDirectory();

  group('routeBReplacementName', () {
    test('is what the runtime computes', () {
      // RouteBReplacementName in runtime/lib/object.cc is the other half. A
      // difference is a patch that publishes and does not load.
      expect(
        routeBReplacementName('package:app/main.dart', '_Home.get:title'),
        r'rb$$package$3aapp$2fmain$2edart$23_Home$2eget$3atitle',
      );
      expect(
        routeBReplacementName('package:a/b.dart', 'V.=='),
        r'rb$$package$3aa$2fb$2edart$23V$2e$3d$3d',
      );
    });

    test('keeps names apart that differ only in what is replaced', () {
      expect(
        routeBReplacementName('package:a/b.dart', 'f'),
        isNot(routeBReplacementName('package:a/b_dart', 'f')),
      );
      expect(
        routeBReplacementName('package:a/b.dart', r'f$2e'),
        isNot(routeBReplacementName('package:a/b.dart', 'f.')),
      );
    });

    test('writes one byte of a non-ASCII name at a time', () {
      expect(routeBReplacementName('p', 'é'), r'rb$$p$23$c3$a9');
    });
  });

  group('routeBInheritedImports', () {
    List<String> imports(
      String source, {
      String library = 'package:app/ui/home.dart',
      void Function(String)? onProblem,
    }) => routeBInheritedImports(
      library,
      source,
      onProblem: onProblem ?? (d) => fail('refused $d'),
    );

    test('rewrites a relative import against the library', () {
      expect(
        imports(
          "import 'dart:math' as math;\n"
          "import 'package:x/x.dart' show X;\n"
          "import 'badge.dart' as b hide Other;\n"
          "import '../model.dart';\n",
        ),
        [
          "import 'dart:math' as math;",
          "import 'package:x/x.dart' show X;",
          "import 'package:app/ui/badge.dart' as b hide Other;",
          "import 'package:app/model.dart';",
        ],
      );
    });

    test('rewrites every URI of a conditional import', () {
      expect(
        imports(
          "import 'stub.dart'\n"
          "    if (dart.library.io) 'io.dart'\n"
          "    if (dart.library.html == 'true') 'package:x/web.dart' as io;\n",
        ),
        [
          '''
import 'package:app/ui/stub.dart'
    if (dart.library.io) 'package:app/ui/io.dart'
    if (dart.library.html == 'true') 'package:x/web.dart' as io;''',
        ],
      );
    });

    test('passes over an import in a comment or a string', () {
      expect(
        imports(
          "/*\nimport 'a.dart';\n*/\n"
          "// It's old: import 'b.dart';\n"
          "import 'c.dart'; // isn't\n"
          "import 'd.dart';\n"
          "const code = '''\nimport 'e.dart';\n''';\n",
        ),
        ["import 'package:app/ui/c.dart';", "import 'package:app/ui/d.dart';"],
      );
    });

    test('reports one that leaves the package', () {
      final problems = <String>[];
      expect(
        imports(
          "import 'x.dart';\n",
          library: 'file:///a/main.dart',
          onProblem: problems.add,
        ),
        isEmpty,
      );
      expect(problems, ["import 'x.dart';"]);
    });
  });

  group(RouteBModule, () {
    late Directory directory;
    late RouteBModule module;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('module');
      module = RouteBModule(directory);
    });

    String read(String name) =>
        File(p.join(directory.path, name)).readAsStringSync();

    RouteBModuleLibrary library(
      String uri,
      List<String> imports, {
      bool dropped = false,
    }) => module.libraries[uri] = RouteBModuleLibrary(
      uri,
      module.libraries.length,
      imports,
      dropped: dropped,
    );

    test('a root imports every replacement and every new library', () {
      library('package:app/a.dart', const []);
      library('package:app/b.dart', const []);
      module.write(newLibraries: ['package:app/new.dart'], names: const []);

      expect(
        module.root.readAsStringSync(),
        "import 'replacement_0.dart';\n"
        "import 'replacement_1.dart';\n"
        "import 'package:app/new.dart';\n",
      );
      expect(module.privateNameOrigins, [
        endsWith('replacement_0.dart=package:app/a.dart'),
        endsWith('replacement_1.dart=package:app/b.dart'),
      ]);
    });

    test("a new name comes from the patch's copy, hidden in the release's", () {
      library('package:app/a.dart', [
        "import 'dart:math';",
        "import 'package:app/b.dart';",
        "import 'package:app/b.dart' as b;",
      ]);
      library('package:app/b.dart', const []);
      module.write(
        newLibraries: const [],
        names: [
          (
            library: 'package:app/a.dart',
            from: 'package:app/b.dart',
            prefix: null,
            names: ['Badge'],
          ),
          (
            library: 'package:app/a.dart',
            from: 'package:app/b.dart',
            prefix: 'b',
            names: ['Pill'],
          ),
        ],
      );

      expect(
        read('replacement_0.dart'),
        startsWith(
          "import 'dart:math';\n"
          "import 'package:app/b.dart' hide Badge;\n"
          "import 'package:app/b.dart' as b hide Pill;\n"
          "import 'package:app/a.dart' hide Badge;\n"
          "import 'replacement_1.dart' show Badge;\n"
          "import 'replacement_1.dart' as b show Pill;\n",
        ),
      );
    });

    test('a library the release dropped is neither imported nor claimed', () {
      library('package:app/a.dart', const [], dropped: true);
      module.write(newLibraries: const [], names: const []);

      expect(read('replacement_0.dart'), isNot(contains('package:app/a.dart')));
      expect(module.privateNameOrigins, isEmpty);
    });

    test('an error is put to the member whose text it is in', () {
      library('package:app/a.dart', ["import 'dart:math';"])
        ..preambles.add("@pragma('x')\nexternal int s();")
        ..declarations.add(('a#one', 'int one() =>\n  1;'))
        ..declarations.add(('a#two', 'int two() => oops;'));
      module.write(newLibraries: const [], names: const []);
      final line =
          read(
            'replacement_0.dart',
          ).split('\n').indexWhere((l) => l.contains('oops')) +
          1;

      expect(
        module.keyOfError('/w/replacement_0.dart:$line:15: Error: no oops'),
        'a#two',
      );
      expect(
        module.keyOfError('/w/replacement_0.dart:${line - 2}:3: Error: x'),
        'a#one',
      );
      expect(module.keyOfError('Error: out of memory'), isNull);
    });
  });

  group('RouteBProducer, one module for all targets', () {
    late Directory cell;
    late Directory work;
    late Directory project;
    late ShorebirdLogger logger;
    const main = 'package:app/main.dart';
    const other = 'package:app/other.dart';

    const interface =
        '''
callable:
  - library: '$main'
  - library: '$other'
  - library: 'dart:core'
    member: 'print'
''';

    setUp(() {
      cell = Directory.systemTemp.createTempSync('cell');
      work = Directory.systemTemp.createTempSync('work');
      project = Directory.systemTemp.createTempSync('project');
      logger = MockShorebirdLogger();
    });

    File write(String name, String text) =>
        File(p.join(project.path, name))..writeAsStringSync(text);

    Map<String, Object?> span(File file, String text) {
      final start = file.readAsStringSync().indexOf(text);
      return {
        'fileUri': file.uri.toString(),
        'start': start,
        'end': start + text.length,
        'nameOffset': start + 'String '.length,
      };
    }

    RouteBCoverage coverage(
      Map<String, Map<String, Object?>> targets, {
      Map<String, Object?> extra = const {},
    }) => RouteBCoverage.fromJson(
      jsonEncode({
        'analysisVersion': 29,
        'verdict': 'accept',
        'changed': targets.keys.toList(),
        'carried': <String>[],
        'callers': <String, Object?>{},
        'added': <String>[],
        'helpers': <String>[],
        'unusedHelpers': <String>[],
        'removed': <String>[],
        'patchable': targets.keys.toList(),
        'conditional': <String>[],
        'sources': targets,
        'enclosingScope': <String, Object?>{},
        'externalReferences': {
          for (final k in targets.keys) k: <Object>[],
        },
        'rejections': <Object>[],
        'refusalSummary': null,
        ...extra,
      }),
    );

    late List<List<String>> runs;

    List<RouteBPatchTarget> produce(
      RouteBCoverage coverage, {
      ProcessResult? result,
      bool withInterface = true,
    }) {
      runs = [];
      final capabilities = RouteBCapabilities.fromJson('{"policy": "p2"}');
      final bytes = runScoped(
        () => const RouteBProducer().produce(
          compiler: RouteBCompiler(
            supportsDirectSuperDualKernel: true,
            runtime: File(p.join(cell.path, 'dartaotruntime')),
            compilerSnapshot: File(p.join(cell.path, 'dart2bytecode.aot')),
            platformDill: File(p.join(cell.path, 'vm_platform.dill')),
            analyzer: File(p.join(cell.path, 'route_b_analyze.aot')),
            frontend: File(p.join(cell.path, 'route_b_gen_kernel.aot')),
            interfaceGenerator: File(p.join(cell.path, 'gdi.aot')),
            releaseProbe: File(p.join(cell.path, 'probe.aot')),
            flutterPlatformDill: File(p.join(cell.path, 'platform.dill')),
            provenance: '',
          ),
          coverage: coverage,
          releaseImportKernel: File(p.join(cell.path, 'release_import.dill')),
          releaseBuildId: 'deadbeef',
          workingDirectory: work,
          projectRoot: project,
          capabilities: capabilities,
          retention: withInterface
              ? RouteBRetention.parse(
                  interface,
                  capabilities: capabilities,
                  skipKeptCheck: true,
                )
              : null,
          run: (executable, arguments) {
            runs.add(arguments);
            if (result != null) return result;
            File(
              arguments[arguments.indexOf('-o') + 1],
            ).writeAsStringSync('MODULE');
            return ProcessResult(0, 0, '', '');
          },
        ),
        values: {loggerRef.overrideWith(() => logger)},
      );
      return RouteBContainer.parse(bytes).targets;
    }

    test('two targets in two libraries compile once, under their names', () {
      final a = write('main.dart', "String one() => 'N1';\n");
      final b = write('other.dart', "String two() => 'N2';\n");

      final targets = produce(
        coverage({
          '$main#one': span(a, "String one() => 'N1';"),
          '$other#two': span(b, "String two() => 'N2';"),
        }),
      );

      expect(runs, hasLength(1));
      expect(targets.map((t) => '${t.library}#${t.selector}'), [
        '$main#one',
        '$other#two',
      ]);
      expect(targets.map((t) => utf8.decode(t.bytecode)).toSet(), {'MODULE'});
      for (final (i, name) in [
        (0, routeBReplacementName(main, 'one')),
        (1, routeBReplacementName(other, 'two')),
      ]) {
        expect(
          File(p.join(work.path, 'replacement_$i.dart')).readAsStringSync(),
          contains('String $name() =>'),
        );
      }
    });

    /// `one` changed to use `Badge`, which the patch adds beside it.
    RouteBCoverage withBadge({
      List<Map<String, Object?>> references = const [],
      String badge = 'class Badge { String get t => "b"; }',
    }) {
      final a = write('main.dart', 'String one() => Badge().t;\n$badge\n');
      return coverage(
        {'$main#one': span(a, 'String one() => Badge().t;')},
        extra: {
          'libraryFiles': {main: a.uri.toString()},
          'carriedUnits': {
            main: [
              {'name': 'Badge', 'kind': 'class', ...span(a, badge)},
            ],
          },
          'unitReferences': {'$main#Badge': references},
        },
      );
    }

    test('a new class is copied beside the function that uses it', () {
      expect(produce(withBadge()), hasLength(1));
      expect(
        File(p.join(work.path, 'replacement_0.dart')).readAsStringSync(),
        contains('class Badge { String get t => "b"; }'),
      );
    });

    test('a new class that uses what the release lacks is refused', () {
      expect(
        () => produce(
          withBadge(
            references: [
              {
                'kind': 'top-level',
                'library': 'dart:core',
                'class': null,
                'member': 'identityHashCode',
                'private': false,
              },
            ],
          ),
        ),
        throwsA(
          isA<RouteBUnsupportedTarget>()
              .having((e) => '$e', 'names the class', contains('Badge'))
              .having((e) => e.reason, 'reason', contains('identityHashCode')),
        ),
      );
      expect(runs, isEmpty);
    });

    test('a patch that adds a class needs the retention interface', () {
      expect(
        () => produce(withBadge(), withInterface: false),
        throwsA(isA<RouteBUnsupportedTarget>()),
      );
      expect(runs, isEmpty);
    });

    test('a new class may not pose as a replacement', () {
      expect(
        () => produce(
          withBadge(
            badge:
                "class Badge { @pragma('dyn-module:entry-point') int x = 0; }",
          ),
        ),
        throwsA(
          isA<RouteBUnsupportedTarget>().having(
            (e) => e.reason,
            'reason',
            contains('entry point'),
          ),
        ),
      );
    });

    test('a new library is asked for by name', () {
      final a = write('main.dart', 'String one() => badge();\n');
      final b = write('badge.dart', "String badge() => 'b';\n");
      produce(
        coverage(
          {'$main#one': span(a, 'String one() => badge();')},
          extra: {
            'libraryFiles': {
              main: a.uri.toString(),
              'package:app/badge.dart': b.uri.toString(),
            },
            'carriedLibraries': ['package:app/badge.dart'],
            'unitReferences': <String, Object?>{},
            'unitVisibility': [
              {
                'library': main,
                'from': 'package:app/badge.dart',
                'prefix': null,
                'names': ['badge'],
              },
            ],
          },
        ),
      );

      expect(
        runs.single,
        containsAllInOrder([
          '--require-source-library',
          'package:app/badge.dart',
        ]),
      );
      expect(
        File(p.join(work.path, 'replacement_0.dart')).readAsStringSync(),
        contains("import 'package:app/badge.dart' show badge;"),
      );
    });

    test('the starting value of a variable becomes a function that makes '
        'it', () {
      final a = write('main.dart', 'final Set<int> seen = {one()};\n');
      produce(
        coverage({
          '$main#init:seen': {
            ...span(a, '{one()}'),
            'startingValue': {'type': 'Set<int>'},
          },
        }),
      );
      expect(
        File(p.join(work.path, 'replacement_0.dart')).readAsStringSync(),
        allOf(
          contains('${routeBReplacementName(main, 'init:seen')}() {'),
          contains(r'final Set<int> rb$value = {one()};'),
        ),
      );
    });

    /// `_Home.show` changed to use what the patch adds to `_Home`.
    RouteBCoverage withMembers(
      String classSource,
      Map<String, Map<String, Object?>> members, {
      List<Map<String, Object?>> accesses = const [],
    }) {
      final a = write('main.dart', classSource);
      const show = 'String show() =>';
      final text = classSource.substring(
        classSource.indexOf(show),
        classSource.indexOf(';', classSource.indexOf(show)) + 1,
      );
      return coverage(
        {'$main#Home.show': span(a, text)},
        extra: {
          'libraryFiles': {main: a.uri.toString()},
          'enclosingScope': {
            '$main#Home.show': {'class': 'Home'},
          },
          'lowering': {
            '$main#Home.show': {
              'receiverType': 'Home',
              'nameOffset': classSource.indexOf('show'),
              'accesses': accesses,
              'unsupported': <String>[],
              'privateConstructions': <Object>[],
            },
          },
          'extensionMembers': {
            for (final MapEntry(:key, :value) in members.entries)
              '$main#Home.$key': {
                'library': main,
                'class': 'Home',
                'name': key,
                ...span(a, value['text']! as String),
                'accesses': <Object>[],
                'scope': {'class': 'Home'},
                ...value,
              },
          },
          'unitReferences': {
            for (final key in members.keys) '$main#Home.$key': <Object>[],
          },
        },
      );
    }

    String replacement() =>
        File(p.join(work.path, 'replacement_0.dart')).readAsStringSync();

    test('a new method goes into an extension on its class', () {
      const source =
          'class Home {\n'
          '  String name = "n";\n'
          r'  String _tag(int i) => "$name $i";'
          '\n'
          '  String show() => _tag(1);\n'
          '}\n';
      produce(
        withMembers(
          source,
          {
            '_tag': {
              'kind': 'method',
              'text': r'String _tag(int i) => "$name $i";',
              'accesses': [
                {
                  'offset': source.indexOf(r'$name') + 1,
                  'member': 'name',
                  'kind': 'get',
                },
              ],
            },
          },
          accesses: [
            {
              'offset': source.lastIndexOf('_tag'),
              'member': '_tag',
              'kind': 'invoke',
            },
          ],
        ),
      );
      expect(
        replacement(),
        allOf(
          contains(r'extension rb$ext_Home on Home {'),
          contains(r'String _tag(int i) => "${this.name} $i";'),
          contains('self._tag(1)'),
          isNot(contains(r'rb$Box')),
        ),
      );
    });

    test('a new field is kept beside the object', () {
      const source =
          'class Home {\n'
          '  int taps = 1;\n'
          '  late final int once;\n'
          '  String show() => "";\n'
          '}\n';
      produce(
        withMembers(source, {
          'taps': {
            'kind': 'field',
            'text': 'int taps = 1;',
            'type': 'int',
            'valueStart': source.indexOf('1'),
            'valueEnd': source.indexOf('1') + 1,
          },
          'once': {
            'kind': 'field',
            'text': 'late final int once;',
            'type': 'int',
            'late': true,
            'final': true,
          },
        }),
      );
      expect(
        replacement(),
        allOf([
          contains(r'class rb$Box<T> {'),
          contains(r'final rb$field_4_Home_taps = Expando<rb$Box<int>>();'),
          contains(
            r'int get taps => (rb$field_4_Home_taps[this] ??= '
            r'rb$Box<int>(1)).value;',
          ),
          contains(r'set taps(int v) { rb$field_4_Home_taps[this] ='),
          // Read before it is set, and set twice, are Dart's own errors.
          contains('has not been initialized'),
          contains('has already been initialized'),
        ]),
      );
    });

    test('a new method used as a value is one function per object', () {
      const source =
          'class Home {\n'
          '  String _tag() => "t";\n'
          '  String show() => run(_tag);\n'
          '}\n';
      produce(
        withMembers(
          source,
          {
            '_tag': {'kind': 'method', 'text': 'String _tag() => "t";'},
          },
          accesses: [
            {
              'offset': source.lastIndexOf('_tag'),
              'member': '_tag',
              'kind': 'addedTearOff',
            },
          ],
        ),
      );
      expect(
        replacement(),
        allOf(
          contains(r'run(self.rb$tear__tag(self._tag))'),
          contains(r'T rb$tear__tag<T extends Function>(T made) =>'),
          contains(r'final rb$kept_4_Home__tag = Expando<Function>();'),
        ),
      );
    });

    test('a use that is not where the analysis says is refused', () {
      const source =
          'class Home {\n'
          '  String _tag() => name;\n'
          '  String show() => _tag();\n'
          '}\n';
      expect(
        () => produce(
          withMembers(source, {
            '_tag': {
              'kind': 'method',
              'text': 'String _tag() => name;',
              'accesses': [
                {
                  'offset': source.indexOf('name') + 1,
                  'member': 'name',
                  'kind': 'get',
                },
              ],
            },
          }),
        ),
        throwsA(
          isA<RouteBUnsupportedTarget>().having(
            (e) => e.reason,
            'reason',
            contains('not where the analyzer reported it'),
          ),
        ),
      );
      expect(runs, isEmpty);
    });

    test('a compile error names the target it is in', () {
      final a = write(
        'main.dart',
        "String one() => 'N1';\nString two() => 'N2';\n",
      );
      RouteBCoverage both() => coverage({
        '$main#one': span(a, "String one() => 'N1';"),
        '$main#two': span(a, "String two() => 'N2';"),
      });
      produce(both());
      final line =
          File(p.join(work.path, 'replacement_0.dart'))
              .readAsStringSync()
              .split('\n')
              .indexWhere((l) => l.contains("'N2'")) +
          1;

      expect(
        () => produce(
          both(),
          result: ProcessResult(
            0,
            254,
            'replacement_0.dart:$line:3: Error: nope\n',
            '',
          ),
        ),
        throwsA(
          isA<RouteBUnsupportedTarget>().having(
            (e) => '$e',
            'target',
            contains('$main#two'),
          ),
        ),
      );
    });
  });

  group(RouteBAdditions, () {
    final unit = {
      'name': 'Badge',
      'kind': 'class',
      'fileUri': 'file:///a.dart',
      'start': 3,
      'end': 9,
      'privateMembers': ['_x'],
    };

    test('is empty for a document with none of its fields', () {
      final read = RouteBAdditions.fromJson(const {});
      expect(read.isEmpty, isTrue);
      expect(read.needsFullKernel, isFalse);
    });

    test('reads what the patch declares', () {
      final read = RouteBAdditions.fromJson({
        'carriedUnits': {
          'package:app/a.dart': [
            unit,
            {...unit, 'name': '_Dot', 'privateMembers': <String>[]},
          ],
        },
        'unitReferences': {
          'package:app/a.dart#Badge': <Object>[],
          'package:app/a.dart#_Dot': <Object>[],
        },
        'droppedLibraries': ['package:app/a.dart'],
      });
      expect(read.isEmpty, isFalse);
      expect(read.units.first.key, 'package:app/a.dart#Badge');
      expect(read.privateNamesOf('package:app/a.dart'), {'_x', '_Dot'});
      expect(read.privateNamesOf('package:app/b.dart'), isEmpty);
      expect(read.droppedLibraries, {'package:app/a.dart'});
    });

    test('reads a member added to a class, and the constants', () {
      final member = {
        'library': 'package:app/a.dart',
        'class': 'Home',
        'name': '_n',
        'kind': 'field',
        'fileUri': 'file:///a.dart',
        'start': 3,
        'end': 20,
        'nameOffset': 7,
        'accesses': <Object>[],
        'type': 'int',
        'valueStart': 12,
        'valueEnd': 13,
      };
      final json = {
        'extensionMembers': {'package:app/a.dart#Home._n': member},
        'unitReferences': {'package:app/a.dart#Home._n': <Object>[]},
        'constants': ['package:app/a.dart#kGap'],
      };
      final read = RouteBAdditions.fromJson(json);
      expect(read.isEmpty, isFalse);
      expect(read.firstKey, 'package:app/a.dart#Home._n');
      expect(read.members.single.value!.start, 12);
      expect(read.members.single.isLate, isFalse);
      expect(read.privateNamesOf('package:app/a.dart'), {'_n'});
      expect(read.constants, {'package:app/a.dart#kGap'});
      // The constants alone add nothing that is copied.
      expect(
        RouteBAdditions.fromJson({'constants': json['constants']}).isEmpty,
        isTrue,
      );
      expect(
        () => RouteBAdditions.fromJson({...json, 'unitReferences': null}),
        throwsFormatException,
      );
    });

    test('a declaration with no record of what it uses is malformed', () {
      expect(
        () => RouteBAdditions.fromJson({
          'carriedUnits': {
            'package:app/a.dart': [unit],
          },
        }),
        throwsFormatException,
      );
    });

    test('a field of the wrong type is malformed', () {
      expect(
        () => RouteBAdditions.fromJson(const {'carriedLibraries': 'x'}),
        throwsFormatException,
      );
    });
  });
}
