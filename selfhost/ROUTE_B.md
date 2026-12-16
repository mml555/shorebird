<!-- cspell:words killgate dynmod tearoff dartaotruntime disqualifiers APFS DNDEBUG packageable overengineer -->
<!-- cspell:words sshkey publickey devirtualizes SBRBPTCH janky jank -->
<!-- cspell:words inspectable memorising -->

# Route B — iOS Dart code push. Start here.

**Read this first if you are picking up Route B.** It is the plan of record.

> **Name collision, and it will cost you an hour.** `EXPERIMENTAL_ENGINE.md` and
> `ENGINE_PARITY_PLAN.md` also say "Route B", and they mean something entirely
> different: the *asset resolver* route for patched assets, which shipped and is
> device-verified. This document's Route B is iOS Dart **code** push. Same two
> words, unrelated subjects, different status.
Background lives in [`IOS_CODE_PUSH.md`](IOS_CODE_PUSH.md) (evidence chain) and
[`ENGINE_PARITY_PLAN.md`](ENGINE_PARITY_PLAN.md) (the staged plan this
executes). [`HANDOFF.md`](HANDOFF.md) is the working log — useful, long, and
not required reading before you start.

## What a patch may change (analysis version 29)

The current statement. It holds for a RELEASE cut with a compiler cell whose
analyzer is version 29 or later; a patch uses its release's own cell, so an app
already in users' hands keeps the rules it was built with. Where an older section
below says one of these is refused, this one is right and that one is history.

Each row is an arm of `engine/route_b/probes/edit_shapes.py`, which edits a small
program, runs the real analyzer and the CLI's own lowering, and runs the result
against the release's snapshot.

**A changed body** may be a top-level function, a static, an instance or extension
member, an operator, a getter or a setter, of a class public or private, and may:

- have named, optional and generic parameters, and change the default of one;
- pass a method as a callback (`onTap: _bump`), compare it, or store it. It is the
  same function the release tears off, so `removeListener` finds it;
- pass, store, capture or interpolate `this`, and cascade on it;
- call a function held in a field or a getter;
- call `super.m(...)` with arguments, if the release's version of the method makes
  the same call with the same arguments present, and read `super.x`;
- construct a private class of the app, if its constructor is in the release's
  manifest;
- call a method of a `dart:` class the release calls anywhere, its packages and
  Flutter included, with any arguments (see below);
- write `const` before a widget the release builds without it;
- use another object's private members, as a widget does its `State`'s.

**A patch may add** top-level functions, variables, classes, enums, extensions and
typedefs, and whole files. A new class may be a widget. It may also:

- **add fields, getters, setters and methods to a class the release has**, public or
  private, if only the patch uses them. A new field's value is kept beside the
  object (an `Expando`). Its starting value is worked out when the field is first
  read, for every object, not when the object is made. That value must be plain or a new empty object, or the field
  `late`;
- **give a screen a lifecycle method it did not have**: `initState`,
  `didChangeDependencies`, `didUpdateWidget` and `dispose` on a `State`, and
  `dispose` on a `ChangeNotifier`. See "A method Flutter calls" below;
- **change what an app-wide or static variable starts as**, if the release works it
  out when the variable is first read (`final router = GoRouter(...)`). Patches go
  in before `main`, so the first read sees the new one;
- **change or add a constant.** Everything that names it is recompiled with the new
  value and is part of the patch.

**Refused, each with a message that names it and the way out:**

| change | why |
|---|---|
| a changed field or constructor, or header (`class A extends B`), of a class the release has | the release's objects are already laid out |
| a new member of a class the release has that Flutter or unpatched code would have to call, or of an enum, a mixin or a generic class | the release's class cannot gain one; the patch's own code can call it |
| an override taken out | the installed app still has it and goes on calling it. Keep it, with only `super.x()` in it |
| a variable that starts as a plain value (`int tries = 3`) | the release holds the value ready made and runs nothing to get it |
| a constant that a constructor, a default or a field's starting value uses | that code cannot be replaced |
| a new class over a release class the release was not built to extend | see below |
| a package the release does not have, and an edit inside one it has | nothing has checked it against the release |
| a Flutter or package member the app's own code never named | the release kept only what the app uses |
| a `dart:` method nothing in the release calls | it is not in the app |
| a whole number passed to a `double` parameter of `super.m(...)`, as in `super.m(2)` | in the patch it is an `int`. Write `2.0` |
| `super.x = v`, a torn-off `super.m`, and `super` inside a closure | not built |
| a local `const` with the name of a constant of its class | the two cannot be told apart once the compiler has worked them out. Rename it, or write `Class.name` for the other |
| an added method used as a value on another object (`return peer.onTap;`), unless it goes straight to a constructor (`Button(onTap: peer.onTap)`) | each run would make a new function, not equal to the last. Write the constructor call, or a closure |
| a type test of `this`, and a torn-off method whose own default changed | the rewritten code could not be shown to mean the same |
| native code, plugins, assets an app has not opted in to | not Dart |

### One patch is one module

From version 29 every replacement of a patch, and everything the patch adds, is
compiled together: one library for each library the patch touches and a root that
imports them (`route_b_module.dart`). A new class must be ONE class. Compiled
apart, as before, two patched functions using it would each have had their own,
and an object made by one would fail the other's type test. The runtime finds a
replacement in the module by name: `rb$$`, then `library#member` with every byte
outside `[A-Za-z0-9_]` written `$xx`. The CLI (`routeBReplacementName`) and the
runtime (`RouteBReplacementName`, `runtime/lib/object.cc`) compute it separately
and must agree.

The container still lists a payload for each target; they share its bytes.

### Adding a class

A class over `Object`, over another new class, or an enum needs nothing of the
release. A class over a RELEASE class needs the release to have been compiled
for one it had never seen. Without that the failure is silent: the release's code
calls another class's override. So the release names the classes a patch may
extend (`extendable` and `can-be-overridden` in its interface), and the CLI refuses
a class over any other.

`routeBExtendableClasses` (`route_b_extendable.dart`) is the list: `StatelessWidget`,
`StatefulWidget`, `State`, `InheritedWidget`, `InheritedNotifier`,
`PreferredSizeWidget`, the ticker and keep-alive mixins, `WidgetsBindingObserver`,
`SliverPersistentHeaderDelegate`, `ChangeNotifier`, `CustomPainter` and
`CustomClipper`. The generator grants each only where the app uses it
(`--extendable-if-used`), with its public constructors.

A library the release was compiled with and kept nothing of is carried the way a
new one is, a declaration at a time.

### A method Flutter calls

Flutter calls `dispose` on every `State`. A class with none of its own runs the
inherited one, which a patch may not replace, because every other screen runs it
too. So the release's interface lists such methods (`forwarded-overrides`), and the
compiler gives each app class that lacks one an override that only calls `super`.
A patch that writes the method replaces that one.

### What the release must not work out in advance

The compiler reads `bool isBeta() => false;`, writes `false` into the callers and
drops the call. A patch of `isBeta` would then change nothing. The `replaceable`
section of the interface names the app's libraries, and what their functions return
is not written into other code.

**A release built before version 29 can still have such an answer written in.** Its
patch is published and that edit has no effect. Nothing in the release says so, so
the CLI cannot warn. The same holds for an override taken out. The way out is a new
release.

### Deleting code

A patch may delete or rename a method, a class or a file. The release keeps its own
copy, which nothing calls any more.

**Against a release built before version 29 such a patch may not build.** The release's
interface names the members of its private classes one by one, and the compiler stops
at the first one that is gone: `A member with disambiguated name '_old' was not found in
class '_HomeState'`. Nothing is uploaded. Put the member back, unused, and patch again.

### Code a release build never runs

`if (kDebugMode) { … }` is not in a release build, so what the app calls only in
there is not either. A patch may have such a branch, new or old: it is left out of
the patch as well. What the compiler cannot rule out from the constants alone, such
as a branch no caller reaches, is in the patch, and every name in it must be in the
release.

**A patch of a release built before version 29 must not ADD to a debug-only branch a
name the app uses nowhere else.** That release's check does not see the name, the patch is
published, and the phone stops at launch when it looks the name up. Leave the debug
code out of the patch.

### Calling `dart:` methods

This replaces the device-measured list of the next section for a release built
from version 29. That list existed because the compiler fits a `dart:` method to
the calls a release makes: it drops a parameter everyone passes the same value
for, passes numbers raw, and folds small methods into their callers. The method
was then in the app and still stopped it, or gave a wrong answer, when a patch
called it.

The release now tells the compiler that its own calls are not the only ones: the
`callable-if-used` section of its interface names nine whole libraries
(`routeBSdkCallableIfUsed`). That keeps nothing. A method the release uses stays
callable as it was written, and one it folded everywhere is compiled as well
(`AddInlinedRouteBSdk`, `runtime/vm/compiler/aot/precompiler.cc`). What a given
release has is then read from its own snapshot: the method must have real code on
every class the value can be. Where the compiler can tell which class that is
(`_events.add(x)`, and `_events` only ever holds a growable list), only that one
is asked.

### What it costs

Wonderous for iPhone, code and data of the app snapshot, before compression:

| release | bytes | over a release before version 29 |
|---|---|---|
| before version 29 | 16,475,439 | |
| version 29 | 17,094,287 | +3.8% |
| version 29 with `keep_flutter_widgets: true` | 17,681,919 | +7.3% (+3.4% over version 29 without it) |

`keep_sdk_collection_methods` still matters, for a method nothing in the release
calls.

### Flutter widgets the app does not use itself

Flutter builds its widgets from others, so a release holds many the app's own code
never names. By default a patch cannot use those. An app turns it on in the
checked-in `shorebird.yaml`, before the release:

```yaml
keep_flutter_widgets: true
```

Patches of that release may then use every Flutter widget the release contains, with
the paddings, borders, decorations, text styles and icons those widgets take
(`usedWidgetMembers`, `gen_dynamic_interface.dart`). It is off by default because it
makes the app bigger (the table above).

It does not add a widget. One nothing in the release builds, such as a `Row` in an
app without one, still needs a new release. The same goes for other classes a widget
takes, such as a `ScrollController`, unless the app uses them: those cost another 4.5%.

## SDK instance members: what a patch may call (device list AND this release)

For a release built before analysis version 29, and for a dynamic call in any
release. See "Calling `dart:` methods" above for the rest.

A patch that calls an instance member of a `dart:` class binds it by selector
when it runs, so it works only if THIS release kept that member. The CLI accepts
such a call only when both hold:

1. **The device-measured list.** The member is in `routeBSdkMeasuredAccepted`
   (`packages/shorebird_cli/lib/src/route_b_sdk_measurements.dart`), generated by
   `evidence/sdk_instance_members/gen_dart_lists.py` from the iPhone 7 (iOS
   15.8.8) matrix of PR #216 on a Flutter release cut at engine cell `2fc41d3f`
   (data in `engine/route_b/device_run/sdk_members/result/`). A key is
   listed only if every probe resolved, there was more than one probe on more
   than one runtime class, and each runtime class maps to a VM class. Keys that
   throw `NoSuchMethodError`, crash, never ran, or are thin are refused. A
   tear-off key (`...#tearoff:name`) is accepted only when its call form (the
   same key with `#tearoff:` replaced by `#`) is accepted too, in the CLI and in
   the generator: the device probe of a tear-off creates the closure and never
   calls it, so it proves nothing about calling it (`String#endsWith` aborts on
   the phone). This took 24 keys off the list (118 to 94): 5 typed
   (`Stream#listen`, `Iterable#any`, `List#sort`, `Set#remove`,
   `String#endsWith`) and 19 `dynamic#tearoff:*`. A probe that calls the closure
   needs a new device run (follow-up).
2. **This release's own snapshot.** The release's `route_b_snapshot_profile.json`
   (already uploaded and hash-checked; no new artifact) must resolve the member
   with real code (not a `LazyCompile` stub) on EVERY instance class that can
   stand in for the declared type. For a declared type T the CLI takes the
   classes of that name in `dart:` libraries (classes are keyed by library as
   well as name, so a user's own `_List` never stands in for the SDK's), walks
   the release's own `super_type_` and `interfaces_` edges to every subtype
   present in the snapshot, keeps the instance classes, and requires the
   member to resolve on each, on the class or a super class. An instance class
   reaches `Object` and is either seen allocated (it owns a `[Stub] Allocate`
   stub or the snapshot holds a const instance of it), with or without code
   of its own, or has real code and may be concrete: a leaf, or a `dart:` base
   class the VM allocates with no stub (`route_b_sdk_base_classes.dart`). The
   profile does not mark abstract classes, so this is a heuristic that errs
   toward refusing; #253 replaces it with abstractness from the release kernel. A missing, unreadable, malformed or digest-mismatched
   profile (the digest compare ignores case) refuses, as does a super chain that
   loops or is cut short. Dynamic tear-offs (`dynamic#tearoff:x`) are checked
   against every instance class in the snapshot.

**Stricter since PR #252 (#249).** Base classes the release allocates, and
classes allocated with no code of their own, are now checked too; before, only
leaves with code were. Patches the CLI used to accept can now be refused. The
largest group is `Future.then`, `catchError`, `timeout` and `whenComplete`
(called or torn off) in any Flutter app with an `AnimationController`: such an
app allocates `TickerFuture`, which keeps none of them, and a `Future` value
can be one at runtime. The refusal names the class and says why. Since #291
(#289), an iOS release names `dart:async#Future.then` in its interface so that
it compiles `then` on the `Future` subtypes it allocates, and since #295 a
release names `catchError`, `whenComplete` and `timeout` too (+4,416 B of
snapshot on the shapes app; `ios-cell-9995f957-future-members`). The check
still asks the release's snapshot, so each passes only where the release really
has it. For a release cut before them, what to do:

- If the value is never a `TickerFuture` (it comes from `async` code, `http`, a
  plugin), `await` it instead, with `try`/`catch` for `catchError` and
  `try`/`finally` for `whenComplete`. `await` of a `Future` made by `async` code
  or the SDK goes through `_Future._thenAwait`, not `then`. `await` of a
  `TickerFuture` calls its `then` (`_SuspendState._awaitUserDefinedFuture`), so
  it is not a way out when the value can be one.
- `timeout` has no `await` form. Ship the change in a new release: a release
  built with the code that calls the member keeps it.

A member named by the release's own interface still passes, as before. The
interface names only the members `--sdk-members` lists, which a release builds
in two tiers:

- **Always kept (default):** `print`, `DateTime.now`,
  `DateTime.millisecondsSinceEpoch`, `identical`, plus 53 cheap members (`Map`,
  `Set`, `String`, `num`/`int`/`double`, `Iterable.isEmpty`/`isNotEmpty`/`join`,
  `List.clear`/`sublist`). Cost: +1.8 % of the AOT size (airgap app, baseline
  6,560,960 B). Since #291 and #295, also `Future.then`, `catchError`,
  `whenComplete` and `timeout`, so a release compiles them on `TickerFuture`
  (#289): +1,488 B and +4,416 B more of snapshot on the shapes app.
- **Opt-in, 21 heavy members:** `Iterable.any`/`where`/`map`/`toList`/
  `firstWhere`/... and `List.addAll`/`sort`/.... Each costs about +2 %, because
  the typed-data list mixins each get their own copy. All 74 members together
  (before the four `Future` ones) are +10.7 %. A release keeps them only when the checked-in `shorebird.yaml`
  sets `keep_sdk_collection_methods: true` at release time. Without it a patch
  that calls one is refused, and the refusal names the key.

`--allow-unchecked-sdk-calls` skips check 2 (the per-release snapshot check) and
the analysis-19 gate. It never skips check 1: a member that is not on the device
list is refused with no flag and no release setting that unlocks it; only a
device measurement added to the list does. Its use is recorded in the patch
metadata (`allow_unchecked_sdk_calls`).

**Caveats.**
- "Safe" was measured on ONE app at ONE cell. A member the Flutter framework
  itself uses is expected in every Flutter release, but that is not proven per
  release; per-release evidence (R4) is the real fix.
- The profile check is necessary, not sufficient: `List.sort` and
  `Iterable.contains` on a `List.filled` list have real code and still abort on
  the device. That is why check 1 comes first.
- Runtime classes the matrix did not measure (`MappedIterable`, a user's own
  Iterable) are not proven by it.
- Calibration: `test/src/route_b_sdk_calibration_test.dart` replays every
  measured (key, VM class) pair against the 2fc41d3f profile
  (`evidence/sdk_instance_members/profile_2fc41d3f.json.gz`); each must resolve.
  One group differs and is explained there: `int` `&`, `<<` and unary `-`:
  the device probes used plain `int` operands, which the patch's bytecode
  compiler turns into `BitAndInt`, `ShlInt` and `NegateInt` opcodes with no
  lookup (`pkg/dart2bytecode/lib/recognized_methods.dart`). It does so only
  when both operands are statically exactly `int`: a `T extends int` operand
  is a call looked up by name, and `_Smi`/`_Mint` have no such member on
  2fc41d3f. The analysis does not yet say which static types a call site has,
  so these keys are checked like any other and refused on this release. (The
  same holds for every operator, `num` ones included: no key is skipped.)
  Analysis 21 closes that: the analyzer asks dart2bytecode's own
  `RecognizedMethods` about each operator site and marks an instance
  reference `inlined: <Opcode>` (several opcodes, when the key has int and
  double sites, are joined with `|`) only when EVERY site of it in the body is
  an opcode. The CLI accepts the flag only on the 16 operator selectors of
  `int`/`double`/`num` with an opcode that selector can have, only from a
  document of analysis 21 or later (20 predicted it without the signature
  types below and is not believed), and then asks neither the device list nor
  the snapshot for that reference; anything else it ignores.
  The analyzer decides on the PATCHED kernel, but dart2bytecode compiles the
  producer's lowered slice, so correctness does not rest on a list of
  rewrites. Three layers: (1) the analyzer clears `inlined` in a body with a
  `super.` use (the producer emits `as dynamic`); (2) the analyzer reports the
  INFERRED parameter and return types (`signatureTypes`) and the producer
  writes them into the lowered signature where the source omitted them (an
  override's `f(a)` takes `a` from the overridden member; a top-level function
  overrides nothing), refusing the target when the type cannot be named in the
  replacement library; (3) after compiling, the producer has the cell's
  analyzer read the payload (`route_b_analyze --scan-bytecode`) and drops the
  flag of any reference whose selector the bytecode still calls by name
  (InterfaceCall, DynamicCall, ...); a payload that cannot be read drops every
  flag, and so does one with a call line the scan could not parse (the scan
  counts them: `unparsed` must be 0). Dropping the flag means the normal check,
  which normally refuses. A type written into the lowered signature is refused
  when an unprefixed import of the target library exposes the same name. The
  analyzer tests (`inlined_ops_test.dart`, `external_uses_test.dart`) and
  `inlined_ops_qualify.sh` need the engine's Dart and run in no CI job: the
  cell mint is the only place they run, and the mint is also the first run of
  the producer's scan against a real analyzer. `inlined_ops_test.dart` fails
  when the CLI's `inlinedOpcodes` drifts from dart2bytecode's tables.
  `coverage/inlined_ops_qualify.sh` proves the flag: it runs the real
  producer and a real dart2bytecode over every member of
  `inlined_ops_fixture.dart` (as top-level functions and as instance methods,
  TFA on, plus the `super.` cases), and compares per reference and per
  selector, in both directions (flagged iff the bytecode has no call to that
  selector). It fails on a mismatch, on a refused target, and on a run that
  compared too little. The cell mint (`mint_route_b_cell.sh`) runs it against
  the cell's own `dart2bytecode.aot`; run it the same way
  (`--compiler-aot ... --runtime ...`) before publishing. A cell built with
  an older analyzer behaves as before.
- A dynamic call (`declaredClass == null`) is checked against every instance
  class of the snapshot; a declared type with no class in the snapshot, or only
  in another library, is refused.
- Before analysis version 29 a patch cannot add a class, so the receiver's class
  is always one of the release's: `analyze_coverage.dart` refuses a class that is not in the release
  (the `declaration` category, "a patch cannot add one") and a member of it
  (`_instanceHelperReason`, 'a member of `X`, which the release does not
  have'). A `class Ring extends ListBase<int>` calling `add` is refused on the
  document alone (`route_b_coverage_test.dart`).
- The profile check does not cover a tear-off's call: it looks up the member
  by its bare name, so a tear-off is judged exactly like its call form, and a
  member that has code and still aborts when called (`List.sort` on a
  `List.filled` list) passes it. Before
  the call-form rule, 22 of the 24 tear-off keys it removed were already
  rejected by it on this profile (all 19 dynamic ones, `Iterable.any`,
  `List.sort`, `String.endsWith`); `Stream.listen` and `Set.remove` were not.
- On the 2fc41d3f counter release's own profile, 10 of the 94 accepted keys
  are rejected (84 pass; the calibration test pins the exact set and the
  profile's sha256): `Iterable` `first`/`toList`/`toSet` (including
  tear-offs) and `List.reversed` (a subtype in the snapshot lacks them:
  `_ConstSet`, which has 11 constants in the image, and the typed-data lists,
  which the VM allocates), `num.~/`, `int` `&`/`<<`/unary `-`.
  The leaf heuristic is conservative: a class counts as an instance class when
  it is a leaf with real code, so a snapshot-only class a program never builds
  (for example `_ExternalFloat32x4Array`, whose only factory throws) can still cause a refusal.

## The capability statement, as of 2026-09-03 — READ THIS ONE

> **The supported stack is frozen and self-verifying.** Its single record is
> [`engine/route_b/SUPPORTED_STATE.yaml`](engine/route_b/SUPPORTED_STATE.yaml):
> CLI revision and product-tree identities, Flutter selector, cell address,
> compiler archive, analyzer, updater, supported analysis versions, what is
> supported, what is refused, operational requirements, and the latest
> physical-device qualification. Re-check it with
> `engine/route_b/verify_supported_state.sh` — 24 checks, every one falsifiable.
> **Diff future upgrades against that file, not against this prose.**

**Capability expansion was PARKED here, and was reopened in December 2026.** The
owner asked for iOS patches to cover more kinds of change; the result is ["What a
patch may change"](#what-a-patch-may-change-analysis-version-29) above. The numbers
it was parked on stand: D-PRODUCER-DEMAND-2 replayed 252 real changed methods from
Wonderous and LocalSend history through the producer of the day, **50.00 %** and
**92.67 %** compatible. They count methods that existed on both sides, so they say
nothing of the patches that add a widget or a file.

**What closed since the 2026-08-11 statement below**, which is stale in two ways
and kept for the record rather than edited:

| | 2026-08-11 said | now |
|---|---|---|
| `super` | refused by design | **exact narrow-v1 `super.method()` carried** (D-SUPER-2C, device-proven) |
| private construction | not addressed | **exact private constructor reuse carried**, where the RELEASE version of that same method already constructed it and the manifest retained it (D-PRIVATE-CONSTRUCTION, device-proven 2026-09-03, release 142 / patch 106) |

Still refused, and each was measured rather than assumed: candidate-introduced
private construction, tear-offs, named/optional-positional shape changes, private
non-construction references the manifest did not retain, blanket private
constructor access, and receiver rewrites the lowering cannot express.

The rest of the 2026-08-11 statement — the closure rule, the retention boundary,
and "ordinary Dart patches work" being too strong — is unchanged and still the
governing idea.

## The capability statement, as of 2026-08-11

> **Automatic iOS Dart code push works end to end without Shorebird's private
> AOT linker.** `shorebird release ios` -> edit one function -> `shorebird patch
> ios` -> control plane -> updater download -> inflate -> install -> lifecycle
> promotion -> native pre-main activation -> patched Dart running -> relaunch
> still patched -> rollback to pristine AOT. Nothing manual in between, at
> +4.5 % size and +0.3 % median frame time with zero added jank.
>
> **Current proven producer surface: a single-function replacement whose every
> reference resolves inside the release's declared retention** — literals, the
> target receiver's own members (public, and release-private instance state
> through the G3.6b/P2 capability path), retained public app symbols, and named
> SDK members carried in the release's dynamic interface.

**This does not establish arbitrary dependency reach from replacement bytecode.**
A reference binds only if the release retained it: the dynamic interface is
declared by a kernel prepass at release time, and a private member additionally
requires a grant in that release's capability manifest. Anything outside that
closure has nothing to bind against. Independently, the producer refuses compound
writes, `super`, cascades, `this` used as anything but a path to a member, and
replacement signatures taking parameters — by design, before a patch exists.
"Ordinary Dart patches work" remains too strong.

The closure rule is the boundary; "a self-contained body" was the historical
approximation of it, and it stopped being accurate once retention could be
declared from a kernel prepass. See the widening ladder below, then the frozen
instance surface for what is refused by design.

> **Superseded, 2026-08-13, and it had gone self-contradictory.** This section
> previously said a body may reference *"nothing outside itself — not another app
> function, and not `dart:core`"*, with `=> DateTime.now().toString()` given as
> failing in the bytecode loader. The ladder table immediately below it has
> recorded A0 as **closed on device** since 2026-08-11, with a `DateTime.now()`
> body running on the phone. The statement was stale against its own evidence
> twenty lines later — which is the argument for reviewing a capability boundary
> deliberately instead of letting each rung edit it in passing.

Device gate: 2026-08-11, iPhone 7 / iOS 15.8.8, release `10.0.0+1`, patch 2 —
OLD -> NEW -> relaunch NEW -> rollback -> pristine OLD, with the container's
stamp equal to the installed App's `LC_UUID`. Evidence in
[`engine/route_b/evidence/`](engine/route_b/evidence/).

### The widening ladder

One question per rung, each on device, each through the ordinary `shorebird
patch` path: **can this replacement body bind and execute?**

| rung | probe | status |
|---|---|---|
| **A0** | a minimal named `dart:core` reference | **CLOSED ON DEVICE 2026-08-11** — release 15.0.0+1, patch 1, `DateTime.now()` body runs on the phone. Retention is declared by a kernel PREPASS (not a second build) and the interface travels in the supplement so the patch compiles against it |
| **A** | a top-level replacement calling another public app function | **CLOSED ON DEVICE 2026-08-11** — release 16.0.0+1, patch 1. `routeBValue() => routeBHelper()` runs as `NEW-helper`. The helper is called by nothing in the release and survives only because the interface retains the app library whole |
| **B** | a public instance method, receiver present but UNUSED | **CLOSED ON DEVICE 2026-08-11** — release 17.0.0+1. A synthetic TOP-LEVEL replacement attached to an instance method's `Function` runs: `NEW-B`. No instance-shaped payload needed |
| **C** | an instance method that uses the receiver | **CLOSED ON DEVICE 2026-08-11**, engine `54fb8772`. One-line compiler relaxation (0 or 1 positional args on an entry point) and the EXISTING calling convention already delivers the receiver in arg0. `self.label` runs on the phone. No receiver intrinsic, no new VM ABI |
| **D** | private / library-scoped references | **ANSWERED 2026-08-11.** Two independent walls: a private member nothing calls is tree-shaken out of the `--aot` prepass kernel before it can be named, and — the real one — a synthetic replacement library cannot name another library's private member at all. A replacement CAN carry its own private helpers, which is the workaround |

**Do not reopen delivery, the container, the updater, release identity,
performance or rollback while climbing this.** Those layers are proven, and a
widening probe that starts editing them has misdiagnosed its own failure.

### The producer reaches rung C on its own — CLOSED ON DEVICE 2026-08-11

Rung C was proven with a HAND-WRITTEN replacement, because the entry-point
contract takes a static function and the app declares an instance method.
That gap is closed: engine `3568f73c`, release `19.0.0+1`, iPhone 7. The
fixture says

```dart
class RouteBThing {
  String label = 'NEW-C1';
  @pragma('vm:never-inline')
  String value() => label;      // nobody writes `self`
}
```

and `shorebird patch ios` shipped

```dart
String value(RouteBThing self) => self.label;
```

byte-identical to the hand-packed payload rung C proved. `OLD` -> `NEW-C1` ->
relaunch `NEW-C1` -> rollback `OLD`. Evidence `evidence/lowering_*`.

**Kernel decides meaning; source text only supplies syntax.** The analyzer
reports which accesses are receiver-based, what they resolve to, and where the
identifier starts — so a local `label`, a top-level `label` and `Cls.label`,
which are different Kernel nodes, are never touched. The producer reads the
source only to answer the one question the tree cannot: whether `this.` was
written, since the synthesized `ThisExpression` carries the access's own offset.
Anything else — a call, a setter, `super`, a private member, unusual spacing
around `this` — is refused, not guessed at.

### The call form — CLOSED ON DEVICE 2026-08-11

Engine `ebcf143f`, release `20.0.0+1`, same phone. `String value() => helper();`
shipped as `String value(RouteBThing self) => self.helper();`, and the
interpreted replacement dispatched into the release's own AOT `helper()`:
`OLD` -> **`NEW-C2`** -> relaunch -> rollback `OLD`. Evidence `evidence/call_*`.

Kernel puts an invocation's offset on the identifier exactly as it does a read,
so the lexical edit did not change. What changed is which invocations the
analyzer vouches for: public, zero-argument, receiver-bound.

**Arguments need no gate.** The edit inserts a prefix immediately before the
identifier and copies everything after it verbatim, so positional, named,
generic and nested argument lists cross over untouched. `helper(label)` is two
reported accesses and becomes `self.helper(self.label)`.

A note here previously claimed the AOT kernel cannot be trusted about arguments.
That was measured, but on a probe that compiled without a dynamic interface —
which no release does. `--aot` eliminates a constant-only parameter *only* when
the library is not retained; with the interface a release always declares, the
parameter and the argument both survive. Corrected in the engine README; the
lesson is about probe fidelity, not about Kernel.

**Argument-bearing calls are device-proven too** — engine `8ebaad05`, release
`21.0.0+1`. `String value() => tagged('ARG');` shipped as
`String value(RouteBThing self) => self.tagged('ARG');` and the interpreted
replacement passed its argument into the release's compiled method:
`OLD` -> **`NEW-ARG`** -> relaunch -> rollback `OLD`. Evidence `evidence/arg_*`.

**Both `this.` spellings are device-proven** — release `21.0.0+1`, patches 2 and
3: `this.label` read `NEW-C1`, `this.tagged('ARG')` read `NEW-ARG`, and the
rollback returned `OLD`. Evidence `evidence/this_*`. They are the same Kernel
nodes as the bare spellings but a different lexical edit — `this.` replaced
rather than a prefix inserted — so they were their own items.

`tagged` and not `helper` in that second patch, deliberately: on release 21
nothing names `helper`, so the prepass would shake it out before retention is
declared and the patch would have failed for a retention reason rather than a
lowering one. The lexical edit is identical either way.

### Receiver writes — CLOSED ON DEVICE 2026-08-11

Engine `aa915584`, release `22.0.0+1`. `String value() => slot = 'NEW-SET';`
shipped as `String value(RouteBThing self) => self.slot = 'NEW-SET';`:
`OLD` -> **`NEW-SET`** -> relaunch -> rollback `OLD`. Evidence `evidence/set_*`.
The value shown is the assignment's own result, so a write that silently did
nothing would have read `UNSET`.

A write is the same lexical edit as a read — Kernel puts `InstanceSet`'s offset
on the identifier — and the right-hand side crosses over as source text. A
receiver use inside it is its own access: `label = label + 'Y'` becomes
`self.label = self.label + 'Y'`.

**The compound refusal is derived, not enumerated.** Measured on real Kernel:

```
label += 'X'        SET @240  GET @240     one token, two jobs
count++             SET @269  GET @269
maybe ??= 'Z'       GET @315  SET @315
label = label + 'Y' SET @447  GET @455     two tokens, two offsets
```

So the rule is *two accesses at one offset*, which covers compound assignment,
increment and if-null uniformly — including forms nobody has enumerated — and
leaves the legitimate self-referential write alone. Without it the producer
would emit `self.self.label`.

Supported so far: `label`, `this.label`, `helper()`, `this.helper()`, the same
calls with arguments, and `slot = expr` / `this.slot = expr`. Refused: cascades, `super`, setters, private members,
and any access kind the producer does not recognise.
`probes/lowering_matrix.sh` pins all of it against real Kernel, 17/17;
`probes/lowered_forms.sh` runs seven spellings end to end on the host, 14/14.

### The instance surface, FROZEN 2026-08-11

> Superseded for a release with an analysis version 29 cell: see ["What a patch may
> change"](#what-a-patch-may-change-analysis-version-29).

Widening stops here. Not because the next rungs are hard, but because the ones
after this one stop being the same kind of problem.

Everything above is one transformation: **rewrite the receiver, preserve the Dart
expression.** Kernel says which identifier is receiver-bound and what it resolves
to; the source supplies the syntax; the producer inserts or replaces a prefix at
one offset and copies the rest verbatim. Nothing reconstructs Dart semantics,
which is why arguments, named arguments and nested expressions cost nothing to
support — they were never interpreted.

#### Supported, for an instance target

| form | example | lowered |
|---|---|---|
| public read | `label`, `this.label` | `self.label` |
| public call | `helper()`, `this.helper()` | `self.helper()` |
| public call with arguments | `helper('a', b: f(1))` | `self.helper('a', b: f(1))` |
| simple public write | `slot = expr`, `this.slot = expr` | `self.slot = expr` |
| receiver use inside an argument or RHS | `helper(label)` | `self.helper(self.label)` |
| the replacement's own private helpers | | carried in the payload |
| release-private instance **read** | `_secret` | `self._secret`, granted via G3.6b/P2 |
| release-private **getter** call | `_codePatch` | `self._codePatch`, granted via G3.6b/P2 |
| a target method **on a private class** | any of the above, inside `_Foo` | receiver written as `_Foo self`, resolved by `--resolve-private-names-in-library` (G3.6c, G3.6e) + `class: '_Foo'` retention (G3.6d) |
| a target method with **its own required positional parameters** | `tagged(String x)` | `tagged(Self self, String x)` — G3.7, patch `0006`. Device-proven on releases 37 and 38 |

All device-proven; see the rung sections above for engine, release and evidence.
The private read closed on release `31.0.0+1` patch 2, 2026-08-13: the producer
emitted exactly `String value(RouteBThing self) => self._secret;` and the phone
displayed `NEW-PRIV` (`evidence/releases/31/`, commit `c7661317`).

G3.7 closed on device 2026-08-13, all four of its shapes: release 37 proved a sole
positional `String` transfers and is observable in the replacement body; release 38
proved two arguments arrive **in declared order keeping their types** (`PARAM-a-7`,
where a transposition renders the visibly wrong `PARAM-7-a`), with the sibling
method `paramValue` unmoved as the per-method-replacement control. Its `named` and
`opt` arms were **refused at patch time on device**, exit 70, no container, each
citing its own parameter shape rather than "not in the interface"
(`evidence/releases/37/verdict.txt`, `evidence/releases/38/verdict.txt`;
gate `plans/G3.7-param-abi-device-gate.md`).

**READ, not access.** A private **write** (`_secret = x`) has NOT been
device-proven and this row must not be read as implying one. The target's release
never reads `_secret` either, which is what made it a real test of retention
rather than of use.

#### Refused by design — not "not yet"

| form | |
|---|---|
| compound writes | `+=`, `-=`, `++`, `--`, `??=` |
| `super` GETTERS and SETTERS | `super.x`, `super.x = …`. A zero-argument `super.foo()` is HOST CERTIFIED under narrow-v1 (see below) but reaches no shipped release, because no published cell implements it |
| private **method** calls taking arguments | `_hidden('x')` — host-proven only. Private reads and private GETTER calls are supported and device-proven; a getter is a `Procedure`, so this is expected to work, which is exactly why it needs measuring rather than assuming |
| cascades | `this..foo()` |
| `this` used other than to reach a member | passed, captured, stored |
| unusual `this` spacing | `this . label` |
| a replacement whose signature takes NAMED parameters | the `ArgumentsDescriptor`'s names must match and that is unexercised |
| a replacement whose signature takes OPTIONAL positionals | their defaults live in the AOT function the replacement stands in for, and nothing carries them across |

#### `super.foo()` — narrow-v1

**Status, 2026-11-15.**
- **Earlier stack:** device-proven in D-SUPER-2C (see the table at the top).
- **Flutter 3.47 stack:** 0017 is in the Dart lineage (PR #5). A patched
  `initState` calling `super.initState()` ran on an iPhone 7 from a local test
  cell built from that lineage. See
  [`engine/route_b/evidence/ios_shapes_2026_11_15/RESULT.md`](engine/route_b/evidence/ios_shapes_2026_11_15/RESULT.md).
- **Published, 2026-11-16:** cell `5f6efd98` (engine `d0714887`, Dart
  `b4671ab7`) carries 0017, and so does the cell that replaced it the same day,
  `aab9fd07` (same engine, newer compiler tools). Through `aab9fd07`, a patched
  `initState` calling `super.initState()` ran on an iPhone 7
  ([`ios-cell-aab9fd07`](engine/route_b/evidence/ios-cell-aab9fd07/RESULT.md),
  edit p05), and again through the cell that replaced it,
  `2fc41d3f` (same engine, newer analyzer;
  [`ios-cell-2fc41d3f`](engine/route_b/evidence/ios-cell-2fc41d3f/RESULT.md),
  the `aab9fd07` sequence repeated). The previous cell `82fc78a8` predates 0017
  and refuses it.

### What a patch may add (cell `2fc41d3f`, analysis version 17)

> Superseded for a release with an analysis version 29 cell, which takes classes,
> variables and files too: see ["What a patch may
> change"](#what-a-patch-may-change-analysis-version-29).

A patch is a set of replaced bodies. From the cell `2fc41d3f` it may also carry
members the release does not have, as helpers of the replaced code:

- **A top-level function or getter, public or private** (analysis 16, PR
  #193), when everything that calls it is part of the patch (a changed member
  or another helper the patch carries) and it is in the same library. It is
  refused when something outside the patch calls it, when it is torn off, or
  when it is a setter, an operator, an extension member, abstract or external,
  or declared in a `part` file. A private name must also be unique in its
  library. On an iPhone 7 only the private form was run, as edit h1: a new
  `String _greet(int n) => 'N$n';` called from `_increment`. The public form
  (edit p28's shape) is accepted by the analyzer (`added_helper.sh`,
  `public_helper` arm) but was not run on the device.
- **A private instance method of an existing class** (analysis 17, PR #194),
  lowered with the receiver as its first argument. The analyzer requires that
  the class exists in the release and is not a mixin or an enum; the method is
  an instance method (not static, a getter, a setter or an operator), is not
  abstract or external, is private, overrides nothing and is overridden by
  nothing (checked in both the release and the patch kernels), has a name no
  other declaration of its library uses (top-level, class member, constructor,
  extension member or extension type member), and is not in a `part` file. It
  must be called only from changed or carried members of its own class, on
  `this` (implicit or explicit): a call on another receiver, a tear-off, a
  read as a property, a `super` call, a dynamic access that could reach it, or
  a local variable, parameter or local function of the same name in a calling
  body is refused. Run on an iPhone 7 as edits m1 (`_HomeState._label()`) and
  m2 (a new `_HomeState._bump()` that calls the existing `_increment()` and
  writes a field).

The cell that replaced `2fc41d3f`, `a6a48cf6` (2026-11-17), has the analysis
version 21 analyzer (PRs #217 and #219: `inlined` operator references,
`signatureTypes` and `enclosingScope`, described below). What a patch may add
is unchanged from `2fc41d3f`. The iPhone run through `a6a48cf6` (2026-11-19,
[`ios-cell-a6a48cf6`](engine/route_b/evidence/ios-cell-a6a48cf6/RESULT.md)) was
partial, so the cell is not device-qualified: a class member naming its own
class's statics and the inlined operators showed their new values, but the
extension form was refused (a replacement does not pass the extension's
receiver), the combo patch silently dropped an edit to a path dependency (#251),
and nine of eleven patches were published with the snapshot check skipped for a
for-in false positive (#247). The promotion chain is in
[`PROMOTION_a6a48cf6.md`](evidence/r12-linux-ci/PROMOTION_a6a48cf6.md).

The cell that replaced `a6a48cf6`, `54117a2f` (2026-11-19), has the analysis version 23
analyzer (PRs #247 and #256): a for-in names its receiver class, read from the loop the
VM lowers it to, so a List loop is no longer refused over `ObserverList.get:iterator` and a
patch can be published with the SDK kept check on. What a patch may add is unchanged from
`a6a48cf6`. The iPhone run through `54117a2f` (2026-11-19,
[`ios-cell-54117a2f`](engine/route_b/evidence/ios-cell-54117a2f/RESULT.md), evidence in PR #259): the SDK kept check stayed on with no override and three rollbacks passed; the release `1.0.0+71` and all the patches were built and run on CLI `f66e3c21`, and every step passed except e1b (an extension getter published with a truncated target name), whose patch the device refused (target missing, no crash, marked bad). #257 fixes it, and e1b alone was re-run on `37a0434b` and passed (patch 13, 1 of 1 applied, `stars=*3*` on both boot launches). The other patches were not rebuilt on `37a0434b`, so the device evidence on the pinned CLI is that one patch; #257 touches only the extension-member selector path. Limits: the patches were unsigned (the CLI's P7 patch signing has not landed) and #254 was not exercised. With those limits the cell is device-qualified. The promotion chain is in
[`PROMOTION_54117a2f.md`](evidence/r12-linux-ci/PROMOTION_54117a2f.md).

The cell that replaced `54117a2f`, `a377ecb7` (2026-11-22), is over a new engine, `e737ede3` (Flutter 3.50, Dart
`0cd04a77`), and carries that engine's compiler archive. It is not a re-cell of `d0714887`: the engine, the Dart SDK and the
selector all moved. The device evidence of `54117a2f` on Flutter 3.47 does not carry to a new engine, so the cell was run on a device: an iPhone 7 (iOS 15.8.8) run on 2026-11-22 through CLI `64a64473`: release `1.0.0+72` and 12 published patches each showed their values (combo, trio, h1, m1, m2, s1b, s1, i1, i2b, i2, e1b, p16), 9 patch attempts were refused before upload for the expected reasons, and three rollbacks fell back as expected (the last one ended on patch 11, e1b, which published and passed on the first try); no launch failed and no patch was refused by the device. Limits: the patches were unsigned, #254 (await on a `TickerFuture`) was not exercised, and it is one CLI, one device and one app version. The record is
[`ios-cell-a377ecb7`](engine/route_b/evidence/ios-cell-a377ecb7/RESULT.md). The promotion chain is in
[`PROMOTION_a377ecb7.md`](evidence/r12-linux-ci/PROMOTION_a377ecb7.md).

The cell that replaced `a377ecb7`, `f2458551` (2026-11-22), is over engine `09c6f422`: the same Flutter 3.50 source and Dart `0cd04a77` as `e737ede3`, with
the updater in `DEPS` moved to `64a458f0` (mirror #10 and #11). Its compiler archive is that engine's own (`1edabab1`). The unsigned iPhone 7 run on this cell (2026-11-22, with limits; 
[`ios-cell-f2458551`](engine/route_b/evidence/ios-cell-f2458551/RESULT.md)) repeated the `a377ecb7` run step for step: 12 patches published, 9 refused, 3 rollbacks, no launch failed. The record lists the differences; no syslog line separates the new updater from the old, the installed binary does. A signed run followed the same day ([`ios-signed-f2458551`](engine/route_b/evidence/ios-signed-f2458551/RESULT.md)): signed patches verified and applied on the phone, and a wrong-key patch forced past the CLI was rejected on the phone. The promotion chain is in
[`PROMOTION_f2458551.md`](evidence/r12-linux-ci/PROMOTION_f2458551.md).

### A class or extension member's own statics (class scope)

A class or extension member is carried as a top-level function, so an unqualified
`k` that meant the class's `static k` would be looked up among top-level names,
and a same-named top-level `k` would win with no diagnostic. The analyzer
reports `enclosingScope` for each class or extension member the patch carries:
every use of an own static written without a qualifier, placed from the front
end's token stream, and the producer writes `Class.` in front of it. What it
cannot place it refuses: a class type parameter in an instance body, an own
static spelled inside a folded `const` collection or constructor call, a
parameter or local named like a static, an annotation naming one, a mixin
application copy, an instance member of an extension type, and an entry whose
name a carried helper also spells. The refusals over `const` arguments are broader than
the hazard (they refuse even with no top-level twin); write `Class.name`.

**Extension instance members (analysis 22).** Kernel compiles `String get stars
=> glyph * this` in `extension Stars on int` to the static `Stars|get#stars(int
#this)`, which is the key the release's snapshot and the replacement's selector
use, so a replacement is the top-level `String stars(int self) => Stars.glyph *
self` and needs no engine change. The analyzer reports `extension` and
`receiverType`, and `this`, `$this` and `$a$this$b` become `self`/`${self}`. A
call of a sibling made as `sibling()` or `this.sibling()` is written
`Stars(self).sibling()`, so it cannot resolve to another extension in scope. A
call on something built from the receiver (`this..m()`, `this?.m()`,
`(this + 1).m()`) is not rewritten and is refused. Also refused, with the
reason: a generic extension, an unnamed or private extension, an extension type,
an on-type that is not a public class of dart:core or of the target's library, a
setter or operator, optional or named parameters, member type parameters, a
tear-off of a sibling, a member that spells the extension's own name as a
parameter, local or value (it would capture `Stars(...)`/`Stars.`), a key with
no `lowering` or whose lowering names no extension, and any document older than
22. A refusal of an extension member on an older cell comes from that cell's own
analyzer; the producer never sees an `extension` field below 22. Nothing here
was run on a device.

**For-in receivers (analysis 23).** `for (final s in shapes)` asks the runtime
receiver for `iterator` by selector, so the per-release check asks every class
that can be that receiver whether its snapshot has compiled code for it. Up to
22 that was every `Iterable` of the release, so a loop over a `List` was refused
whenever some other `Iterable` (Flutter's `ObserverList`) had no compiled
`iterator`. From 23 the analyzer names the class of the iterable's static type
(`receiverLibrary`, `receiverClass`) on the `Iterable.get:iterator` reference
only, and the CLI asks only that class's subtypes for `iterator`, which still
include every `List` the app wrote, mixin applications included. Only that one
question narrows: the loop's `Iterator.moveNext` and `Iterator.get:current`
references, and the VM classes measured on the device for `iterator`, are
checked as before, so a loop over a `List` can still be refused by them. An
iterable typed `Iterable` itself, `dynamic`, nullable, `FutureOr`, a type
parameter or an extension type names no receiver and is checked as before, and
so is a class the release's snapshot does not hold. A refusal names the
receiver ("`Iterable.iterator` over a `List`").

**Awaits and other implicit `then` calls (analysis 24).** The VM awaits a `_Future`
without calling `then`, but calls the `then` of any other `Future` by selector
(`_SuspendState._awaitUserDefinedFuture`), so `await controller.forward()` (a
`TickerFuture`) needs a `then` the release may never have compiled (#254). The same
`source.then` is made by `_Future._chainForeignFuture`, which a `return e` in an
`async` body, `Completer.complete(e)`, `Future.value(e)` and a callback that returns a
foreign `Future` all reach, and by `Future.wait`, `Future.any`, `Stream.fromFuture`,
`Stream.fromFutures` and `Future.asStream` (checked against the Dart SDK sources of the
3.50 engine). From 24 the analyzer reports as `Future.then` (`dart:async`): each
`await`; a `return e` in an `async` body; `Completer.complete`, `Future.value`,
`Stream.fromFuture`, `asStream`, `ignore()` and `onError(...)` (called or torn off) with
that operand; and `Future.wait`, `Future.any`, `Stream.fromFutures` and the `.wait`
extensions of iterables and records (no receiver). `receiverClass` names the operand's
static type when it is a `Future` subtype (`TickerFuture`). For a class or interface
that is not one, the analyzer asks the patched component's classes and, when the
release's kernel carries its platform, the release's too (a class the patch deletes or
renames still runs in the release): it reports one entry per class that is a subtype of
both it and `Future` (`Pingable`, with `class Slow implements Pingable, Future`, names
`Slow`), and nothing when there is none (a `Model`). When the release's kernel cannot be
asked, or holds a class of that name under another library URI, the entry is not
narrowed. `Future`, `FutureOr`, `dynamic`, `Object?`, a type parameter or an extension
type is asked of every `Future` the release allocates, the same as an explicit `.then`.
An operand that cannot be a `Future` (`int`, `String`, `Null`, a record, a function)
reports nothing, and the lowered `await for` (`_StreamIterator`) is skipped. A refusal
is therefore possible for an `await` on a `Future` in a release that allocates a
`TickerFuture` without a compiled `then`, and awaiting is no longer offered as a way
around a refused `.then`. Releases built since #291 name `Future.then` so that they
compile it on every `Future` subtype they allocate (#289), and since #295 they name
`catchError`, `whenComplete` and `timeout` as well; the snapshot is still asked. An `await` entry is asked like an explicit `.then`, which
includes `_Future.then`, though awaiting a `_Future` never calls it; a release that
compiled no `_Future.then` is not realistic (the framework calls `.then`), and the
old-cell gate leaves `_Future` out only because it asks about the hazard alone.

**Awaits of a `_Future` (analysis 25).** An `await` (or `return`, `Completer.complete`,
`ignore()` and the other chains above) whose operand is provably a `_Future` is reported
with `receiverClass` `_Future` instead of the plain `Future.then`. Provable means a
call resolved statically to an `async` function, static method, extension method or
`super` method (an `async` body always returns a `_Future`; not a `super` call in a
mixin, whose target is the `on` type's member, not what the class runs), or one of the
`Future` constructors that build a new one and chain no computation's result:
`Future.value` (its argument is reported as its own entry) and `Future.delayed` with no
computation. `Future.microtask`, `Future()` and a `Future.delayed` computation are not
narrowed: the `_Future` completes with the computation's result, and a `TickerFuture`
result has its `then` called. `Future.sync` is not narrowed: it returns the
computation's own `Future` when that is one. Awaiting a `_Future` never calls `then`, so the
entry asks only for what every release has, and a release that allocates a
`TickerFuture` with no compiled `then` (cut before #291) no longer refuses `await
fetch()`. Not narrowed: an interface call (`obj.fetch()`, since an override may return
another `Future`), a variable, parameter, field or tear-off call, and a non-`async`
function that returns a `Future`; those are reported as in 24. This is an analyzer-only
change: `routeBCompatibilityRevision` does not move. A patch is analyzed by the compiler of
the cell its release was built on (the patcher resolves the compiler by the release's
recorded `provenance.engineRevision`, which is that cell), not by the supported cell. So
only releases cut on a cell that carries analysis 25 (`e987fc45` and later) gain the
narrowing; a release cut on `c9208259` or an older cell of the same engine keeps the
analyzer of its own cell, and a patch to it is analyzed as in 24. The release's own
retention checks still decide every patch. The
CLI learns version 25 (`knownRouteBAnalysisVersions`) before the cell that writes it is
minted.

**Callbacks (analysis 26, #278).** The VM also calls `then` on what a callback
returns when that is not a `_Future`: `Future.then`, `catchError`, `whenComplete`
and `timeout(onTimeout:)` (`_propagateToListeners` and `_chainForeignFuture`),
`Future.delayed`, `microtask`, `sync` and `Future()` computations, `Future.doWhile`
and `Future.forEach`, and `Stream.asyncMap`. From 26 the analyzer reads each function
argument of those calls (also on a `Future` subtype). An `async` closure reports
`receiverClass` `_Future`, which needs nothing; any other callback reports what its
function type returns, as an `await` of that type does: `() => ticker` names
`TickerFuture`, a callback returning `FutureOr`, `dynamic`, `void` or a type parameter
is reported with no narrowing (every `Future` the release allocates), and an `int` or a
`Model` reports nothing. The kept check then asks the release as for an `await`: a
refusal names `Future.then` and the receiver. Since #291 an iOS release names
`Future.then`, so a non-narrowed entry passes wherever the snapshot compiled `then` on
every `Future` subtype it allocates, which is the default; a release cut before that
and a patch whose callback returns a `TickerFuture` are refused, as for an `await`.
This is an analyzer-only change: `routeBCompatibilityRevision` does not move, and it
reaches releases only through a new cell whose `route_b_analyze.aot` carries 26 (CLI
first, as for 24 and 25). A cell below 26 still cannot see callbacks (the old-cell
gate above still asks about `await` only).

The handler of `Future.onError` (the `dart:async` extension) is a callback too. A
tear-off of any chaining member (`final w = f.whenComplete; w(() => t)`,
`Future.delayed`, `microtask`, `asyncMap`, the `Future()` constructor) cannot be
followed to the call that passes the callback, so it reports the entry with no narrowing.
Any callback whose type is not an interface or function type, or is a bare `Function`,
is reported with no narrowing as well. A callback written `=> voidCall()` (type `void`), such as
`.then((_) => setState(...))`, adds an entry with no narrowing, which passes on every release
since #291; a block body that returns nothing adds none.

**Futures handed to the SDK (analysis 28, #278).** Checked against `stream_impl.dart`,
`stream_controller.dart` and `stream.dart` of the 3.50 engine, three more `dart:async`
APIs call a member of a `Future` the patch hands them. `sub.pause(signal)` calls
`signal.whenComplete(resume)`, so from 28 it reports `Future.whenComplete` for `signal`
typed as an `await` types its operand (`pause(ticker)` names `TickerFuture`, an `async`
call names `_Future`, `pause()` and `pause(null)` report nothing). The `onCancel` of
`StreamController(...)`, or one assigned to a controller's `onCancel`, is chained with
`whenComplete` when it returns a `Future` (`_StreamController._recordCancel`), and, while
an `addStream` is active, handed to `result.whenComplete(onCancel)`, whose listener calls
its `then`; so it is read as a 26 callback for both `whenComplete` and `then`. `StreamController.broadcast` ignores
what its `onCancel` returns and reports nothing; an assignment to `onCancel` is reported
whatever the controller, since the setter is the same interface member. `Stream.pipe`
calls `then` on what the consumer's `addStream` returns, which the call does not show, so
it reports `Future.then` with no receiver. A tear-off of `pause`, `pipe` or the
`StreamController` constructor reports with no receiver. From 28 a `super` call or
tear-off is read too, for these and for 24's and 26's members (`super.pipe(c)`). The CLI
believes a receiver only for a `_Future` on `then` (25), so a `Future.whenComplete` entry is
asked of every `Future` subtype the release allocates, whatever its receiver: never a
narrower answer. `whenComplete` is checked against the snapshot like `then` (#295).
Analyzer-only, like 26 and 27: `routeBCompatibilityRevision` does
not move, the CLI knows 28 first, and only releases cut on a cell that carries 28 gain
it.

**Not covered.** SDK or package code that calls `then`, `catchError`, `whenComplete` or
`timeout` on a future it was given is not reported beyond the APIs above: the analyzer sees
only the body's own spelling. A call by name on a `dynamic` receiver is reported only as a
`dynamic` selector, and `super.asStream()` or `super.ignore()` is not narrowed to a
receiver. `dart:io` (`IOSink.addStream`, sockets) has not been read for this. That includes `FutureBuilder(future: ticker)` and a
`StreamSubscription` class of the patch's own whose `cancel()` returns a foreign `Future`,
which the SDK chains with `whenComplete` (`first`, `firstWhere`, `addStream`, ...). Nor
is a callback passed to a function value whose tear-off is outside the patch: a
function-typed parameter (`w(() => t)`), or a field unchanged code assigned (`late final
w = f.whenComplete`) when only a method calling it changes; the tear-off is reported where
it is written, so the patch carries no entry for it. What covers these is the release: since
#291 and #295 it names those four members so that it compiles them on every `Future`
subtype it allocates. A patch can still reach a missing one this way in a release cut
before #291, or for a subtype only the patch allocates.

**Class abstractness from the release kernel (analysis 27).** The per-release kept
check asks every class that can be the runtime receiver of an SDK member. The snapshot
profile does not mark a class abstract, so the CLI used to infer it: a class counts as
concrete when the release allocates it, when it is a leaf, or when it is a `dart:` class
the VM allocates with no stub (`routeBVmFixedIdClasses`) and is not in the pinned list of
abstract SDK bases (`routeBSdkAbstractBases`). A class allocated only inline by the VM
(`_GrowableList`, `_List`, `_Closure`, typed data) is a leaf today; an SDK change that
made one a base class would have been asked as concrete or skipped by a list nobody
re-read. Analysis 27 reports the release kernel's own `Class.isAbstract` as
`releaseSdkClasses` (`abstract` and `concrete`, each a sorted list of `library#Class`,
`dart:` libraries only; `null` when the release kernel has no platform to read). The kept
check then drops a class the kernel says is abstract, including an abstract leaf, which
the heuristic always asked. Allocation evidence still decides whether a concrete base
class has instances (the kernel says nothing about that), a class seen allocated is asked
even if the kernel calls it abstract, and a class the kernel does not name keeps the
heuristic, so every disagreement stays on the conservative side. A `dart:` fixed-id class the kernel calls abstract that the pinned
fixed-id abstract list does not know is not believed (the VM allocates it, so the
lists are out of step with the SDK), and a document that lists a class as both abstract
and concrete is refused. Only `dart:` classes are reported; `package:` classes keep the
heuristic (a leaf is asked, a base class only when allocated), which over-asks. The
pinned lists remain
for a document below 26. This is an analyzer-only change: `routeBCompatibilityRevision`
does not move. A patch is analyzed by the compiler of the cell its release was built on,
so only releases cut on a cell that carries analysis 27 gain it; the CLI knows 27
(`knownRouteBAnalysisVersions`) before that cell is minted, and a new cell mint is needed
to ship it.


A cell below 24 cannot see any of this, so the CLI refuses its patches (unless
`--allow-unchecked-sdk-calls`, or when the release has no readable interface) only when
the release's snapshot shows the hazard (a `Future` subtype other than `_Future` with
no compiled `then`); otherwise they are unaffected. The analyzer is in the cell
(`route_b_analyze.aot`), so analysis 24 (and 25) reaches a release only through a re-cut
cell;
the engine and the rest of the compiler archive do not change.

A cell whose analyzer writes version 24 needs a CLI that knows 24: an older CLI
refuses an analysis version it does not know, so with such a cell it refuses
every Route B patch until the CLI is upgraded. Ship the CLI first, then the
cell.

**Rollout.** The analyzer always writes `enclosingScope` (`{}` at minimum). A
document without it comes from a cell built before this change, and a class or
extension member cannot be shown safe without it, so such a target is refused
with "Re-cut the release". Every release already cut keeps the analyzer in its
cell, so patches to class and extension members on those releases are refused
until the release is re-cut with a current toolchain. Top-level functions are
unaffected.

### A patch may only name what the release kept (analysis version 18)

A replacement is compiled against the release's whole import kernel, so it
compiles any symbol it names. It runs against the release's AOT snapshot, and
the bytecode loader resolves every library, class, field and function by name and
aborts the process when one is missing (`bytecode_reader.cc`: `Unable to find
library`, `class`, `field`, `function`). Seam 6 attaches before `main`, so that
is a boot abort. Until analysis 18 nothing checked this: a dependency API the
release never called was refused by accident (the patched kernel shows its
closure as new classes), and a framework or SDK symbol the release never named
was not refused at all.

From analysis 18 the analyzer reports, for every member the patch would carry
(changed, carried, or a helper), the external symbols its body names:
`externalReferences`. The CLI then asks the release's own files, and refuses the
whole patch before anything is uploaded when a symbol is not shown to be kept:

| the symbol | kept when |
|---|---|
| public, in a library the interface lists whole (`library:` alone) | always |
| a member the interface names (`library:`, `class:`, `member:`): SDK members, framework and dependency members the release's own code named | the item is present |
| a class | a `class:` or `can-be-used-as-type:` item names it |
| a bare `class:` item (older generators) | the class and its public members |
| an instance member of a non-`dart:` class | the interface records the member (or its class item is bare, or its library is whole): an unnamed one loads but throws `NoSuchMethodError` when called, which is refused at patch time |
| private, and spelled by the patch | the capability manifest granted it (as for every private reference); a private class named as a type is also kept by an interface item for it |
| private constructor | not decided here: analysis 12's per-method release evidence decides whether a patch may construct it (the manifest withholds every construction, so asking it would refuse `createState() => _HomeState()`; the sweep arm found this) |
| private, and named only by a constant | the interface item for it is present |

**A patch that uses a widget or framework API the release never used is refused.**
That is the commonest consequence: after this lands, adding `Padding(...)`,
`Icon(...)`, `Theme.of(context)`, `EdgeInsets.all(8)` or `Navigator.of(context)
.push(...)` to a release whose own code never called them is refused, with the
symbol named and "cut a new release whose own code uses it". Evidence, from the
real loader (`probes/retention_loader.sh`, a dependency package standing in for
Flutter, one arm per kind of reference; Flutter itself was not run here):

| a body that names | loader | check |
|---|---|---|
| a class the release never used | aborts: `Unable to find class` | refused |
| a constructor, static, static field or top-level the release never named | aborts: `Unable to find function` / `field` | refused |
| a static or top-level the release reaches but never names (the AOT compiler inlined it) | aborts | refused |
| an instance member of a class the release kept, never named (field, getter, method) | loads; throws `NoSuchMethodError` when called (runs wrongly) | refused |
| a `dart:` instance member the release never called (`'abc'.toUpperCase()`) | loads; throws `NoSuchMethodError` when called | accepted: **known gap** |
| an extension getter, setter or tear-off (`Ext|get#x`) | aborts when the release lacks it | accepted only when the release's snapshot profile holds it with code, else refused |
| a local variable whose declared type is a class the release never used | loads | accepted |
| the same with `never-inline` on it | aborts | refused |
| a class the release allocates but never names, with a member it calls virtually (`(pick() as Circle).name()`) | binds | **refused anyway** |

The last row is the check's one measured conservatism, stated rather than hidden:
the snapshot has that class, but nothing at patch time says so (the interface is
the only witness), so it is refused as "never used in the release's own code". A
framework class that other framework code allocates (`Padding`, built inside
Material widgets) may be one of them. No static, top-level, constructor or field
arm bound without being named. Closing the class gap would take the release's AOT
kernel at patch time, which the CLI does not have; it is not done here.

The reason names the symbol, says the release never used it in its own code, and
says to cut a new release that uses it. Fail closed: no readable interface, a
body the analyzer could not walk, or a member the analysis recorded nothing for,
refuses.

What this does NOT check, so a pass is not read as more than it is:

- an instance member of a `dart:` class (`s.substring(1)`). **Known gap:** it
  binds by selector and the release generator leaves it out of the interface on
  purpose, so an SDK instance method the release never called can throw
  `NoSuchMethodError` on a device (measured: `sdk_instance_unnamed`). Refusing
  it would need the generator to retain SDK instance members, which costs
  every release code size (see `fw_use_binding.sh`'s `sdk-instance` arm);
- a reference the compiler adds that no source token names (interpolation,
  `for`, `async`), and `dart:_` libraries;
- an extension member (`list.firstOrNull`, `Ext|get#x`): no interface lists one
  (the generator skips `#` names), so the check asks the release's snapshot
  profile instead: it is kept when the profile holds a top-level function of
  that name, in that library, with code. A release that never called it (or
  marked it `vm:entry-point`, which also retains it) is the other case, and an
  unreadable profile refuses. This covers SDK extensions as well. An unnamed
  extension is named by its position in the library (`_extension#0|get#x`); a
  patch cannot add an extension, and the analysis refuses carrying one, so
  the position cannot shift under the name;
- the declared type of a local variable: measured to load without the class
  (`local_type_only`); an assignment or cast to it is a type node and is checked;
- that a kept symbol has code in the snapshot. Retention is not compilation (see
  `super0/s2b1e/`); this answers "can the loader find it", not "was it compiled".

The walker also reads type-parameter bounds and an async function's emitted value
type, as the release generator's collector does. It is the one piece of this that
needs the engine's `package:kernel`, so no CI job can run it; the CI tests cover
the matcher and the producer, and the host probes cover the walker, including an
invariant arm (`unchanged_release_sweep`): the release's own members, analyzed as
if carried against themselves, must all be kept.

Where it lives: the analyzer states the facts, because only it can read a kernel;
the CLI decides, because only it holds the release's interface and manifest
(`route_b_retention.dart`; the same split as private accesses, analysis 7, and
private constructions, analysis 12). The patcher asks before the coverage verdict
so a dependency API is named for what it is, and the producer asks again for the
members it carries (a carry can add members after the first analysis). A release
whose compiler cell predates analysis 18 cannot be checked: the patch is built as
before and the CLI says so at detail level, not as a warning (every older release
would print it on every patch, and nothing the developer can do changes it). This
takes effect for a release only once a cell with the version 18 analyzer is
minted and that release is cut on it. Host evidence: `probes/retention_check.sh`
and `probes/retention_loader.sh`.

Still refused, before anything is uploaded, with the reason named:

- a **public** new instance method (outside code can call it by name, for example
  `jsonEncode` calls `toJson`; run as edit r1, exit 70);
- a new private name that another member of its library already uses, even in
  another class (run as edit r2, exit 70);
- a new top-level function that something outside the patch also calls, a new
  class, a new field, and the other shapes listed as refused in `PARITY.md`.

The cell `aab9fd07` and earlier refuse every new member. Not exercised on a
device: a patch whose added method is reached only by a tap, a new method on a
class other than `State`, and an obfuscated release.

The text below was written before D-SUPER-2C and describes the rule; its
"no release" applies today only to the published 3.47 cell.

**No published release can use this today.** The producer carries a zero-argument
`super.foo()` only when the resolved compiler cell implements
`routeBDirectSuperDualKernelV1`, and no published cell does — so every shipped
release still refuses, exactly as the row above says. What follows describes
certified host behaviour, not a user-visible capability.

The rule, and every clause of it is a measured boundary rather than a
preference:

> A zero-source-argument `super.foo()` is carried only when the RELEASE version
> of the same method already direct-called a target with the same semantic
> provenance.

    analyzer (patched AOT)   the site exists, and the target it authorizes
    patch source             what the developer wrote — argument presence
    patched no-AOT kernel    the compiler's own verification of both
    release import kernel    what the emitted bytecode binds against

Three provenance fingerprints — analyzer, patched verifier, release binder —
must agree, and the emitted `DirectCall` names the RELEASE procedure.

Why each authority is where it is:

* the AOT kernel cannot answer what was written: TFA rewrites
  `super.tag('a', 7)` to zero arguments there (`super0/s2b0/`);
* a call SITE offset is not a cross-version identity, and using one as such
  produced silent wrong semantics on a byte-aligned specimen
  (`super0/s2b1site/`);
* a target's canonical owner is renamed by AOT mixin deduplication, so only
  `fileUri | fileOffset | name | kind` crosses the boundary (`super0/s2a/`);
* retention is not compilation: a mixin-application clone can be retained by
  name with no AOT code, and a `DirectCall` to it aborts the app at
  `compiler.cc:1152` (`super0/s2b1e/`). The same-method evidence rule is what
  keeps that unreachable.

Still refused, and unexercised: arguments, getters, setters, generics. Since
Dart lineage PR #5 the compiler also refuses a target that is not a concrete
method in either kernel, and requires the entry point's receiver class to be
the origin class (a `dynamic` receiver is cast to it at run time).

#### The boundary, stated once

> **If one source token requires more than one semantic receiver operation,
> refuse it.**

That is what the "two accesses at one offset" check enforces. It is a product
boundary, not an implementation limit, and it should be defended rather than
chipped at.

`slot += f()` is not `self.slot = self.slot + f()` unless you have proven
evaluation order, the number of getter and setter invocations, operator
dispatch, and the value the expression yields. `slot++` and `++slot` differ in
result. `slot ??= f()` must short-circuit both the right-hand side *and* the
write. Overloaded operators complicate the read/operate/write sequence again.
None of that is transport; all of it is reconstruction.

So if compound writes are ever needed, they are **a new lowering subsystem with
explicit semantics per Kernel shape** — not another case in the lexical editor.
`super` is separately different: there is no textual equivalent once the method
becomes a synthetic top-level function, and `self.foo()` would re-dispatch into
the override. It needs the Kernel-resolved superclass target driving a
representation the payload does not currently have.

**Let real patch demand decide which earns a design.** The surface above is
already broad enough to run Route B against representative real-world patches,
and what those block on is better evidence than what a ladder suggests next.

> One loose end, deliberately not spent on: the analyzer's refusal text for a
> compound write still reads *"cannot rewrite as a single edit"*, which sounds
> like a limitation rather than a boundary. Rewording it changes the cell and so
> costs a mint; fold it into the next mint that happens for another reason.

### A new class in a patch — host results and cost (go/no-go)

> The study that came before ["Adding a class"](#adding-a-class), kept for its
> measurements. "The analyzer refuses a new class" is no longer so.

Question: can a patch module declare a NEW class, and what does the release pay
for the interface that makes the interesting case work? Host only; no device was
touched. The design is in `new_class_feasibility.md` (not checked in); this
section records what the checked-in scripts show.

**Probe:** `probes/added_class.sh`. It is hand-built: the analyzer refuses a new
class and the producer cannot slice one, so each arm hand-writes the replacement
library, compiles it with the cell's `dart2bytecode`, packs it with the CLI's own
container writer and runs it on a runtime that attaches. It measures what the VM
and the release interface allow, not what the CLI can emit.

```sh
OUT=$HOME/shorebird-engine/flutter-350/engine/src/out/host_release_arm64_ddm \
CLI_PKGS=<package_config.json resolving package:shorebird_cli> \
  selfhost/engine/route_b/probes/added_class.sh selfhost/engine/route_b <cell zip>
```

| arm | release interface | tabled | untabled |
|---|---|---|---|
| `class _Pt` (extends Object, field, const ctor) | any | works (`PT7`) | works (`PT7`) |
| `RbFresh extends RbBase` | `extendable` + `can-be-overridden` for `RbBase.name` | works (`FLD`) | works (`FLD`) |
| the same class | neither section | process abort, `object.cc: unreachable code` (exit 134) | RUNS THE WRONG OVERRIDE: `RbBase2.name` (`B2`), exit 0 |
| two equal `const _Pt(1)` | any | equal in one function, equal across two module functions, unequal for `_Pt(2)` | same |

Real Flutter classes (`fl_*` arms, against the Flutter platform dill). A module
`MW extends StatelessWidget` with `const MW({super.key})` and a `build`, and
`MSW extends StatefulWidget` + `_MS extends State<MSW>`:

| arm | result |
|---|---|
| generator, no flag | no `extendable:` / `can-be-overridden:` section |
| generator, `--extendable` for `StatelessWidget`, `StatefulWidget`, `State` | both sections; the manifest records 3 extendable, 3 can-be-overridden |
| generator, typo'd class; `StatelessWidget.nope`; `StatelessWidget.key` (inherited from `Widget`) | each refused, exit 2, nothing written |
| release kernel (TFA) and snapshot for each interface | both build (the annotator accepts the interface) |
| `dart2bytecode` (cell's, `--target flutter`) on the module | compiles |
| run the Flutter-platform snapshot on the host | aborts: `library 'dart:_builtin' not found` |

**What the `fl_*` arms do not show: the module was never run.** `dartaotruntime`
needs `dart:_builtin`, which the Flutter platform does not have, and an engine
or device is out of scope. So whether `super.key` (a call to the framework
constructor) and `build` dispatch work at run time, with or without `extendable`,
is NOT established; only the toy `RbBase` arms ran. One static observation: in
both snapshots (with and without the sections) the listing holds no function of
`StatelessWidget`, `StatefulWidget` or `State` at all. The framework constructors
the module would call have no kept body to bind to. What the loader does with
such a `super` call was not exercised, and `extendable` does not grant
constructors (`callable:` does), so treat it as the first thing to run on a
device.

The last row is asked with `==` (no `operator ==` declared, so identity), because
`identical` is not in the release's interface and aborts the module
(`Unable to find function identical`). The untabled row is the dangerous one: it
is silent. Any analyzer that lets a class extend an AOT class MUST check the
release's recorded interface for `extendable` and `can-be-overridden` and refuse
otherwise; the VM will not.

**Generator flag:** `gen_dynamic_interface.dart --extendable library#Class` (or
`library#Class.member`), repeatable, off by default.
- With it absent the output is unchanged **by inspection** of the diff (the code
  runs only behind the flag, after the last existing section); the probe's
  `flag_off` arm checks only that the two sections are absent, not equality with
  the previous generator.
- A bare `library#Class` makes all public instance members the class itself
  declares overridable and subsumes any `library#Class.member`. Inherited members
  are not covered: `StatelessWidget` alone does not make `Widget.key` or
  `Widget.==` overridable; name `Widget`.
- It refuses, exit 2, a class absent from the kernels, a `final` or `sealed`
  class (the annotator would silently skip it) and a member the class does not
  declare as a public instance member.
- The grants are recorded in `--manifest` (`extendable`, `canBeOverridden`, and
  counts), so a reader need not infer them from the yaml.
- The generator's source has moved while the pinned
  `route_b_gen_dynamic_interface.aot` has not (see `SUPPORTED_STATE.yaml`). A
  mint that rebuilds it from main must say so in its PROVENANCE.

Unit test: `probes/gen_extendable_flag_test.dart` (spec parsing, normalisation,
and the refusals against an in-memory kernel).

**Cost:** `measure_extendable.sh`, the method of `measure_real_app.sh` with one
axis, on the airgap fixture compiled against the Flutter platform dill with TFA,
`gen_snapshot --patchable_static_calls`, for the macOS host (not iOS).
`measure_real_app.sh` itself cannot run on the current fixture: its shipping arm
builds the interface from the `--aot` prepass alone and `gen_kernel` rejects it
(`set:_rbKindMember was not found in class _ProbeBodyState`). The new script
passes `--private-dill` and `--platform`, which resolves.

```sh
(cd selfhost/fixtures/airgap_app && flutter pub get --offline)   # edits pubspec.lock; revert it
UNTABLED=1 selfhost/engine/route_b/measure_extendable.sh
```

| arm | snapshot bytes | vs control | Instructions cluster | functions |
|---|---|---|---|---|
| control (shipping interface) | 6,560,832 | | 2,705,572 | 10,871 |
| + `StatelessWidget`, `StatefulWidget`, `State` extendable, all public members overridable | 6,577,720 | +0.257% (+16,888 B) | 2,706,992 | 10,883 |
| + the same, only `build`, `createState`, `initState`, `didUpdateWidget`, `dispose`, `didChangeDependencies` | 6,577,856 | +0.259% | 2,706,892 | 10,883 |
| control, untabled | 6,675,352 | | 2,725,960 | 10,874 |
| + all three, untabled | 6,674,384 | -0.015% | 2,727,980 | 10,886 |

A second build of the control differs by 8 bytes, so the deltas are real above
that. The per-function listing (`--print_instructions_sizes_to`) shows about a
dozen more functions and 164 shared functions growing by 248 B in total. The
added functions are mostly unrelated to the three classes (`dart:ui`
`_Native*.dispose`, `Color.get:colorSpace`, the diagnostics tree `toStringShort`),
which looks like TFA and ordering churn from any kernel change. This section does
not attribute the +0.26% to lost devirtualization; that would need a control that
changes the kernel without changing the interface.

**What this does not show.** The fixture is a tiny app (a few widget classes);
the delta grows with the number of overriding sites and widget subclasses in a real
app, and one number from one small app is not a size for yours. Host bytes are not
iOS bytes (only the deltas transfer, and only roughly). Frame time and startup were
not measured and need a device. TFA devirtualization is seen only through these
sizes, not reported directly. No larger real app was available on this machine
(`~/compat-corpus` is absent).

**Recommendation.**
- Plain class extending Object (a private data class, a const value class): GO.
  No interface change by construction (its cost was not measured), and the
  runtime arms pass on releases whose interface is unchanged. The analyzer and
  producer cannot carry it yet.
- Class extending an AOT class: the evidence is thinner than it looks.
  - Runs on the host only for a toy base (`RbBase`), where it works with the two
    sections and fails (abort, or silently wrong untabled) without them.
  - For real `StatelessWidget`, `StatefulWidget` and `State` the host shows only
    that the generator, annotator, release build and module compile accept it. The
    module was not run (no host runtime for the Flutter platform), and `super.key`
    binding to a framework constructor that is absent from the snapshot is
    unexercised.
  - Cost: about +0.26% snapshot on a small fixture (host, noise 8 B). Whether
    narrowing the member list helps is inconclusive (136 B of snapshot, the
    Instructions cluster moving the other way).
  - So: NO-GO to ship this rung on host evidence alone. It is a GO to run the
    next step, a device run of a module extending a real `StatelessWidget` and a
    `State`, against a release cut with `--extendable`, because the host cost
    gives no reason not to. Conditions for shipping: the analyzer refuses it unless
    the release interface records `extendable` and `can-be-overridden` (the
    untabled failure is silent); only releases cut after a cell that passes
    `--extendable`, flag off for every existing cell; and a real-app iOS
    measurement of size, startup and frame time.

### Seam 6 — activation, and what it closed

Every question about *where and when* a Route B patch becomes live is now
settled, and all six in the good direction:

| question | answer |
|---|---|
| Does an activation point exist upstream? | Yes — `settings.root_isolate_create_callback` |
| Does it run after isolate readiness, before user Dart? | Yes — `dart_isolate.cc:163`, ahead of `RunFromLibrary` at `:174` |
| Does the app have to cooperate? | No — the fixture contains no attach path at all |
| Is the no-patch path inert? | Yes — the hook returns before touching anything |
| Can the first Dart call already see the patch? | Yes — read once in `initState`, `NEW` |
| Is new VM/isolate-lifecycle design needed? | No |

Attribution is a **behavioral A/B**, not the native log chain originally
specified: no engine log line of any kind survives to `idevicesyslog` on this
device. Two builds one asset apart, `NEW` vs `OLD` — see
[`engine/route_b/evidence/`](engine/route_b/evidence/README.md), which keeps the
screenshots and states the limit.

The file trigger is now gone: the hook consumes the **lifecycle-selected path**.
See "4b milestone 1" below for what that substitution actually required.

### 4b milestone 1 — the substitution, and its three prerequisites

The plan was one substitution. Tracing the runtime chain first found three hard
dependencies, all delivery plumbing rather than producer work, and all now
implemented:

1. **A Route B iOS engine had no base reader.** `FileCallbacksImpl::Open()` and
   `SetBaseSnapshot` were both gated on `SHOREBIRD_USE_INTERPRETER`, which Route
   B must set false — so `patch_base()` returned an error and **every** iOS
   patch install failed inside `inflate()` before reading a byte. The flag was
   standing in for "is iOS"; it now keys on the platform, with the private-fork
   `Shorebird_SetBaseSnapshots` call still behind the flag.
2. **Content sniffing, before `application_library_paths`.** The lifecycle
   installs every code artifact as `patches/{N}/dlc.vmcode` whatever is in it, so
   `PatchCarriesCode()` says "code" for a Route B container too — and handing one
   to the VM snapshot loader is a failure to boot, not a degraded patch.
3. **A base-independent artifact through the normal inflate.** Verified, not
   assumed: the producer reconstructs against an empty base and a 4 MB noise base
   and requires byte-identical output.

Full detail, including the rejection taxonomy and why it is tested by a shell
script rather than the gtest target, is in
[`engine/route_b/README.md`](engine/route_b/README.md).

**Status: PASSED on release 9.0.0+1, all ten steps** — fresh release `OLD`,
updater delivers, relaunch `NEW`, relaunch still `NEW`, rollback, relaunch
pristine `OLD`. Evidence and the engine's own on-device report are in
[`engine/route_b/evidence/`](engine/route_b/evidence/README.md).

Two releases were burned first on a failure worth memorising: **`applied N/N
targets` in the report plus `OLD` on screen means the release was built without
`--patchable_static_calls`, not that the hook is broken.** The attach genuinely
succeeds; the call site simply never consults `Function.entry_point_`. Nothing
else in the stack reports the flag's absence.

The remaining work is genuinely only the producer: `ios_patcher` already
resolves the release's own compiler cell and refuses; what is missing is
generation of exactly these bytes.

## What you are building, in one shape change

Route B is **not** building a Dart interpreter. Vanilla Dart 3.12.2 already
contains everything that would have meant reproducing Shorebird's private fork,
behind the `dart_dynamic_modules` GN flag: bytecode execution, `InterpretCall`,
`Function::AttachBytecode`, and the runtime ability to redirect a `Function`
into interpreted bytecode.

Route B is the **binding and dispatch layer** that lets a normal AOT Shorebird
app opt *specific* calls into that machinery. Today an AOT call says:

```
call this compiled machine-code target
```

A patchable call has to say:

```
call this Dart Function object, through its current entry point
```

Normally that entry point *is* the AOT implementation, so nothing changes and
nothing is slower except the call sequence itself. After a patch:

```
AttachBytecode(Function X, newBytecode)
  -> Function X now enters the interpreter
  -> existing callers start running patched Dart
```

No rewriting of executable pages. No new VM. No second runtime. That is the
whole idea; everything below is making it safe, general, packageable,
measurable, and compatible with the existing updater lifecycle.

## The first success criterion — keep it almost stupidly small

Do not aim at "arbitrary Dart patches anywhere". Aim at this:

> A real release on an iPhone contains **one** patchable Dart function.
> `shorebird patch` changes that function. The existing updater receives the
> patch. `AttachBytecode` activates it. **The UI visibly changes.** Rollback
> restores the original AOT behavior.

When that loop survives release → patch → rollback, Route B is real. Widening
the supported surface comes after, deliberately, from an inventory of call
forms — not before.

## What is already proven (do not re-litigate)

| question | answer | where |
|---|---|---|
| Interpreter present in a precompiled runtime | **Yes** — 48 `Interpreter` symbols + `_InterpretCall` in `dartaotruntime` | `engine/killgate/` |
| An AOT function's body replaceable at runtime | **Yes** — `AttachBytecode`, `IsInterpreted` 0 → 1 | Spike B |
| Interpreter executes the replacement | **Yes** — returned `NEW` via `DartEntry::InvokeFunction` | Spike B |
| Symbol binding at load time | **Yes** — under `vm:entry-point` or the dynamic interface; +0.93 % snapshot on the gate program | Spike B |
| Call site locatable and rewritable | **Yes** — 1 of 2,237 global-pool slots | Spike A |
| Entering the interpreter *from* an AOT call site | **Yes, 2026-08-09** — `--patchable_static_calls` | step 1 below |

Two routes were tried and ruled out for concrete reasons, both recorded in
`IOS_CODE_PUSH.md`: supplying the descriptor at the call site is necessary but
not sufficient on its own, and leaving calls unlinked would require
`CallStaticFunction`, which patches the call site — writing executable memory,
illegal on iOS.

**One premise in that reasoning was wrong, and it mattered.** The note that
`FUNCTION_REG` "on arm64 is carrying an argument" is not true at a static call
site: `R0` is the call's *output* register, a static call's `LocationSummary` is
`kCall` so every volatile register is already clobbered, and Dart arguments are
passed on the stack. `R0` was free the whole time. Step 1 writes the `Function`
into it and the callee never notices. If you are re-deriving this, check the
register's actual liveness rather than inheriting the claim.

## Five things to build, then four to prove

The work is five real pieces. The remaining steps are validation, and they are
deliberately last: each is cheap once the mechanism exists and expensive to
discover after shipping.

### 1. ~~Patchable call emission~~ — WORKING AT THE HOST GATE, 2026-08-09

`engine/route_b/0001-patchable-static-calls.patch`, behind
`--patchable_static_calls`. arm64 static calls now load the callee's `Function`
from the object pool and branch through `Function.entry_point_` instead of a
baked target, which is exactly the `InterpretCall` register contract (R0 the
Function, R4 the descriptor, the latter already supplied).

Same program, only the flag differing, on the kill gate: **all four call shapes
went OLD → NEW, `GATE: BASELINE` → `GATE: PASS`.** Snapshot cost +1.88 % on that
program (881,560 → 898,144 bytes) against ~4 % for `--force_indirect_calls`.

**Read that narrowly.** It is a host macOS arm64 harness, on a toy program. It is
not the iOS port, not a real app, and not either veto. Steps 3–5 are untouched.
See [`engine/route_b/README.md`](engine/route_b/README.md) for the emitted
sequence, the measured call-form coverage, and the gate's own constant-folding
trap — which made a working mechanism report `direct : OLD` and cost a debugging
detour.

### 2. ~~Make the necessary symbols survive AOT~~ — DONE 2026-08-09

`engine/route_b/gen_dynamic_interface.dart` generates the release's dynamic
interface from the app's own kernel; `measure_retention.sh` prices it;
`verify_binding.sh` proves a patch calling `print()` binds *and* is reached.

**The productization was not plumbing — it was a policy decision, and only
measuring found it.** A `library:` item retains every public member of that
library, so the obvious generator retains libraries. On the gate program:

| retention breadth | plain | + call form |
|---|---|---|
| app libraries only | +0.89 % | +4.63 % |
| **app + named SDK members** | **+0.90 %** | **+4.64 %** |
| app + WHOLE `dart:core` | **+309.90 %** | +322.94 % |

Whole-library retention of the app is free. Whole-library retention of
`dart:core` is a **four-fold snapshot**. So the shipping policy is asymmetric —
whole-library for the app, named members for the SDK — and that one choice is
+4.64 % against +323 %.

### 3. ~~Stable target identities — the binder~~ — DONE 2026-08-09

Smaller than this plan expected, and a probe rather than an argument settled it.
`identity/probe_retention_lookup.sh` strips **every** `vm:entry-point` from the
program and every target still resolves by name: step 2's retention lowers to
`dyn-module:callable`, which the VM treats as `vm:entry-point`. So there is no
bespoke target table to build — the runtime half came free with step 2.

What was real: a `library:` item retains **public members only**, so private
functions were unreachable while their library was retained whole. Real apps are
mostly private code. `gen_dynamic_interface.dart` now names them explicitly, at
**+0.01 %**.

`identity/gen_target_manifest.dart` emits `{library, class, name, kind, vmName,
selector, reachable, reason}` per target — structured fields rather than a
joined string, with the `get:`/`set:` mangling handled at the boundary instead
of leaking into the contract. `reachable` is `yes` / `conditional` / `no`, where
`conditional` is honest about instance members: whether a call site
devirtualizes is decided per-site by the precompiler and is not visible in the
kernel. Turning that into a count needs snapshot-side data and belongs with step
5's coverage reporting.

### 4. ~~Package and activate the patch~~ — DONE 2026-08-09 (host)

`packaging/` — a versioned container (`SBRBPTCH`, magic first, JSON header, raw
payloads), a packer, a reference installer, and `verify_container.sh`: **10
checks, all passing**, covering an atomic two-target apply and revert plus three
refusals — wrong release, corrupt payload, and a partial apply that rolls back
what it already attached.

Release identity is the GNU build ID the toolchain already emits into the
snapshot, read at run time. Targets are named by step 3's selectors, never by
index.

**The rollback the plan asked to "preserve" did not exist.**
`Function::ClearBytecode()` calls `ClearCode()`, which is `UNREACHABLE()` under
`DART_PRECOMPILED_RUNTIME` and installs the `LazyCompile` stub in the JIT — and
`AttachBytecode` discards the original `Code` without saving it, so there was
nothing to restore either way. Route B now saves it and restores it. Where that
save lives is a trap documented in
[`engine/route_b/README.md`](engine/route_b/README.md): an `ObjectStore` field
looks right and either shifts hardcoded offsets or leaves a raw C `nullptr` in a
slot that may be past the end of the allocation.

### 5. ~~Make `shorebird patch` produce it~~ — pipeline DONE 2026-08-09 (host)

`packaging/build_patch.dart` + `verify_patch_flow.sh`: **8 checks, all
passing.** Release → edit → kernel diff → compile → pack → apply → revert.

Change detection diffs the **kernel**, per member, printed from the AST: a
source diff answers the wrong question, and a binary hash reports the whole
program as changed when unrelated code moves.

Coverage is the output. The tool refuses — non-zero, no container — when a
changed member is unreachable, absent from the manifest, or when the edit **adds**
a member, since a patch replaces bodies and bytecode referencing a new symbol
cannot bind. That last refusal was a bug caught by its own test.

**Not wired into `shorebird patch` yet, deliberately.** The iOS engine port has
not happened, and a half-path behind the real command would let someone run it
and believe the result. The pieces are already in the shape the CLI needs.

### Then prove it

6. ~~**Host integration tests.**~~ **DONE 2026-08-09** — `run_all.sh`, 7/7, one
   command and one verdict. Runs the kill gate in BOTH arms, because a passing
   arm alone is consistent with the flag being ignored.
7. ~~**Real-app size and frame-time benchmark.**~~ **BOTH HALVES PASSED
   2026-08-10.** Size, on the real fixture: call form **+3.43 %**, shipping
   policy **+4.39 %** (naive all-libraries retention would be +275.58 %). Frame
   time, five alternating paired runs on device: build p50 **+3.2 %**, total p50
   **+0.3 %**, total p95 **+1.1 %**, **0 janky frames in 3,000 per arm**. A real
   Dart-phase tax, no meaningful rendering-budget tax. **The veto is closed.**
8. ~~**Physical-iPhone gate**~~ **PASSED 2026-08-10**, in three parts.
   **8a** — mechanism, payload bundled as an asset and attached from Dart:
   `OLD → NEW → OLD` in one process. **Seam 6** — the same redirect performed
   *natively before `main`*, from a build with no Dart-side attach path, against
   a control differing by one bundled asset. **4b milestone 1** — the whole
   delivery chain, on release 9.0.0+1: control plane → updater → inflate →
   install → lifecycle → pre-main activation → `NEW` → relaunch `NEW` →
   rollback → pristine `OLD`. The container was packed by hand; everything
   downstream of those bytes is proven.
9. **`shorebird patch` produces the container.** ← the only major seam left.
   Compiler-cell selection is CLOSED (2026-08-10): the release carries the
   engine that built it and `ios_patcher` resolves the cell from those bytes.
   What is missing is the coverage port, the compile, and the pack. See
   "Compiler-cell selection" in
   [`engine/route_b/README.md`](engine/route_b/README.md).
10. **Sealed independence regression for iOS code patches.**

Both vetoes are closed, so what remains cannot kill the approach — only make it
more or less convenient to ship.

## What "patchable" now covers — measured 2026-08-09

The narrow definition was *static Dart calls, explicitly compiled in Route-B
patchable mode*, with widening deferred until an inventory existed. The
inventory exists — `engine/route_b/inventory/` — and it is one program
exercising each shape AOT actually emits:

| form | patchable |
|---|---|
| top-level static, static method | **yes** |
| instance method (monomorphic), getter | **yes** — AOT devirtualizes these into static calls |
| dynamic instance call (`EmitTestAndCall` cid chain) | **yes** |
| statically-typed polymorphic call (**dispatch table**) | **no** — **yes** under `--route_b_untabled_overrides` (2026-11-14, host; 2026-11-15, an iPhone from a local cell; 2026-11-16, an iPhone through the published cell `aab9fd07`, and again through `2fc41d3f`) |

Dispatch-table calls load a raw entry point out of a data table and set up
neither `R0` nor `R4`, so there is no cheap version: rewriting the table is
legal on iOS but insufficient, and making `EmitDispatchTableCall` go through the
`Function` taxes **every instance call in the program** — straight onto the step
7 veto. That decision wants the real-app benchmark first.

**2026-11-14: a targeted version instead.** `--route_b_untabled_overrides`
(Dart lineage PR 3) keeps a selector out of the table when a regular method
implementing it lives outside `dart:` and `package:flutter/`, so its calls stay
switchable calls (or cid-check chains), whose stubs load `R0` and `R4`. Every
`Widget.build` an app defines is such a selector. The cost is not confined to
the app: a selector is shared by every class that implements it, so an app
`build` untables the framework's `build` calls too, and an app class
implementing `Iterable` or `Map` would untable those SDK calls. Pub packages
count as app code here. On a counter app
the snapshot grows 0.33 %, the call-form inventory reports the polymorphic and
megamorphic forms patchable, and the release probe (revision 2) finds call sites
for `MyApp.build` and `_MyHomePageState.build`. Measured on the host only, on
one small app. The device patch and the size on a second small app followed
on 2026-11-15 (below). A published iOS cell, and size and frame time on a real
app, are still to come. See
[`engine/route_b/evidence/untabled_overrides/RESULT.md`](engine/route_b/evidence/untabled_overrides/RESULT.md).

**2026-11-15: on an iPhone, from a local cell.** A patch to one override of a
polymorphic method (`Circle.describe`, with `Square.describe` left alone) ran on
an iPhone 7. It was one of 16 targets in one patch to a small Flutter app. Two
Dart changes were needed first (lineage PR #6):
- a patch calling an SDK member AOT had removed (`List.add`, `join`) needed the
  loader to supply a stand-in and the SDK member to be findable by name;
- the interpreter passes every argument on the stack, so selectors with such a
  member now use the stack calling convention everywhere. Without that, a
  patched `for`-in over a `List` crashed.

Snapshot size on that app: +1.01 % with SDK name lookup on. Frame time was not
measured. See
[`engine/route_b/evidence/ios_shapes_2026_11_15/RESULT.md`](engine/route_b/evidence/ios_shapes_2026_11_15/RESULT.md).

**The consequence for step 5 is concrete:** patch coverage is not "any Dart
function", and Shorebird's link percentage has a direct analogue here. Say so in
the CLI rather than discovering it on a device.

### Where to work

| file | why |
|---|---|
| `runtime/vm/compiler/backend/flow_graph_compiler_arm64.cc:598` `EmitOptimizedStaticCall` | already carries `arguments_descriptor`; the descriptor-loading change goes here |
| `…:397` `GenerateStaticDartCall` | the two existing forms (PC-relative vs pool-mediated) to model the third on |
| `…/flow_graph_compiler.cc:3535` `CanPcRelativeCall` | `precompiled_mode && !force_indirect_calls && same_loading_unit` — the switch between them |
| `runtime/vm/compiler/stub_code_compiler_arm64.cc:3137` `GenerateInterpretCallStub` | the register contract to satisfy (`R0` Function, `R4` descriptor) |

**Release-time consequence to settle early:** an app must be *built* patchable.
`--force_indirect_calls` alone costs ~4 % snapshot size (measured: 838,560 →
871,520 bytes on a toy program); the new mode will cost a little more. A patch
cannot retrofit this onto an already-shipped app, exactly as Shorebird's layout
pinning cannot.

## The rig you are inheriting

The infrastructure track is **closed**. You should not need to do rig work to
start, and if you find yourself doing it, check whether it is already solved.

| | |
|---|---|
| iOS engine | `70974f81…` — our own, vanilla Dart + `engine/000x` patches, device-verified |
| Android engine | `760e3fab…` — ditto, full device lifecycle proven |
| iOS build host | this Mac, `/Volumes/build/ios-engine` (external SSD, APFS, **no spaces in the path** — depot_tools/gclient/GN break on them) |
| **Route B tree** | `/Volumes/build/route-b/flutter` — **created 2026-08-09**, its own checkout as required below. APFS clone of the iOS tree + the killgate patch; `dart_dynamic_modules = true` |
| Android build host | Hermes VPS, `ssh -i <ssh-key>.pem -p <ssh-port> <ssh-user>@<build-host>`, `/data/shorebird-engine` — the `-i` is **not optional**, and without it you get `Permission denied (publickey)`, which reads like a dead box |
| Control planes | `cps-ios` :18080, `cps-android` :18081 |
| Rig state | `~/shorebird-rig/{control-plane,config,secrets}` — see [`fixtures/CONTROL_PLANE_DATA.md`](fixtures/CONTROL_PLANE_DATA.md) |
| Acceptance fixture | [`fixtures/airgap_app`](fixtures/airgap_app) — committed, reproducible |
| Mirror | `selfhost/cdn`, with sealed and TLS modes |

Commands worth knowing before you touch a build:

```bash
selfhost/engine/dart_patches.sh --dest <dart-checkout> --verify   # ALWAYS first (add --allow-dirty on a Route B tree, which is patched on purpose)
selfhost/cdn/audit_overlay.sh --hash <h> --cell <macos-ios|linux-android>
selfhost/scripts/prepare_ios_endpoint.sh --mode lan
selfhost/scripts/prepare_airgap_fixture.sh --leg ios --app-id <id>
```

## Before Step 1 — one thing left

All three were done on 2026-08-09 and are kept below as the record of what
exists and what the baseline is. Nothing here is outstanding.

### 1. ~~Check the iPhone Local Network setting~~ — DONE 2026-08-09, and it worked

Settings → Privacy & Security → Local Network → *Airgap Probe*. If it resolves
the device→control-plane gap, good. **If it does not, record the result and move
on exactly as planned** — device networking gets dealt with again at the
physical-device gate, and it is not a reason to delay Step 1.

### 2. ~~Create a DEDICATED Route B Dart checkout~~ — DONE 2026-08-09

**`/Volumes/build/route-b/flutter`.** Reproduced by
[`engine/route_b/create_checkout.sh`](engine/route_b/create_checkout.sh), built
by [`engine/route_b/build_host.sh`](engine/route_b/build_host.sh).

Why it had to be its own tree, kept because it is the reason not to "simplify"
this later: Route B needs `dart_dynamic_modules = true`, the SDK changes, *and*
VM/compiler changes at once. The killgate SDK edits touch
`sdk/lib/_internal/vm/lib/internal_patch.dart` and `sdk/lib/internal/internal.dart`,
which compile into `platform_strong.dill` **regardless of the GN flag**, so
mixing them into an iOS engine build fails the AOT step with
`Unexpected tag 4 (Field)` — a message that names nothing useful. Sharing a
checkout here is precisely the ambient-state trap the previous session spent
itself removing.

The clone is an **APFS copy-on-write clone** (`cp -Rc`): 43 GB in 84 seconds
for **zero** additional bytes, versus a multi-hour `gclient sync`. Blocks stay
shared until one side writes, so the two trees diverge only where you edit
them. The cloned `out/` is dropped rather than kept — it carries the source
tree's absolute paths and the wrong GN config.

State as created, verified by content rather than by exit code:

| | |
|---|---|
| flutter revision | `c15ef6379` (the pinned `flutter_revision`) |
| Dart patches | `0001` / `0004` / `0005` / `0006` — `--verify` green before *and* after |
| killgate patch | `0001-attach-bytecode-native.patch` applied; all four sentinels present |
| engine-side patches | inherited by the clone (`shorebird_patch_assets_path`, `PatchCarriesCode`) |
| GN | `dart_dynamic_modules = true`, `target_cpu = "arm64"`, Dart from source |

Still true and still the rule: run `dart_patches.sh --dest <checkout> --verify`
on **every** tree you build from, and after any `gclient sync`.

### 3. Re-run the rig preflight

Not because the infrastructure needs revalidation — it is closed and guarded —
but so you know you are starting from the recorded baseline:

```bash
selfhost/cdn/audit_overlay.sh --hash 70974f811d448da19a927c581678ef1dbd33605c --cell macos-ios
selfhost/cdn/audit_overlay.sh --hash 760e3fabffbf31b4e86919a0ef47d6ce5f182991 --cell linux-android
selfhost/scripts/prepare_ios_endpoint.sh --mode lan
selfhost/engine/dart_patches.sh \
  --dest /Volumes/build/route-b/flutter/engine/src/flutter/third_party/dart --verify --allow-dirty
```

**Baseline recorded 2026-08-09**, so you have something to compare against:
both cells **AUDIT CLEAN** (macos-ios 13 owned-built, linux-android 18
owned-built, 0 missing-required on each); `dart_patches.sh --verify` green on
both the iOS tree and the Route B tree; `cps-ios` :18080 and `cps-android`
:18081 up and healthy; iPhone 7 (`8cb4bc98…`, iOS 15.8.8) and Android
`3f72a543` attached; Hermes reachable with `hermes-gateway` active and 373 GB
free on `/data`; `/Volumes/build` mounted with 371 GB free.

Then start Step 1.

## Traps that will bite you

These are not hypotheticals; each one cost real time.

1. **The killgate rig and the iOS-engine rig cannot share one Dart checkout.**
   *(Already acted on — `/Volumes/build/route-b` exists. Kept so nobody
   "consolidates" the two trees later to save disk they are not actually
   spending: the clone is copy-on-write.)*
   `engine/killgate/0001-attach-bytecode-native.patch` modifies
   `sdk/lib/_internal/vm/lib/internal_patch.dart` and `sdk/lib/internal/internal.dart`
   — **SDK sources**, which compile into `platform_strong.dill` regardless of
   the GN flag. Mixing them into an iOS engine build fails the AOT step with
   `Unexpected tag 4 (Field)`, which names nothing useful. Route B needs
   `dart_dynamic_modules = true` *and* those edits, so **give it its own
   checkout** and run `dart_patches.sh --verify` on both.

2. **Experimental instrumentation does not stay in the production tree.** Spike
   A's `--dump_global_object_pool_to` sat in the shared Dart source and made
   every out-dir built from that tree carry it. Reverted 2026-08-07. Keep the
   patch file, not the working-tree edit.

3. **`gclient sync` replaces the Dart tree with what DEPS pins.** `managed: False`
   protects the flutter checkout's git state, not the DEPS-managed subtrees.
   Our Dart changes are commits on the Dart fork
   and `dart_patches.sh --apply` is retired; recovery is to sync to the fork
   commit the tree's own DEPS pins (`main`: `b4671ab7`; the 3.50 candidate on
   `selfhost/dart-3.14`: `0cd04a77`). Run `--verify` after *any* sync,
   before wasting a build.

4. **The engine hash is sha1 of the Flutter binary only.** A `gen_snapshot`-only
   change republishes under the *same* hash — delete `bin/cache/engine.stamp`,
   `engine_stamp.stamp` and `bin/cache/artifacts/engine/ios-release` or the
   build silently reuses the old compiler.

5. **Snapshot and kernel formats are welded to the tree that produced them.**
   The whole host toolchain must share one tree *and* one GN config:
   `frontend_server_aot` → kernel → `gen_snapshot` → snapshot, against the
   platform dill. A mixed set installs fine and dies at launch with
   `Wrong full snapshot version`.

6. **"It built" proves nothing about a fork/backend pairing.** A mismatched
   frontend/backend compiles cleanly and only fails on the device, which is why
   `dart_sdk_compatibility.dart` is an identity check rather than a probe.

7. **A fast loop exists — use it.** No Xcode, no device, no server:
   `gen_snapshot --deterministic --snapshot_kind=app-aot-assembly
   --assembly=/tmp/out.S app.dill` reproduces a compiler crash in 0.24 s, and
   `ninja -C out/host_debug_arm64 -j8 gen_snapshot` rebuilds in ~80 s. The
   debug host build prints a full stack and the crashing function's CFG.

8. **`ASSERT` is compiled out** in `gen_snapshot` (`-DNDEBUG`) *and* in the
   `host_debug_arm64` build (`dart_runtime_mode=develop`). A VM invariant you
   are relying on may be silently violated. Turn the relevant `ASSERT` into
   `OS::PrintErr` + `Profiler::DumpStackTrace(false)` rather than trusting it.

## The one open non-Route-B item — CLOSED 2026-08-09

**iOS device → control-plane reach is PASS.** It was the device setting, tried
once: Settings → Privacy & Security → Local Network → *Airgap Probe*. The
fixture launched over LAN produced `POST /api/v1/patches/check -> 200` and
`POST /patches/check -> 200` from the native updater within a second.

This matters for step 6, which needs reliable iPhone communication regardless.
Two notes for whoever gets there: `prepare_ios_endpoint.sh --mode lan` now
reports the device as reachable, so the preflight is a real signal; and the Dart
beacon's `GET /selfhost-beacon/state` answers **403** — it reaches the server,
so that is authorization rather than the old connectivity symptom.

## What not to do

- **Do not start Track C (hot restart).** It adds a second runtime lifecycle
  axis before Route B's activation/rollback model exists. It layers on top of
  Route B, not beside it.
- **Do not chase the TFA root cause** as a prerequisite. It is a real
  compiler-correctness project ([`TFA_ROOT_CAUSE.md`](TFA_ROOT_CAUSE.md)) and
  the four compensating patches are device-verified. Deleting them is a
  cleanup, not a blocker.
- **Do not reopen the infrastructure track.** Artifact ownership, the mirror,
  the fixture and the rig state are closed and guarded. If a guard fires, it is
  telling you something true.
- **Do not widen the sealed-run claim to "no network."** The criterion is
  *nothing closed is required*. GitHub, pub.dev and Apple's signing
  infrastructure are all permitted; none of them serves a Shorebird artifact.
- **Do not build a second interpreter.** The one in vanilla Dart is the one.
- **Do not try to make every AOT call patchable immediately.** See the design
  decision above; breadth before the first working loop is how this explodes.
- **Do not invent writable-executable-page patching on iOS.** It is illegal
  there, and it is the reason the pool-rewrite and unlinked-call routes were
  ruled out.
- **Do not pursue Route A / object-pool relinking.** That decision is made.
- **Do not change the infrastructure or mirror architecture.** Closed and
  guarded; a firing guard is telling you something true.
