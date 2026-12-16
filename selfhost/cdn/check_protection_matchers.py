#!/usr/bin/env python3
# cspell:words reqs
"""Assert what the Caddy protection matchers actually COVER.

`caddy validate` checks that a regex parses. It says nothing about whether the
regex still matches the paths it is supposed to protect, and an alternation edit
can silently drop a suffix while remaining syntactically perfect:

    d4c0dbc2…|cd848320…/(ios|ios-profile)/artifacts\\.zip

parses, and protects neither H3's ios artifacts nor anything else useful,
because the first alternative is a bare hash under an end-anchored expression.
That regression shipped once. This is the mechanical check that catches it.

Reads the matchers out of the Caddyfile and evaluates a table of concrete paths,
so the assertion is about coverage rather than about syntax.
"""
import re
import sys
from pathlib import Path

CADDYFILE = Path(__file__).with_name('Caddyfile')
POLICY = Path(__file__).with_name('artifact_policy.conf')

# Every cell whose engine artifacts must never fall through to another source.
PROTECTED_CELLS = [
    'a5a8be5854c529268378ce16762a16d6e31763e9',
    '64ff9f592ae319eea04db6092b71319d4778b873',
    'd4c0dbc2905286eb4537d5f9a7802693096ca1fd',   # H3
    'cd848320d605ff8af5060cabf9a8d1b35853f752',   # v13 successor
    'f85251f344600ae08196925a174e9cff8f0ff18e',   # macos-ios-android
    '255fd85017b5407260e91fc70d960ec13f1b69a8',   # iOS + Android + Linux/Mac hosts
    '7806e0fb68242dbef74e224bdaa81bd62b0d988e',   # Flutter 3.47, same cells as 255fd850
    '2c4b071817c52c27142b35ff789749951e5b4d22',   # Flutter 3.47, iOS release with Route B
    '82fc78a817ce8290b108cea4dec1ee58317e9a9c',   # minted cell over 2c4b0718's bytes (Flutter 3.47, Route B iOS)
    'd0714887dd95d2990e0185fe1893523f3d600cc5',   # Flutter 3.47, Dart b4671ab7, iOS release with Route B
    '5f6efd9826ae8fadc6ff66150cbcac8c7201140f',   # minted cell over d0714887's bytes (Flutter 3.47, Route B iOS)
    'aab9fd07857142c232e4b5a41e41814b8dbf640f',   # minted cell over d0714887's bytes, analyzer v15 (Flutter 3.47, Route B iOS)
    '2fc41d3fbd9966958ba3ccf2be9761e064e92bcc',   # minted cell over d0714887's bytes, analyzer v17 (Flutter 3.47, Route B iOS)
    'a6a48cf673a291f607323e89b41839c4b8b74e5d',   # minted cell over d0714887's bytes, analyzer v21 + enclosingScope (Flutter 3.47, Route B iOS)
    '54117a2fe0510a8cb070faf3f5191542179fb4ce',   # minted cell over d0714887's bytes, analyzer v23 (for-in receiver class on the lowered loop, #256) (Flutter 3.47, Route B iOS)
    'e737ede3bcf9b18c495498ada78a841e38b4a388',   # engine e737ede3 (Flutter 3.50: Dart 0cd04a77, built on Shorebird flutter_release/3.50.0)
    'a377ecb7ae1c26172d6e9d517c42321726eec427',   # minted cell over e737ede3's bytes (Flutter 3.50, Route B iOS)
    '09c6f4225d3ddf276fe4f3473beca79e038360b6',   # engine 09c6f422 (e737ede3 with the updater from mirror #14, 64a458f0)
    'f2458551039ceb1a48a2ffb4a41dff35950fec5b',   # minted cell over 09c6f422's bytes (Flutter 3.50, Route B iOS)
    '9995f9571ec94b60eca64ec7eaae5fa190285b4d',   # cell f2458551 re-minted with analyzer v24 (#277) by mint_cell_v2.sh (Flutter 3.50, Route B iOS)
    'c9a5421ce57c8f9091462400fbc606ea0f7364ac',   # Flutter 3.50 engine (withdrawn: stale Dart SDK label; served, never overwrite)
    '04e5ef97bb563da87cf32dc1380bc632a14d7bd3',   # Flutter 3.50: minted cell over engine c9a5421c (withdrawn)
    '64abe347da9ba3901b8c235aaf1f97dcda7f28eb',   # engine 64abe347 (Flutter 3.50, Dart 39c02d7f, built on Shorebird flutter_release/3.50.0)
    '97f91aff85e1db8b724afb51ff0e91466b78764c',   # minted cell over 64abe347's bytes (Flutter 3.50, Route B iOS)
    '88a7bf8cdb2ad206eb91a2275d77a4304c23f98d',   # engine 88a7bf8c (Flutter 3.50, Dart a42323e3, built on Shorebird flutter_release/3.50.0)
    '83198f598d638fb2b5848f64bb377f504185a3da',   # minted cell over 88a7bf8c's bytes (Flutter 3.50, Route B iOS)
    '93adf4fb25a26fe25e07bf953af33c0a48c435f2',   # engine 93adf4fb (Flutter 3.50, Dart e3f6fa90, built on Shorebird flutter_release/3.50.0)
    'c920825972cdc7e096fa114bbb616b306914c4c7',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    'e987fc45b94a695ca7033d2957064b5bb0ecb11a',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    '7db2878ee2154266bbf2c9635491c89109c1072e',   # engine 7db2878e (Flutter 3.50.1, Dart f4d110d2, built on Shorebird flutter_release/3.50.1)
    'e6e7c33421330e22480048899a7bb83d2bf7305f',   # minted cell over 7db2878e's bytes (Flutter 3.50.1, Route B iOS)
    'bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285',   # engine bbe9ed8e (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '70f295fa4a87e61d40876bceb5a69e8bf96c1bd0',   # minted cell over bbe9ed8e's bytes (Flutter 3.50.1, Route B iOS)
    '8aaf1a53f15eabf8736e02f895f55122b57a472d',   # engine 8aaf1a53 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '314f80c580a9029cbe0c558eaad58602eca926c1',   # minted cell over 8aaf1a53's bytes (Flutter 3.50.1, Route B iOS)
    'bd6f12820bba9bee0398a3928f4273c006e1a88f',   # engine bd6f1282 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe',   # minted cell over bd6f1282's bytes (Flutter 3.50.1, Route B iOS)
    'c15dd1de258307af4f5c6523bf9f0b11ea33cc32',   # engine c15dd1de (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a',   # minted cell over c15dd1de's bytes (Flutter 3.50.2, Route B iOS)
    '6940024c4aecd33c3818ba7c1880d23ad62f92de',   # engine 6940024c (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '213c9dfe0c66a2a78f845686ac85998ec7c9d903',   # minted cell over 6940024c's bytes (Flutter 3.50.2, Route B iOS)
    'ba2cd5ea102580a25144f170e216d4b83d2966d2',   # engine ba2cd5ea (Flutter 3.50.3, Dart c98d121f, built on Shorebird flutter_release/3.50.3)
    'ce959aa4a15befaa042051b4ad849cb790004ced',   # minted cell over ba2cd5ea's bytes (Flutter 3.50.3, Route B iOS)
    'b3bb1e29883b1207e9f7bb619711e988092177e2',   # engine b3bb1e29 (Flutter 3.50.3, Dart 2167182d, built on Shorebird flutter_release/3.50.3)
    'f14e16e432f8c69d3784bafdf0df4fc682e21a8a',   # minted cell over b3bb1e29's bytes (Flutter 3.50.3, Route B iOS)
]
# Hashes that publish OUR linux-x64 host toolchain, so linux-x64/font-subset.zip
# (it carries our const_finder) is owned for them and for no other hash.
LINUX_FONT_CELLS = [
    '760e3fabffbf31b4e86919a0ef47d6ce5f182991',
    '255fd85017b5407260e91fc70d960ec13f1b69a8',
    '3a565f273d871d1ef004faf1a87bf45637df8ad0',
    '7806e0fb68242dbef74e224bdaa81bd62b0d988e',
    '2c4b071817c52c27142b35ff789749951e5b4d22',
    '82fc78a817ce8290b108cea4dec1ee58317e9a9c',   # minted cell over 2c4b0718's bytes (Flutter 3.47, Route B iOS)
    'd0714887dd95d2990e0185fe1893523f3d600cc5',   # Flutter 3.47, Dart b4671ab7, iOS release with Route B
    '5f6efd9826ae8fadc6ff66150cbcac8c7201140f',   # minted cell over d0714887's bytes (Flutter 3.47, Route B iOS)
    'aab9fd07857142c232e4b5a41e41814b8dbf640f',   # minted cell over d0714887's bytes, analyzer v15 (Flutter 3.47, Route B iOS)
    '2fc41d3fbd9966958ba3ccf2be9761e064e92bcc',   # minted cell over d0714887's bytes, analyzer v17 (Flutter 3.47, Route B iOS)
    'a6a48cf673a291f607323e89b41839c4b8b74e5d',   # minted cell over d0714887's bytes, analyzer v21 + enclosingScope (Flutter 3.47, Route B iOS)
    '54117a2fe0510a8cb070faf3f5191542179fb4ce',   # minted cell over d0714887's bytes, analyzer v23 (for-in receiver class on the lowered loop, #256) (Flutter 3.47, Route B iOS)
    'e737ede3bcf9b18c495498ada78a841e38b4a388',   # engine e737ede3 (Flutter 3.50: Dart 0cd04a77, built on Shorebird flutter_release/3.50.0)
    'a377ecb7ae1c26172d6e9d517c42321726eec427',   # minted cell over e737ede3's bytes (Flutter 3.50, Route B iOS)
    '09c6f4225d3ddf276fe4f3473beca79e038360b6',   # engine 09c6f422 (e737ede3 with the updater from mirror #14, 64a458f0)
    'f2458551039ceb1a48a2ffb4a41dff35950fec5b',   # minted cell over 09c6f422's bytes (Flutter 3.50, Route B iOS)
    '9995f9571ec94b60eca64ec7eaae5fa190285b4d',   # cell f2458551 re-minted with analyzer v24 (#277) by mint_cell_v2.sh (Flutter 3.50, Route B iOS)
    'c9a5421ce57c8f9091462400fbc606ea0f7364ac',   # Flutter 3.50 engine (withdrawn: stale Dart SDK label; served, never overwrite)
    '04e5ef97bb563da87cf32dc1380bc632a14d7bd3',   # Flutter 3.50: minted cell over engine c9a5421c (withdrawn)
    '64abe347da9ba3901b8c235aaf1f97dcda7f28eb',   # engine 64abe347 (Flutter 3.50, Dart 39c02d7f, built on Shorebird flutter_release/3.50.0)
    '97f91aff85e1db8b724afb51ff0e91466b78764c',   # minted cell over 64abe347's bytes (Flutter 3.50, Route B iOS)
    '88a7bf8cdb2ad206eb91a2275d77a4304c23f98d',   # engine 88a7bf8c (Flutter 3.50, Dart a42323e3, built on Shorebird flutter_release/3.50.0)
    '83198f598d638fb2b5848f64bb377f504185a3da',   # minted cell over 88a7bf8c's bytes (Flutter 3.50, Route B iOS)
    '93adf4fb25a26fe25e07bf953af33c0a48c435f2',   # engine 93adf4fb (Flutter 3.50, Dart e3f6fa90, built on Shorebird flutter_release/3.50.0)
    'c920825972cdc7e096fa114bbb616b306914c4c7',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    'e987fc45b94a695ca7033d2957064b5bb0ecb11a',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    '7db2878ee2154266bbf2c9635491c89109c1072e',   # engine 7db2878e (Flutter 3.50.1, Dart f4d110d2, built on Shorebird flutter_release/3.50.1)
    'e6e7c33421330e22480048899a7bb83d2bf7305f',   # minted cell over 7db2878e's bytes (Flutter 3.50.1, Route B iOS)
    'bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285',   # engine bbe9ed8e (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '70f295fa4a87e61d40876bceb5a69e8bf96c1bd0',   # minted cell over bbe9ed8e's bytes (Flutter 3.50.1, Route B iOS)
    '8aaf1a53f15eabf8736e02f895f55122b57a472d',   # engine 8aaf1a53 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '314f80c580a9029cbe0c558eaad58602eca926c1',   # minted cell over 8aaf1a53's bytes (Flutter 3.50.1, Route B iOS)
    'bd6f12820bba9bee0398a3928f4273c006e1a88f',   # engine bd6f1282 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe',   # minted cell over bd6f1282's bytes (Flutter 3.50.1, Route B iOS)
    'c15dd1de258307af4f5c6523bf9f0b11ea33cc32',   # engine c15dd1de (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a',   # minted cell over c15dd1de's bytes (Flutter 3.50.2, Route B iOS)
    '6940024c4aecd33c3818ba7c1880d23ad62f92de',   # engine 6940024c (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '213c9dfe0c66a2a78f845686ac85998ec7c9d903',   # minted cell over 6940024c's bytes (Flutter 3.50.2, Route B iOS)
    'ba2cd5ea102580a25144f170e216d4b83d2966d2',   # engine ba2cd5ea (Flutter 3.50.3, Dart c98d121f, built on Shorebird flutter_release/3.50.3)
    'ce959aa4a15befaa042051b4ad849cb790004ced',   # minted cell over ba2cd5ea's bytes (Flutter 3.50.3, Route B iOS)
    'b3bb1e29883b1207e9f7bb619711e988092177e2',   # engine b3bb1e29 (Flutter 3.50.3, Dart 2167182d, built on Shorebird flutter_release/3.50.3)
    'f14e16e432f8c69d3784bafdf0df4fc682e21a8a',   # minted cell over b3bb1e29's bytes (Flutter 3.50.3, Route B iOS)
]
# Hashes that publish OUR darwin-x64 host toolchain.
DARWIN_X64_FONT_CELLS = [
    '255fd85017b5407260e91fc70d960ec13f1b69a8',
    '3a565f273d871d1ef004faf1a87bf45637df8ad0',
    '7806e0fb68242dbef74e224bdaa81bd62b0d988e',
    '2c4b071817c52c27142b35ff789749951e5b4d22',
    '82fc78a817ce8290b108cea4dec1ee58317e9a9c',   # minted cell over 2c4b0718's bytes (Flutter 3.47, Route B iOS)
    'd0714887dd95d2990e0185fe1893523f3d600cc5',   # Flutter 3.47, Dart b4671ab7, iOS release with Route B
    '5f6efd9826ae8fadc6ff66150cbcac8c7201140f',   # minted cell over d0714887's bytes (Flutter 3.47, Route B iOS)
    'aab9fd07857142c232e4b5a41e41814b8dbf640f',   # minted cell over d0714887's bytes, analyzer v15 (Flutter 3.47, Route B iOS)
    '2fc41d3fbd9966958ba3ccf2be9761e064e92bcc',   # minted cell over d0714887's bytes, analyzer v17 (Flutter 3.47, Route B iOS)
    'a6a48cf673a291f607323e89b41839c4b8b74e5d',   # minted cell over d0714887's bytes, analyzer v21 + enclosingScope (Flutter 3.47, Route B iOS)
    '54117a2fe0510a8cb070faf3f5191542179fb4ce',   # minted cell over d0714887's bytes, analyzer v23 (for-in receiver class on the lowered loop, #256) (Flutter 3.47, Route B iOS)
    'e737ede3bcf9b18c495498ada78a841e38b4a388',   # engine e737ede3 (Flutter 3.50: Dart 0cd04a77, built on Shorebird flutter_release/3.50.0)
    'a377ecb7ae1c26172d6e9d517c42321726eec427',   # minted cell over e737ede3's bytes (Flutter 3.50, Route B iOS)
    '09c6f4225d3ddf276fe4f3473beca79e038360b6',   # engine 09c6f422 (e737ede3 with the updater from mirror #14, 64a458f0)
    'f2458551039ceb1a48a2ffb4a41dff35950fec5b',   # minted cell over 09c6f422's bytes (Flutter 3.50, Route B iOS)
    '9995f9571ec94b60eca64ec7eaae5fa190285b4d',   # cell f2458551 re-minted with analyzer v24 (#277) by mint_cell_v2.sh (Flutter 3.50, Route B iOS)
    'c9a5421ce57c8f9091462400fbc606ea0f7364ac',   # Flutter 3.50 engine (withdrawn: stale Dart SDK label; served, never overwrite)
    '04e5ef97bb563da87cf32dc1380bc632a14d7bd3',   # Flutter 3.50: minted cell over engine c9a5421c (withdrawn)
    '64abe347da9ba3901b8c235aaf1f97dcda7f28eb',   # engine 64abe347 (Flutter 3.50, Dart 39c02d7f, built on Shorebird flutter_release/3.50.0)
    '97f91aff85e1db8b724afb51ff0e91466b78764c',   # minted cell over 64abe347's bytes (Flutter 3.50, Route B iOS)
    '88a7bf8cdb2ad206eb91a2275d77a4304c23f98d',   # engine 88a7bf8c (Flutter 3.50, Dart a42323e3, built on Shorebird flutter_release/3.50.0)
    '83198f598d638fb2b5848f64bb377f504185a3da',   # minted cell over 88a7bf8c's bytes (Flutter 3.50, Route B iOS)
    '93adf4fb25a26fe25e07bf953af33c0a48c435f2',   # engine 93adf4fb (Flutter 3.50, Dart e3f6fa90, built on Shorebird flutter_release/3.50.0)
    'c920825972cdc7e096fa114bbb616b306914c4c7',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    'e987fc45b94a695ca7033d2957064b5bb0ecb11a',   # minted cell over 93adf4fb's bytes (Flutter 3.50, Route B iOS)
    '7db2878ee2154266bbf2c9635491c89109c1072e',   # engine 7db2878e (Flutter 3.50.1, Dart f4d110d2, built on Shorebird flutter_release/3.50.1)
    'e6e7c33421330e22480048899a7bb83d2bf7305f',   # minted cell over 7db2878e's bytes (Flutter 3.50.1, Route B iOS)
    'bbe9ed8e6c02f1d0c60b4ed159a1521011ed6285',   # engine bbe9ed8e (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '70f295fa4a87e61d40876bceb5a69e8bf96c1bd0',   # minted cell over bbe9ed8e's bytes (Flutter 3.50.1, Route B iOS)
    '8aaf1a53f15eabf8736e02f895f55122b57a472d',   # engine 8aaf1a53 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '314f80c580a9029cbe0c558eaad58602eca926c1',   # minted cell over 8aaf1a53's bytes (Flutter 3.50.1, Route B iOS)
    'bd6f12820bba9bee0398a3928f4273c006e1a88f',   # engine bd6f1282 (Flutter 3.50.1, Dart 07733a14, built on Shorebird flutter_release/3.50.1)
    '96785ad1e9a6934d6eab3d724fd5ca8bf5e596fe',   # minted cell over bd6f1282's bytes (Flutter 3.50.1, Route B iOS)
    'c15dd1de258307af4f5c6523bf9f0b11ea33cc32',   # engine c15dd1de (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '992d30f00e0c52ea3de5dc4e9fa3e255b0141d4a',   # minted cell over c15dd1de's bytes (Flutter 3.50.2, Route B iOS)
    '6940024c4aecd33c3818ba7c1880d23ad62f92de',   # engine 6940024c (Flutter 3.50.2, Dart 52375874, built on Shorebird flutter_release/3.50.2)
    '213c9dfe0c66a2a78f845686ac85998ec7c9d903',   # minted cell over 6940024c's bytes (Flutter 3.50.2, Route B iOS)
    'ba2cd5ea102580a25144f170e216d4b83d2966d2',   # engine ba2cd5ea (Flutter 3.50.3, Dart c98d121f, built on Shorebird flutter_release/3.50.3)
    'ce959aa4a15befaa042051b4ad849cb790004ced',   # minted cell over ba2cd5ea's bytes (Flutter 3.50.3, Route B iOS)
    'b3bb1e29883b1207e9f7bb619711e988092177e2',   # engine b3bb1e29 (Flutter 3.50.3, Dart 2167182d, built on Shorebird flutter_release/3.50.3)
    'f14e16e432f8c69d3784bafdf0df4fc682e21a8a',   # minted cell over b3bb1e29's bytes (Flutter 3.50.3, Route B iOS)
]
# Cells whose sky/gpu packages are protected but whose iOS modes are not.
SKY_ONLY_CELLS = [
    '70974f811d448da19a927c581678ef1dbd33605c',
    '4df8f9b6139b67d2cfe9f6aa8212372cade36278',
    '3a565f273d871d1ef004faf1a87bf45637df8ad0',   # Android and Mac/Linux hosts; no iOS engine
]


def matchers(text):
    """Every `path_regexp <re>` in the file, compiled."""
    out = []
    for line in text.splitlines():
        line = line.strip()
        if line.startswith('path_regexp '):
            out.append(re.compile(line[len('path_regexp '):].strip()))
    return out


def covered(res, path):
    return any(r.search(path) for r in res)


def policy_failures(text):
    """Every `foreign:<cell>` line must name a cell that really owns the path.

    The policy is the third source the Caddyfile and the overlay are audited
    against. A foreign marker that names no owner would turn `denied` (loud)
    into "somebody else's problem" (silent), so it is checked mechanically.
    """
    lines = [ln.split(None, 4) for ln in text.splitlines()
             if ln.strip() and not ln.lstrip().startswith('#')]
    lines = [f for f in lines if len(f) >= 4]
    reqs = {(f[0], f[3]): f[2] for f in lines}
    cells = {f[0] for f in lines if f[0] != 'both'}
    out = []
    for cell, _prov, req, path, *_ in lines:
        if not req.startswith('foreign:'):
            continue
        owner = req[len('foreign:'):]
        owner_req = reqs.get((owner, path))
        if owner not in cells:
            out.append(f'POLICY: {cell} {path}: unknown owner cell {owner!r}')
        elif owner_req is None:
            out.append(f'POLICY: {cell} {path}: {owner} has no line for it')
        elif owner_req == 'denied' or owner_req.startswith('foreign:'):
            out.append(f'POLICY: {cell} {path}: {owner} is {owner_req}, not an owner')
    return out


def main():
    res = matchers(CADDYFILE.read_text())
    if not res:
        sys.exit('no path_regexp matchers found -- the parse is wrong')

    expect_covered, expect_uncovered = [], []
    for cell in PROTECTED_CELLS:
        for mode in ('ios', 'ios-profile'):
            expect_covered.append(
                f'/flutter_infra_release/flutter/{cell}/{mode}/artifacts.zip')
        for pkg in ('sky_engine', 'flutter_gpu'):
            expect_covered.append(
                f'/flutter_infra_release/flutter/{cell}/{pkg}.zip')
    for cell in SKY_ONLY_CELLS:
        for pkg in ('sky_engine', 'flutter_gpu'):
            expect_covered.append(
                f'/flutter_infra_release/flutter/{cell}/{pkg}.zip')

    # ANDROID: all three RELEASE ABIs, and only the release ones.
    #
    # `android-arm64-release/` was protected while `android-arm-release/` and
    # `android-x64-release/` were not, and nothing here would have noticed --
    # each of the latter two carries a host gen_snapshot that compiles a shipped
    # libapp.so, so a fallback there substitutes another lineage's compiler.
    # The uncovered half of this table is the part that keeps the fix narrow:
    # the profile/debug objects are CACHE/TRANSPORT, cannot change a release,
    # and must stay fallback-permitted so an unsupported cell's `precache`
    # still completes.
    for cell in PROTECTED_CELLS:
        for abi in ('arm', 'arm64', 'x64'):
            for obj in ('darwin-x64.zip', 'artifacts.zip'):
                expect_covered.append(
                    f'/flutter_infra_release/flutter/{cell}/'
                    f'android-{abi}-release/{obj}')

    # Maven is protected host-wide and hash-generically, which is the only thing
    # that can work: Gradle validates the version inside the .pom body against
    # the coordinate, so a fallback is refused by Gradle rather than silently
    # accepted. Asserted so a future edit cannot narrow the prefix away.
    for cell in PROTECTED_CELLS:
        for art in ('arm64_v8a_release', 'armeabi_v7a_release',
                    'x86_64_release', 'flutter_embedding_release'):
            for ext in ('jar', 'pom'):
                expect_covered.append(
                    f'/download.flutter.io/io/flutter/{art}/'
                    f'1.0.0-{cell}/{art}-1.0.0-{cell}.{ext}')

    for cell in LINUX_FONT_CELLS:
        expect_covered.append(
            f'/flutter_infra_release/flutter/{cell}/linux-x64/font-subset.zip')
    for cell in DARWIN_X64_FONT_CELLS:
        expect_covered.append(
            f'/flutter_infra_release/flutter/{cell}/darwin-x64/font-subset.zip')

    # Deliberately NOT owned per cell: a path the per-cell arms must not claim.
    for cell in PROTECTED_CELLS:
        if cell not in LINUX_FONT_CELLS:
            expect_uncovered.append(
                f'/flutter_infra_release/flutter/{cell}/linux-x64/font-subset.zip')
        if cell not in DARWIN_X64_FONT_CELLS:
            expect_uncovered.append(
                f'/flutter_infra_release/flutter/{cell}/darwin-x64/font-subset.zip')
    # The debug/profile Android objects: reconstructible, not consumed by a
    # release build, and required only because `shorebird release android`
    # runs `flutter precache --android` unconditionally. Protecting these would
    # 404 precache on every cell that does not publish 619 MB it cannot use.
    for cell in PROTECTED_CELLS:
        for abi in ('arm', 'arm64', 'x64'):
            expect_uncovered.append(
                f'/flutter_infra_release/flutter/{cell}/'
                f'android-{abi}-profile/darwin-x64.zip')
            expect_uncovered.append(
                f'/flutter_infra_release/flutter/{cell}/'
                f'android-{abi}-profile/artifacts.zip')
        expect_uncovered.append(
            f'/flutter_infra_release/flutter/{cell}/android-arm64/artifacts.zip')

    failures = []
    for path in expect_covered:
        if not covered(res, path):
            failures.append(f'NOT PROTECTED (should be): {path}')
    for path in expect_uncovered:
        if covered(res, path):
            failures.append(f'PROTECTED (should not be): {path}')

    failures.extend(policy_failures(POLICY.read_text()))

    print(f'  matchers parsed      : {len(res)}')
    print(f'  paths expected cover : {len(expect_covered)}')
    print(f'  paths expected clear : {len(expect_uncovered)}')
    if failures:
        for f in failures:
            print(f'  {f}')
        sys.exit(f'\n  MATCHER COVERAGE FAILED: {len(failures)}')
    print('  MATCHER COVERAGE OK')


if __name__ == '__main__':
    main()
