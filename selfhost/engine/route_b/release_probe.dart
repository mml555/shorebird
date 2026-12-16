// cspell:words CALLSITES callsite targetable
//
// route_b_release_probe -- P4.1's instrument. Answers ONE question about a
// release, for one target at a time:
//
//     Did a supported invocation site of this target survive compilation?
//
// It does NOT answer whether runtime control flow reaches that site. A dead
// branch has a surviving call site and is never executed, and this probe reports
// it GREEN. See P41_RELEASE_PROBE_SPEC.md; that distinction is the whole reason
// the instrument exists rather than being inferred from a patch's outcome.
//
// WHY THIS LIVES IN THE CELL. It encodes gen_snapshot's v8 snapshot-profile
// schema and the VM's object-pool call form. Both are properties of the
// COMPILER that produced the release, so a probe from another lineage would
// misread the profile the same way a mismatched kernel reader misreads a dill.
// The producer never parses profile JSON; it asks the matching cell.
//
// The measured fact this rests on (evidence/p41_measurement_note.md): a
// patchable static call loads the callee's entry point out of the CALLER's
// object pool, so `target Function <- ObjectPool <- caller Code` IS a surviving
// call site. A folded target still has a Function node but no such pool.
//
// Revision 2 adds the switchable call (evidence/untabled_overrides). A selector
// with no dispatch-table slot is called through an `UnlinkedCall` naming the
// selector, held in the caller's pool, and the runtime links it to whatever
// the receiver's class implements -- the patched body included, because the
// cell's runtime never links an attached function monomorphic. So
// `UnlinkedCall(target_name_ == member) <- ObjectPool <- caller Code` is also a
// surviving site. It names a SELECTOR, not this class's member: like a dead
// branch, a site whose receivers never include the target's class is reported
// green, and the spec says why that direction is the right one to be wrong in.
// Revision 2 also tells the target's own code from a caller by identity, not
// by name (see _isOwnCode): revision 1 misfiled same-named callers.
// Switchable sites count only under a revision-2 binding, which the CLI writes
// for a release built with --route_b_untabled_overrides: without the flag no
// selector lacks a table row, and an UnlinkedCall of the same name is some
// other call.
import 'dart:convert';
import 'dart:io';

/// Bumped when the classification or the evidence shape changes. Recorded in the
/// output and checked against the release binding, so a profile produced under
/// one revision cannot be silently consumed under another.
const probeRevision = 2;

/// Binding revisions this probe reads. A revision-1 binding is read with
/// revision 1's classification: the CLI writes revision 2 exactly when it built
/// the release with `--route_b_untabled_overrides`, and without that flag no
/// selector lacks a table row, so an `UnlinkedCall` naming the target is an
/// unrelated call and must not count. A revision-1 probe refuses a revision-2
/// binding rather than read it without the switchable category.
const _acceptedBindingRevisions = {1, 2};

/// The first binding revision whose release has untabled selectors.
const _switchableBindingRevision = 2;

/// The profile schema this probe was written against. There is no version field
/// in the profile itself, so the shape is asserted STRUCTURALLY: if gen_snapshot
/// changes the layout, this fails closed as PROFILE_INVALID rather than reading
/// the wrong columns. Indexing the wrong array is not hypothetical -- the first
/// decode of this format read `type` out of `strings` instead of
/// `meta.node_types`, and every count it produced had to be voided.
const _nodeFields = ['type', 'name', 'id', 'self_size', 'edge_count'];
const _edgeFields = ['type', 'name_or_index', 'to_node'];
const _requiredNodeTypes = [
  'Function',
  'Class',
  'Library',
  'Code',
  'ObjectPool',
];

/// Internal result model (spec §3). Deliberately finer than the product
/// vocabulary: the producer collapses four of these to UNKNOWN, but collapsing
/// them HERE would turn a broken instrument into a confident verdict about code.
enum ProbeResult {
  targetNotFound('TARGET_NOT_FOUND'),
  targetAmbiguous('TARGET_AMBIGUOUS'),
  profileInvalid('PROFILE_INVALID'),
  artifactBindingMismatch('ARTIFACT_BINDING_MISMATCH'),
  zeroQualifyingCallsites('ZERO_QUALIFYING_CALLSITES'),
  oneOrMoreQualifyingCallsites('ONE_OR_MORE_QUALIFYING_CALLSITES');

  const ProbeResult(this.wire);
  final String wire;
}

class Evidence {
  int targetFunctionNodes = 0;
  int callerOwnedPools = 0;
  int tearoffPools = 0;
  int selfOwnedPools = 0;
  int unownedPools = 0;
  int otherReferrers = 0;
  int switchableSites = 0;

  /// Tear-offs of the target that something actually holds: the tear-off's
  /// code calls the target through its patchable entry, and its closure is in
  /// a pool owned by other code. A tear-off whose closure nothing holds stays
  /// in [tearoffPools] and counts for nothing, as before.
  int liveTearoffs = 0;
  final callers = <String>[];

  /// The members whose compiled code holds an INLINED copy of the target,
  /// read from each Code's `inlined_id_to_function_` (kept for stack traces).
  /// A patch that replaces the target and not these leaves them running the
  /// release's body, whatever the call-site count says, so the producer must
  /// carry them too. Named in the producer's `library#Class.member` form; a
  /// closure is named by the member that declares it, since replacing that
  /// member is what replaces the closure. Sorted, without duplicates.
  final inlinedInto = <String>{};

  Map<String, Object?> toJson() => {
    'target_function_nodes': targetFunctionNodes,
    // The two inputs to the policy fact. Everything else is recorded so a
    // change in the incidental counts is visible instead of silent.
    'caller_owned_pools': callerOwnedPools,
    // Since revision 2: switchable call sites naming the target's selector,
    // in a caller's pool.
    'switchable_sites': switchableSites,
    // Since 2026-11-15: held tear-offs, e.g. `onGenerateRoute: routeFor`.
    'live_tearoffs': liveTearoffs,
    'tearoff_pools': tearoffPools,
    'self_owned_pools': selfOwnedPools,
    'unowned_pools': unownedPools,
    'other_referrers': otherReferrers,
    'callers': callers,
    // Since 2026-11-15. A probe that predates it omits the key; the producer
    // reads that as "not established", never as "none".
    'inlined_into': (inlinedInto.toList()..sort()),
  };
}

/// A target's logical identity (spec §4). The STRING is how this profile is
/// looked up today; the identity is the triple. Names are usable because Route
/// B's dynamic interface keeps targetable members bindable by name even under
/// obfuscation -- measured, and the reason lookup is allowed to use them.
class TargetId {
  TargetId(this.library, this.className, this.member);

  /// `package:foo/bar.dart#Class.member`, or `package:foo/bar.dart#topLevel`.
  /// Accessors must be passed in VM form: `get:x` / `set:x`.
  factory TargetId.parse(String spec) {
    final hash = spec.indexOf('#');
    if (hash <= 0 || hash == spec.length - 1) {
      throw FormatException('target must be "<library uri>#<selector>"', spec);
    }
    final library = spec.substring(0, hash);
    final selector = spec.substring(hash + 1);
    // A dot separates class from member, but `get:`/`set:` prefixes contain no
    // dot and a top-level selector has none either.
    final dot = selector.lastIndexOf('.');
    if (dot <= 0) return TargetId(library, null, selector);
    return TargetId(
      library,
      selector.substring(0, dot),
      selector.substring(dot + 1),
    );
  }

  final String library;
  final String? className;
  final String member;

  /// Top-level members are owned by the VM's `::` pseudo-class.
  String get owningClassName => className ?? '::';

  @override
  String toString() =>
      '$library#${className == null ? member : '$className.$member'}';
}

/// A decoded profile. Nothing here is clever; the value is that every structural
/// assumption is checked once, in one place, and a violation is PROFILE_INVALID.
class Profile {
  Profile._(this._types, this._names, this._out, this._in);

  final List<String> _types;
  final List<String> _names;
  final List<List<ProfileEdge>> _out;
  final List<List<ProfileEdge>> _in;

  int get nodeCount => _types.length;

  static (Profile?, String?) decode(Object? json) {
    if (json is! Map) return (null, 'top level is not an object');
    final snapshot = json['snapshot'];
    if (snapshot is! Map) return (null, 'no snapshot object');
    final meta = snapshot['meta'];
    if (meta is! Map) return (null, 'no snapshot.meta');

    final nodeFields = (meta['node_fields'] as List?)?.cast<String>();
    final edgeFields = (meta['edge_fields'] as List?)?.cast<String>();
    if (nodeFields == null || !_sameList(nodeFields, _nodeFields)) {
      return (null, 'node_fields is $nodeFields, expected $_nodeFields');
    }
    if (edgeFields == null || !_sameList(edgeFields, _edgeFields)) {
      return (null, 'edge_fields is $edgeFields, expected $_edgeFields');
    }
    // node_types/edge_types are lists-of-lists; the first entry is the name
    // table. Reading the type out of `strings` instead of here is the decode bug
    // that voided a whole measurement, so it is asserted rather than assumed.
    final nodeTypes = _firstNameTable(meta['node_types']);
    final edgeTypes = _firstNameTable(meta['edge_types']);
    if (nodeTypes == null) return (null, 'meta.node_types is not a name table');
    if (edgeTypes == null) return (null, 'meta.edge_types is not a name table');
    for (final t in _requiredNodeTypes) {
      if (!nodeTypes.contains(t)) return (null, 'node type "$t" is absent');
    }

    final strings = (json['strings'] as List?)?.cast<String>();
    final nodes = (json['nodes'] as List?)?.cast<num>();
    final edges = (json['edges'] as List?)?.cast<num>();
    if (strings == null) return (null, 'no strings array');
    if (nodes == null) return (null, 'no nodes array');
    if (edges == null) return (null, 'no edges array');

    final nf = nodeFields.length, ef = edgeFields.length;
    if (nodes.length % nf != 0) return (null, 'nodes array is ragged');
    if (edges.length % ef != 0) return (null, 'edges array is ragged');

    final n = nodes.length ~/ nf;
    final declaredNodes = snapshot['node_count'];
    if (declaredNodes is num && declaredNodes.toInt() != n) {
      return (null, 'node_count is $declaredNodes but the array holds $n');
    }
    final declaredEdges = snapshot['edge_count'];
    if (declaredEdges is num && declaredEdges.toInt() != edges.length ~/ ef) {
      return (null, 'edge_count disagrees with the edges array');
    }

    final types = List<String>.filled(n, '');
    final names = List<String>.filled(n, '');
    final counts = List<int>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final t = nodes[i * nf].toInt();
      final nm = nodes[i * nf + 1].toInt();
      if (t < 0 || t >= nodeTypes.length) return (null, 'node $i type $t');
      if (nm < 0 || nm >= strings.length) return (null, 'node $i name $nm');
      types[i] = nodeTypes[t];
      names[i] = strings[nm];
      counts[i] = nodes[i * nf + 4].toInt();
    }

    final out = List.generate(n, (_) => <ProfileEdge>[], growable: false);
    final incoming = List.generate(n, (_) => <ProfileEdge>[], growable: false);
    // Edges are laid out per node in node order. Consuming the array EXACTLY is
    // the check: a leftover or a short read means the layout is not what this
    // probe was written against.
    var pos = 0;
    for (var i = 0; i < n; i++) {
      for (var k = 0; k < counts[i]; k++) {
        if (pos + ef > edges.length) return (null, 'edges array ends early');
        final et = edges[pos].toInt();
        final nameOrIndex = edges[pos + 1].toInt();
        final to = edges[pos + 2].toInt();
        pos += ef;
        if (et < 0 || et >= edgeTypes.length) return (null, 'edge type $et');
        // `to_node` is a BYTE OFFSET into the flat nodes array, not an index.
        if (to % nf != 0) return (null, 'to_node $to is not a node boundary');
        final dst = to ~/ nf;
        if (dst < 0 || dst >= n) return (null, 'to_node $to out of range');
        // For `property` edges name_or_index indexes `strings`; for `element`
        // edges it is a pool/array index and must NOT be read as a string.
        final kind = edgeTypes[et];
        final label =
            kind == 'property' &&
                nameOrIndex >= 0 &&
                nameOrIndex < strings.length
            ? strings[nameOrIndex]
            : null;
        final e = ProfileEdge(i, dst, kind, label);
        out[i].add(e);
        incoming[dst].add(e);
      }
    }
    if (pos != edges.length) {
      return (null, 'edges array has ${edges.length - pos} bytes left over');
    }
    return (Profile._(types, names, out, incoming), null);
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static List<String>? _firstNameTable(Object? v) {
    if (v is! List || v.isEmpty) return null;
    final first = v.first;
    if (first is! List) return null;
    return first.map((e) => '$e').toList();
  }

  String typeOf(int i) => _types[i];
  String nameOf(int i) => _names[i];

  int? property(int node, String name) {
    for (final e in _out[node]) {
      if (e.kind == 'property' && e.label == name) return e.dst;
    }
    return null;
  }

  Iterable<ProfileEdge> referrersOf(int node) => _in[node];

  Iterable<int> nodesOfType(String type) {
    return Iterable<int>.generate(
      _types.length,
    ).where((i) => _types[i] == type);
  }
}

class ProfileEdge {
  ProfileEdge(this.src, this.dst, this.kind, this.label);
  final int src;
  final int dst;
  final String kind;
  final String? label;
}

/// One target's verdict.
class Verdict {
  Verdict(this.target, this.result, this.evidence, [this.detail]);
  final String target;
  final ProbeResult result;
  final Evidence evidence;
  final String? detail;

  Map<String, Object?> toJson() => {
    'target': target,
    'result': result.wire,
    if (detail != null) 'detail': detail,
    'evidence': evidence.toJson(),
  };
}

/// Resolves [id] to a single Function node and classifies its referrers.
/// [countSwitchable] is true only for a release built with
/// `--route_b_untabled_overrides` (a revision-2 binding); see
/// [_acceptedBindingRevisions].
Verdict classify(Profile p, TargetId id, {required bool countSwitchable}) {
  final ev = Evidence();

  // Identity: library URI -> owning class -> member. A bare selector is NOT the
  // identity; two libraries may each hold a `build`.
  final matches = <int>[];
  for (final fn in p.nodesOfType('Function')) {
    if (!_nameMatches(p.nameOf(fn), id.member)) continue;
    var owner = p.property(fn, 'owner_');
    // The function of a starting value belongs to its class through the file the
    // variable is in.
    if (owner != null &&
        id.member.startsWith('init:') &&
        p.typeOf(owner) == 'PatchClass') {
      owner = p.property(owner, 'wrapped_class_');
    }
    if (owner == null) continue;
    // THE OWNING CLASS IS MANGLED TOO when it is library-private: the profile
    // calls it `_FooState@306106223`, exactly as it does a private member. An
    // exact comparison here reported TARGET_NOT_FOUND for every member of a
    // private class -- which fails closed, but would refuse the very shape P1
    // proved on device. Found 2026-08-26 by the P6 obfuscation arm.
    if (!_nameMatches(p.nameOf(owner), id.owningClassName)) continue;
    final lib = _libraryOf(p, owner);
    if (lib == null || p.nameOf(lib) != id.library) continue;
    matches.add(fn);
  }
  ev.targetFunctionNodes = matches.length;
  if (matches.isEmpty) {
    return Verdict(
      '$id',
      ProbeResult.targetNotFound,
      ev,
      'no Function node with this identity -- absence of EVIDENCE, not '
          'evidence that no call site survived',
    );
  }
  if (matches.length > 1) {
    return Verdict(
      '$id',
      ProbeResult.targetAmbiguous,
      ev,
      '${matches.length} Function nodes share this identity; refusing to pick '
          'one',
    );
  }

  final fn = matches.single;
  for (final e in p.referrersOf(fn)) {
    if (p.typeOf(e.src) != 'ObjectPool') {
      ev.otherReferrers++;
      continue;
    }
    final owners = [
      for (final pe in p.referrersOf(e.src))
        if (p.typeOf(pe.src) == 'Code') pe.src,
    ];
    if (owners.isEmpty) {
      // Recorded, never counted. Ambiguous evidence must not be able to pass a
      // gate; that is one of the mutations the gate tests.
      ev.unownedPools++;
    } else if (owners.any((o) => p.nameOf(o).contains('[tear-off]'))) {
      ev.tearoffPools++;
    } else if (owners.any((o) => _isOwnCode(p, o, fn))) {
      ev.selfOwnedPools++;
    } else {
      ev.callerOwnedPools++;
      ev.callers.addAll(owners.map(p.nameOf));
    }
  }

  // THE STARTING VALUE of a top-level or static variable (`init:name`). No code
  // calls it: every read of the variable goes to a stub that finds the function
  // through the Field when the variable has no value yet. So what a call site is
  // for another target, the function and its code being in the release is here.
  if (id.member.startsWith('init:')) {
    final hasCode = p.property(fn, 'code_') != null;
    return Verdict(
      '$id',
      hasCode
          ? ProbeResult.oneOrMoreQualifyingCallsites
          : ProbeResult.zeroQualifyingCallsites,
      ev,
      hasCode ? null : 'the variable has no compiled starting value to replace',
    );
  }

  // Inlined copies. The edge from a Code to the Array of functions inlined into
  // it is the only place the profile records inlining, and it is exact: the
  // array is what symbolizes inlined frames in a stack trace.
  for (final e in p.referrersOf(fn)) {
    if (p.typeOf(e.src) != 'Array') continue;
    for (final ae in p.referrersOf(e.src)) {
      if (p.typeOf(ae.src) != 'Code' || ae.label != 'inlined_id_to_function_') {
        continue;
      }
      final owner = p.property(ae.src, 'owner_');
      if (owner == null || owner == fn) continue;
      final member = _memberIdOf(p, owner);
      // The target's own tear-off, inlining the target: not a member a patch
      // could carry, and not a live call path either (see below).
      if (member == '$id') continue;
      ev.inlinedInto.add(member ?? '<unresolved ${p.nameOf(ae.src)}>');
    }
  }

  final selector = p.nameOf(fn);
  final switchableCalls = countSwitchable
      ? p.nodesOfType('UnlinkedCall')
      : const <int>[];
  for (final call in switchableCalls) {
    final name = p.property(call, 'target_name_');
    if (name == null || p.nameOf(name) != selector) continue;
    for (final e in p.referrersOf(call)) {
      if (p.typeOf(e.src) != 'ObjectPool') continue;
      final owners = [
        for (final pe in p.referrersOf(e.src))
          if (p.typeOf(pe.src) == 'Code') pe.src,
      ];
      // The same exclusions as a direct reference: an unowned pool is
      // ambiguous, and a tear-off or the target's own code is not a caller.
      if (owners.isEmpty ||
          owners.any((o) => p.nameOf(o).contains('[tear-off]')) ||
          owners.any((o) => _isOwnCode(p, o, fn))) {
        continue;
      }
      ev.switchableSites++;
      ev.callers.addAll(owners.map(p.nameOf));
    }
  }

  // Held tear-offs. `onGenerateRoute: routeFor` calls routeFor only through
  // `[tear-off] routeFor`, whose code reaches it through the pool entry the
  // patch redirects. Counted when (1) that code's pool holds the target and
  // its inlined functions do not, and (2) the tear-off's Closure is in a pool
  // another Code owns, so something can call it. Tear-off machinery alone,
  // which exists for functions nothing tears off, satisfies neither.
  for (final tf in p.nodesOfType('Function')) {
    if (!p.nameOf(tf).startsWith('[tear-off] ')) continue;
    final data = p.property(tf, 'data_');
    if (data == null || p.property(data, 'parent_function_') != fn) continue;
    final code = p.property(tf, 'code_');
    if (code == null) continue;
    final pool = p.property(code, 'object_pool_');
    final callsTarget =
        pool != null && p.referrersOf(fn).any((e) => e.src == pool);
    final inlined = p.property(code, 'inlined_id_to_function_');
    final inlinesTarget =
        inlined != null && p.referrersOf(fn).any((e) => e.src == inlined);
    if (!callsTarget || inlinesTarget) continue;
    final holders = <int>{};
    for (final ce in p.referrersOf(tf)) {
      if (p.typeOf(ce.src) != 'Closure') continue;
      for (final pe in p.referrersOf(ce.src)) {
        if (p.typeOf(pe.src) != 'ObjectPool') continue;
        for (final oe in p.referrersOf(pe.src)) {
          if (p.typeOf(oe.src) != 'Code') continue;
          if (oe.src == code || _isOwnCode(p, oe.src, fn)) continue;
          holders.add(oe.src);
        }
      }
    }
    if (holders.isEmpty) continue;
    ev.liveTearoffs++;
    ev.callers.addAll(holders.map(p.nameOf));
  }

  return Verdict(
    '$id',
    ev.callerOwnedPools + ev.switchableSites + ev.liveTearoffs >= 1
        ? ProbeResult.oneOrMoreQualifyingCallsites
        : ProbeResult.zeroQualifyingCallsites,
    ev,
  );
}

/// The `library#Class.member` identity of the member that declares [function]:
/// a closure climbs `ClosureData.parent_function_` to the member it is written
/// in. Null when the profile does not establish one, which the caller reports
/// rather than drops.
String? _memberIdOf(Profile p, int function) {
  var f = function;
  for (var depth = 0; depth < 64; depth++) {
    final data = p.property(f, 'data_');
    final parent = data == null || p.typeOf(data) != 'ClosureData'
        ? null
        : p.property(data, 'parent_function_');
    if (parent == null || p.typeOf(parent) != 'Function') break;
    f = parent;
  }
  final owner = p.property(f, 'owner_');
  if (owner == null) return null;
  final lib = _libraryOf(p, owner);
  if (lib == null) return null;
  final className = _baseName(p.nameOf(owner));
  final member = _baseName(p.nameOf(f));
  return className == '::'
      ? '${p.nameOf(lib)}#$member'
      : '${p.nameOf(lib)}#$className.$member';
}

/// `_foo@12345` -> `_foo`; a public name is returned as is.
String _baseName(String profileName) {
  final at = profileName.indexOf('@');
  return at > 0 ? profileName.substring(0, at) : profileName;
}

/// A library-private NAME is mangled `_foo@12345` in the profile -- members and
/// CLASSES alike. Scoping is already by library and the mangling id is
/// per-library, so matching the base name inside one library cannot collide.
bool _nameMatches(String profileName, String member) {
  if (profileName == member) return true;
  final at = profileName.indexOf('@');
  return at > 0 && profileName.substring(0, at) == member;
}

int? _libraryOf(Profile p, int owner) {
  final direct = p.property(owner, 'library_');
  if (direct != null && p.typeOf(direct) == 'Library') return direct;
  // A PatchClass wraps the class it patches; follow it rather than reporting the
  // target as absent.
  for (final name in const [
    'patched_class_',
    'origin_class_',
    'wrapped_class_',
  ]) {
    final wrapped = p.property(owner, name);
    if (wrapped != null) {
      final lib = p.property(wrapped, 'library_');
      if (lib != null && p.typeOf(lib) == 'Library') return lib;
    }
  }
  return null;
}

/// Whether [code] is [fn]'s own compiled code. Decided by IDENTITY (the Code's
/// `owner_` is this Function node), never by name. Revision 1 compared names,
/// and a caller that shares the target's name is the common case, not an edge:
/// the framework calls every widget's build() from StatelessElement.build and
/// StatefulElement.build, and a cid-check chain over two implementations of
/// `render` sits in whatever calls `render`. A name test filed those sites as
/// the target's own pool and reported no call site.
bool _isOwnCode(Profile p, int code, int fn) =>
    p.property(code, 'owner_') == fn;

const _usage = '''
route_b_release_probe -- did a supported invocation site of a target survive
compilation?

  route_b_release_probe --profile <profile.json> --binding <binding.json>
                        --artifact-sha256 <hex> --target <lib#selector> ...

  --profile          the release's v8 snapshot profile, from gen_snapshot
                     --write-v8-snapshot-profile-to
  --binding          the sidecar's binding metadata, written by the release
  --artifact-sha256  the digest of the artifact the producer is about to patch
  --cell-id          the cell the producer resolved, if it should be checked
  --target           <library uri>#<selector>, repeatable. Accessors in VM form
                     (get:x / set:x). A dot separates class from member.
  --targets-file     one target per line, as an alternative to --target

Emits one JSON object on stdout. A verdict is an answer, so producing one exits
0 even when the answer refuses publication; exit 2 means the probe could not
run at all.

This reports SURVIVAL, not reachability. A never-executed call site is a
surviving call site.
''';

Future<int> main(List<String> args) async {
  if (args.isEmpty || args.contains('--help') || args.contains('-h')) {
    stdout.write(_usage);
    return 0;
  }

  String? profilePath, bindingPath, artifactSha, cellId, targetsFile;
  final targets = <String>[];
  for (var i = 0; i < args.length; i++) {
    String value() {
      if (i + 1 >= args.length) {
        stderr.writeln('${args[i]} needs a value');
        exit(2);
      }
      return args[++i];
    }

    switch (args[i]) {
      case '--profile':
        profilePath = value();
      case '--binding':
        bindingPath = value();
      case '--artifact-sha256':
        artifactSha = value();
      case '--cell-id':
        cellId = value();
      case '--target':
        targets.add(value());
      case '--targets-file':
        targetsFile = value();
      default:
        stderr.writeln('unknown argument: ${args[i]}');
        return 2;
    }
  }
  if (targetsFile != null) {
    targets.addAll(
      File(targetsFile)
          .readAsLinesSync()
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#')),
    );
  }
  if (profilePath == null) {
    stderr.writeln('--profile is required');
    return 2;
  }
  if (targets.isEmpty) {
    stderr.writeln('at least one --target is required');
    return 2;
  }

  final out = <String, Object?>{'probe_revision': probeRevision};

  // BINDING FIRST. A profile that describes a different artifact is not weak
  // evidence about this one; it is evidence about something else. Every target
  // is refused before the profile is even read.
  final binding = _checkBinding(bindingPath, artifactSha, cellId);
  out['binding'] = binding.toJson();
  if (!binding.ok) {
    out['targets'] = [
      for (final t in targets)
        Verdict(
          t,
          ProbeResult.artifactBindingMismatch,
          Evidence(),
          binding.detail,
        ).toJson(),
    ];
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(out));
    return 0;
  }

  final file = File(profilePath);
  if (!file.existsSync()) {
    out['profile'] = {'status': 'INVALID', 'detail': 'no file at $profilePath'};
    out['targets'] = [
      for (final t in targets)
        Verdict(
          t,
          ProbeResult.profileInvalid,
          Evidence(),
          'no profile file',
        ).toJson(),
    ];
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(out));
    return 0;
  }

  Object? json;
  try {
    json = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    json = null;
    out['profile'] = {'status': 'INVALID', 'detail': 'not JSON: ${e.message}'};
  }
  final (profile, problem) = json == null
      ? (null, 'not JSON')
      : Profile.decode(json);
  if (profile == null) {
    out['profile'] ??= {'status': 'INVALID', 'detail': problem};
    out['targets'] = [
      for (final t in targets)
        Verdict(t, ProbeResult.profileInvalid, Evidence(), problem).toJson(),
    ];
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(out));
    return 0;
  }
  out['profile'] = {'status': 'OK', 'nodes': profile.nodeCount};

  final verdicts = <Map<String, Object?>>[];
  final countSwitchable =
      (binding.fields['probe_revision']! as int) >= _switchableBindingRevision;
  for (final spec in targets) {
    try {
      verdicts.add(
        classify(
          profile,
          TargetId.parse(spec),
          countSwitchable: countSwitchable,
        ).toJson(),
      );
    } on FormatException catch (e) {
      stderr.writeln('bad target "$spec": ${e.message}');
      return 2;
    }
  }
  out['targets'] = verdicts;
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(out));
  return 0;
}

class _Binding {
  _Binding(this.ok, this.detail, this.fields);
  final bool ok;
  final String? detail;
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {
    'status': ok ? 'OK' : 'MISMATCH',
    if (detail != null) 'detail': detail,
    ...fields,
  };
}

_Binding _checkBinding(String? path, String? artifactSha, String? cellId) {
  if (path == null) {
    return _Binding(false, 'no --binding was supplied', const {});
  }
  final f = File(path);
  if (!f.existsSync()) {
    return _Binding(false, 'no binding file at $path', const {});
  }
  Map<String, Object?> b;
  try {
    b = (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
  } catch (_) {
    return _Binding(false, 'binding file is not a JSON object', const {});
  }
  final fields = <String, Object?>{
    for (final k in const [
      'profile_format_revision',
      'probe_revision',
      'cell_id',
      'release_artifact_sha256',
      'release_kernel_sha256',
      'dynamic_interface_sha256',
    ])
      if (b.containsKey(k)) k: b[k],
  };

  final declaredProbe = b['probe_revision'];
  if (declaredProbe is! int) {
    return _Binding(false, 'binding has no integer probe_revision', fields);
  }
  if (!_acceptedBindingRevisions.contains(declaredProbe)) {
    return _Binding(
      false,
      'binding was written for probe revision $declaredProbe, this probe is '
      '$probeRevision and reads ${_acceptedBindingRevisions.join(', ')}',
      fields,
    );
  }
  final declaredArtifact = b['release_artifact_sha256'];
  if (declaredArtifact is! String || declaredArtifact.length != 64) {
    return _Binding(
      false,
      'binding has no release_artifact_sha256',
      fields,
    );
  }
  if (artifactSha == null) {
    return _Binding(
      false,
      'no --artifact-sha256 to compare the binding against',
      fields,
    );
  }
  if (declaredArtifact.toLowerCase() != artifactSha.toLowerCase()) {
    // Deliberately says nothing about the targets. Same version, same source
    // revision, same filenames and even the same target names do not make a
    // profile of artifact A into evidence about artifact B.
    return _Binding(
      false,
      'the profile describes artifact $declaredArtifact but the producer is '
      'patching $artifactSha',
      fields,
    );
  }
  if (cellId != null && b['cell_id'] != null && b['cell_id'] != cellId) {
    return _Binding(
      false,
      'the profile was produced by cell ${b['cell_id']}, the producer resolved '
      '$cellId',
      fields,
    );
  }
  return _Binding(true, null, fields);
}
