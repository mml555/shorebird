// Copyright (c) 2026, the Shorebird self-host fork.
//
// cli_lower.dart -- drives the CLI's OWN analyzer and producer over a
// release/patch pair, for the implicit-`this` lowering.
//
// The point of this harness is that nothing here reimplements the lowering.
// `RouteBProducer.produce` decides the replacement source, and the source it
// writes to `replacement_0.dart` is the source that gets compiled -- so the
// text this prints is the text the product would ship.
//
// ONE declared deviation from the product path: the compile is redirected to
// the VM platform instead of the Flutter one, because the release this runs
// against is a plain `dartaotruntime` program. That substitution is done in the
// `run` hook, which is the same seam the unit tests use; the sources, the
// container, the packing and the installation are untouched.
//
//   dart --packages=<repo>/.dart_tool/package_config.json cli_lower.dart \
//     <cell.zip> <base.dill> <patched.dill> <import.dill> <buildId> \
//     <outDir> <projectRoot> <vm_platform.dill> <engineHash> [<manifest.json>]
//     [<patchedVerification.dill>] [<interface.yaml>]
//     [<snapshot-profile>] [<patchedFull.dill>]
//     [<app library prefix>]
//
// engineHash must be the hash the cell was published under -- the cell records
// its own and the resolver refuses a mismatch, which is the invariant that
// keeps a patch on the toolchain that built its release.
//
// manifest.json is the RELEASE's capability manifest, the tenth argument. It is
// passed to `produce` exactly as the patcher passes it, so a private reference
// is accepted or refused here on the same evidence the product uses. Omitting
// it is a real case too -- the one every release cut before manifests existed
// is in: absence must refuse private references rather than permit them.
//
// ignore_for_file: avoid_print, depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/route_b_capabilities.dart';
import 'package:shorebird_cli/src/route_b_carry.dart';
import 'package:shorebird_cli/src/route_b_compiler.dart';
import 'package:shorebird_cli/src/route_b_container.dart';
import 'package:shorebird_cli/src/route_b_coverage.dart';
import 'package:shorebird_cli/src/route_b_producer.dart';
import 'package:shorebird_cli/src/route_b_retention.dart';
import 'package:shorebird_cli/src/route_b_sdk_kept.dart';
import 'package:shorebird_cli/src/route_b_survival.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';

Future<void> main(List<String> args) async {
  final cellZip = File(args[0]);
  final baseDill = File(args[1]);
  final patchedDill = File(args[2]);
  final importDill = File(args[3]);
  final buildId = args[4];
  final work = Directory(args[5])..createSync(recursive: true);
  final projectRoot = Directory(args[6]);
  final vmPlatform = args[7];
  final engineHash = args[8];
  // Given Flutter's own platform (`flutter_shapes.py`), it is the product's
  // compile, `--target flutter` and all.
  final flutterPlatform = vmPlatform.contains('flutter_patched_sdk');
  // Read through the CLI's own loader, so a malformed manifest behaves here the
  // way it behaves in the product rather than however this harness would.
  final capabilities = args.length > 9 && args[9].isNotEmpty
      ? RouteBCapabilities.read(File(args[9]))
      : null;

  // What the release kept, read by the CLI's own readers.
  // The profile is hashed here because this harness made it itself: there is no
  // provenance record to check it against.
  final profile = args.length > 12 ? File(args[12]) : null;
  final kept = RouteBSnapshotKept.read(
    profile,
    expectedSha256: profile == null
        ? null
        : sha256.convert(profile.readAsBytesSync()).toString(),
  );
  final retention = args.length > 11
      ? RouteBRetention.read(
          File(args[11]),
          capabilities: capabilities,
          kept: kept.kept,
          keptProblem: kept.problem,
        )
      : null;

  final compiler = await resolveRouteBCompiler(
    engineHash: engineHash,
    cacheRoot: Directory.systemTemp.createTempSync('cell'),
    fetchBundle: (h) async => cellZip,
    extractTo: (a, d) async {
      final r = Process.runSync('unzip', ['-q', '-o', a.path, '-d', d.path]);
      if (r.exitCode != 0) throw Exception(r.stderr);
    },
  );

  // The app package, where the caller says it is one: every other library is the
  // framework's, as it is to the patcher.
  final patchImportDill = File('${work.path}/patch_import.dill');
  final prefixes = args.length > 14 ? [args[14]] : const <String>[];
  var coverage = const RouteBCoverageAnalyzer().analyze(
    compiler: compiler,
    baseDill: baseDill,
    patchedDill: patchedDill,
    includePrefixes: prefixes,
  );
  // As the patcher does: the full kernel only when the analysis asks for it.
  if (coverage.additions.needsFullKernel && args.length > 13) {
    print('full     : asked for');
    coverage = const RouteBCoverageAnalyzer().analyze(
      compiler: compiler,
      baseDill: baseDill,
      patchedDill: patchedDill,
      patchedFullDill: File(args[13]),
      releaseImportDill: importDill,
      patchImportDill: patchImportDill,
      includePrefixes: prefixes,
    );
  }

  // The members that hold a copy of a changed one, carried as the patcher
  // carries them. The binding names the profile itself as the artifact: this
  // harness made both, so there is no release binary to check it against.
  final survival = profile == null
      ? null
      : memoizeRouteBSurvival(_survival(compiler, profile, engineHash, work));
  if (survival != null && coverage.verdict == RouteBVerdict.accept) {
    coverage = carryRouteBCompanions(
      initial: coverage,
      survival: survival,
      analyze: (carry) => const RouteBCoverageAnalyzer().analyze(
        compiler: compiler,
        baseDill: baseDill,
        patchedDill: patchedDill,
        patchedFullDill: coverage.additions.needsFullKernel && args.length > 13
            ? File(args[13])
            : null,
        releaseImportDill:
            coverage.additions.needsFullKernel && args.length > 13
            ? importDill
            : null,
        patchImportDill: patchImportDill,
        includePrefixes: prefixes,
        carry: carry,
      ),
      log: print,
    );
  }
  print(
    'coverage : ${coverage.verdict.name}, '
    'lowered ${coverage.lowering.length}',
  );
  print(
    capabilities == null
        ? 'grants   : <none; this release published no capability manifest>'
        : 'grants   : policy ${capabilities.policy}, '
              '${capabilities.instanceCallable.length} instance member(s), '
              '${capabilities.classesConstructible.length} class(es), '
              '${capabilities.skipped.length} skipped',
  );
  for (final entry in coverage.lowering.entries) {
    print('  lower  : ${entry.key}');
    print(
      '           receiver ${entry.value.receiverType}, '
      '${entry.value.accesses.length} access(es)',
    );
    // Printed so a run shows WHICH accesses the manifest gate will judge, and
    // under which key. A refusal is otherwise indistinguishable from a lowering
    // that never saw the access at all.
    for (final access in entry.value.accesses) {
      final private = access.privateTarget;
      if (private == null) continue;
      print(
        '           private: ${access.kind} ${access.member} '
        '-> ${private.library}#${private.className}#${private.name}',
      );
    }
    for (final unsupported in entry.value.unsupported) {
      print('           UNSUPPORTED: $unsupported');
    }
  }
  if (coverage.verdict == RouteBVerdict.inert) {
    // The product never prints its refusal for this: it looks at the
    // dependencies first, then says that nothing changed.
    print("REJECT   : nothing changed in the app's own package");
    exit(1);
  }
  if (coverage.verdict != RouteBVerdict.accept) {
    // The product's own words, so a probe can assert on the reason.
    print(
      'REJECT   : ${coverage.refusalMessage.replaceAll('\n', '\n           ')}',
    );
    exit(1);
  }
  print('helpers  : ${coverage.helpers.join(', ')}');
  print('unused   : ${coverage.unusedHelpers.join(', ')}');

  final Uint8List bytes;
  try {
    bytes = runScoped(
      () => const RouteBProducer().produce(
        compiler: compiler,
        coverage: coverage,
        releaseImportKernel: coverage.additions.constants.isEmpty
            ? importDill
            : patchImportDill,
        releaseBuildId: buildId,
        workingDirectory: work,
        projectRoot: projectRoot,
        capabilities: capabilities,
        // The patched non-AOT kernel a `super.` call is verified against.
        patchedVerificationKernel: args.length > 10 ? File(args[10]) : null,
        retention: retention,
        survival: survival,
        // The declared substitution, and nothing else: the argument list is the
        // producer's own, with the platform swapped and `--target flutter`
        // dropped. The source path -- the last argument -- is untouched.
        run: (executable, arguments) {
          // The read-back of a compiled body is the analyzer's, not a compile.
          if (arguments.contains('--scan-bytecode')) {
            return Process.runSync(executable, arguments);
          }
          final rewritten = <String>[];
          for (var i = 0; i < arguments.length; i++) {
            if (arguments[i] == '--platform') {
              rewritten
                ..add('--platform')
                ..add(vmPlatform);
              i++;
              continue;
            }
            if (arguments[i] == '--target' && !flutterPlatform) {
              i++;
              continue;
            }
            rewritten.add(arguments[i]);
          }
          // THE ARGUMENTS, PRINTED. Whether the CFE was asked to resolve
          // private names is otherwise only inferable from the value the app
          // reports, and an inference is not evidence: a mechanism that
          // happened to work for another reason would read identically.
          // A SECOND declared deviation. The test app imports `dart:_internal`
          // for the installer it embeds, the producer copies the import into
          // the replacement as it does every import of the library, and
          // dart2bytecode rejects a private platform library. A real app does
          // not import one. The replacement never uses it, so it is dropped
          // here, in the harness, and the producer is left alone.
          for (final file in File(rewritten.last).parent.listSync()) {
            if (file is! File || !file.path.endsWith('.dart')) continue;
            file.writeAsStringSync(
              file.readAsStringSync().replaceAll(
                RegExp(r"import 'dart:_[^;]*;"),
                '',
              ),
            );
          }
          print('compile  : ${rewritten.join(' ')}');
          return Process.runSync(executable, rewritten);
        },
      ),
      values: {
        loggerRef.overrideWith(ShorebirdLogger.new),
        shorebirdEnvRef.overrideWith(ShorebirdEnv.new),
      },
    );
  } on RouteBUnsupportedTarget catch (error) {
    // A REFUSAL IS A RESULT, printed in a form a probe can assert on. It is not
    // a crash: the negative control of the capability gate is a run that MUST
    // refuse, and a stack trace would make "refused correctly" and "the harness
    // broke" look the same.
    print('REFUSED  : ${error.target}');
    print('           ${error.reason}');
    exit(2);
  }

  final out = File('${work.path}/lowered.sbrbptch')..writeAsBytesSync(bytes);
  final parsed = RouteBContainer.parse(bytes);
  print(
    'container: ${bytes.length} bytes for release ${parsed.releaseBuildId}',
  );
  for (final t in parsed.targets) {
    print('  target : ${t.library}#${t.selector}  ${t.bytecode.length} bytes');
  }
  print('OUT=${out.path}');
}

RouteBSurvivalOracle _survival(
  RouteBCompiler compiler,
  File profile,
  String engineHash,
  Directory work,
) {
  final digest = sha256.convert(profile.readAsBytesSync()).toString();
  final binding = File('${work.path}/profile_binding.json')
    ..writeAsStringSync(
      jsonEncode({
        'profile_format_revision': 'v8-snapshot-profile/gen_snapshot',
        'probe_revision': routeBUntabledReleaseProbeRevision,
        'cell_id': engineHash,
        'release_artifact_sha256': digest,
      }),
    );
  return cellSurvivalOracle(
    compiler: compiler,
    profile: profile,
    binding: binding,
    releaseArtifactSha256: digest,
    cellId: engineHash,
  );
}
