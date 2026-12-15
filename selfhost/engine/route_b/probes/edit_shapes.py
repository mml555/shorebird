#!/usr/bin/env python3
# cspell:words dartaotruntime sbrbptch vsync prepass untabled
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
import argparse, hashlib, os, pathlib, re, shutil, subprocess, sys, tempfile, zipfile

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
  return '${Function.apply(f, ['k'])}${c is Comparable<Object>}${'ab'.replaceAll(RegExp('a'), 'c')}${Shape.of(9).area()}';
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
    out.add('twice=${'ab'.twice()}');
    out.add('chain=${_chain()}');
    out.add('item=${_useItem()}/${item.own()}/${Item().own()}');
    out.add('fw=${useFw(fwSub)}/${useFw(fwBase)}');
    _setLabel('Z');
    _log('m');
    out.add('log=$label/${trace.last}/${_shout('y')}');
    _slide();
    out.add('scaled=${_scaled()}$pos');
    out.add('keep=${keepers()}');
    return out.join(' ');
  }
}

@pragma('vm:never-inline')
String freeNamed(String s, {int times = 1}) => '$s$times';

void _state(String when) {
  shared.listeners.clear();
  print('$when ${_HomeState().run()}');
}
'''

# (name, [(old, new)], {field: expected}) -- every other field must keep its release value.
# A field's expectation is what the app prints once the patch is attached.
ARMS = [
    ('body', [("'$a/$b'", "'$a+$b'")], {'tag': 'p+dflt,p+q'}),
    ('tearoff_private_add', [('    shared.addListener(_bump);',
                              '    shared.addListener(_bump);\n    shared.addListener(_bump);')],
     # Added twice, removed once by the RELEASE's code: one is left, so 2 then 3.
     {'listen': '3/1', 'button': 'L4', 'press': '5'}),
    ('tearoff_private_remove', [('    shared.removeListener(_bump);',
                                 "    shared.removeListener(_bump);\n    label = 'R';")],
     # The patched code must remove what the RELEASE's code added: equal tear-offs.
     {'button': 'R2'}),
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
     {'own': 'K5'}),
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
    ('generic_method', [('T _same<T>(T x) => x;', "T _same<T>(T x) {\n    label = 'G$T';\n    return x;\n  }")], {}),
    ('free_named', [("=> '$s$times';", "=> '$s*$times';")], {'free': 'f*1,f*2'}),
    # Factories of an ABSTRACT class: `Map` (a literal) and `Future`.
    ('map_literal', [("return 'c${trace.length}'", "return 'C${{'a': trace.length}}'.replaceAll(' ', '')")], {'chain': 'C{a:7}'}),
    ('future_factory', [("async => '$a$n'", "=> Future<String>.value('$a!$n')")], {'late': 'l!2'}),
    ('regexp_factory', [("=> '$s$times';", "=> s.replaceAll(RegExp('f'), 'F$times');")], {'free': 'F1,F2'}),
    ('abstract_factory', [("=> '$s$times';", "=> Shape.of(times).area();")], {'free': 'sq1,sq2'}),
    ('existing_cascade', [("return 'c${trace.length}'", "return 'C${trace.length}'")], {'chain': 'C7'}),
    ('new_private_class', [("=> '$s$times';", "=> _Pair(s, times).show();"),
                           ('\nvoid _state(', "\nclass _Pair {\n  const _Pair(this.a, this.b);\n  final String a;\n  final int b;\n  String show() => '$a&$b';\n}\n\nvoid _state(")],
     {'free': 'f&1,f&2'}),
]

SDK = ('dart:core#print,dart:core#DateTime.now,dart:core#DateTime.get:millisecondsSinceEpoch,'
       'dart:core#identical')


def if_used():
    """The CLI's measured SDK members, as `routeBSdkCallableIfUsed` passes them."""
    text = (REPO / 'packages/shorebird_cli/lib/src/route_b_sdk_measurements.dart').read_text()
    block = re.search(r'routeBSdkMeasuredAccepted = <String>\{(.*?)\n\};', text, re.S).group(1)
    keys = re.findall(r"^ *r?'([^']+)',", block, re.M)
    return [k for k in keys if '#tearoff:' not in k and not k.startswith('dynamic#')]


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
        f'{{"name":"crypto","rootUri":"file://{pkgs}/crypto","packageUri":"lib/","languageVersion":"3.4"}},'
        f'{{"name":"typed_data","rootUri":"file://{pkgs}/typed_data","packageUri":"lib/","languageVersion":"3.4"}}]}}')
    uri = 'package:dynamic_modules/container_target.dart'
    base = (RB / 'packaging/container_target.dart').read_text()
    line = "void _state(String when) => print('$when alpha=${alpha()} beta=${beta()}');"
    assert base.count(line) == 1, 'container_target.dart changed: no _state line'
    base = base.replace(line, APP)
    base = base.replace("\nimport 'dart:io';", "\nimport 'dart:io';\nimport 'package:fw/fw.dart';", 1)
    assert 'package:fw/' in base
    (w / 'fw/lib').mkdir(parents=True, exist_ok=True)
    (w / 'fw/lib/fw.dart').write_text(FRAMEWORK)
    target = w / 'lib/container_target.dart'
    target.write_text(base)

    def kernel(o, *extra):
        return sh([w / 'cell/dartaotruntime', w / 'cell/route_b_gen_kernel.aot', '--platform', plat, '--packages', w / '.dart_tool/package_config.json',
                   *extra, '-o', o, uri], ok=False, cwd=w)

    def must(r):
        if r.returncode:
            sys.exit('ERROR: the release did not build\n' + r.stdout + r.stderr)

    must(kernel('prepass.dill', '--aot'))
    must(kernel('import.dill', '--no-aot', '--no-link-platform'))
    sh([dart, kpk, RB / 'gen_dynamic_interface.dart', '--dill', 'prepass.dill', '--private-dill', 'import.dill',
        '--platform', plat, '--include', 'package:dynamic_modules/', '--policy', 'p2', '--manifest', 'manifest.json',
        '--out', 'di.yaml', '--sdk-members', SDK,
        *(['--sdk-callable-if-used', ','.join(if_used())] if a.gen_kernel else [])], cwd=w)
    must(kernel('base.dill', '--aot', '--dynamic-interface', 'di.yaml'))
    sh([out / 'gen_snapshot', '--patchable_static_calls', '--route_b_untabled_overrides',
        '--write_v8_snapshot_profile_to=profile.json', '--snapshot_kind=app-aot-elf', '--elf=app.aot', 'base.dill'], cwd=w)
    build_id = re.search(r'^BUILD_ID (\S+)', sh([runtime, 'app.aot'], cwd=w).stdout, re.M).group(1)

    results = []
    released = None
    for name, edits, want in ARMS:
        if a.only and not re.search(a.only, name):
            continue
        d = w / name
        d.mkdir()
        text = base
        for old, new in edits:
            if text.count(old) != 1:
                sys.exit(f'{name}: {old!r} matched {text.count(old)} times')
            text = text.replace(old, new)
        target.write_text(text)
        r = kernel(d / 'patched.dill', '--aot', '--dynamic-interface', 'di.yaml')
        if r.returncode:
            results.append((name, 'HARNESS', (r.stdout + r.stderr).strip()[-300:]))
            continue
        extra = []
        # The patched non-AOT kernel, for `super` sites.
        must(kernel(d / 'verify.dill', '--no-aot', '--no-link-platform'))
        r = sh([cli_dart, f'--packages={cli_pkgs}', HERE / 'cli_lower.dart', cell, 'base.dill', d / 'patched.dill',
                'import.dill', build_id, d / 'cli', w, plat, engine, 'manifest.json', d / 'verify.dill',
                'di.yaml', 'profile.json'],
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
