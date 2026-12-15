#!/usr/bin/env python3
# cspell:words dartaotruntime sbrbptch vsync prepass untabled sget smeth gbox dflt
# cspell:words ispecial ospecial obase truefalse logm gint otrue
"""edit_shapes.py -- which everyday edits does Route B carry, and do they run?

One release of a small program shaped like a Flutter `State` (listeners, callbacks,
`super` calls, methods with named parameters), then one patch per edit, each through
the CLI's OWN analyzer and producer (`cli_lower.dart`) and a runtime that attaches.
Every arm ends as one of:

  RAN       the patch was built, attached, and the app printed the expected value
  REFUSED   the patch was refused, with the reason
  WRONG     it was built and did not print the expected value: the one that matters

Host, not device: the framework here is a few plain classes standing in for Flutter,
so a pass says what the analyzer, the producer, the compiler and the VM do, not what
Flutter does. The device run is separate.

  edit_shapes.py --cell <route-b-compiler zip> [--only <regex>] [--keep <dir>]
                 [--analyzer <route_b_analyze.aot>]   (swapped into the cell)
"""
import argparse, hashlib, json, os, pathlib, re, shutil, subprocess, sys, tempfile, zipfile

HERE = pathlib.Path(__file__).resolve().parent
RB = HERE.parent
REPO = RB.parents[2]
HOME = pathlib.Path.home()

# A package outside the app, as Flutter is: the interface keeps only what the app
# uses of it, so `FwSub.quokka` (reached only through `FwBase`) is kept by nothing.
FRAMEWORK = r'''
class FwBase {
  @pragma('vm:never-inline')
  String quokka(String s) => 'base$s';
}

class FwSub extends FwBase {
  @override
  @pragma('vm:never-inline')
  String quokka(String s) => 'sub$s';
}

@pragma('vm:never-inline')
FwBase makeFw(bool sub) => sub ? FwSub() : FwBase();

/// Stands in for a widget: the release lets a patch add a kind of it.
abstract class FwWidget {
  const FwWidget({this.key});
  final Object? key;
  String build();
  String wrap() => '[${build()}]';
}

class FwText extends FwWidget {
  const FwText(this.text, {super.key});
  final String text;
  @override
  String build() => text;
}

class FwPad extends FwWidget {
  const FwPad(this.child, {super.key});
  final FwWidget child;
  @override
  String build() => '_${child.wrap()}_';
}

/// Stands in for a painter or a delegate: the framework asks the app's override a
/// question, and every answer in the release is the same.
abstract class FwPainter {
  bool shouldRepaint(Object old);
  bool get opaque => false;
}

@pragma('vm:never-inline')
String repaint(FwPainter p) => '${p.shouldRepaint(p) ? 'again' : 'still'}${p.opaque ? 'O' : 'T'}';

@pragma('vm:never-inline')
String render(FwWidget w) => '${w.wrap()}${w is FwText ? 't' : 'o'}';
'''

# A second library of the app, imported by a relative path.
EXTRA = r'''
import 'package:fw/fw.dart';

@pragma('vm:never-inline')
String extraView() => render(const FwText('e'));
'''

# One the release imports and does not use: its snapshot holds nothing of it.
SPARE = r'''
import 'package:fw/fw.dart';

const _mark = '~';

String _wrap(String s) => '$_mark$s';

class Spare {
  Spare(this._s);
  final String _s;
  String show() => _wrap(_s);
}

String spare(String s) => Spare(s).show();
'''

APP = r'''
typedef VoidCallback = void Function();

/// Stands in for a framework object that is handed `this` or a callback.
class Ticker {
  Ticker(this.owner);
  final Object owner;
}

class Notifier {
  final List<VoidCallback> listeners = <VoidCallback>[];
  void addListener(VoidCallback f) => listeners.add(f);
  void removeListener(VoidCallback f) => listeners.remove(f);
  void fire() {
    for (final f in List<VoidCallback>.of(listeners)) {
      f();
    }
  }
}

class Button {
  const Button({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
}

/// Overridden, and never torn off by the release. The name is one no SDK class
/// uses: an SDK read of `x.name` makes the precompiler keep a tear-off of every
/// method called `name`, which hides the case this class is here for.
class Item {
  @pragma('vm:never-inline')
  String zebraKind() => 'base';
  @pragma('vm:never-inline')
  String own() => 'o${zebraKind()}';
}

class SpecialItem extends Item {
  @override
  @pragma('vm:never-inline')
  String zebraKind() => 'special';
}

final FwBase fwSub = makeFw(DateTime.now().millisecondsSinceEpoch > 0);
final FwBase fwBase = makeFw(DateTime.now().millisecondsSinceEpoch < 0);

@pragma('vm:never-inline')
String useFw(FwBase b) => b.quokka('1');

final Item item = DateTime.now().millisecondsSinceEpoch > 0 ? SpecialItem() : Item();

abstract class BaseState {
  final List<String> trace = <String>[];
  int updates = 0;
  @pragma('vm:never-inline')
  void didUpdate(String old) {
    updates++;
    trace.add('base-update:$old');
  }

  String get mood => 'base-mood';

  int get weight => updates + 7;

  @pragma('vm:never-inline')
  String measure(double width, {int times = 1, required String unit}) {
    trace.add('m');
    return '${(width * times).toStringAsFixed(1)}$unit';
  }

  @pragma('vm:never-inline')
  double half(double x, [double by = 2]) => x / by;

  @pragma('vm:never-inline')
  void setState(VoidCallback f) {
    f();
    trace.add('set');
  }

  String run();
}

final Notifier shared = Notifier();

String laterValue = '';

String topStore = '';

@pragma('vm:never-inline')
String get topGet => 'tg';

@pragma('vm:never-inline')
set topSet(String v) => topStore = v;

class Cell {
  const Cell(this.v);
  final int v;

  @override
  @pragma('vm:never-inline')
  bool operator ==(Object o) => o is Cell && o.v == v;

  @override
  int get hashCode => v;

  @pragma('vm:never-inline')
  static String get sget => 'sg';

  @pragma('vm:never-inline')
  static String smeth(int n) => 'sm$n';
}

class GBox<T> {
  GBox(this.value);
  final T value;
  @pragma('vm:never-inline')
  String describe() => 'g$value';
}

/// An abstract class made through a factory, as code generators write them.
abstract class Shape {
  factory Shape.of(int n) => _Square(n);
  String area();
}

class _Square implements Shape {
  _Square(this.n);
  final int n;
  @override
  @pragma('vm:never-inline')
  String area() => 'sq$n';
}

/// What an edit below uses and the release must have kept.
@pragma('vm:never-inline')
String keepers() {
  Future<String>.value('v').then((v) => v.length);
  final Function f = keepers2;
  final Object c = DateTime.now().millisecondsSinceEpoch > 0 ? 'x' : 1;
  return '${Function.apply(f, ['k'])}${c is Comparable<Object>}${'ab'.replaceAll(RegExp('a'), 'c')}${Shape.of(9).area()}${sdkUses()}';
}

/// How the release uses a few SDK methods: each in one way only, so that code
/// fitted to it would be wrong for the calls the `sdk_` edits make.
@pragma('vm:never-inline')
String sdkUses() {
  final n = DateTime.now().millisecondsSinceEpoch > 0 ? 3 : 1;
  final grown = <int>[n, 1, 2]..sort();
  final fixed = List<int>.filled(n, n);
  return '${grown.contains(2)}${grown.indexOf(2)}${fixed.length}${grown.reversed.first}'
      '${Duration(seconds: n).inMilliseconds}${'abc'.codeUnitAt(n - 1)}${(n / 2).truncateToDouble()}'
      '${grown.map((v) => v + 1).toList().length}${<String, int>{'a': n}.entries.first.value}';
}

@pragma('vm:never-inline')
String keepers2(String s) => s;

final GBox<int> gbox = GBox<int>(3);

@pragma('vm:never-inline')
String show(Object o) => '<$o>';

extension Twice on String {
  @pragma('vm:never-inline')
  String twice([String sep = '']) => '$this$sep$this';
}

class _HomeState extends BaseState {
  int _count = 0;
  String label = 'L';
  Ticker? ticker;

  @override
  String get mood => 'home-mood';

  @pragma('vm:never-inline')
  void _bump() {
    _count++;
  }

  @pragma('vm:never-inline')
  void bumpTwo() {
    _count += 2;
  }

  double zoom = 3;
  void Function(String)? _onLog;
  String Function(String) get _shout => (s) => s.toUpperCase();

  @pragma('vm:never-inline')
  void _setLabel(String s) {
    label = s;
  }

  @pragma('vm:never-inline')
  void _log(String s) {
    _onLog?.call(s);
    trace.add('log:$s');
  }

  @pragma('vm:never-inline')
  String _useItem() => 'i${item.zebraKind()}';

  @pragma('vm:never-inline')
  String _scaled() => (1.5 + zoom).toStringAsFixed(1);

  double pos = 1;

  @pragma('vm:never-inline')
  void _slide() {
    setState(() => pos += 1.5);
  }

  @pragma('vm:never-inline')
  String _tag(String a, [String b = 'dflt']) => '$a/$b';

  @pragma('vm:never-inline')
  String _join(String a, {String sep = '-', int n = 1}) => '$a$sep$n';

  @pragma('vm:never-inline')
  T _same<T>(T x) => x;

  @pragma('vm:never-inline')
  String _view() => render(FwPad(FwText(label)));

  @pragma('vm:never-inline')
  void _subscribe() {
    shared.addListener(_bump);
  }

  @pragma('vm:never-inline')
  void _unsubscribe() {
    shared.removeListener(_bump);
  }

  @pragma('vm:never-inline')
  Button _button() => Button(label: label, onTap: _bump);

  @pragma('vm:never-inline')
  void _press() {
    setState(() => _count += 1);
  }

  @override
  @pragma('vm:never-inline')
  void didUpdate(String old) {
    super.didUpdate(old);
    trace.add('home-update');
  }

  @pragma('vm:never-inline')
  String _mood() => super.mood;

  @override
  @pragma('vm:never-inline')
  String measure(double width, {int times = 1, required String unit}) =>
      'h${super.measure(width, times: times, unit: unit)}';

  @override
  @pragma('vm:never-inline')
  double half(double x, [double by = 2]) => super.half(x, by);

  @pragma('vm:never-inline')
  int _weight() => super.weight;

  @pragma('vm:never-inline')
  String _torn(String a, [String b = 'old']) => '$a~$b';

  @pragma('vm:never-inline')
  Future<String> _later(String a, {int n = 1}) async => '$a$n';

  @pragma('vm:never-inline')
  Map<K, List<V>> _group<K, V extends Object>(K key, V value, {int n = 1}) => {
    key: List<V>.filled(n, value),
  };

  @pragma('vm:never-inline')
  String _own() {
    ticker = Ticker(this);
    return identical(ticker!.owner, this) ? 'own' : 'other';
  }

  @pragma('vm:never-inline')
  String _chain() {
    trace
      ..add('a')
      ..add('b');
    return 'c${trace.length}';
  }

  @override
  String run() {
    final out = <String>[];
    _subscribe();
    shared.fire();
    _unsubscribe();
    shared.fire();
    out.add('listen=$_count/${shared.listeners.length}');
    final b = _button();
    b.onTap();
    out.add('button=${b.label}$_count');
    _press();
    out.add('press=$_count');
    didUpdate('x');
    out.add('update=$updates/${trace.join('+')}');
    out.add('mood=${_mood()}');
    out.add('own=${_own()}');
    out.add('tag=${_tag('p')},${_tag('p', 'q')}');
    out.add('join=${_join('j')},${_join('j', n: 3)},${_join('j', n: 4, sep: ':')}');
    out.add('same=${_same<String>('s')}${_same<int>(1)}');
    out.add('free=${freeNamed('f')},${freeNamed('f', times: 2)}');
    out.add('measure=${measure(1.5, unit: 'px')},${measure(2, times: 2, unit: 'em')}');
    out.add('half=${half(5)},${half(6, 3)}');
    out.add('weight=${_weight()}');
    final torn = _torn;
    out.add('torn=${torn('t')},${_torn('u', 'v')}');
    _later('l', n: 2).then((v) => laterValue = v);
    out.add('group=${_group<String, int>('k', 1)}${_group('k', 'v', n: 2)}'.replaceAll(' ', ''));
    out.add('gbox=${gbox.describe()}');
    out.add('view=${_view()}/${extraView()}');
    topSet = 'ts';
    out.add('acc=$topGet/$topStore/${Cell.sget}/${Cell.smeth(1)}');
    out.add('eq=${Cell(out.length) == Cell(out.length)}');
    out.add('twice=${'ab'.twice()}');
    out.add('chain=${_chain()}');
    out.add('item=${_useItem()}/${item.own()}/${Item().own()}');
    out.add('fw=${useFw(fwSub)}/${useFw(fwBase)}');
    _setLabel('Z');
    _log('m');
    out.add('log=$label/${trace.last}/${_shout('y')}');
    _slide();
    out.add('scaled=${_scaled()}$pos');
    out.add('learnt=${learnt()}');
    out.add('asked=${asked()}');
    out.add('peer=${Peer(this).ask()}');
    out.add('keep=${keepers()}');
    return out.join(' ');
  }
}

@pragma('vm:never-inline')
String freeNamed(String s, {int times = 1}) => '$s$times';

// Written as an app writes them, with no pragma, and each with an answer the
// compiler can work out: what the code that calls them must not have built in.
bool isBeta() => false;
String? subtitle() => null;
String? nickname() => 'nick';
num size() => 1;
FwWidget face() => FwText('t');

class Config {
  bool get dark => false;
  int limit() => 10;
  static String host() => 'prod';
}

final Config config = Config();

// The same, where the call itself is still made: only its answer is built in.
@pragma('vm:never-inline')
bool slowBeta() => false;

abstract class Mode {
  bool get on;
  String? hint();
}

class Day extends Mode {
  @override
  @pragma('vm:never-inline')
  bool get on => false;
  @override
  @pragma('vm:never-inline')
  String? hint() => null;
}

class Night extends Mode {
  @override
  @pragma('vm:never-inline')
  bool get on => false;
  @override
  @pragma('vm:never-inline')
  String? hint() => null;
}

final List<Mode> modes = [Day(), Night()];

class DayPainter extends FwPainter {
  @override
  @pragma('vm:never-inline')
  bool shouldRepaint(Object old) => false;
}

class NightPainter extends FwPainter {
  @override
  @pragma('vm:never-inline')
  bool shouldRepaint(Object old) => false;
}

final List<FwPainter> painters = [DayPainter(), NightPainter()];

@pragma('vm:never-inline')
String asked() => '${slowBeta() ? 'beta' : 'stable'},'
    '${modes.map((m) => '${m.on ? 'on' : 'off'}${m.hint()?.length ?? 'none'}').join('+')},'
    '${painters.map(repaint).join('+')}';

/// Uses another object's private members, as a widget uses its `State`'s.
class Peer {
  Peer(this.state);
  final _HomeState state;
  @pragma('vm:never-inline')
  String ask() => state._tag('r');
}

@pragma('vm:never-inline')
String learnt() => '${isBeta() ? 'beta' : 'stable'},${subtitle()?.length ?? 'none'},'
    '${nickname() == null ? 'anon' : 'named'},${size() + 1},${render(face())},'
    '${config.dark ? 'dark' : 'light'},${config.limit() + 1},${Config.host()}';

void _state(String when) {
  shared.listeners.clear();
  print('$when ${_HomeState().run()}');
}
'''

# (name, [(old, new)], {field: expected}) -- every other field must keep its release value.
# A field's expectation is what the app prints once the patch is attached.
# What new declarations go in front of, and a new widget.
NEXT = '\nvoid _state('
BADGE = '''
class Badge extends FwWidget {
  const Badge(this._t, {super.key});
  final String _t;
  @override
  String build() => '<$_t>';
}
'''

ARMS = [
    ('body', [("'$a/$b'", "'$a+$b'")], {'tag': 'p+dflt,p+q'}),
    ('tearoff_private_add', [('    shared.addListener(_bump);',
                              '    shared.addListener(_bump);\n    shared.addListener(_bump);')],
     # Added twice, removed once by the RELEASE's code: one is left, so 2 then 3.
     {'listen': '3/1', 'button': 'L4', 'press': '5'}),
    ('tearoff_private_remove', [('    shared.removeListener(_bump);',
                                 "    shared.removeListener(_bump);\n    label = 'R';")],
     # The patched code must remove what the RELEASE's code added: equal tear-offs.
     {'button': 'R2', 'view': '[_[R]_]o/[e]t'}),
    ('tearoff_explicit_this', [('onTap: _bump)', 'onTap: this._bump)'), ('Button(label: label', "Button(label: '$label!'")],
     {'button': 'L!2'}),
    ('tearoff_public', [('onTap: _bump)', 'onTap: bumpTwo)')], {'button': 'L3', 'press': '4'}),
    ('tearoff_in_build', [('Button(label: label', "Button(label: 'N$label'")], {'button': 'NL2'}),
    ('tearoff_compare', [('Button(label: label', "Button(label: _bump == _bump ? 'EQ' : 'NE'")], {'button': 'EQ2'}),
    ('tearoff_never_torn', [("    _onLog?.call(s);", "    final f = _setLabel;\n    f('T$s');")],
     {'log': 'Tm/log:m/Y'}),
    ('tearoff_never_torn_dynamic', [("    _onLog?.call(s);", "    final Function f = _setLabel;\n    Function.apply(f, ['T$s']);")],
     {'log': 'Tm/log:m/Y'}),
    ('tearoff_overridden_this', [("String own() => 'o${zebraKind()}';", "String own() {\n    final f = zebraKind;\n    return 'O${f()}';\n  }")],
     {'item': 'ispecial/Ospecial/Obase'}),
    ('tearoff_overridden_other', [("=> 'i${item.zebraKind()}';", "{\n    final f = item.zebraKind;\n    return 'I${f()}';\n  }")],
     {'item': 'Ispecial/ospecial/obase'}),
    ('tearoff_framework_override', [("=> b.quokka('1');", "{\n  final f = b.quokka;\n  return f('2');\n}")],
     {'fw': 'sub2/base2'}),
    ('tearoff_framework_typed', [("=> b.quokka('1');", "{\n  final Object f = b.quokka;\n  return '${f is String Function(String)}${f is String Function(int)}';\n}")],
     {'fw': 'truefalse/truefalse'}),
    ('tearoff_interpolated', [("    trace.add('log:$s');", "    trace.add('$_bump'.contains('Closure') ? 'CL' : 'BAD');")],
     {'log': 'Z/CL/Y'}),
    ('call_a_field', [("    _onLog?.call(s);", "    _onLog = (v) => label = v;\n    _onLog!('F$s');")],
     {'log': 'Fm/log:m/Y'}),
    ('call_a_getter', [("    trace.add('log:$s');", "    trace.add(_shout('log$s'));")], {'log': 'Z/LOGM/Y'}),
    ('this_type_test', [("    return identical(ticker!.owner, this) ? 'own' : 'other';",
                         "    if (this is Comparable) return 'cmp';\n    return this is BaseState ? 'IS' : 'NO';")], None),
    ('setstate_closure', [('_count += 1)', '_count += 10)')], {'press': '12'}),
    ('setstate_double', [('pos += 1.5)', 'pos += 2.5)')], {'scaled': '4.53.5'}),
    ('super_with_args', [("trace.add('home-update');", "trace.add('HOME-update');")],
     {'update': '1/set+base-update:x+HOME-update'}),
    ('super_args_changed', [("'h${super.measure(width, times: times, unit: unit)}'",
                             "'H${super.measure(width, unit: '$unit!', times: times + 1)}'")], None),
    ('super_args_named', [("'h${super.measure(width, times: times, unit: unit)}'",
                           "'H${super.measure(width, times: times + 1, unit: '$unit!')}'")],
     {'measure': 'H3.0px!,H6.0em!'}),
    ('super_args_omitted', [("'h${super.measure(width, times: times, unit: unit)}'",
                             "'H${super.measure(width, unit: unit)}'")], {'measure': 'H1.5px,H2.0em'}),
    ('super_args_double', [('super.half(x, by)', 'super.half(x, by) + 2')], {'half': '4.5,4.0'}),
    ('super_args_int_for_double', [('super.half(x, by)', 'super.half(x, 2) + 1')], {'half': '3.5,4.0'}),
    ('super_args_double_literal', [('super.half(x, by)', 'super.half(x, 4.0) + 1')], {'half': '2.25,2.5'}),
    ('super_args_dynamic', [('=> super.half(x, by);', '{\n    final dynamic d = by;\n    return super.half(x, d) + 1;\n  }')], None),
    ('super_args_this_member', [("'h${super.measure(width, times: times, unit: unit)}'",
                                 "'H${super.measure(zoom, times: times, unit: this.label)}'")],
     {'measure': 'H3.0L,H6.0L'}),
    ('super_getter_int', [('int _weight() => super.weight;', 'int _weight() => super.weight * 2;')], {'weight': '16'}),
    ('super_getter_inferred', [('int _weight() => super.weight;', 'int _weight() {\n    final w = super.weight;\n    return w + 1;\n  }')], {'weight': '9'}),
    ('super_getter', [('String _mood() => super.mood;', "String _mood() => '${super.mood}!';")], {'mood': 'base-mood!'}),
    ('this_as_argument', [("? 'own' : 'other'", "? 'OWN' : 'other'")], {'own': 'OWN'}),
    ('this_captured', [("    return identical(ticker!.owner, this) ? 'own' : 'other';",
                        "    final me = this;\n    final f = () => me.label;\n    return f() + (this == me ? 'T' : 'F');")],
     {'own': 'LT'}),
    ('this_interpolated', [("    return identical(ticker!.owner, this) ? 'own' : 'other';",
                            "    return '$this'.contains('_HomeState') ? 'STR' : 'BAD';")], {'own': 'STR'}),
    ('this_cascade', [("    return identical(ticker!.owner, this) ? 'own' : 'other';",
                       "    this\n      ..label = 'K'\n      ..bumpTwo();\n    return '$label$_count';")],
     {'own': 'K5', 'view': '[_[K]_]o/[e]t'}),
    ('optional_positional', [("[String b = 'dflt']) => '$a/$b'", "[String b = 'dflt']) => '$a=$b'")], {'tag': 'p=dflt,p=q'}),
    ('optional_default_changed', [("[String b = 'dflt']", "[String b = 'DFLT']")], {'tag': 'p/DFLT,p/q'}),
    ('optional_default_torn', [("[String b = 'old']", "[String b = 'new']")], None),
    ('optional_torn_body', [("'$a~$b'", "'$a^$b'")], {'torn': 't^old,u^v'}),
    ('named_default_changed', [("{String sep = '-', int n = 1}) =>", "{String sep = '-', int n = 9}) =>")],
     {'join': 'j-9,j-3,j:4'}),
    ('async_named', [("async => '$a$n'", "async => '$a#$n'")], {}),
    ('generic_two', [('List<V>.filled(n, value)', 'List<V>.filled(n + 1, value)')],
     {'group': '{k:[1,1]}{k:[v,v,v]}'}),
    ('generic_bound_changed', [('V extends Object>', 'V extends Comparable<Object>>')], {}),
    ('generic_class_this', [("=> 'g$value';", "=> 'g${show(this)}';")], None),
    ('extension_optional', [("'$this$sep$this'", "'$this$sep+$this'")], {'twice': 'ab+ab'}),
    ('named_params', [("'$a$sep$n';", "'<$a$sep$n>';")], {'join': '<j-1>,<j-3>,<j:4>'}),
    ('generic_method', [('T _same<T>(T x) => x;', "T _same<T>(T x) {\n    label = 'G$T';\n    return x;\n  }")], {'view': '[_[Gint]_]o/[e]t'}),
    ('free_named', [("=> '$s$times';", "=> '$s*$times';")], {'free': 'f*1,f*2'}),
    # Factories of an ABSTRACT class: `Map` (a literal) and `Future`.
    ('map_literal', [("return 'c${trace.length}'", "return 'C${{'a': trace.length}}'.replaceAll(' ', '')")], {'chain': 'C{a:7}'}),
    ('future_factory', [("async => '$a$n'", "=> Future<String>.value('$a!$n')")], {'late': 'l!2'}),
    ('sdk_sort', [("=> '$s$times';", "=> ([times, 5, 0]..sort()).join();")], {'free': '015,025'}),
    ('sdk_sort_order', [("=> '$s$times';", "=> ([times, 5, 0]..sort((a, b) => b - a)).join();")], {'free': '510,520'}),
    ('sdk_sort_strings', [("=> '$s$times';", "=> ([s, 'a$times', 'b']..sort()).join();")], {'free': 'a1bf,a2bf'}),
    ('sdk_sort_fixed', [("=> '$s$times';", "{\n  final l = List<int>.filled(3, times);\n  l[1] = 0;\n  l.sort();\n  return l.join();\n}")], {'free': '011,022'}),
    ('sdk_contains', [("=> '$s$times';", "=> '${[s].contains('f')}${[1.5].contains(times)}';")], {'free': 'truefalse,truefalse'}),
    ('sdk_contains_fixed', [("=> '$s$times';", "=> '${List<int>.filled(3, 1).contains(times)}';")], {'free': 'true,false'}),
    ('sdk_contains_any', [("=> '$s$times';", "{\n  final Iterable<int> i = times == 1 ? [1] : {2, 3};\n  return '${i.contains(1)}';\n}")], None),
    ('sdk_index_start', [("=> '$s$times';", "=> '${[1, 2, 1, 2].indexOf(times, 2)}';")], {'free': '2,3'}),
    ('sdk_torn', [("=> '$s$times';", "{\n  final f = [1, 5].contains;\n  return '${f(times)}';\n}")], None),
    ('sdk_numbers', [("=> '$s$times';", "=> '${(times + 0.7).truncateToDouble()}${s.codeUnitAt(0)}${Duration(minutes: times).inMilliseconds}';")],
     {'free': '1.010260000,2.0102120000'}),
    ('sdk_map_entries', [("=> '$s$times';", "=> {s: times, 'z': 9}.entries.map((e) => '${e.key}${e.value}').toList().reversed.join();")], {'free': 'z9f1,z9f2'}),
    ('sdk_never_called', [("=> '$s$times';", "=> '${[1, 2, 1].lastIndexOf(times)}';")], None),
    ('regexp_factory', [("=> '$s$times';", "=> s.replaceAll(RegExp('f'), 'F$times');")], {'free': 'F1,F2'}),
    ('abstract_factory', [("=> '$s$times';", "=> Shape.of(times).area();")], {'free': 'sq1,sq2'}),
    ('existing_cascade', [("return 'c${trace.length}'", "return 'C${trace.length}'")], {'chain': 'C7'}),
    ('new_private_class', [("=> '$s$times';", "=> _Pair(s, times).show();"),
                           ('\nvoid _state(', "\nclass _Pair {\n  const _Pair(this.a, this.b);\n  final String a;\n  final int b;\n  String show() => '$a&$b';\n}\n\nvoid _state(")],
     {'free': 'f&1,f&2'}),
    ('accessors', [("get topGet => 'tg'", "get topGet => 'TG'"), ('topStore = v;', "topStore = '$v!';"),
                   ("get sget => 'sg'", "get sget => 'SG'"), ("=> 'sm$n'", "=> 'SM$n'")], {'acc': 'TG/ts!/SG/SM1'}),
    ('operator_edit', [('o is Cell && o.v == v;', 'o is Cell && o.v == v + 1;')], {'eq': 'false'}),
    # What a patch ADDS. One class in two replacements must be one class.
    ('new_class_shared', [("=> '$s$times';", "=> (_last = _Pair(s, times)).show();"),
                          ("=> 'i${item.zebraKind()}';", "=> _last is _Pair ? 'PAIR' : 'other';"),
                          (NEXT, "\nObject? _last2;\n_Pair _last = _Pair('', 0);\n\nclass _Pair {\n  _Pair(this.a, this._b);\n  final String a;\n  final int _b;\n  String show() => '$a&$_b';\n}\n" + NEXT)],
     {'free': 'f&1,f&2', 'item': 'PAIR/ospecial/obase'}),
    ('new_variable', [("=> '$s$times';", "=> '$s${_calls += times}';"), (NEXT, '\nint _calls = _start, _other = 2;\nconst _start = 4;\n' + NEXT)],
     {'free': 'f5,f7'}),
    ('new_function_torn', [("=> '$s$times';", "{\n  final f = _bang;\n  return f(s);\n}"), (NEXT, "\nString _bang(String s) => '$s!';\n" + NEXT)],
     {'free': 'f!,f!'}),
    ('new_enum', [("=> '$s$times';", "=> _Mode.values[times % 2] == _Mode.on ? 'ON' : 'OFF';"), (NEXT, '\nenum _Mode { on, off }\n' + NEXT)],
     {'free': 'OFF,ON'}),
    ('new_enum_members', [("=> '$s$times';", "=> _Mode.values[times % 2].say(s);"),
                          (NEXT, "\nenum _Mode {\n  on('1'),\n  off('0');\n\n  const _Mode(this.tag);\n  final String tag;\n  String say(String s) => '$s$tag';\n}\n" + NEXT)],
     {'free': 'f0,f1'}),
    ('new_extension', [("=> '$s$times';", '=> s.bang(times);'), (NEXT, "\nextension _Bang on String {\n  String bang(int n) => '$this!$n';\n}\n" + NEXT)],
     {'free': 'f!1,f!2'}),
    ('new_class_tree', [("=> '$s$times';", "=> (times == 1 ? _A(s) : _B(s)).show();"),
                        (NEXT, "\nabstract class _Base {\n  _Base(this.s);\n  final String s;\n  String tag();\n  String show() => '${tag()}$s';\n}\n\nmixin _Loud on _Base {\n  @override\n  String show() => '${super.show()}!';\n}\n\nclass _A extends _Base {\n  _A(super.s);\n  @override\n  String tag() => 'a';\n}\n\nclass _B extends _Base with _Loud {\n  _B(super.s);\n  @override\n  String tag() => 'b';\n}\n" + NEXT)],
     {'free': 'af,bf!'}),
    ('new_widget', [('render(FwPad(FwText(label)))', 'render(FwPad(_Badge(label)))'), (NEXT, BADGE.replace('Badge', '_Badge') + NEXT)],
     {'view': '[_[<L>]_]o/[e]t'}),
    ('new_widget_const', [('render(FwPad(FwText(label)))', "render(const _Badge('k', key: 'K'))"), (NEXT, BADGE.replace('Badge', '_Badge') + NEXT)],
     {'view': '[<k>]o/[e]t'}),
    ('new_widget_ungranted', [("=> '$s$times';", '=> useFw(_Mine());'), (NEXT, "\nclass _Mine extends FwBase {\n  @override\n  String quokka(String s) => 'mine$s';\n}\n" + NEXT)], None),
    ('new_file', [('render(FwPad(FwText(label)))', 'render(Badge(label))'), ("import 'extra.dart';", "import 'badge.dart';\nimport 'extra.dart';"),
                  ('badge.dart', None, "import 'package:fw/fw.dart';\n" + BADGE)], {'view': '[<L>]o/[e]t'}),
    ('new_file_two_libraries', [('render(FwPad(FwText(label)))', "'${render(b.Badge(label))}${lastBadge is b.Badge}'"),
                                ("import 'extra.dart';", "import 'badge.dart' as b;\nimport 'extra.dart';"),
                                ('extra.dart', "\n\n@pragma('vm:never-inline')\nString extraView() => render(const FwText('e'));",
                                 "\nimport 'badge.dart';\n\nObject lastBadge = const Badge('q');\n\n@pragma('vm:never-inline')\nString extraView() => render(const Badge('e'));"),
                                ('badge.dart', None, "import 'package:fw/fw.dart';\n" + BADGE)], {'view': '[<L>]otrue/[<e>]o'}),
    ('new_class_two_libraries', [("=> '$s$times';", "=> Tag(s, times).show();"),
                                 ('extra.dart', "=> render(const FwText('e'));", "=> Tag('e', 0).show();\n\nclass Tag {\n  Tag(this.s, this._n);\n  final String s;\n  final int _n;\n  String show() => '$s#$_n';\n}")],
     {'free': 'f#1,f#2', 'view': '[_[L]_]o/e#0'}),
    # A private class of the release, made where the release did not make it.
    ('private_class_made', [("=> '$s$times';", "=> '$s${_Square(times).area()}';"),
                            ("    return identical(ticker!.owner, this) ? 'own' : 'other';", "    return _Square(_count).area();")], {'free': 'fsq1,fsq2', 'own': 'sq3'}),
    # A package the release never had.
    ('new_package', [("import 'extra.dart';", "import 'extra.dart';\nimport 'package:stray/stray.dart';"),
                     ("=> '$s$times';", "=> stray('$s$times');")], None),
    ('dropped_class', [("=> '$s$times';", "=> Spare('$s$times').show();")], {'free': '~f1,~f2'}),
    ('dropped_function', [("=> '$s$times';", "=> spare('$s$times');")], {'free': '~f1,~f2'}),
    ('private_other', [("state._tag('r');", "'${state._join('r', n: 5)}${state._count > 0}';")], {'peer': 'r-5true'}),
    ('private_write', [("String ask() => state._tag('r');", "String ask() {\n    final n = state._count;\n    state._count = 40;\n    state._bump();\n    final r = '${state._count}';\n    state._count = n;\n    return r;\n  }")], {'peer': '41'}),
    ('private_type', [("String ask() => state._tag('r');", "String ask() {\n    final _HomeState s = state;\n    final Object o = Shape.of(2);\n    return o is _Square ? 'Q${o.n}${s._tag('r')}' : 'no';\n  }")],
     {'peer': 'Q2r/dflt'}),
    ('asked_function', [('bool slowBeta() => false;', 'bool slowBeta() => true;')], {'asked': 'beta,offnone+offnone,stillT+stillT'}),
    ('asked_override', [("class Night extends Mode {\n  @override\n  @pragma('vm:never-inline')\n  bool get on => false;", "class Night extends Mode {\n  @override\n  @pragma('vm:never-inline')\n  bool get on => true;")],
     {'asked': 'stable,offnone+onnone,stillT+stillT'}),
    ('asked_null', [("class Day extends Mode {\n  @override\n  @pragma('vm:never-inline')\n  bool get on => false;\n  @override\n  @pragma('vm:never-inline')\n  String? hint() => null;", "class Day extends Mode {\n  @override\n  @pragma('vm:never-inline')\n  bool get on => false;\n  @override\n  @pragma('vm:never-inline')\n  String? hint() => 'four';")],
     {'asked': 'stable,off4+offnone,stillT+stillT'}),
    ('asked_by_framework', [("class NightPainter extends FwPainter {\n  @override\n  @pragma('vm:never-inline')\n  bool shouldRepaint(Object old) => false;", "class NightPainter extends FwPainter {\n  @override\n  @pragma('vm:never-inline')\n  bool shouldRepaint(Object old) => true;")],
     {'asked': 'stable,offnone+offnone,stillT+againT'}),
    ('learnt_bool', [('bool isBeta() => false;', 'bool isBeta() => true;')], {'learnt': 'beta,none,named,2,[t]t,light,11,prod'}),
    ('learnt_null', [('String? subtitle() => null;', "String? subtitle() => 'four';")], {'learnt': 'stable,4,named,2,[t]t,light,11,prod'}),
    ('learnt_nonnull', [("String? nickname() => 'nick';", 'String? nickname() => null;')], {'learnt': 'stable,none,anon,2,[t]t,light,11,prod'}),
    ('learnt_num', [('num size() => 1;', 'num size() => 1.5;')], {'learnt': 'stable,none,named,2.5,[t]t,light,11,prod'}),
    ('learnt_class', [("FwWidget face() => FwText('t');", "FwWidget face() => FwPad(FwText('t'));")], {'learnt': 'stable,none,named,2,[_[t]_]o,light,11,prod'}),
    ('learnt_getter', [('bool get dark => false;', 'bool get dark => true;')], {'learnt': 'stable,none,named,2,[t]t,dark,11,prod'}),
    ('learnt_method', [('int limit() => 10;', 'int limit() => 20;')], {'learnt': 'stable,none,named,2,[t]t,light,21,prod'}),
    ('learnt_static', [("static String host() => 'prod';", "static String host() => 'test';")], {'learnt': 'stable,none,named,2,[t]t,light,11,test'}),
    ('new_class_holds_state', [("    return identical(ticker!.owner, this) ? 'own' : 'other';", "    return _Peek(this).look();"),
                               (NEXT, "\nclass _Peek {\n  _Peek(this.s);\n  final _HomeState s;\n  String look() => '${s.label}${s._count}';\n}\n" + NEXT)], {'own': 'L3'}),
]

def cli_list(name):
    """A list of strings the CLI declares: what the product passes, not a copy."""
    text = (REPO / 'packages/shorebird_cli/lib/src/route_b_release_kernels.dart').read_text()
    block = re.search(rf'const {name} = (?:<String>)?\[(.*?)\n\];', text, re.S).group(1)
    return ','.join(re.findall(r"^  '([^']+)',", block, re.M))


def sh(cmd, ok=True, **kw):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, **kw)
    if ok and r.returncode:
        sys.exit(f"ERROR: {' '.join(map(str, cmd))}\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r


def fields(line):
    return dict(p.split('=', 1) for p in line.split(' ') if '=' in p)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cell', required=True)
    ap.add_argument('--analyzer')
    ap.add_argument('--gen-snapshot', help='the AOT compiler (default: the one of OUT)')
    ap.add_argument('--gen-kernel', help='a route_b_gen_kernel.aot to swap into the cell')
    ap.add_argument('--bytecode-compiler', help='a dart2bytecode.aot to swap into the cell')
    ap.add_argument('--runtime', help='a dartaotruntime to run the app with, built with dynamic modules')
    ap.add_argument('--only', default='')
    ap.add_argument('--keep')
    a = ap.parse_args()
    src = pathlib.Path(os.environ.get('SRC', HOME / 'shorebird-engine/flutter-350/engine/src'))
    out = pathlib.Path(os.environ.get('OUT', src / 'out/host_release_arm64_ddm'))
    runtime = pathlib.Path(a.runtime or out / 'dartaotruntime').resolve()
    tree = src / 'flutter/third_party/dart'
    dart = out / 'dart-sdk/bin/dart'
    plat = out / 'vm_platform.dill'
    kpk = f'--packages={tree}/.dart_tool/package_config.json'
    cli_dart = os.environ.get('CLI_DART', str(dart))
    cli_pkgs = os.environ.get('CLI_PKGS', str(REPO / '.dart_tool/package_config.json'))
    pkgs = tree / 'third_party/pkg/core/pkgs'
    w = pathlib.Path(a.keep or tempfile.mkdtemp(prefix='edit_shapes_')).resolve()
    if a.keep:
        shutil.rmtree(w, ignore_errors=True)
    (w / 'lib').mkdir(parents=True, exist_ok=True)
    (w / '.dart_tool').mkdir(exist_ok=True)

    cell = w / 'cell.zip'
    # A swapped tool is a different file, so this private copy's record of it is
    # rewritten too: the CLI checks each one's digest.
    swap = {'route_b_gen_kernel.aot': a.gen_kernel, 'route_b_analyze.aot': a.analyzer, 'dart2bytecode.aot': a.bytecode_compiler}
    with zipfile.ZipFile(a.cell) as zin:
        files = {i.filename: zin.read(i) for i in zin.infolist()}
        infos = {i.filename: i for i in zin.infolist()}
    prov = files['PROVENANCE.txt'].decode()
    for name, path in swap.items():
        if path:
            old = hashlib.sha256(files[name]).hexdigest()
            files[name] = pathlib.Path(path).read_bytes()
            assert old in prov, f'{name} has no digest in PROVENANCE.txt'
            prov = prov.replace(old, hashlib.sha256(files[name]).hexdigest())
    files['PROVENANCE.txt'] = prov.encode()
    with zipfile.ZipFile(cell, 'w') as zo:
        for name, data in files.items():
            zo.writestr(infos[name], data)
    sh(['unzip', '-q', '-o', cell, '-d', w / 'cell'])
    engine = re.search(r'engine[^:\n]*:\s*([0-9a-f]{40})', prov).group(1)

    (w / '.dart_tool/package_config.json').write_text(
        '{"configVersion":2,"packages":['
        f'{{"name":"dynamic_modules","rootUri":"file://{w}/","packageUri":"lib/","languageVersion":"3.9"}},'
        f'{{"name":"fw","rootUri":"file://{w}/fw/","packageUri":"lib/","languageVersion":"3.9"}},'
        f'{{"name":"stray","rootUri":"file://{w}/stray/","packageUri":"lib/","languageVersion":"3.9"}},'
        f'{{"name":"crypto","rootUri":"file://{pkgs}/crypto","packageUri":"lib/","languageVersion":"3.4"}},'
        f'{{"name":"typed_data","rootUri":"file://{pkgs}/typed_data","packageUri":"lib/","languageVersion":"3.4"}}]}}')
    uri = 'package:dynamic_modules/container_target.dart'
    base = (RB / 'packaging/container_target.dart').read_text()
    line = "void _state(String when) => print('$when alpha=${alpha()} beta=${beta()}');"
    assert base.count(line) == 1, 'container_target.dart changed: no _state line'
    base = base.replace(line, APP)
    base = base.replace("\nimport 'dart:io';", "\nimport 'dart:io';\nimport 'package:fw/fw.dart';\nimport 'extra.dart';\nimport 'spare.dart';", 1)
    assert 'package:fw/' in base
    (w / 'fw/lib').mkdir(parents=True, exist_ok=True)
    (w / 'fw/lib/fw.dart').write_text(FRAMEWORK)
    target = w / 'lib/container_target.dart'
    target.write_text(base)
    (w / 'lib/extra.dart').write_text(EXTRA)
    (w / 'lib/spare.dart').write_text(SPARE)
    (w / 'stray/lib').mkdir(parents=True)
    (w / 'stray/lib/stray.dart').write_text("String stray(String s) => 'stray$s';\n")

    def kernel(o, *extra):
        return sh([w / 'cell/dartaotruntime', w / 'cell/route_b_gen_kernel.aot', '--platform', plat, '--packages', w / '.dart_tool/package_config.json',
                   *extra, '-o', o, uri], ok=False, cwd=w)

    def must(r):
        if r.returncode:
            sys.exit('ERROR: the release did not build\n' + r.stdout + r.stderr)

    must(kernel('prepass.dill', '--aot'))
    must(kernel('import.dill', '--no-aot', '--no-link-platform'))
    # As the CLI derives them (`_deriveConstructorGrants`).
    sh([runtime, w / 'cell/route_b_analyze.aot', '--census', '--dill', 'prepass.dill', '--include', 'package:dynamic_modules/',
        '--out', 'census.jsonl'], cwd=w)
    grants = sorted({c['key'] for line in (w / 'census.jsonl').read_text().splitlines()
                     for c in json.loads(line).get('privateConstructions') or []})
    sh([dart, kpk, RB / 'gen_dynamic_interface.dart', '--dill', 'prepass.dill', '--private-dill', 'import.dill',
        '--platform', plat, '--include', 'package:dynamic_modules/', '--policy', 'p2', '--manifest', 'manifest.json',
        '--out', 'di.yaml', '--sdk-members', cli_list('routeBRetainedSdkMembers'),
        *(x for g in grants for x in ('--grant-constructor', g)),
        '--extendable-if-used', 'package:fw/fw.dart#FwWidget', '--extendable-if-used', 'package:fw/fw.dart#FwUnused',
        *(['--sdk-callable-if-used', cli_list('routeBSdkCallableIfUsed')] if a.gen_kernel else [])], cwd=w)
    must(kernel('base.dill', '--aot', '--dynamic-interface', 'di.yaml'))
    sh([a.gen_snapshot or out / 'gen_snapshot', '--patchable_static_calls', '--route_b_untabled_overrides',
        '--write_v8_snapshot_profile_to=profile.json', '--snapshot_kind=app-aot-elf', '--elf=app.aot', 'base.dill'], cwd=w)
    build_id = re.search(r'^BUILD_ID (\S+)', sh([runtime, 'app.aot'], cwd=w).stdout, re.M).group(1)

    results = []
    released = None
    for name, edits, want in ARMS:
        if a.only and not re.search(a.only, name):
            continue
        d = w / name
        d.mkdir()
        # (old, new) edits container_target.dart, (file, old, new) another file of
        # lib/, and (file, None, text) adds one.
        texts = {'container_target.dart': base, 'extra.dart': EXTRA, 'spare.dart': SPARE}
        for old_lib in (w / 'lib').glob('*.dart'):
            if old_lib.name not in texts:
                old_lib.unlink()
        for e in edits:
            lib, old, new = e if len(e) == 3 else ('container_target.dart', *e)
            if old is not None and texts[lib].count(old) != 1:
                sys.exit(f'{name}: {old!r} matched {texts[lib].count(old)} times')
            texts[lib] = new if old is None else texts[lib].replace(old, new)
        for lib, text in texts.items():
            (w / 'lib' / lib).write_text(text)
        r = kernel(d / 'patched.dill', '--aot', '--dynamic-interface', 'di.yaml')
        if r.returncode:
            results.append((name, 'HARNESS', (r.stdout + r.stderr).strip()[-300:]))
            continue
        extra = []
        # The patched non-AOT kernel, for `super` sites.
        must(kernel(d / 'verify.dill', '--no-aot', '--no-link-platform'))
        # The same with the SDK, for what the patch adds.
        must(kernel(d / 'full.dill', '--no-aot'))
        r = sh([cli_dart, f'--packages={cli_pkgs}', HERE / 'cli_lower.dart', cell, 'base.dill', d / 'patched.dill',
                'import.dill', build_id, d / 'cli', w, plat, engine, 'manifest.json', d / 'verify.dill',
                'di.yaml', 'profile.json', d / 'full.dill',
                'package:dynamic_modules/'],
               ok=False, cwd=w)
        (d / 'cli.log').write_text(r.stdout + r.stderr)
        got = re.search(r'^OUT=(.*)$', r.stdout, re.M)
        if not got:
            m = re.search(r'^(REFUSED|REJECT)\s*:(.*)\Z', r.stdout, re.M | re.S)
            why = ' '.join(m.group(2).split()) if m else 'NO VERDICT ' + (r.stdout + r.stderr)[-400:]
            results.append((name, 'REFUSED' if m else 'WRONG', why))
            continue
        r = sh([runtime, 'app.aot', got.group(1)], ok=False, cwd=w)
        (d / 'run.log').write_text(r.stdout + r.stderr)
        before = re.search(r'^before (.*)$', r.stdout, re.M)
        after = re.search(r'^after\s+(.*)$', r.stdout, re.M)
        if not after:
            results.append((name, 'WRONG', f'exit {r.returncode}: ' + (r.stdout + r.stderr)[-500:]))
            continue
        released = released or fields(before.group(1))
        if want is None:
            results.append((name, 'WRONG', 'must be refused, and ran: ' + after.group(1)))
            continue
        diff = {k: v for k, v in fields(after.group(1)).items() if {**released, **want}.get(k) != v}
        results.append((name, 'WRONG' if diff else 'RAN', str(diff) if diff else str(want)))

    print(f'release: {released}')
    for name, verdict, detail in results:
        print(f'  {verdict:8} {name:26} {detail[:330]}')
    print(' '.join(f'{v}={sum(r[1] == v for r in results)}' for v in ('RAN', 'REFUSED', 'WRONG', 'HARNESS')))
    print(f'work dir: {w}')
    sys.exit(any(r[1] in ('WRONG', 'HARNESS') for r in results))


main()
