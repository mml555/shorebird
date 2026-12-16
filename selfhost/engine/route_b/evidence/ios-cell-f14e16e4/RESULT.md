# iOS device run, cell f14e16e4, iPhone 7 (2026-12-16)

**Result: PASS.** An iPhone 7 (iOS 15.8.8) ran eleven signed patches built against cell `f14e16e432f8c69d3784bafdf0df4fc682e21a8a` (Flutter 3.50.3, engine `b3bb1e29`, Dart `2167182d`, analysis version 29). Each showed its changed behaviour on two launches after the download. Three edits that must be refused were refused before upload. The rollbacks to an earlier patch and to the release worked. No launch crashed under the debugger.

This is the first device run of the wider iOS edits of #518 and of `keep_flutter_widgets`.

**One step set was run twice.** The first `steps3.sh` did not publish `drop3`. That was a fault in the test: `n10_deleted` deletes the getter `mood`, and `n2_map_literal`, in the same patch, still used it, so the app did not compile (`steps3_first/patch_drop3_cli.txt`: `The getter 'mood' isn't defined`). The edit now uses another value, and the whole of `steps3.sh` ran again on a new release, where it passed. The first attempt's logs are in `steps3_first/`; its `add3` and `change3` patches gave the same results.

An earlier start stopped at the release, because the harness's API key did not begin with `sb_api_`. Nothing reached the phone; its logs are not kept.

## What ran

| | |
|---|---|
| CLI | `980cb875c57b724c2a5160ef09200c7bbd798bbf`, the head of #520 |
| Flutter selector | `54173d77e989dd09b5164f8393a10b88f7002ee4` (`bootstrap.log`) |
| Cell | `f14e16e432f8c69d3784bafdf0df4fc682e21a8a`; the patch logs print engine `b3bb1e29883b1207e9f7bb619711e988092177e2` and Dart `2167182d3f7576c66b7457305b24a86e147b8d41` |
| Artifacts | ci-build's CDN overlay, through the recording `origin.py` (`origin.jsonl`) |
| Server | `code_push_server` from the same checkout, on the Mac, without `PRODUCTION=true`; no 4xx or 5xx in the kept `server.log` (the rerun's) |
| App | the shapes app `dev.selfhost.untab`; releases `1.0.0+94` (`steps`, `steps2`, first `steps3`), `1.0.0+95` with `keep_flutter_widgets: true` (`steps4`), `1.0.0+96` (`steps3` again) |
| Releases | all three: `iOS engine identity: VERIFIED against the published cell` |
| Signing | a fresh key pair; `public.pem` sha256 `48a6e4fc1b9c775cd17f1512f582e82f340c904653f6723e1c6c0b57519b7635`. `Patch signature is valid` is in the download log of all eleven patches |
| Install | upgrade installs, no uninstall |
| Harness | `harness/`: the two drivers, the step lists, and the edits (`variants.py`, as corrected) |

## Patches

| Patch | What it changes | Size | Applied | Seen on the phone |
|---|---|---|---|---|
| `combo` | 17 older edit kinds together | 6.08 KB | 16/16 | `greeting=G2`, `label=L2`, `route=R2`, `words=[A, C]` and the rest |
| `trio` | closure, list add, constant, async loop | 3.37 KB | 3/3 | `count` 10 to 50, `events=5` |
| `h1` | new private top-level function | 2.95 KB | 2/2 | `h1=N1` to `N3` |
| `m1` | new private method | 2.96 KB | 2/2 | `m1=LBL1` to `LBL3` |
| `m2` | new private method that writes a field | 2.80 KB | 1/1 | `bump=104`, `home-build=H1 104` |
| `r2` | new private method whose name another class has | 1.54 KB | 1/1 | `label=L1 dup` |
| `add3` | new widgets, page, painter, class, enum, variable; an SDK call with another argument | 6.41 KB | 4/4 | `badge=B2`, `extra=X2`, `tapper=W4`, `notes=quiet,SHOUT`, `contains=false` |
| `change3` | constant, new field, lifecycle override, starting value, public method, object constant | 5.59 KB | 5/5 | `const=KT2`, `deps=DC1 true`, `detail=D1 64.0`, `shout=a3! b3! true`, `started=err!` |
| `drop3` | deleted getter and class, map literal, method as a callback | 2.86 KB | 1/1 | `mood=gone`, no `poly=square1`, `map={count: 4, events: 0}`, `torn=4 true` |
| `widgets1` | Flutter widgets the app never names | 1.74 KB | 1/1 | `label=W1` |
| `widgets2` | the same, with values built at run time | 1.82 KB | 1/1 | `label=W2` |

Refused before upload, exit 70: `refuse_field` and `refuse_field3` (an instance field's own starting value, `_HomeState.new`) and `refuse_r1` (`jsonEncode`, which the release never used).

`combo` was refused on the previous cells' runs. It is carried on this one.

## Rollbacks

| Rolled back | Phone afterwards |
|---|---|
| `trio` | patch 1 (`combo`), 16/16, same output as before |
| `r2` | `m2`, 1/1, same output as before |
| `widgets2` and `widgets1` | the release, `no active patch`, output equal to the first launch |
| `drop3`, `change3`, `add3` | the release, `no active patch`, output equal to the first launch |

## Limits

- One phone, one small app. Not run on an iPhone 15 or a newer iOS.
- No asset patches on iOS, no forged patches, no production-mode server.
- `server.log`, `origin.jsonl`, `connproxy.jsonl`, `bootstrap.log` and `up.out` are the rerun's or cover it last; the first run's server log was overwritten.
- Screenshots were taken but are not kept here. "Seen on the phone" is what the app logged, not a look at the screen.
- The logs are excerpts: home paths are `~`, the Mac's address is `<mac-lan-ip>`, the phone's id is `<udid>`, and download signatures are `REDACTED`.
