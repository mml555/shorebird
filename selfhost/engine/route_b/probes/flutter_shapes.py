#!/usr/bin/env python3
# cspell:words dartaotruntime prepass untabled Ddart
"""flutter_shapes.py -- which edits of the phone test app does the CLI accept?

`edit_shapes.py` runs its patches, over a program with a framework of its own.
This one has the real Flutter framework and runs nothing: `dart:ui` exists only
on a device. It builds the release kernels of `device_run/shapes` as the CLI
does for an iPhone, then takes every edit in `variants.py` through the analyzer
and the CLI's own lowering, down to the compiled module. A refusal shows here in
seconds instead of after a mint and an install.

usage: flutter_shapes.py --cell <cell.zip> --app <app dir> [--only <regex>] [--keep <dir>] [--keep-widgets]

  --cell  a Route B compiler cell (edit_shapes.py leaves one with swapped tools
          in its work dir)
  --app   a Flutter app named `untab` with intl and the local package `tally`,
          as device_run/bin/release.sh makes it, after `pub get`; its lib/main.dart
          and packages/tally are overwritten
"""
import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
RB = HERE.parent
REPO = RB.parents[2]
SHAPES = RB / 'device_run/shapes'
LIB = REPO / 'packages/shorebird_cli/lib/src'


def cli_list(name):
    """A list of strings the CLI declares: what the product passes, not a copy."""
    text = (LIB / 'route_b_release_kernels.dart').read_text()
    block = re.search(rf'const {name} = (?:<String>)?\[(.*?)\n\];', text, re.S).group(1)
    return ','.join(re.findall(r"^  '([^']+)',", block, re.M))
# Edits a patch cannot carry, each for a reason ROUTE_B.md gives.
REFUSED = {
    'p30_field_initializer', 'r1_new_public_method_tojson',
    'p14_dep_new_api', 'p15_dep_body',
}

# Ones only a release with `keep_flutter_widgets: true` carries.
WIDGETS = {'w1_other_widgets', 'w2_other_widgets_built'}


def sh(cmd, ok=True, **kw):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, **kw)
    if ok and r.returncode:
        sys.exit(f"ERROR: {' '.join(map(str, cmd))[:600]}\n{r.stdout[-3000:]}{r.stderr[-3000:]}")
    return r


class Toolchain:
    """The release and patch steps of an iOS build, on one app's sources."""

    def __init__(self, a, package):
        home = pathlib.Path.home()
        src = pathlib.Path(os.environ.get('SRC', home / 'shorebird-engine/flutter-350/engine/src'))
        self.out = pathlib.Path(os.environ.get('OUT', src / 'out/host_release_arm64_ddm'))
        self.ios = pathlib.Path(os.environ.get('IOS_OUT', src / 'out/ios_release'))
        self.dart = self.out / 'dart-sdk/bin/dart'
        self.aot = self.out / 'dart-sdk/bin/dartaotruntime'
        self.plat = self.ios / 'flutter_patched_sdk/platform_strong.dill'
        self.kpk = f"--packages={src / 'flutter/third_party/dart'}/.dart_tool/package_config.json"
        self.cli_dart = os.environ.get('CLI_DART', str(self.dart))
        self.cli_pkgs = os.environ.get('CLI_PKGS', str(REPO / '.dart_tool/package_config.json'))
        self.gen_snapshot = a.gen_snapshot or self.ios / 'artifacts_arm64/gen_snapshot_arm64'
        self.package = package
        self.app = pathlib.Path(a.app).resolve()
        self.cell = pathlib.Path(a.cell).resolve()
        self.work = pathlib.Path(a.keep or tempfile.mkdtemp(prefix='flutter_shapes_')).resolve()
        if a.keep:
            shutil.rmtree(self.work, ignore_errors=True)
            self.work.mkdir(parents=True)
        with zipfile.ZipFile(self.cell) as z:
            self.engine = re.search(r'engine[^:\n]*:\s*([0-9a-f]{40})', z.read('PROVENANCE.txt').decode()).group(1)
        sh(['unzip', '-q', '-o', self.cell, '-d', self.work / 'cell'])

    def kernel(self, o, *extra, ok=True):
        return sh([self.aot, self.work / 'cell/route_b_gen_kernel.aot', '--platform', self.plat, '--target', 'flutter',
                   '--packages', self.app / '.dart_tool/package_config.json', '-Ddart.vm.product=true', '-Ddart.vm.profile=false',
                   *extra, '-o', o, f'package:{self.package}/main.dart'], ok=ok, cwd=self.app)

    def release(self, w, widgets=False):
        """Builds the release of the app as it is now into [w]."""
        w.mkdir(parents=True, exist_ok=True)
        self.kernel(w / 'prepass.dill', '--aot')
        self.kernel(w / 'import.dill', '--no-aot', '--no-link-platform')
        sh([self.aot, self.work / 'cell/route_b_analyze.aot', '--census', '--dill', w / 'prepass.dill',
            '--include', f'package:{self.package}/', '--out', w / 'census.jsonl'])
        grants = sorted({c['key'] for line in (w / 'census.jsonl').read_text().splitlines()
                         for c in json.loads(line).get('privateConstructions') or []})
        extendable = re.findall(r"^  '([^']+)',", (LIB / 'route_b_extendable.dart').read_text(), re.M)
        sh([self.dart, self.kpk, RB / 'gen_dynamic_interface.dart', '--dill', w / 'prepass.dill', '--private-dill', w / 'import.dill',
            '--platform', self.plat, '--include', f'package:{self.package}/', '--policy', 'p2', '--manifest', w / 'manifest.json',
            '--out', w / 'di.yaml', '--sdk-members', cli_list('routeBRetainedSdkMembers'),
            '--sdk-callable-if-used', cli_list('routeBSdkCallableIfUsed'),
            *(x for g in grants for x in ('--grant-constructor', g)),
            *(x for e in extendable for x in ('--extendable-if-used', e)),
            *(['--keep-used-widgets'] if widgets else [])])
        self.kernel(w / 'base.dill', '--aot', '--dynamic-interface', w / 'di.yaml')
        # The release's check of its two kernels (`agreesWith`): where it fails,
        # every patch of the release is refused.
        sh([self.aot, self.work / 'cell/route_b_analyze.aot', '--base-dill', w / 'import.dill', '--patched-dill', w / 'base.dill',
            '--out', w / 'agree.json'])
        apart = [k for k in json.loads((w / 'agree.json').read_text())['added'] if 'get:' not in k and 'set:' not in k]
        if apart:
            raise RuntimeError(f'the release would refuse every patch; its kernels differ in {apart}')
        sh([self.gen_snapshot, '--deterministic', '--patchable_static_calls', '--route_b_untabled_overrides',
            f"--write_v8_snapshot_profile_to={w / 'profile.json'}", '--snapshot_kind=app-aot-assembly',
            f"--assembly={w / 'app.S'}", w / 'base.dill'])
        (w / 'app.S').unlink()

    def patch(self, w, d):
        """Tries the app as it is now as a patch of the release in [w]."""
        d.mkdir()
        r = self.kernel(d / 'patched.dill', '--aot', '--dynamic-interface', w / 'di.yaml', ok=False)
        if r.returncode:
            return 'HARNESS', (r.stdout + r.stderr).strip()[-300:]
        self.kernel(d / 'verify.dill', '--no-aot', '--no-link-platform')
        self.kernel(d / 'full.dill', '--no-aot')
        r = sh([self.cli_dart, f'--packages={self.cli_pkgs}', HERE / 'cli_lower.dart', self.cell, w / 'base.dill',
                d / 'patched.dill', w / 'import.dill', 'deadbeefcafe', d / 'cli', self.app, self.plat, self.engine,
                w / 'manifest.json', d / 'verify.dill', w / 'di.yaml', w / 'profile.json', d / 'full.dill',
                f'package:{self.package}/'], ok=False, cwd=self.app)
        (d / 'cli.log').write_text(r.stdout + r.stderr)
        for big in ('patched', 'verify', 'full'):
            (d / f'{big}.dill').unlink()
        if re.search(r'^OUT=', r.stdout, re.M):
            return 'CARRIED', ''
        m = re.search(r'^(REFUSED|REJECT)\s*:(.*)\Z', r.stdout, re.M | re.S)
        return 'REFUSED' if m else 'HARNESS', ' '.join((m.group(2) if m else 'NO VERDICT ' + (r.stdout + r.stderr)[-400:]).split())


def arguments(doc):
    ap = argparse.ArgumentParser(description=doc, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--gen-snapshot', help='the iOS AOT compiler (default: the one of the iOS build)')
    ap.add_argument('--cell', required=True)
    ap.add_argument('--app', required=True)
    ap.add_argument('--only', default='')
    ap.add_argument('--keep')
    return ap


def main():
    ap = arguments(__doc__)
    ap.add_argument('--keep-widgets', action='store_true', help='a release with `keep_flutter_widgets: true`')
    a = ap.parse_args()
    t = Toolchain(a, 'untab')
    refused = REFUSED if a.keep_widgets else REFUSED | WIDGETS

    def variant(name):
        sh([sys.executable, SHAPES / 'variants.py', SHAPES / 'main.dart', SHAPES / 'tally.dart', name,
            t.app / 'lib/main.dart', t.app / 'packages/tally/lib/tally.dart'])

    variant('base')
    t.release(t.work, widgets=a.keep_widgets)
    names = [n for n in sh([sys.executable, SHAPES / 'variants.py', 'list']).stdout.split() if re.search(a.only, n)]
    results = []
    for name in names:
        variant(name)
        verdict, why = t.patch(t.work, t.work / name)
        results.append((name, verdict, why))
        bad = verdict == 'HARNESS' or (verdict == 'REFUSED') != (name in refused)
        print(f"{'!' if bad else ' '} {verdict:8} {name:40} {why[:400]}", flush=True)
    variant('base')
    bad = [n for n, v, _ in results if v == 'HARNESS' or (v == 'REFUSED') != (n in refused)]
    print(' '.join(f'{v}={sum(r[1] == v for r in results)}' for v in ('CARRIED', 'REFUSED', 'HARNESS')), f'UNEXPECTED={len(bad)}')
    print(f'work dir: {t.work}')
    sys.exit(bool(bad))


if __name__ == '__main__':
    main()
