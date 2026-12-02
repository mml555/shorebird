// Tests for the analysis version 24 report of an `await` as a call of
// `Future.then` (`visitAwaitExpression`). Compiles `_source` with the host
// Dart, then reads the kernel back with a real type environment. It needs the
// engine's Dart (the `ddm` one below, which cannot compile kernel itself), and
// a standalone Dart as HOST_DART to compile with. CI does not run it.
//
// HOST_DART must be a standalone Dart, not one bundled with a Flutter checkout
// (`which -a dart` lists them in PATH order). A BinaryBuilder or kernel version
// error means it named the wrong one.
//
//   SRC=$HOME/shorebird-engine/flutter-350/engine/src
//   HOST_DART=$(which dart) \
//   $SRC/out/host_release_arm64_ddm/dart-sdk/bin/dart \
//     --packages=$SRC/flutter/third_party/dart/.dart_tool/package_config.json \
//     selfhost/engine/route_b/coverage/await_references_test.dart
import 'dart:io';

import 'package:kernel/ast.dart';
import 'package:kernel/binary/ast_from_binary.dart';
import 'package:kernel/class_hierarchy.dart';
import 'package:kernel/core_types.dart';
import 'package:kernel/type_environment.dart';

import 'analyze_coverage.dart';

var _failures = 0;

void check(bool ok, String what) {
  if (!ok) {
    _failures++;
    stderr.writeln('FAIL: $what');
  } else {
    stdout.writeln('ok: $what');
  }
}

const _source = '''
abstract class Ticker implements Future<int> {}
abstract class Pingable {}
abstract class Slow implements Pingable, Future<void> {}
mixin Mix {}
abstract class MixSlow extends Object with Mix implements Future<void> {}
abstract class Grand {}
abstract class Parent extends Grand {}
abstract class Leaf extends Parent implements Future<void> {}
abstract class Gen<T> {}
abstract class GenSlow implements Gen<int>, Future<void> {}
abstract class CmpSlow implements Comparable<int>, Future<void> {}
abstract class ForeignSlow implements Foreign, Future<void> {}
class Model {}
Future<Model> retModel() async { return Model(); }
Future<void> awaitModel(Model m) async { await m; }
Future<void> waits(Ticker t) async { await [t, t].wait; }
Future<void> waitsRecord(Ticker t) async { await (t, t).wait; }
class Box<T extends Future<int>> { Future<void> f(T t) async { await t; } }
extension type Wrapped(Future<int> f) implements Future<int> {}
Future<void> ticker(Ticker t) async { await t; }
Future<void> plain(Future<int> f) async { await f; }
Future<void> nullable(Future<int>? f) async { await f; }
Future<void> nonFuture() async { await 1; await 'a'; await (1, 2); }
Future<void> dyn(dynamic d) async { await d; }
Future<void> futureOr(FutureOr<int> d) async { await d; }
Future<void> object(Object? d) async { await d; }
Future<void> iface(Pingable p) async { await p; }
Future<void> twice(Ticker t, int i) async { await t; await i; await t; }
Future<void> none() async {}
Stream<int> gen(Ticker t) async* { await t; }
Future<void> closure(Ticker t) async { final f = () async { await t; }; }
Future<void> local(Ticker t) async { Future<void> g() async { await t; } }
Future<void> awaitFor(Stream<int> s) async { await for (final x in s) {} }
Future<void> ext(Wrapped w) async { await w.f; await w; }
Future<int> ret(Ticker t) async { return t; }
Future<int> retInt() async { return 1; }
Future<int> retSync(Ticker t) { return t; }
Stream<int> retGen(Ticker t) async* { yield 1; return; }
Future<int> retClosure(Ticker t) async { final f = () { return t; }; return 1; }
void completer(Ticker t) { Completer<int>().complete(t); }
void value(Ticker t) { Future<int>.value(t); }
void wait(Ticker t) { Future.wait([t]); Future.any([t]); }
void stream(Ticker t) { Stream.fromFuture(t); t.asStream(); }
void unrelated() { Completer<int>().complete(1); Future<int>.value(1); }
Future<void> viaMix(Mix m) async { await m; }
Future<void> viaChain(Grand g) async { await g; }
Future<void> viaParent(Parent g) async { await g; }
Future<void> nullableIface(Pingable? p) async { await p; }
Future<void> nullableModel(Model? m) async { await m; }
Future<void> generic(Gen<int> g) async { await g; }
Future<void> genericOther(Gen<String> g) async { await g; }
Future<void> sdkIface(Comparable<int> c) async { await c; }
Future<void> sdkNone(Iterable<Model> i) async { await i; }
Future<void> foreign(Foreign f) async { await f; }
void ign(Ticker t) { t.ignore(); }
void ignPlain(Future<int> f) { f.ignore(); }
void tearIgn(Ticker t) { final f = t.ignore; f(); }
void tearErr(Ticker t) { final f = t.onError<Object>; f((e, s) => 1); }
void onErr(Ticker t) { t.onError<Object>((e, s) => 1); }
Future<int> fetchAsync() async => 1;
Future<int> fetchSync(Ticker t) => t;
class Svc {
  static Future<int> stat() async => 1;
  Future<int> inst() async => 1;
}
class SvcSub extends Svc {
  Future<void> viaSuper() async { await super.inst(); }
}
extension SvcExt on Svc { Future<int> ext() async => 1; }
Future<void> awaitAsyncFn() async { await fetchAsync(); }
Future<void> awaitStatic() async { await Svc.stat(); }
Future<void> awaitExt(Svc s) async { await s.ext(); }
Future<void> awaitInstance(Svc s) async { await s.inst(); }
Future<void> awaitSyncFn(Ticker t) async { await fetchSync(t); }
Future<void> awaitVariable(Ticker t) async { final f = fetchAsync(); await f; }
Future<void> awaitDelayed() async { await Future.delayed(Duration.zero); }
Future<void> awaitValue() async { await Future.value(1); }
Future<void> awaitMicrotask() async { await Future.microtask(() => 1); }
Future<void> awaitUnnamedCtor() async { await Future(() => 1); }
Future<void> awaitDelayedTicker(Ticker t) async {
  await Future.delayed(Duration.zero, () => t);
}
Future<void> awaitMicrotaskTicker(Ticker t) async {
  await Future.microtask(() => t);
}
void explicitThen() { fetchAsync().then((_) {}); }
Future<void> awaitMixed(Ticker t) async { await fetchAsync(); await t; }
Future<void> awaitTearOff() async { final f = fetchAsync; await f(); }
Future<int> retAsyncFn() async { return fetchAsync(); }
void completerAsyncFn() { Completer<int>().complete(fetchAsync()); }
Future<int> syncTicker(Ticker t) => t;
Future<void> awaitSyncTicker(Ticker t) async { await Future.sync(() => t); }
Future<void> awaitFutureError() async { await Future<int>.error('x'); }
Stream<int> genAsyncStar() async* { yield 1; }
Future<void> awaitAsyncStar() async { await genAsyncStar(); }
Future<void> awaitValueOfFuture(Ticker t) async { await Future<int>.value(t); }
abstract class MBase { Future<int> inst() async => 1; }
mixin MixSuper on MBase {
  Future<void> viaMixSuper() async { await super.inst(); }
}
Future<void> cbWhenComplete(Future<int> f, Ticker t) async {
  await f.whenComplete(() => t);
}
void cbCatchError(Future<int> f, Ticker t) { f.catchError((e) => t); }
void cbTimeout(Future<int> f, Ticker t) {
  f.timeout(Duration.zero, onTimeout: () => t);
}
void cbTimeoutPlain(Future<int> f) { f.timeout(Duration.zero); }
void cbDelayed(Ticker t) { Future.delayed(Duration.zero, () => t); }
void cbDelayedInt() { Future.delayed(Duration.zero, () => 1); }
void cbMicrotask(Ticker t) { Future.microtask(() => t); }
void cbSync(Ticker t) { Future.sync(() => t); }
void cbUnnamed(Ticker t) { Future(() => t); }
void cbForEach(Ticker t) { Future.forEach<int>([1], (i) => t); }
void cbDoWhile(FutureOr<bool> b) { Future.doWhile(() => b); }
void cbAsyncMap(Stream<int> s, Ticker t) { s.asyncMap((i) => t); }
void cbAsyncMapInt(Stream<int> s) { s.asyncMap((i) => i + 1); }
void cbAsyncClosure(Future<int> f) { f.whenComplete(() async {}); }
void cbDynamic(Future<int> f, dynamic d) { f.catchError((e) => d); }
void cbVoid(Future<int> f, void Function() g) { f.whenComplete(g); }
void cbFutureOr(Future<int> f, FutureOr<int> o) { f.catchError((e) => o); }
void cbTearOff(Future<int> f, Ticker Function() g) { f.whenComplete(g); }
void cbFunction(Future<int> f, Function g) { f.whenComplete(g as dynamic Function()); }
void cbFunctionDyn(Future<int> f, Function g) { f.whenComplete((g as dynamic)); }
void cbObjectTyped(Ticker t, Object o) { t.whenComplete(o as dynamic); }
Future<int> fetchB() async => 1;
void b1(Ticker t) { fetchB().onError<Object>((e, s) => t); }
void b1Int() { fetchB().onError<Object>((e, s) => 1); }
void b1Tear(Ticker t) { final f = fetchB().onError<Object>; f((e, s) => t); }
void b2WhenComplete(Ticker t) { final w = fetchB().whenComplete; w(() => t); }
void b2Delayed(Ticker t) { final g = Future.delayed; g(Duration.zero, () => t); }
void b2Microtask(Ticker t) { final m = Future.microtask; m(() => t); }
void b2AsyncMap(Stream<int> s, Ticker t) { final a = s.asyncMap; a((i) => t); }
void b2Ctor(Ticker t) { final c = Future.new; c(() => t); }
void b2Then(Ticker t) { final c = fetchB().then<int>; c((_) => 1); }
void noTearOff() { final c = fetchB; c(); }
void cbOnTicker(Ticker t, Ticker u) { t.whenComplete(() => u); }
void cbThen(Future<int> f, Ticker t) { f.then((_) => t); }
void cbThenInt(Future<int> f) { f.then((v) => v + 1); }
void cbThenAsync(Future<int> f) { f.then((_) async => 1); }
void cbNotAFuture(List<int> l) { l.map((i) => i + 1); }
void hPause(StreamSubscription<int> s, Ticker t) { s.pause(t); }
void hPauseNone(StreamSubscription<int> s) { s.pause(); s.pause(null); }
void hPauseAsync(StreamSubscription<int> s) { s.pause(fetchB()); }
void hOnCancel(Ticker t) { StreamController<int>(onCancel: () => t); }
void hOnCancelBlock() { StreamController<int>(onCancel: () {}); }
void hBroadcast(Ticker t) { StreamController<int>.broadcast(onCancel: () => t); }
void hSetOnCancel(StreamController<int> c, Ticker t) { c.onCancel = () => t; }
void hSetOnListen(StreamController<int> c, Ticker t) { c.onListen = () => t; }
void hPipe(Stream<int> s, StreamController<int> c) { s.pipe(c); }
void hTearPause(StreamSubscription<int> s, Ticker t) { final p = s.pause; p(t); }
void hTearCtor(Ticker t) { final c = StreamController<int>.new; c(onCancel: () => t); }
void hTearPipe(Stream<int> s, StreamController<int> c) { final p = s.pipe; p(c); }
void hResume(StreamSubscription<int> s) { s.resume(); }
abstract class HStream extends Stream<int> {
  void hSuperPipe(StreamController<int> c) { super.pipe(c); }
  void hSuperTearPipe(StreamController<int> c) { final p = super.pipe; p(c); }
}
void main() {}
''';

const _other = '''
abstract class Foreign {}
''';

/// The release: `Gone` is a Future the patch no longer has.
const _baseSource = '''
abstract class Pingable {}
abstract class Gone implements Pingable, Future<void> {}
Future<void> iface(Pingable p) async { await p; }
void main() {}
''';

/// The patch: the same body, `Gone` deleted.
const _patchedSource = '''
abstract class Pingable {}
Future<void> iface(Pingable p) async { await p; }
abstract class Fresh {}
abstract class FreshSlow implements Fresh, Future<void> {}
Future<void> fresh(Fresh f) async { await f; }
void main() {}
''';

List<Map<String, Object?>> _then(
  Component c,
  TypeEnvironment env,
  String n, {
  FutureWorld? world,
  String member = 'then',
}) {
  for (final lib in c.libraries) {
    if (!lib.importUri.toString().endsWith('app.dart')) continue;
    for (final p in [
      ...lib.procedures,
      for (final cls in lib.classes) ...cls.procedures,
    ]) {
      if (p.name.text != n) continue;
      return [
        for (final r in externalReferencesOf(p, {}, types: env, world: world))
          if (r['library'] == 'dart:async' &&
              r['class'] == 'Future' &&
              r['member'] == member)
            r,
      ];
    }
  }
  throw StateError('no $n');
}

Component _compile(String host, Directory dir, String name, String source) {
  // Always `app.dart`, so the release and the patch hold the same library URI.
  File(
    '${dir.path}/app.dart',
  ).writeAsStringSync("import 'dart:async';\nimport 'other.dart';\n$source");
  final r = Process.runSync(host, [
    'compile',
    'kernel',
    '${dir.path}/app.dart',
    '-o',
    '${dir.path}/$name.dill',
  ]);
  if (r.exitCode != 0) {
    stderr.writeln(r.stderr);
    exit(2);
  }
  final c = Component();
  BinaryBuilder(
    File('${dir.path}/$name.dill').readAsBytesSync(),
  ).readComponent(c);
  return c;
}

void main() {
  final host = Platform.environment['HOST_DART'];
  if (host == null) {
    stderr.writeln('set HOST_DART to the host dart, see the header');
    exit(2);
  }
  final dir = Directory.systemTemp.createTempSync('await_refs_test');
  try {
    File('${dir.path}/other.dart').writeAsStringSync(_other);
    final c = _compile(host, dir, 'app', _source);
    final core = CoreTypes(c);
    final env = TypeEnvironment(core, ClassHierarchy(c, core));

    check(analysisVersion == 28, 'analysis version is 28');

    List<Map<String, Object?>> then(String n) =>
        _then(c, env, n, world: FutureWorld(env));
    bool narrowed(String n, String cls) =>
        then(n).length == 1 && then(n).single['receiverClass'] == cls;
    bool unnarrowed(String n) =>
        then(n).length == 1 && !then(n).single.containsKey('receiverClass');
    bool nothing(String n) => then(n).isEmpty;
    // Exactly these receiver classes, no other entry.
    // The duplicate check is the `toSet()` clause: equal length and every
    // class in the set would also pass for the same class listed twice.
    bool exactly(String n, Set<String> classes) {
      final entries = then(n);
      return entries.length == classes.length &&
          entries.every((e) => classes.contains(e['receiverClass'])) &&
          entries.map((e) => e['receiverClass']).toSet().length ==
              classes.length;
    }

    check(narrowed('ticker', 'Ticker'), 'await on a Future subtype names it');
    check(unnarrowed('plain'), 'await on a Future<int> is unnarrowed');
    check(unnarrowed('nullable'), 'await on a nullable Future is unnarrowed');
    check(nothing('nonFuture'), 'await on an int, a String, a record: nothing');
    check(unnarrowed('dyn'), 'await on dynamic is unnarrowed');
    check(unnarrowed('futureOr'), 'await on a FutureOr is unnarrowed');
    check(unnarrowed('object'), 'await on Object? is unnarrowed');
    check(
      narrowed('iface', 'Slow'),
      'await on an interface some Future subtype implements names that class',
    );
    check(nothing('retModel'), 'return of a Model reports nothing');
    check(nothing('awaitModel'), 'await on a Model reports nothing');
    check(
      unnarrowed('waits') && unnarrowed('waitsRecord'),
      '[a, b].wait and (a, b).wait are Future.then',
    );
    check(narrowed('twice', 'Ticker'), 'repeated awaits are one entry');
    check(nothing('none'), 'no await, no entry');
    check(narrowed('gen', 'Ticker'), 'an await in an async* body');
    check(narrowed('closure', 'Ticker'), 'an await in a closure');
    check(narrowed('local', 'Ticker'), 'an await in a local function');
    check(nothing('awaitFor'), 'await for reports no then');
    check(unnarrowed('ext'), 'await on an extension type implementing Future');
    check(
      narrowed('ret', 'Ticker'),
      'return of a Future subtype from an async body',
    );
    check(nothing('retInt'), 'return of an int from an async body');
    check(nothing('retSync'), 'return from a non-async body is not a chain');
    check(nothing('retGen'), 'return in an async* body is not a chain');
    check(nothing('retClosure'), 'a closure that is not async does not chain');
    check(narrowed('completer', 'Ticker'), 'Completer.complete(future)');
    check(narrowed('value', 'Ticker'), 'Future.value(future)');
    check(unnarrowed('wait'), 'Future.wait and Future.any are unnarrowed');
    check(narrowed('stream', 'Ticker'), 'Stream.fromFuture and asStream');
    check(nothing('unrelated'), 'Completer.complete(1), Future.value(1)');
    check(exactly('iface', {'Slow'}), 'an interface: exactly [Slow]');
    check(exactly('viaMix', {'MixSlow'}), 'a mixin application subtype');
    check(
      exactly('viaChain', {'Leaf'}),
      'an extends chain, from the grandparent',
    );
    check(exactly('viaParent', {'Leaf'}), 'an extends chain, from the parent');
    check(
      exactly('nullableIface', {'Slow'}),
      'a nullable interface names Slow',
    );
    check(nothing('nullableModel'), 'a nullable Model reports nothing');
    check(exactly('generic', {'GenSlow'}), 'a generic instantiation');
    check(
      exactly('genericOther', {'GenSlow'}),
      'Gen<String> is asked like Gen<int>: the class decides',
    );
    check(
      exactly('sdkIface', {'CmpSlow'}),
      'an SDK interface, Comparable<int>',
    );
    check(nothing('sdkNone'), 'an SDK interface no Future implements');
    check(
      exactly('foreign', {'ForeignSlow'}),
      'an interface of another library',
    );
    check(exactly('ign', {'Ticker'}), 'Future.ignore() names the receiver');
    check(unnarrowed('ignPlain'), 'Future<int>.ignore() is unnarrowed');
    check(exactly('onErr', {'Ticker'}), 'Future.onError() names the receiver');
    check(exactly('tearIgn', {'Ticker'}), 'a tear-off of ignore names it');
    check(
      then('tearErr').length == 2 &&
          then('tearErr').any((e) => e['receiverClass'] == 'Ticker') &&
          then('tearErr').any((e) => !e.containsKey('receiverClass')),
      'a tear-off of onError names it and adds the unnarrowed entry',
    );
    // B1: the handler of Future.onError is a callback; the receiver is a
    // provable _Future, so only the handler's result can name Ticker.
    check(
      then('b1').any((e) => e['receiverClass'] == 'Ticker') &&
          then('b1').any((e) => e['receiverClass'] == '_Future'),
      'onError handler returning a Ticker names it',
    );
    check(
      then('b1Int').length == 1 &&
          then('b1Int').single['receiverClass'] == '_Future',
      'onError handler returning an int adds nothing',
    );
    check(
      then('b1Tear').any((e) => !e.containsKey('receiverClass')),
      'a tear-off of onError reports unnarrowed for its later handler',
    );
    // B2: a tear-off of a chain member reports unnarrowed.
    for (final n in [
      'b2WhenComplete',
      'b2Delayed',
      'b2Microtask',
      'b2AsyncMap',
      'b2Ctor',
      'b2Then',
    ]) {
      check(
        then(n).any((e) => !e.containsKey('receiverClass')),
        'a tear-off of a chain member is unnarrowed ($n)',
      );
    }
    check(nothing('noTearOff'), 'a tear-off of a plain function: nothing');
    check(
      then('cbObjectTyped').any((e) => !e.containsKey('receiverClass')),
      'a dynamic callback on a Future subtype is unnarrowed',
    );
    // Requires exactly one `then` entry, so a function with an unrelated
    // `.then` would fail here.
    bool futureImpl(String n) =>
        then(n).length == 1 &&
        then(n).single['receiverClass'] == '_Future' &&
        then(n).single['receiverLibrary'] == 'dart:async';
    check(futureImpl('awaitAsyncFn'), 'await of an async function: _Future');
    check(futureImpl('awaitStatic'), 'await of an async static method');
    check(futureImpl('awaitExt'), 'await of an async extension method');
    check(futureImpl('viaSuper'), 'await of an async super method call');
    check(futureImpl('retAsyncFn'), 'return of an async function call');
    check(futureImpl('completerAsyncFn'), 'Completer.complete(async call)');
    check(futureImpl('awaitDelayed'), 'await Future.delayed is a _Future');
    check(futureImpl('awaitValue'), 'await Future.value is a _Future');
    // A computation's result is chained into the `_Future`, and may be a
    // `TickerFuture`: not narrowed.
    check(
      unnarrowed('awaitMicrotask'),
      'await Future.microtask(computation) is unnarrowed',
    );
    check(
      unnarrowed('awaitUnnamedCtor'),
      'await Future(computation) is unnarrowed',
    );
    // The await is unnarrowed, and (since 26) the callback's `Ticker` result
    // is its own entry.
    bool awaitAndTicker(String n) =>
        then(n).length == 2 &&
        then(n).any((e) => !e.containsKey('receiverClass')) &&
        then(n).any((e) => e['receiverClass'] == 'Ticker');
    check(
      awaitAndTicker('awaitDelayedTicker'),
      'await Future.delayed(d, () => ticker): unnarrowed await and Ticker',
    );
    check(
      awaitAndTicker('awaitMicrotaskTicker'),
      'await Future.microtask(() => ticker): unnarrowed await and Ticker',
    );
    check(
      unnarrowed('explicitThen'),
      'an explicit .then on an async call never carries a receiver',
    );
    check(
      awaitAndTicker('awaitSyncTicker'),
      'await Future.sync(() => ticker) is not a _Future: unnarrowed, and Ticker',
    );
    check(
      unnarrowed('viaMixSuper'),
      'super call in a mixin names the on type member: unnarrowed',
    );
    check(
      unnarrowed('awaitFutureError'),
      'await Future.error is not narrowed',
    );
    check(
      !futureImpl('awaitAsyncStar'),
      'a call of an async* function is not narrowed to _Future',
    );
    check(
      then('awaitValueOfFuture').length == 2 &&
          then(
            'awaitValueOfFuture',
          ).any((e) => e['receiverClass'] == '_Future') &&
          then('awaitValueOfFuture').any((e) => e['receiverClass'] == 'Ticker'),
      'await Future.value(ticker): the await is a new _Future (narrowed on '
      'purpose), the chain of the ticker is its own Ticker entry',
    );
    check(
      unnarrowed('awaitInstance'),
      'await of an interface call stays unnarrowed: an override may differ',
    );
    check(
      unnarrowed('awaitSyncFn'),
      'await of a non-async function returning Future stays unnarrowed',
    );
    check(unnarrowed('awaitVariable'), 'await of a variable stays unnarrowed');
    check(unnarrowed('awaitTearOff'), 'await of a tear-off call is unnarrowed');
    check(
      then('awaitMixed').length == 2 &&
          then('awaitMixed').any((e) => e['receiverClass'] == '_Future') &&
          then('awaitMixed').any((e) => e['receiverClass'] == 'Ticker'),
      'one provable await and one Ticker await report both',
    );
    check(
      _then(c, env, 'iface').length == 1 &&
          !_then(c, env, 'iface').single.containsKey('receiverClass'),
      'no world: an interface is not narrowed',
    );

    // Analysis 26: the result of a callback is chained with `then`.
    check(
      then('cbWhenComplete').length == 2 &&
          then('cbWhenComplete').any((e) => e['receiverClass'] == 'Ticker') &&
          then('cbWhenComplete').any((e) => !e.containsKey('receiverClass')),
      'whenComplete(() => ticker) names Ticker (and the await is unnarrowed)',
    );
    check(exactly('cbCatchError', {'Ticker'}), 'catchError(() => ticker)');
    check(exactly('cbTimeout', {'Ticker'}), 'timeout(onTimeout: () => ticker)');
    check(nothing('cbTimeoutPlain'), 'timeout with no callback: nothing');
    check(exactly('cbDelayed', {'Ticker'}), 'Future.delayed computation');
    check(nothing('cbDelayedInt'), 'Future.delayed computation of an int');
    check(exactly('cbMicrotask', {'Ticker'}), 'Future.microtask computation');
    check(exactly('cbSync', {'Ticker'}), 'Future.sync computation');
    check(exactly('cbUnnamed', {'Ticker'}), 'Future(computation)');
    check(exactly('cbForEach', {'Ticker'}), 'Future.forEach callback');
    check(unnarrowed('cbDoWhile'), 'Future.doWhile callback of FutureOr<bool>');
    check(exactly('cbAsyncMap', {'Ticker'}), 'Stream.asyncMap callback');
    check(nothing('cbAsyncMapInt'), 'Stream.asyncMap callback of an int');
    check(
      futureImpl('cbAsyncClosure'),
      'an async closure returns a _Future, which is chained without then',
    );
    check(unnarrowed('cbDynamic'), 'a callback returning dynamic: unnarrowed');
    check(unnarrowed('cbVoid'), 'a void callback is unnarrowed');
    check(unnarrowed('cbFutureOr'), 'a callback returning FutureOr');
    check(exactly('cbTearOff', {'Ticker'}), 'a tear-off or variable callback');
    check(
      unnarrowed('cbFunctionDyn'),
      'a dynamic callback value is unnarrowed',
    );
    check(
      unnarrowed('cbFunction'),
      'a callback cast from Function is unnarrowed',
    );
    check(
      exactly('cbOnTicker', {'Ticker'}),
      'whenComplete on a Future subtype',
    );
    check(
      then('cbThen').any((e) => e['receiverClass'] == 'Ticker'),
      'then((_) => ticker) names Ticker',
    );
    check(
      then('cbThenInt').length == 1 &&
          !then('cbThenInt').single.containsKey('receiverClass'),
      'then((v) => int): only the explicit then, no callback entry',
    );
    check(
      then('cbThenAsync').any((e) => e['receiverClass'] == '_Future'),
      'then((_) async => 1) names _Future',
    );
    check(nothing('cbNotAFuture'), 'Iterable.map is not a chain');

    // Analysis 28: futures handed to a `dart:async` API that chains them.
    List<Map<String, Object?>> wc(String n) =>
        _then(c, env, n, world: FutureWorld(env), member: 'whenComplete');
    bool wcIs(String n, String? cls) =>
        wc(n).length == 1 && wc(n).single['receiverClass'] == cls;
    check(wcIs('hPause', 'Ticker'), 'pause(ticker) is whenComplete on Ticker');
    check(wc('hPauseNone').isEmpty, 'pause() and pause(null): nothing');
    check(wcIs('hPauseAsync', '_Future'), 'pause(async call) names _Future');
    check(
      wcIs('hOnCancel', 'Ticker') && narrowed('hOnCancel', 'Ticker'),
      'StreamController(onCancel: ticker): whenComplete and then on Ticker',
    );
    check(
      wc('hOnCancelBlock').isEmpty && nothing('hOnCancelBlock'),
      'an onCancel that returns nothing',
    );
    check(
      wc('hBroadcast').isEmpty,
      'StreamController.broadcast ignores what onCancel returns',
    );
    check(
      wcIs('hSetOnCancel', 'Ticker') && narrowed('hSetOnCancel', 'Ticker'),
      'controller.onCancel = () => ticker: whenComplete and then',
    );
    check(wc('hSetOnListen').isEmpty, 'controller.onListen is not chained');
    check(
      unnarrowed('hPipe') && wc('hPipe').isEmpty,
      'Stream.pipe is an unnarrowed then',
    );
    check(wcIs('hTearPause', null), 'a tear-off of pause is unnarrowed');
    check(
      wcIs('hTearCtor', null) && unnarrowed('hTearCtor'),
      'a tear-off of the StreamController constructor is unnarrowed',
    );
    check(unnarrowed('hSuperPipe'), 'super.pipe(c) is an unnarrowed then');
    check(
      unnarrowed('hSuperTearPipe'),
      'a tear-off of super.pipe is unnarrowed',
    );
    check(unnarrowed('hTearPipe'), 'a tear-off of pipe is unnarrowed');
    check(
      wc('hResume').isEmpty && nothing('hResume'),
      'resume() chains nothing',
    );

    // The release's classes count: `Gone` is only in the base.
    final base = _compile(host, dir, 'base', _baseSource);
    final patched = _compile(host, dir, 'patched', _patchedSource);
    final pCore = CoreTypes(patched);
    final pEnv = TypeEnvironment(pCore, ClassHierarchy(patched, pCore));
    List<Map<String, Object?>> ifaceWith(FutureWorld w) =>
        _then(patched, pEnv, 'iface', world: w);
    check(
      ifaceWith(FutureWorld(pEnv)).isEmpty,
      'patched component alone: a deleted Future subtype is invisible',
    );
    // The same construction the analyzer's main uses.
    final withBase = ifaceWith(futureWorldFor(pEnv, base));
    check(
      withBase.length == 1 && withBase.single['receiverClass'] == 'Gone',
      'a Future subtype only in the release is named: exactly [Gone]',
    );
    // A kernel without its platform: dart:core names no classes.
    final unlinkedBase = _compile(host, dir, 'base', _baseSource);
    unlinkedBase.libraries
        .firstWhere((l) => l.importUri.toString() == 'dart:core')
        .classes
        .clear();
    check(
      !componentIsLinked(unlinkedBase),
      'a platformless kernel is unlinked',
    );
    final unlinked = ifaceWith(futureWorldFor(pEnv, unlinkedBase));
    check(
      unlinked.length == 1 && !unlinked.single.containsKey('receiverClass'),
      'a release kernel that cannot be asked leaves the entry unnarrowed',
    );
    // A class the patch adds has no release counterpart: patched subtypes only.
    final fresh = _then(
      patched,
      pEnv,
      'fresh',
      world: futureWorldFor(pEnv, base),
    );
    check(
      fresh.length == 1 && fresh.single['receiverClass'] == 'FreshSlow',
      'a class only the patch has is asked of the patched component: [FreshSlow]',
    );
    // The same class name under another library URI is not new: the release's
    // subtypes cannot be found, so the entry is not narrowed.
    final moved = _compile(host, dir, 'base', _baseSource);
    moved.libraries
        .firstWhere((l) => l.importUri.toString().endsWith('app.dart'))
        .importUri = Uri.parse(
      'file:///moved/app.dart',
    );
    final missed = ifaceWith(futureWorldFor(pEnv, moved));
    check(
      missed.length == 1 && !missed.single.containsKey('receiverClass'),
      'a class whose library URI moved is not narrowed',
    );
    final boxMember = then('f');
    check(
      boxMember.length == 1 && !boxMember.single.containsKey('receiverClass'),
      'await on a T extends Future<int> is Future.then',
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
  if (_failures > 0) exit(1);
  stdout.writeln('all passed');
}
