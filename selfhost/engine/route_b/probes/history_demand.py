#!/usr/bin/env python3
"""How much of an app's real history could have been shipped as patches.

Takes the newest commits of an app's git history that change Dart code under
`lib/`, builds each one's parent as the release and asks the tools for the
commit as a patch of it. Runs nothing on a device: it answers "carried" or
"refused, and why", which is what says which limit to lift next.

Every commit is built with the packages the app is on now, so one written for
others may not compile; it is reported as SKIPPED and not counted. Commits that
also change something other than Dart are counted: the Dart part is what is
asked about.

  python3 history_demand.py --cell <cell.zip> --app <checkout> --package wonders --count 40
"""

import pathlib
import re
import shutil
import subprocess
import sys

from flutter_shapes import Toolchain, arguments


def main():
    ap = arguments(__doc__)
    ap.add_argument('--package', required=True)
    ap.add_argument('--count', type=int, default=40)
    ap.add_argument('--skip', type=int, default=0)
    ap.add_argument('--keep-widgets', action='store_true',
                    help='releases built with keep_flutter_widgets: true')
    a = ap.parse_args()
    t = Toolchain(a, a.package)
    lib = t.app / 'lib'

    def git(*args):
        return subprocess.run(['git', '-C', str(t.app), *args], check=True, capture_output=True, text=True).stdout

    def sources(commit):
        shutil.rmtree(lib)
        tar = subprocess.run(['git', '-C', str(t.app), 'archive', commit, 'lib'], check=True, capture_output=True).stdout
        subprocess.run(['tar', '-x', '-C', str(t.app)], input=tar, check=True)

    commits = git('log', '--no-merges', '--format=%H %s', '--', 'lib/*.dart').splitlines()[a.skip:]
    keep = t.work / 'lib.keep'
    shutil.copytree(lib, keep)
    tally = {}
    try:
        done = 0
        for line in commits:
            if done == a.count:
                break
            commit, subject = line.split(' ', 1)
            w = t.work / commit[:9]
            try:
                sources(f'{commit}^')
                t.release(w, widgets=a.keep_widgets)
                sources(commit)
                verdict, why = t.patch(w, w / 'patch')
            except (RuntimeError, SystemExit, subprocess.CalledProcessError) as e:
                verdict, why = 'SKIPPED', str(e)[-200:]
            if verdict == 'HARNESS' and 'Error:' in why:
                verdict = 'SKIPPED'
            for big in w.rglob('*.dill'):
                big.unlink()
            (w / 'profile.json').unlink(missing_ok=True)
            done += verdict != 'SKIPPED'
            tally[verdict] = tally.get(verdict, 0) + 1
            print(f'{verdict:8} {commit[:9]} {subject[:60]:60} {why[:600]}', flush=True)
    finally:
        shutil.rmtree(lib)
        shutil.copytree(keep, lib)
    print(' '.join(f'{k}={v}' for k, v in sorted(tally.items())))


if __name__ == '__main__':
    main()
