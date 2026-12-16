import 'package:shorebird_cli/src/route_b_coverage.dart';

/// {@template route_b_carried_unit}
/// A top-level declaration the release does not have, copied into the patch as
/// it is written.
/// {@endtemplate}
class RouteBCarriedUnit {
  /// {@macro route_b_carried_unit}
  const RouteBCarriedUnit({
    required this.library,
    required this.name,
    required this.kind,
    required this.source,
    this.privateMembers = const {},
  });

  /// Import URI of the library that declares it, which the release has.
  final String library;

  /// Its name.
  final String name;

  /// `class`, `enum`, `variable`, `extension`, `typedef` or `function`.
  final String kind;

  /// Where it is written, annotations included.
  final RouteBSourceSpan source;

  /// The private names its members declare.
  final Set<String> privateMembers;

  /// `library#name`, the key the analysis reports its references under.
  String get key => '$library#$name';
}

/// {@template route_b_added_member}
/// An instance member the patch adds to a class the release has. It is declared
/// in an extension on that class.
/// {@endtemplate}
class RouteBAddedMember {
  /// {@macro route_b_added_member}
  const RouteBAddedMember({
    required this.key,
    required this.library,
    required this.className,
    required this.name,
    required this.kind,
    required this.source,
    required this.accesses,
    this.scope,
    this.type,
    this.value,
    this.isLate = false,
    this.isFinal = false,
  });

  /// Parses the entry of `extensionMembers` for [key].
  factory RouteBAddedMember.fromJson(String key, Map<String, dynamic> json) {
    final fileUri = json['fileUri']! as String;
    return RouteBAddedMember(
      key: key,
      library: json['library']! as String,
      className: json['class']! as String,
      name: json['name']! as String,
      kind: json['kind']! as String,
      source: RouteBSourceSpan(
        fileUri: fileUri,
        start: json['start']! as int,
        end: json['end']! as int,
        nameOffset: json['nameOffset']! as int,
      ),
      accesses: [
        for (final a in json['accesses']! as List<dynamic>)
          RouteBReceiverAccess.fromJson(a as Map<String, dynamic>),
      ],
      scope: switch (json['scope']) {
        final Map<String, dynamic> s => RouteBEnclosingScope.fromJson(s),
        _ => null,
      },
      type: json['type'] as String?,
      value: switch (json['valueStart']) {
        final int start => RouteBSourceSpan(
          fileUri: fileUri,
          start: start,
          end: json['valueEnd']! as int,
        ),
        _ => null,
      },
      isLate: json['late'] == true,
      isFinal: json['final'] == true,
    );
  }

  /// `library#Class.member`, the key the analysis reports it under.
  final String key;

  /// Import URI of the library that declares the class.
  final String library;

  /// The class.
  final String className;

  /// The member's name.
  final String name;

  /// `method`, `getter`, `setter` or `field`.
  final String kind;

  /// Where it is written, annotations included.
  final RouteBSourceSpan source;

  /// Every use of the object the member is called on.
  final List<RouteBReceiverAccess> accesses;

  /// What it takes from the class's own scope.
  final RouteBEnclosingScope? scope;

  /// A field's type, as source.
  final String? type;

  /// A field's initializer.
  final RouteBSourceSpan? value;

  /// Whether a field is `late`.
  final bool isLate;

  /// Whether a field is `final`.
  final bool isFinal;

  /// The extension that declares it.
  String get extensionName => 'rb\$ext_$className';
}

/// {@template route_b_class_requirement}
/// What a class the patch adds needs the release to have allowed.
/// {@endtemplate}
class RouteBClassRequirement {
  /// {@macro route_b_class_requirement}
  const RouteBClassRequirement({
    required this.classKey,
    required this.bases,
    required this.overrides,
  });

  /// `library#Class` of the new class.
  final String classKey;

  /// Release classes it extends, mixes in or implements, as `library#Class`.
  final List<String> bases;

  /// Release members it answers with its own, as `library#Class#member`.
  final List<String> overrides;
}

/// {@template route_b_visibility}
/// New names one library of the patch sees through an import, which the
/// release's copy of the imported library does not have.
/// {@endtemplate}
class RouteBVisibility {
  /// {@macro route_b_visibility}
  const RouteBVisibility({
    required this.library,
    required this.from,
    required this.names,
    this.prefix,
  });

  /// The importing library.
  final String library;

  /// The library that declares the names.
  final String from;

  /// The names.
  final List<String> names;

  /// The import's prefix, if it has one.
  final String? prefix;
}

/// {@template route_b_additions}
/// The declarations a patch adds to the program and carries whole (analysis
/// version 29).
/// {@endtemplate}
class RouteBAdditions {
  /// {@macro route_b_additions}
  const RouteBAdditions({
    this.needsFullKernel = false,
    this.libraryFiles = const {},
    this.units = const [],
    this.members = const [],
    this.constants = const {},
    this.libraries = const [],
    this.droppedLibraries = const {},
    this.references = const {},
    this.requirements = const [],
    this.visibility = const [],
  });

  /// Reads the fields of an analysis document of version 29 or later.
  factory RouteBAdditions.fromJson(Map<String, dynamic> map) {
    T read<T>(String key, T absent) {
      final value = map[key];
      if (value == null) return absent;
      if (value is! T) {
        throw FormatException('the analysis carries a malformed "$key"');
      }
      return value;
    }

    final units = [
      for (final entry in read<Map<String, dynamic>>(
        'carriedUnits',
        const {},
      ).entries)
        for (final u
            in (entry.value as List<dynamic>).cast<Map<String, dynamic>>())
          RouteBCarriedUnit(
            library: entry.key,
            name: u['name']! as String,
            kind: u['kind']! as String,
            source: RouteBSourceSpan(
              fileUri: u['fileUri']! as String,
              start: u['start']! as int,
              end: u['end']! as int,
            ),
            privateMembers: (u['privateMembers'] as List<dynamic>? ?? const [])
                .cast<String>()
                .toSet(),
          ),
    ];
    final references = {
      for (final entry in read<Map<String, dynamic>>(
        'unitReferences',
        const {},
      ).entries)
        entry.key: [
          for (final r in entry.value as List<dynamic>)
            RouteBExternalReference.fromJson(
              r as Map<String, dynamic>,
              readInlined: true,
              readReceiver: true,
              readFutureReceiver: true,
              readTarget: true,
            ),
        ],
    };
    final members = [
      for (final e in read<Map<String, dynamic>>(
        'extensionMembers',
        const {},
      ).entries)
        RouteBAddedMember.fromJson(e.key, e.value as Map<String, dynamic>),
    ];
    // What a declaration uses decides whether it may ship, so one with no
    // record is a malformed document and not one that uses nothing.
    for (final key in [
      for (final unit in units)
        if (unit.kind != 'typedef') unit.key,
      for (final member in members) member.key,
    ]) {
      if (!references.containsKey(key)) {
        throw FormatException(
          'the analysis carries "$key" and does not say what it uses',
        );
      }
    }
    return RouteBAdditions(
      needsFullKernel: read('needsFullKernel', false),
      libraryFiles: read<Map<String, dynamic>>(
        'libraryFiles',
        const {},
      ).cast<String, String>(),
      units: units,
      members: members,
      constants: read<List<dynamic>>(
        'constants',
        const [],
      ).cast<String>().toSet(),
      libraries: read<List<dynamic>>(
        'carriedLibraries',
        const [],
      ).cast<String>(),
      droppedLibraries: read<List<dynamic>>(
        'droppedLibraries',
        const [],
      ).cast<String>().toSet(),
      references: references,
      requirements: [
        for (final r in read<List<dynamic>>(
          'unitRequirements',
          const [],
        ).cast<Map<String, dynamic>>())
          RouteBClassRequirement(
            classKey: r['class']! as String,
            bases: [
              for (final b
                  in (r['extends']! as List<dynamic>)
                      .cast<Map<String, dynamic>>())
                '${b['library']}#${b['class']}',
            ],
            overrides: [
              for (final o
                  in (r['overrides']! as List<dynamic>)
                      .cast<Map<String, dynamic>>())
                '${o['library']}#${o['class']}#${o['member']}',
            ],
          ),
      ],
      visibility: [
        for (final v in read<List<dynamic>>(
          'unitVisibility',
          const [],
        ).cast<Map<String, dynamic>>())
          RouteBVisibility(
            library: v['library']! as String,
            from: v['from']! as String,
            prefix: v['prefix'] as String?,
            names: (v['names']! as List<dynamic>).cast<String>(),
          ),
      ],
    );
  }

  /// A patch that adds nothing.
  static const none = RouteBAdditions();

  /// Whether this analysis refused, or could not judge, a declaration that one
  /// given the patched program's full kernel may accept.
  final bool needsFullKernel;

  /// Where each of the app's libraries is on disk, by import URI.
  final Map<String, String> libraryFiles;

  /// Declarations added to libraries the release has.
  final List<RouteBCarriedUnit> units;

  /// Instance members added to classes the release has.
  final List<RouteBAddedMember> members;

  /// `library#[Class.]name` of each constant the patch changed or added. The
  /// release's import kernel has the old value of one, so the patch must be
  /// compiled against the copy the analysis wrote.
  final Set<String> constants;

  /// Import URIs of libraries the release does not have.
  final List<String> libraries;

  /// Libraries the release was compiled with and kept nothing of, which the
  /// patch takes something from.
  final Set<String> droppedLibraries;

  /// What each carried declaration names outside the patch, by `library#name`.
  final Map<String, List<RouteBExternalReference>> references;

  /// What the new classes need of the release.
  final List<RouteBClassRequirement> requirements;

  /// Imports the replacements need to see each other's new declarations.
  final List<RouteBVisibility> visibility;

  /// Whether the patch carries anything whole.
  bool get isEmpty => units.isEmpty && members.isEmpty && libraries.isEmpty;

  /// The declaration to name in a refusal that is about no one of them.
  String get firstKey =>
      units.firstOrNull?.key ?? members.firstOrNull?.key ?? libraries.first;

  /// The private names a patched body of [library] may spell because the patch
  /// declares them.
  Set<String> privateNamesOf(String library) => {
    for (final u in units)
      if (u.library == library) ...{
        if (u.name.startsWith('_')) u.name,
        ...u.privateMembers,
      },
    for (final m in members)
      if (m.library == library && m.name.startsWith('_')) m.name,
  };
}
