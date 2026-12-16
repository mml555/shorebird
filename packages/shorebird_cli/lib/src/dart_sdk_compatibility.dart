import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/artifact_origin.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';

/// A reference to a [DartSdkCompatibility] instance.
final dartSdkCompatibilityRef = create<DartSdkCompatibility>(
  DartSdkCompatibility.new,
);

/// The [DartSdkCompatibility] instance available in the current zone.
DartSdkCompatibility get dartSdkCompatibility => read(dartSdkCompatibilityRef);

/// {@template dart_sdk_compatibility}
/// Refuses to build when the host Dart SDK in the Flutter cache was not built
/// from the same tree as the engine being built against.
///
/// The AOT pipeline spans two binaries from two different places:
/// `frontend_server` comes from `bin/cache/dart-sdk`, and `gen_snapshot` comes
/// from the engine artifacts named by `bin/internal/engine.version`. They agree
/// about `vm.table-selector.metadata` only if they were built from the same
/// Dart tree. Mixing them **compiles cleanly** and produces a snapshot whose
/// dispatch table is missing rows for selectors the frontend reported as
/// uncalled — the app then dies at startup with a `NoSuchMethodError` naming a
/// core-library member, pointing at nothing useful. See
/// `selfhost/TFA_ROOT_CAUSE.md`.
///
/// So this cannot be a capability probe the way `DdSupport` is: there is no
/// question to ask the frontend whose answer distinguishes the two cases. It
/// has to be an identity check against a recorded pairing.
///
/// The mismatch is easy to reach by accident, because nothing in Flutter's
/// bootstrap re-checks it. `bin/internal/shared.sh` calls `update_dart_sdk.sh`
/// only inside the branch that recompiles the flutter tool, and that branch is
/// gated on `bin/cache/flutter_tools.stamp` and the Flutter git revision —
/// never on `engine.version`. Rewriting `engine.version`, which is how an
/// experimental engine is selected, therefore swaps the backend and leaves the
/// frontend untouched.
/// {@endtemplate}
class DartSdkCompatibility {
  /// {@macro dart_sdk_compatibility}
  DartSdkCompatibility();

  /// Engine revisions that require a specific host Dart SDK, keyed and valued
  /// by revision prefix.
  ///
  /// Only engines listed here are checked. Shorebird's own engines pair their
  /// published `dart-sdk-<host>.zip` with the engine automatically and are
  /// absent by design, as is any engine we have not built — an unrecognized
  /// hash is not evidence of a mismatch.
  static const expectedDartSdkRevisions = <String, String>{
    // iOS, macOS host. selfhost/cdn/experimental_hashes.map.
    '70974f81': '6b58bb3a',
    // Android arm64, Linux host. selfhost/compatibility.yaml.
    '760e3fab': '4bd36869',
    // Flutter 3.50 engine and the cell minted over it (Dart 0cd04a77, the
    // revision every dart-sdk-<host>.zip they publish records).
    // selfhost/cdn/experimental_hashes.map.
    'e737ede3': '0cd04a77',
    'a377ecb7': '0cd04a77',
    // The same, rebuilt with the updater from shorebird-updater-mirror PR #14
    // (its #10 and #11 on branch route-b-91dbbdd).
    '09c6f422': '0cd04a77',
    'f2458551': '0cd04a77',
    // f2458551 re-minted with the Route B analyzer v24 (#277). Same engine
    // and Dart SDK: the analyzer ships beside the SDK, not inside it.
    '9995f957': '0cd04a77',
    // Flutter 3.50 engine 64abe347 and the cell 97f91aff minted over it (Dart 39c02d7f). selfhost/cdn/experimental_hashes.map.
    '64abe347': '39c02d7f',
    '97f91aff': '39c02d7f',
    // Flutter 3.50 engine 88a7bf8c and the cell 83198f59 minted over it (Dart a42323e3). selfhost/cdn/experimental_hashes.map.
    '88a7bf8c': 'a42323e3',
    '83198f59': 'a42323e3',
    // Flutter 3.50 engine 93adf4fb and the cell c9208259 minted over it (Dart e3f6fa90). selfhost/cdn/experimental_hashes.map.
    '93adf4fb': 'e3f6fa90',
    'c9208259': 'e3f6fa90',
    // The cell e987fc45, re-minted over 93adf4fb with analysis 25 (#316). selfhost/cdn/experimental_hashes.map.
    'e987fc45': 'e3f6fa90',
    // Flutter 3.50.1 engine 7db2878e and the cell e6e7c334 minted over it (Dart f4d110d2). selfhost/cdn/experimental_hashes.map.
    '7db2878e': 'f4d110d2',
    'e6e7c334': 'f4d110d2',
    // Flutter 3.50.1 engine bbe9ed8e and the cell 70f295fa minted over it (Dart 07733a14). selfhost/cdn/experimental_hashes.map.
    'bbe9ed8e': '07733a14',
    '70f295fa': '07733a14',
    // Flutter 3.50.1 engine 8aaf1a53 and the cell 314f80c5 minted over it (Dart 07733a14). selfhost/cdn/experimental_hashes.map.
    '8aaf1a53': '07733a14',
    '314f80c5': '07733a14',
    // Flutter 3.50.1 engine bd6f1282 and the cell 96785ad1 minted over it (Dart 07733a14). selfhost/cdn/experimental_hashes.map.
    'bd6f1282': '07733a14',
    '96785ad1': '07733a14',
    // Flutter 3.50.2 engine c15dd1de and the cell 992d30f0 minted over it (Dart 52375874). selfhost/cdn/experimental_hashes.map.
    'c15dd1de': '52375874',
    '992d30f0': '52375874',
    // Flutter 3.50.2 engine 6940024c and the cell 213c9dfe minted over it (Dart 52375874). selfhost/cdn/experimental_hashes.map.
    '6940024c': '52375874',
    '213c9dfe': '52375874',
    // Flutter 3.50.3 engine ba2cd5ea and the cell ce959aa4 minted over it (Dart c98d121f). selfhost/cdn/experimental_hashes.map.
    'ba2cd5ea': 'c98d121f',
    'ce959aa4': 'c98d121f',
    // Flutter 3.50.3 engine b3bb1e29 and the cell f14e16e4 minted over it (Dart 2167182d). selfhost/cdn/experimental_hashes.map.
    'b3bb1e29': '2167182d',
    'f14e16e4': '2167182d',
  };

  /// Engines and cells that were published and must never be built against,
  /// keyed by revision prefix, valued by why (one line, customer-facing).
  ///
  /// Owner decision 2026-11-27: the CLI refuses these, it does not warn. Only
  /// these four are listed; an engine we merely have not recorded is not
  /// withdrawn. 64abe347 and 97f91aff stay in [expectedDartSdkRevisions] as a
  /// record of their Dart SDK pairing, though [validate] refuses them first.
  /// 88a7bf8c and 83198f59 are superseded (by c9208259, then e987fc45, then
  /// e6e7c334, 70f295fa, 314f80c5, 96785ad1, 992d30f0, 213c9dfe, ce959aa4,
  /// now f14e16e4) but are not
  /// listed: refusing them would block patching apps already released on them,
  /// and their defect (an app aborts before main when a patch payload does not
  /// load) needs a payload that the matching compiler does not produce.
  /// See selfhost/compatibility.yaml.
  static const withdrawnRevisions = <String, String>{
    // Withdrawn: their Dart SDK zips carry a stale revision label.
    'c9a5421c': 'withdrawn: its Dart SDK zips carry a stale revision label',
    '04e5ef97': 'withdrawn: its Dart SDK zips carry a stale revision label',
    // Superseded: a forged two-target patch crashed the app in pre-main
    // activation on iOS. selfhost/engine/route_b/evidence/
    // ios-cell-97f91aff-activation-crash/RESULT.md.
    '64abe347':
        'superseded: a two-target patch crashed the app at launch on iOS',
    '97f91aff':
        'superseded: a two-target patch crashed the app at launch on iOS',
  };

  /// Dart SDK revisions whose `gen_snapshot` has snapshot reference ordering
  /// in its fixed form (dart-sdk-shorebird-lineage #12, #13 and #14). The
  /// unfixed form in `f4d110d2` made patches bigger for most edit kinds, so it
  /// is not listed. A later Dart is added here once it has the same fix:
  /// `52375874` is `07733a14` with stock Dart 3.14.2 merged in
  /// (dart-sdk-shorebird-lineage #15), checked by `check_snapshot_order.sh`,
  /// and `c98d121f` is `52375874` with stock Dart 3.14.3 merged in (#16),
  /// and `2167182d` is `c98d121f` with the wider iOS patches (#17), both
  /// checked the same way.
  static const snapshotOrderDartSdkRevisions = <String>{
    '07733a14',
    '52375874',
    'c98d121f',
    '2167182d',
  };

  /// Whether the engine currently selected by `bin/internal/engine.version`
  /// is one whose `gen_snapshot` has the fixed snapshot reference ordering,
  /// so the CLI can ask for it by default.
  ///
  /// False for an engine absent from [expectedDartSdkRevisions]: an unknown
  /// engine is not evidence that it has the feature.
  bool get hasSnapshotOrdering {
    final expected = _expectedFor(shorebirdEnv.shorebirdEngineRevision);
    return expected != null && snapshotOrderDartSdkRevisions.contains(expected);
  }

  /// Throws [WithdrawnEngineException] when the engine currently selected by
  /// `bin/internal/engine.version` is in [withdrawnRevisions], and
  /// [DartSdkMismatchException] when the cached Dart SDK does not match it.
  ///
  /// A no-op for engines absent from both tables.
  void validate() {
    final engineRevision = shorebirdEnv.shorebirdEngineRevision;
    for (final entry in withdrawnRevisions.entries) {
      if (_matches(engineRevision, entry.key)) {
        throw WithdrawnEngineException(
          engineRevision: engineRevision,
          reason: entry.value,
        );
      }
    }
    final expected = _expectedFor(engineRevision);
    if (expected == null) return;

    final revisionFile = File(
      p.join(
        shorebirdEnv.flutterDirectory.path,
        'bin',
        'cache',
        'dart-sdk',
        'revision',
      ),
    );

    String? actual;
    try {
      actual = revisionFile.readAsStringSync().trim();
    } on FileSystemException {
      // Unreadable is not "compatible". Fail closed: for a listed engine we
      // know a specific SDK is required, so being unable to confirm it is the
      // same risk as confirming it is wrong.
      actual = null;
    }

    if (actual != null && _matches(actual, expected)) return;

    throw DartSdkMismatchException(
      engineRevision: engineRevision,
      expectedDartSdkRevision: expected,
      actualDartSdkRevision: actual,
      flutterDirectory: shorebirdEnv.flutterDirectory.path,
      shorebirdRoot: shorebirdEnv.shorebirdRoot.path,
    );
  }

  String? _expectedFor(String engineRevision) {
    for (final entry in expectedDartSdkRevisions.entries) {
      if (_matches(engineRevision, entry.key)) return entry.value;
    }
    return null;
  }

  /// Compares revisions that may be recorded at different lengths — the map
  /// holds prefixes, the files hold full 40-character hashes.
  bool _matches(String a, String b) {
    final length = a.length < b.length ? a.length : b.length;
    return length > 0 && a.substring(0, length) == b.substring(0, length);
  }
}

/// {@template dart_sdk_mismatch_exception}
/// Thrown when the cached host Dart SDK was not built from the same tree as the
/// engine being built against.
/// {@endtemplate}
class DartSdkMismatchException implements Exception {
  /// {@macro dart_sdk_mismatch_exception}
  DartSdkMismatchException({
    required this.engineRevision,
    required this.expectedDartSdkRevision,
    required this.actualDartSdkRevision,
    required this.flutterDirectory,
    required this.shorebirdRoot,
  });

  /// The engine named by `bin/internal/engine.version`.
  final String engineRevision;

  /// The Dart SDK revision that engine requires.
  final String expectedDartSdkRevision;

  /// What is actually in the cache, or `null` if it could not be read.
  final String? actualDartSdkRevision;

  /// The vended Flutter checkout in use.
  final String flutterDirectory;

  /// The Shorebird install root.
  final String shorebirdRoot;

  /// The commands that install the right SDK.
  ///
  /// `update_dart_sdk.sh` runs only when the flutter tool is being recompiled,
  /// so removing `flutter_tools.stamp` is what makes it run at all;
  /// `engine-dart-sdk.stamp` is what makes it download rather than conclude it
  /// is current. `shorebird.stamp` goes too because the CLI's own snapshot is
  /// built against the outgoing SDK and would otherwise fail to load with
  /// `Wrong full snapshot version`.
  String get remediation =>
      '''
  echo $engineRevision > $flutterDirectory/bin/internal/engine.version
  rm -f $flutterDirectory/bin/cache/flutter_tools.stamp \\
        $flutterDirectory/bin/cache/engine-dart-sdk.stamp \\
        $shorebirdRoot/bin/cache/shorebird.stamp
  ${ArtifactOrigin.flutterStorageKey}=${ArtifactOrigin.flutterStorageBaseUrl()} $flutterDirectory/bin/flutter --version
  cat $flutterDirectory/bin/cache/dart-sdk/revision   # expect $expectedDartSdkRevision''';

  @override
  String toString() =>
      '''
The Dart SDK in the Flutter cache does not match the engine being built against.

  engine (bin/internal/engine.version): $engineRevision
  Dart SDK required by that engine:     $expectedDartSdkRevision
  Dart SDK actually in the cache:       ${actualDartSdkRevision ?? '<unreadable>'}

frontend_server comes from the cached Dart SDK and gen_snapshot comes from the
engine. When they are from different trees the build still SUCCEEDS and the app
dies at startup with a NoSuchMethodError on a core-library member, so this is
checked up front rather than discovered on a device.

To install the matching SDK:

$remediation''';
}

/// {@template withdrawn_engine_exception}
/// Thrown when the engine or cell named by `bin/internal/engine.version` was
/// withdrawn or superseded and must not be built against.
/// {@endtemplate}
class WithdrawnEngineException implements Exception {
  /// {@macro withdrawn_engine_exception}
  WithdrawnEngineException({
    required this.engineRevision,
    required this.reason,
  });

  /// The revision named by `bin/internal/engine.version`.
  final String engineRevision;

  /// Why it is withdrawn, in one line.
  final String reason;

  /// The supported cell: the last entry of
  /// [DartSdkCompatibility.expectedDartSdkRevisions], which a test checks.
  static const supportedCell = 'f14e16e4';

  @override
  String toString() =>
      '''
Refusing to build: engine $engineRevision is $reason.

The supported engine cell is $supportedCell. To move to it, install a selfhost-v*
release whose selfhost/compatibility.yaml names cell $supportedCell, or build the
CLI from main until one is cut (selfhost/GETTING_STARTED.md, "Install the CLI
and start the mirror"). Do not edit bin/internal/engine.version by hand.

A patch must be built with its release's Flutter revision, so existing releases
on $engineRevision cannot be patched. Make a new release on $supportedCell and
ship it.''';
}
