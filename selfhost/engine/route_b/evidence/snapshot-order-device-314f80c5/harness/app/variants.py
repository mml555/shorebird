"""variants.py <app dir> <variant>: rewrites lib/main.dart of the gallery app from lib/main.dart.orig.

C1 release; C2 patch 1 (a code change inside GalleryApp.build); C3 patch 2 (a new widget class, used from main).
Every variant logs shape:code=<tag> first, so a launch's log says which code ran.
"""
import os
import sys

app, v = sys.argv[1], sys.argv[2]
main = f'{app}/lib/main.dart'
orig = main + '.orig'
if not os.path.exists(orig):
    os.rename(main, orig)
s = open(orig).read()
start = 'void main() async {\n  GoogleFonts.config.allowRuntimeFetching = false;\n'
build = '  Widget build(BuildContext context) {\n    return ModelBinding('
assert s.count(start) == 1 and s.count(build) == 1
tag = {'C1': 'C1', 'C2': 'C2', 'C3': 'C3'}[v]
extra = ''
call = ''
if v == 'C2':
    s = s.replace(build, "  Widget build(BuildContext context) {\n    debugPrint('shape:p1=build-ran');\n    return ModelBinding(")
if v == 'C3':
    call = "  debugPrint('shape:badge=${const OrderBadge(label: 'new').describe()}');\n"
    extra = '''
class OrderBadge extends StatelessWidget {
  const OrderBadge({super.key, required this.label});

  final String label;

  String describe() => 'OrderBadge($label)';

  @override
  Widget build(BuildContext context) => Chip(label: Text(label));
}
'''
s = s.replace(start, start + f"  debugPrint('shape:code={tag}');\n" + call) + extra
open(main, 'w').write(s)
print('wrote', v)
