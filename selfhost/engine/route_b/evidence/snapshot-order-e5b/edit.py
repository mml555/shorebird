"""Edits one app's lib/ for one variant of e5b. Usage: edit.py <app_dir> <app_name> <variant>

Variants: e0 no change; e1 a function body; e2 a new function, called; e3 a new widget class, used;
e4 an unused declaration atop a large library; m1 three files changed, plus main; r1 a renamed class and
method; s1 a UI string. d1 and d2 (dependency bumps) change package_config.json, not lib, so they edit nothing here.
"""
import pathlib
import re
import sys

APPS = {
    "new_gallery": dict(
        pkg="gallery",
        top="lib/pages/home.dart",
        mf=["lib/pages/home.dart", "lib/pages/settings.dart", "lib/pages/about.dart"],
        rename=("CategoryListItem", "CategoryTile"),
        method=("lib/pages/settings.dart", "_closeSettingId", "_onSettingClosed"),
        string=("lib/gallery_localizations_en.dart",
                "String get settingsTitle => 'Settings';", "String get settingsTitle => 'Settings (e5b)';"),
    ),
    "flutter_gallery": dict(
        pkg="flutter_gallery",
        top="lib/gallery/home.dart",
        mf=["lib/gallery/home.dart", "lib/gallery/options.dart", "lib/gallery/about.dart"],
        rename=("GalleryHome", "GalleryLanding"),
        method=("lib/gallery/home.dart", "_launchDemo", "_openDemo"),
        string=("lib/gallery/home.dart",
                "const Text('Flutter gallery')", "const Text('Flutter gallery e5b')"),
    ),
}

root, app, v = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
cfg = APPS[app]
main = root / "lib" / "main.dart"
NG_ANCHOR = "  Widget build(BuildContext context) {\n    return ModelBinding("
FG_ANCHOR = "void main() => runApp(const GalleryApp());"


def inject(text, stmt):
    """Put a statement at the start of the app's entry (new_gallery: a build method; flutter_gallery: main)."""
    if app == "new_gallery":
        assert text.count(NG_ANCHOR) == 1
        return text.replace(NG_ANCHOR, "  Widget build(BuildContext context) {\n    " + stmt + "\n    return ModelBinding(")
    assert text.count(FG_ANCHOR) == 1
    return text.replace(FG_ANCHOR, "void main() {\n  " + stmt + "\n  runApp(const GalleryApp());\n}")


s = main.read_text()
if v in ("e0", "d1", "d2"):
    pass
elif v == "e1":
    s = inject(s, "debugPrint('e5b edit');")
elif v == "e2":
    s = inject(s, "debugPrint('${e5Extra(3)}');") + "\nint e5Extra(int x) => x * 31 + 7;\n"
elif v == "e3":
    s = inject(s, "debugPrint(const E5Badge(label: 'new').toStringShort());") + \
        "\nclass E5Badge extends StatelessWidget {\n  const E5Badge({super.key, required this.label});\n  final String label;\n" \
        "  @override\n  Widget build(BuildContext context) => Chip(label: Text(label));\n}\n"
elif v == "e4":
    h = root / cfg["top"]
    t = h.read_text()
    i = t.index("\nconst ") if "\nconst " in t else t.index("\nclass ")
    h.write_text(t[:i] + "\nconst int e5Unused = 1;" + t[i:])
elif v == "m1":
    imports, calls = "", []
    for n, rel in enumerate(cfg["mf"], 1):
        f = root / rel
        t = f.read_text()
        i = t.index("\nclass ")
        f.write_text(t[:i] + "\nint e5Mf%d(int x) => x * %d + %d;\n" % (n, 31 + n, n) + t[i:])
        imports += "import 'package:%s/%s' as e5m%d;\n" % (cfg["pkg"], rel[len("lib/"):], n)
        calls.append("${e5m%d.e5Mf%d(%d)}" % (n, n, n))
    s = imports + inject(s, "debugPrint('" + "".join(calls) + "');")
elif v == "r1":
    old, new = cfg["rename"]
    for f in (root / "lib").rglob("*.dart"):
        t = f.read_text()
        t2 = re.sub(r"\b%s\b" % old, new, t)
        if t2 != t:
            f.write_text(t2)
    rel, mo, mn = cfg["method"]
    f = root / rel
    t = f.read_text()
    assert re.search(r"\b%s\b" % mo, t)
    f.write_text(re.sub(r"\b%s\b" % mo, mn, t))
    s = main.read_text()
elif v == "s1":
    rel, old, new = cfg["string"]
    f = root / rel
    t = f.read_text()
    assert t.count(old) >= 1, old
    f.write_text(t.replace(old, new, 1))
    s = main.read_text()
else:
    raise SystemExit("unknown variant " + v)
main.write_text(s)
