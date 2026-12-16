"""variants.py <base main.dart> <base tally.dart> <variant> <out main.dart> <out tally.dart>

Each variant is one ordinary edit a developer would ship as a patch. Every
substitution must match exactly once, so a variant cannot silently no-op.
`list` prints the variant names.
"""
import sys

NEW_BADGE = '''
class Badge2 extends StatelessWidget {
  const Badge2({super.key});

  @override
  Widget build(BuildContext context) {
    log('badge', 'B2');
    return const Text('B2');
  }
}
'''

TAPPER = '''
class Tapper extends StatefulWidget {
  const Tapper({super.key, required this.start});

  final int start;

  @override
  State<Tapper> createState() => _TapperState();
}

class _TapperState extends State<Tapper> {
  late int _n = widget.start;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => setState(() => _n++));
  }

  @override
  Widget build(BuildContext context) {
    log('tapper', 'W$_n');
    return Text('W$_n');
  }
}
'''

RING = '''
class _Ring extends CustomPainter {
  const _Ring(this.width);
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    log('paint', 'RING$width');
    canvas.drawCircle(Offset.zero, 30, Paint()..color = const Color(0xFF0044CC));
  }

  @override
  bool shouldRepaint(_Ring oldDelegate) => oldDelegate.width != width;
}
'''

PLAIN = '''
enum _Tone { calm, loud }

class _Note {
  const _Note(this.text, this.tone);
  final String text;
  final _Tone tone;

  @override
  String toString() => tone == _Tone.loud ? text.toUpperCase() : text;
}

final _notes = <_Note>[];
'''

EXTRA_PAGE = '''
class ExtraPage extends StatelessWidget {
  const ExtraPage({super.key});

  @override
  Widget build(BuildContext context) {
    log('extra', 'X2');
    return const Scaffold(body: Center(child: Text('X2')));
  }
}
'''

# name -> list of (file, old, new); file is 'main' or 'tally'
V = {
    'p01_stateless_build': [('main', "log('label', 'L1');\n    return const Text('L1');",
                             "log('label', 'L2');\n    return const Text('L2');")],
    'p02_stateful_build': [('main', "log('home-build', 'H1 $_count');", "log('home-build', 'H2 $_count');"),
                           ('main', "Text('H1 $_count'", "Text('H2 $_count'")],
    'p03_setstate_closure': [('main', '_count += 1;', '_count += 10;')],
    'p04_method_body': [('main', "log('count', _count);", "log('count', 'c$_count');")],
    'p05_init_state': [('main', "log('init', 'I1');", "log('init', 'I2');")],
    'p06_async_return': [('main', "return 'G1';", "return 'G2';")],
    'p07_async_loop': [('main', 'i < 3; i++) {\n      await', 'i < 5; i++) {\n      await')],
    'p08_async_star': [('main', "yield 'T$i';", "yield 'U$i';")],
    'p09_route_page_build': [('main', "log('detail', 'D1');", "log('detail', 'D2');"),
                             ('main', "Text('D1'", "Text('D2'")],
    'p10_route_table': [('main', "log('route', 'R1 ${settings.name}');", "log('route', 'R2 ${settings.name}');")],
    'p11_new_widget_class': [('main', '            const Label(),\n', '            const Label(),\n            const Badge2(),\n'),
                             ('main', '\nclass DetailPage', NEW_BADGE + '\nclass DetailPage')],
    'p12_new_route_page': [('main', 'builder: (_) => const DetailPage(),', 'builder: (_) => const ExtraPage(),'),
                           ('main', '\nclass DetailPage', EXTRA_PAGE + '\nclass DetailPage')],
    'p13_dep_same_api': [('main', "DateFormat('yyyy-MM-dd')", "DateFormat('dd MMM yyyy')")],
    'p14_dep_new_api': [('main', "=> DateFormat('yyyy-MM-dd').format(t);",
                         "=> '${DateFormat('yyyy-MM-dd').format(t)} ${NumberFormat.compact().format(1234567)}';")],
    'p15_dep_body': [('tally', "'K1 $n ", "'K2 $n ")],
    'p16_sdk_list_add': [('main', "    log('count', _count);\n",
                          "    log('count', _count);\n    _events.add('e$_count');\n    log('events-list', _events.join(','));\n")],
    'p17_sdk_chain': [('main', "log('done', 'START-DONE');",
                       "log('words', 'a b c'.split(' ').where((w) => w != 'b').map((w) => w.toUpperCase()).toList());\n    log('done', 'START-DONE');")],
    'p18_polymorphic': [('main', "=> 'circle1';", "=> 'circle2';")],
    'p19_getter': [('main', "get mood => 'M1';", "get mood => 'M2';")],
    'p20_const': [('main', "const kTitle = 'KT1';", "const kTitle = 'KT2';")],
    'p21_enum_switch': [('main', "return 'hi1';", "return 'hi2';")],
    'p22_extension': [('main', "=> '*' * this;", "=> '#' * this;")],
    'p23_closure_in_build': [('main', "log('future-builder', 'FB1 ${snap.data}');\n                return Text('FB1 ${snap.data}');",
                              "log('future-builder', 'FB2 ${snap.data}');\n                return Text('FB2 ${snap.data}');")],
    'p24_pattern_switch': [('main', "=> 'ok $value',", "=> 'OK $value',")],
    'p25_new_field': [('main', "  int _count = 0;\n", "  int _count = 0;\n  int _extra = 5;\n"),
                      ('main', "log('home-build', 'H1 $_count');", "log('home-build', 'H1 $_count $_extra');")],
    'p26_static_method': [('main', "static String tag() => 'S1';", "static String tag() => 'S2';")],
    'p27_generic': [('main', "'F1'));", "'F2'));")],
    'p28_new_top_level_fn': [('main', "log('done', 'START-DONE');", "log('helper', helper2());\n    log('done', 'START-DONE');"),
                             ('main', '\nvoid main()', "\nString helper2() => 'HP2';\n\nvoid main()")],
    # --- (history: added for cell 2fc41d3f) a patch may ADD a private top-level function (#193) and a private
    # instance method of an existing class (#194).
    'h1_new_private_top_level_fn': [
        ('main', "    log('count', _count);\n  }\n\n  @override\n  Widget build",
         "    log('count', _count);\n    log('h1', _greet(_count));\n  }\n\n  @override\n  Widget build"),
        ('main', '\nvoid main()', "\nString _greet(int n) => 'N$n';\n\nvoid main()")],
    'm1_new_private_method': [
        ('main', "    log('count', _count);\n  }\n\n  @override\n  Widget build",
         "    log('count', _count);\n    log('m1', _label());\n  }\n\n  String _label() => 'LBL$_count';\n\n  @override\n  Widget build")],
    'm2_new_private_method_calls_and_writes': [
        ('main', "    log('events', _events.length);\n",
         "    _bump();\n    log('events', _events.length);\n"),
        ('main', "  void _increment() {",
         "  void _bump() {\n    _increment();\n    _count += 100;\n    log('bump', _count);\n  }\n\n  void _increment() {")],
    'r1_new_public_method_tojson': [
        ('main', "import 'dart:async';\n", "import 'dart:async';\nimport 'dart:convert';\n"),
        ('main', "    log('events', _events.length);\n",
         "    log('json', jsonEncode(this));\n    log('events', _events.length);\n"),
        ('main', "  void _increment() {",
         "  Map<String, Object?> toJson() => {'count': _count};\n\n  void _increment() {")],
    'r2_new_private_method_name_collision': [
        ('main', "    log('label', 'L1');\n", "    log('label', 'L1 ${_increment()}');\n"),
        ('main', "    return const Text('L1');\n  }\n}\n",
         "    return const Text('L1');\n  }\n\n  String _increment() => 'dup';\n}\n")],
    # --- what analysis version 29 added.
    'n1_new_stateful_widget': [
        ('main', '            const Label(),\n', '            const Label(),\n            const Tapper(start: 3),\n'),
        ('main', '\nclass DetailPage', TAPPER + '\nclass DetailPage')],
    'n2_map_literal': [('main', "log('contains', mood.contains('M'));",
                        "log('contains', mood.contains('M'));\n    log('map', {'count': _count, 'events': _events.length});")],
    # The release's `contains` calls all leave the start position out.
    'n3_sdk_other_args': [('main', "log('contains', mood.contains('M'));", "log('contains', mood.contains('M', 1));")],
    'n4_method_as_callback': [('main', "log('contains', mood.contains('M'));",
                               "log('contains', mood.contains('M'));\n    await Future<void>.delayed(Duration.zero, _increment);\n"
                               "    log('torn', '$_count ${_increment == _increment}');")],
    'n5_new_painter': [('main', "foregroundPainter: const Dot('P1'),", 'foregroundPainter: const _Ring(2.5),'),
                       ('main', '\nclass Dot', RING + '\nclass Dot')],
    'n6_new_class_enum_variable': [
        ('main', "log('contains', mood.contains('M'));",
         "log('contains', mood.contains('M'));\n    _notes\n      ..add(const _Note('quiet', _Tone.calm))\n"
         "      ..add(const _Note('shout', _Tone.loud));\n    log('notes', _notes.join(','));"),
        # A second function of the patch sees the same list.
        ('main', "    log('detail', 'D1');", "    log('detail', 'D1 ${_notes.length}');"),
        ('main', '\nclass DetailPage', PLAIN + '\nclass DetailPage')],
    # The release gives each lifecycle method a place for a patch's own.
    'n7_new_lifecycle_override': [
        ('main', "  Future<void> _start() async {",
         "  @override\n  void didChangeDependencies() {\n    super.didChangeDependencies();\n"
         "    log('deps', 'DC1 $mounted');\n  }\n\n  Future<void> _start() async {")],
    'n8_starting_value': [('main', 'startedAs = describeResult(const Ok(1));', "startedAs = '${describeResult(const Err())}!';")],
    'n9_new_public_method': [
        ('main', "log('contains', mood.contains('M'));",
         "log('contains', mood.contains('M'));\n    final say = shout;\n    log('shout', '${shout('a')} ${say('b')} ${say == shout}');"),
        ('main', "  void _increment() {", "  String shout(String s) => '$s$_count!';\n\n  void _increment() {")],
    'n10_deleted': [
        ('main', "  String get mood => 'M1';\n\n", ''),
        ('main', "log('mood', mood);", "log('mood', 'gone');"),
        ('main', "log('contains', mood.contains('M'));", "log('contains', 'gone');"),
        ('main', "class Square extends Shape {\n  @override\n  String describe() => 'square1';\n}\n\n", ''),
        ('main', "<Shape>[Circle(), Square()]", "<Shape>[Circle()]")],
    'n11_new_object_const': [
        ('main', "const Text('D1', style: TextStyle(fontSize: 48))", "const Text('D1', style: TextStyle(fontSize: 64))"),
        ('main', "log('detail', 'D1');", "log('detail', 'D1 ${const TextStyle(fontSize: 64).fontSize}');")],
    # Widgets of Flutter's own the app never names: in reach only of a release
    # built with `keep_flutter_widgets: true`.
    'w1_other_widgets': [
        ('main', "    log('label', 'L1');\n    return const Text('L1');",
         "    log('label', 'W1');\n    return const Stack(\n      alignment: Alignment.topRight,\n"
         "      clipBehavior: Clip.none,\n      children: [\n        Padding(padding: EdgeInsets.all(8), child: Text('W1')),\n"
         "        Opacity(opacity: 0.5, child: Text('half')),\n      ],\n    );")],
    'w2_other_widgets_built': [
        ('main', "    log('label', 'L1');\n    return const Text('L1');",
         "    log('label', 'W2');\n    final pad = DateTime.now().year > 2000 ? 4.0 : 2.0;\n    return Stack(\n      clipBehavior: Clip.none,\n"
         "      children: [\n        for (var i = 0; i < 2; i++)\n          Padding(\n            padding: EdgeInsets.only(left: pad * i),\n"
         "            child: DecoratedBox(\n              decoration: BoxDecoration(color: const Color(0xFFFFC107), borderRadius: BorderRadius.circular(pad)),\n"
         "              child: Text('W2 $i'),\n            ),\n          ),\n      ],\n    );")],
    'p29_const_only': [('main', "    log('label', 'L1');\n    return const Text('L1');", "    log('label', 'L1');\n    return const Text('L2');")],
    'p30_field_initializer': [('main', 'final List<String> _events = <String>[];', "final List<String> _events = <String>['seed'];")],
}

# Every edit expected to patch with carrying, the const fix and super support,
# applied together: one release, one install, one launch shows them all.
# Not p15: the CLI refuses a patch that edits a dependency.
COMBO = ['p01_stateless_build', 'p02_stateful_build', 'p04_method_body', 'p05_init_state',
         'p06_async_return', 'p08_async_star', 'p09_route_page_build', 'p10_route_table',
         'p13_dep_same_api', 'p17_sdk_chain', 'p18_polymorphic', 'p19_getter',
         'p21_enum_switch', 'p23_closure_in_build', 'p24_pattern_switch',
         'p26_static_method', 'p27_generic']
V['combo'] = [sub for name in COMBO for sub in V[name]]


def main():
    if sys.argv[1] == 'list':
        print('\n'.join(V))
        return
    base_main, base_tally, name, out_main, out_tally = sys.argv[1:6]
    text = {'main': open(base_main).read(), 'tally': open(base_tally).read()}
    # `a+b+c` applies several variants together, for bisecting a combination.
    edits = [sub for part in name.split('+') for sub in V[part]] if '+' in name else V.get(name, [])
    for f, old, new in edits if name != 'base' else []:
        n = text[f].count(old)
        if n != 1:
            sys.exit(f'{name}: {old!r} matched {n} times in {f}')
        text[f] = text[f].replace(old, new)
    open(out_main, 'w').write(text['main'])
    open(out_tally, 'w').write(text['tally'])


main()
