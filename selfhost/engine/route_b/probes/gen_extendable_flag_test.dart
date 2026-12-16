// cspell:words nohash
// Unit test for gen_dynamic_interface.dart's --extendable flag
// (extendableSections) and --keep-used-widgets (usedWidgetMembers). Plain asserts, no package:test, like the other probes.
// Run with the Dart tree's package config so package:kernel resolves:
//
//   $OUT/dart-sdk/bin/dart \
//     --packages=<dart-tree>/.dart_tool/package_config.json \
//     gen_extendable_flag_test.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:kernel/ast.dart';

import '../gen_dynamic_interface.dart';

const _fw = 'package:flutter/src/widgets/framework.dart';
var _fails = 0;

void check_(String name, bool ok, Object? got) => check(name, ok, true);

void check(String name, Object? got, Object? want) {
  if (got == want) {
    print('PASS $name');
  } else {
    _fails++;
    print('FAIL $name\n--- got\n$got\n--- want\n$want');
  }
}

void main() {
  // Flag off: nothing is emitted, so the interface is byte-identical.
  check('no specs -> empty', extendableSections(const []), '');

  check(
    'whole classes, sorted, one library item',
    extendableSections([
      '$_fw#State',
      '$_fw#StatelessWidget',
      '$_fw#StatefulWidget',
    ]),
    '''

# --extendable: classes a patch module may extend.
extendable:
  - library: '$_fw'
    class: ['State', 'StatefulWidget', 'StatelessWidget']

can-be-overridden:
  - library: '$_fw'
    class: 'State'
  - library: '$_fw'
    class: 'StatefulWidget'
  - library: '$_fw'
    class: 'StatelessWidget'
''',
  );

  check(
    'Class.member narrows overrides, class stays extendable',
    extendableSections(['$_fw#StatelessWidget.build']),
    '''

# --extendable: classes a patch module may extend.
extendable:
  - library: '$_fw'
    class: ['StatelessWidget']

can-be-overridden:
  - library: '$_fw'
    class: 'StatelessWidget'
    member: 'build'
''',
  );

  check(
    'bare class wins over a member of the same class; duplicates collapse',
    extendableSections(['a#B.m', 'a#B', 'a#B']),
    '''

# --extendable: classes a patch module may extend.
extendable:
  - library: 'a'
    class: ['B']

can-be-overridden:
  - library: 'a'
    class: 'B'
''',
  );

  for (final bad in ['nohash', '#Class', 'lib#', 'lib#.m', 'lib#C.']) {
    var threw = false;
    try {
      extendableSections([bad]);
    } on FormatException {
      threw = true;
    }
    check('malformed "$bad" throws', threw, true);
  }

  // Validation against a kernel built in memory.
  final uri = Uri.parse('package:t/t.dart');
  final lib = Library(uri, fileUri: uri);
  Class mk(String n, {bool isFinal = false, bool isSealed = false}) =>
      Class(name: n, fileUri: uri)
        ..isFinal = isFinal
        ..isSealed = isSealed;
  Procedure meth(String n, {bool isStatic = false}) => Procedure(
    Name(n, n.startsWith('_') ? lib : null),
    ProcedureKind.Method,
    FunctionNode(null),
    isStatic: isStatic,
    fileUri: uri,
  );
  final base = mk('Base')
    ..addProcedure(meth('build'))
    ..addProcedure(meth('_secret'))
    ..addProcedure(meth('make', isStatic: true))
    ..addConstructor(
      Constructor(FunctionNode(null), name: Name(''), fileUri: uri),
    );
  lib
    ..addClass(base)
    ..addClass(mk('Fin', isFinal: true))
    ..addClass(mk('Seal', isSealed: true));
  final comp = Component(libraries: [lib]);
  List<String> checkSpecs(List<String> s) =>
      checkExtendableSpecs(parseExtendableSpecs(s), [comp]);
  const u = 'package:t/t.dart';
  check1(String name, List<String> specs, int problems, [String? has]) {
    final got = checkSpecs(specs);
    final ok = got.length == problems && (has == null || got.join().contains(has));
    check_(name, ok, got);
  }

  check1('valid class and member', ['$u#Base', '$u#Base.build'], 0);
  check1('unknown class', ['$u#Nope'], 1, 'no class Nope');
  check1('unknown library', ['package:x/x.dart#Base'], 1, 'no class Base');
  check1('final class', ['$u#Fin'], 1, 'final');
  check1('sealed class', ['$u#Seal'], 1, 'sealed');
  check1('missing member', ['$u#Base.nope'], 1, "no public instance member 'nope'");
  check1('private member', ['$u#Base._secret'], 1, '_secret');
  check1('static member', ['$u#Base.make'], 1, 'make');
  check1('constructor is not a member', ['$u#Base.new'], 1, 'new');

  // --extendable-if-used: a class the prepass does not hold is passed over.
  check(
    'if used: only the classes in the kernel',
    usedSpecIndexes(parseExtendableSpecs(['$u#Nope', '$u#Base', 'package:x/x.dart#Base', '$u#Base.build']), comp).toString(),
    '[1, 3]',
  );

  // A new class calls its superclass constructor, so a grant brings them.
  Constructor ctor(String n, {bool isSynthetic = false}) => Constructor(
    FunctionNode(null),
    name: Name(n, n.startsWith('_') ? lib : null),
    isSynthetic: isSynthetic,
    fileUri: uri,
  );
  base
    ..addConstructor(ctor('named'))
    ..addConstructor(ctor('_hidden'));
  lib.addClass(
    mk('Mix')
      ..isMixinDeclaration = true
      ..addConstructor(ctor('', isSynthetic: true)),
  );
  check(
    'constructors: public ones, not a mixin\'s',
    extendableConstructors(parseExtendableSpecs(['$u#Base', '$u#Mix']), comp).toString(),
    '[$u#Base#, $u#Base#named]',
  );

  // And the members it inherits: not one it must write itself, nor a private,
  // static or bodiless one.
  final field = Field.immutable(Name('tag'), fileUri: uri);
  lib.addClass(
    mk('Painter')
      ..isAbstract = true
      ..addField(field)
      ..addField(Field.immutable(Name('_own', lib), fileUri: uri))
      ..addProcedure(meth('paint')..isAbstract = true)
      ..addProcedure(meth('hitTest'))
      ..addProcedure(meth('make', isStatic: true))
      ..addProcedure(
        Procedure(Name('size'), ProcedureKind.Getter, FunctionNode(null), fileUri: uri),
      ),
  );
  check(
    'members: what a new class inherits',
    extendableMembers(parseExtendableSpecs(['$u#Painter', '$u#Base.build']), comp).toString(),
    '[$u#Painter#tag, $u#Painter#hitTest, $u#Painter#get:size]',
  );

  // --keep-used-widgets: of the widgets the shaken kernel still builds, the
  // constructors it still has, and the painting classes they take.
  Component flutter({required bool shaken}) {
    Library library(String path) {
      final at = Uri.parse('package:flutter/src/$path');
      return Library(at, fileUri: at);
    }

    final framework = library('widgets/framework.dart');
    final basic = library('widgets/basic.dart');
    final insets = library('painting/edge_insets.dart');
    final focus = library('widgets/focus_manager.dart');
    Class cls(Library l, String name, {Class? over, bool isAbstract = false}) {
      final c = Class(name: name, supertype: over?.asThisSupertype, isAbstract: isAbstract, fileUri: l.fileUri);
      l.addClass(c);
      return c;
    }

    void ctor(Class c, String name, {bool isConst = false, List<Class> takes = const []}) => c.addConstructor(
      Constructor(
        FunctionNode(
          null,
          positionalParameters: PositionalParameterList.from([
            for (final (i, t) in takes.indexed)
              PositionalParameter(parameterName: 'p$i', type: InterfaceType(t, Nullability.nonNullable)),
          ]),
        ),
        name: Name(name, name.startsWith('_') ? c.enclosingLibrary : null),
        isConst: isConst,
        fileUri: c.fileUri,
      ),
    );

    final widget = cls(framework, 'Widget', isAbstract: true);
    final geometry = cls(insets, 'EdgeInsetsGeometry', isAbstract: true);
    final edge = cls(insets, 'EdgeInsets', over: geometry);
    final node = cls(focus, 'FocusNode');
    final padding = cls(basic, 'Padding', over: widget);
    // Built only as a constant, so shaking leaves it no constructor.
    final gap = cls(basic, 'Gap', over: widget);
    final row = cls(basic, 'Row', over: widget, isAbstract: shaken);
    final own = cls(basic, '_Own', over: widget);
    ctor(padding, '', isConst: true, takes: shaken ? [] : [geometry, node]);
    ctor(row, '');
    ctor(own, '');
    ctor(node, '');
    ctor(edge, 'all', isConst: true);
    edge.addField(Field.immutable(Name('left'), fileUri: edge.fileUri));
    if (!shaken) {
      ctor(padding, 'unused');
      ctor(padding, '_hidden');
      ctor(gap, '', isConst: true);
      ctor(gap, 'built');
      ctor(edge, 'only', isConst: true);
    }
    return Component(libraries: [framework, basic, insets, focus]);
  }

  final widgets = usedWidgetMembers(flutter(shaken: true), flutter(shaken: false));
  const src = 'package:flutter/src';
  check('widgets: count', widgets.widgets, 2);
  check(
    'widgets: what a patch may construct',
    (widgets.members.toList()..sort()).toString(),
    '[$src/painting/edge_insets.dart#EdgeInsets#all, $src/painting/edge_insets.dart#EdgeInsets#left, '
        '$src/widgets/basic.dart#Gap#, $src/widgets/basic.dart#Padding#]',
  );
  check(
    'widgets: the types it must name',
    (widgets.types.toList()..sort()).toString(),
    '[$src/painting/edge_insets.dart#EdgeInsetsGeometry, $src/widgets/focus_manager.dart#FocusNode]',
  );

  final g = extendableGrants(parseExtendableSpecs(['a#B.m', 'a#B', 'a#C.z', 'a#C.y']));
  check('grants: extendable', g.extendable.map((e) => '${e.library}#${e.cls}').toList().toString(), '[a#B, a#C]');
  check('grants: overridable', g.overridable.map((o) => '${o.library}#${o.cls}.${o.member}').toList().toString(), '[a#B.null, a#C.y, a#C.z]');

  if (_fails > 0) {
    print('$_fails FAILED');
    exit(1);
  }
  print('ALL PASS');
}
