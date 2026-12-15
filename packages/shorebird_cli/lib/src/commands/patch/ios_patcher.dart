import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:shorebird_cli/src/archive/archive.dart';
import 'package:shorebird_cli/src/artifact_builder/artifact_builder.dart';
import 'package:shorebird_cli/src/artifact_manager.dart';
import 'package:shorebird_cli/src/code_push_client_wrapper.dart';
import 'package:shorebird_cli/src/command_error.dart';
import 'package:shorebird_cli/src/commands/apple_build_helpers.dart';
import 'package:shorebird_cli/src/commands/patch/apple_patcher_mixin.dart';
import 'package:shorebird_cli/src/commands/patch/patcher.dart';
import 'package:shorebird_cli/src/doctor.dart';
import 'package:shorebird_cli/src/executables/executables.dart';
import 'package:shorebird_cli/src/extensions/arg_results.dart';
import 'package:shorebird_cli/src/extensions/directory.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/metadata/create_patch_platform_metadata.dart';
import 'package:shorebird_cli/src/platform/platform.dart';
import 'package:shorebird_cli/src/release_type.dart';
import 'package:shorebird_cli/src/route_b.dart';
import 'package:shorebird_cli/src/route_b_binding.dart';
import 'package:shorebird_cli/src/route_b_build_config.dart';
import 'package:shorebird_cli/src/route_b_capabilities.dart';
import 'package:shorebird_cli/src/route_b_carry.dart';
import 'package:shorebird_cli/src/route_b_compiler.dart';
import 'package:shorebird_cli/src/route_b_compiler_cache.dart';
import 'package:shorebird_cli/src/route_b_container.dart';
import 'package:shorebird_cli/src/route_b_coverage.dart';
import 'package:shorebird_cli/src/route_b_dependency_changes.dart';
import 'package:shorebird_cli/src/route_b_producer.dart';
import 'package:shorebird_cli/src/route_b_provenance.dart';
import 'package:shorebird_cli/src/route_b_release_kernels.dart';
import 'package:shorebird_cli/src/route_b_retention.dart';
import 'package:shorebird_cli/src/route_b_sdk_kept.dart';
import 'package:shorebird_cli/src/route_b_survival.dart';
import 'package:shorebird_cli/src/shorebird_artifacts.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';
import 'package:shorebird_cli/src/third_party/flutter_tools/lib/flutter_tools.dart';
import 'package:shorebird_cli/src/validators/validators.dart';

/// {@template ios_patcher}
/// Functions to create an iOS patch.
/// {@endtemplate}
class IosPatcher extends Patcher
    with
        ApplePatcherMixin,
        IosEnginePatchGuard,
        ApplePodfileLockPatcherMixin,
        AppleLinkerPatcherMixin {
  /// {@macro ios_patcher}
  IosPatcher({
    required super.argResults,
    required super.argParser,
    required super.flavor,
    required super.target,
  });

  /// The arguments the patch's own `flutter build ipa` ran with.
  ///
  /// Kept so the Route B block can regenerate a kernel from the SAME patched
  /// source and configuration — same defines, same experiments, same flavor.
  /// Set in `buildPatchArtifact`, which always runs first.
  List<String> _patchBuildArgs = const [];

  /// The pubspec name the release recorded in its provenance, read before the
  /// coverage analysis needs it.
  String? _releaseAppPackageName;

  /// Whether this Route B patch was published with
  /// `--allow-unchecked-sdk-calls`,
  /// which skips the per-release SDK-member checks (this release's snapshot
  /// profile) and the analysis-19 gate. Recorded in the patch's platform
  /// metadata.
  @visibleForTesting
  bool usedUncheckedSdkCalls = false;

  @override
  Future<CreatePatchPlatformMetadata> updatedPlatformMetadata(
    CreatePatchPlatformMetadata metadata,
  ) async => (await super.updatedPlatformMetadata(
    metadata,
  )).copyWith(allowUncheckedSdkCalls: usedUncheckedSdkCalls ? true : null);

  @override
  ReleaseType get releaseType => ReleaseType.ios;

  @override
  Version? get minimumFlutterVersion => minimumPatchableIosFlutterVersion;

  @override
  String get primaryReleaseArtifactArch => 'xcarchive';

  @override
  String? get supplementaryReleaseArtifactArch => 'ios_supplement';

  @override
  List<Validator> get applePlatformValidators => doctor.iosCommandValidators;

  @override
  String? get localPodfileLockHash => shorebirdEnv.iosPodfileLockHash;

  @override
  String get podfileLockRelativePath => 'ios/Podfile.lock';

  @override
  Future<void> assertArgsAreValid() async =>
      argResults.assertValidExportOptionsPlistArg();

  @override
  Future<File> buildPatchArtifact({String? releaseVersion}) async {
    final buildArgs = [
      ...argResults.forwardedArgs,
      ...extraBuildArgs,
      ...buildNameAndNumberArgsFromReleaseVersion(releaseVersion),
    ];

    _patchBuildArgs = buildArgs;

    // If buildIpa is called with a different codesign value than the
    // release was, we will erroneously report native diffs.
    final ipaBuildResult = await artifactBuilder.buildIpa(
      codesign: argResults.appleCodesign,
      flavor: flavor,
      target: target,
      args: buildArgs,
      base64PublicKey: await getEncodedPublicKey(),
    );

    await buildAppleElfAotSnapshot(
      appDillPath: ipaBuildResult.kernelFile.path,
      outFilePath: aotOutputPath,
      genSnapshotArtifact: ShorebirdArtifact.genSnapshotIos,
    );

    // Copy the kernel file to the build directory so that it can be used
    // to generate a patch.
    ipaBuildResult.kernelFile.copySync(appDillCopyPath);

    return artifactManager.getXcarchiveDirectory()!.zipToTempFile();
  }

  @override
  Future<Map<Arch, PatchArtifactBundle>> createPatchArtifacts({
    required String appId,
    required int releaseId,
    required File releaseArtifact,
    Directory? supplementDirectory,
  }) async {
    // Verify that we have built a patch .xcarchive
    if (artifactManager.getXcarchiveDirectory()?.path == null) {
      _noXcarchiveFound();
    }

    final unzipProgress = logger.progress('Extracting release artifact');

    final releaseXcarchiveDirectory = Directory.systemTemp.createTempSync();
    // Only a supplement directory created here is ours to delete; one passed
    // in belongs to the caller.
    final fallbackSupplementDirectory = supplementDirectory == null
        ? Directory.systemTemp.createTempSync()
        : null;
    try {
      await extractReleaseArtifact(
        zipFile: releaseArtifact,
        outputDirectory: releaseXcarchiveDirectory,
        releaseType: releaseType,
        progress: unzipProgress,
      );

      unzipProgress.complete();
      final appDirectory = artifactManager.getIosAppDirectory(
        xcarchiveDirectory: releaseXcarchiveDirectory,
      );
      if (appDirectory == null) {
        throw CommandError(
          message:
              'The release .xcarchive downloaded from Shorebird has no '
              'Products/Applications/*.app directory.',
          hint: damagedReleaseArtifactHint(releaseType),
          exitCode: ExitCode.software,
        );
      }
      final releaseArtifactFile = File(
        p.join(appDirectory.path, 'Frameworks', 'App.framework', 'App'),
      );

      final releaseSupplementDir =
          supplementDirectory ?? fallbackSupplementDirectory!;
      File? routeBContainer;
      // Route B (selfhost): a code patch against a Route B release is only
      // meaningful if the RELEASE was built with patchable call sites. Checked
      // here, against the release artifact we just downloaded, because the
      // alternative is the worst failure in this project: the patch builds,
      // uploads, downloads, installs, validates, attaches, reports success —
      // and the app behaves identically, because AOT emitted direct calls that
      // never consult `Function.entry_point_`.
      //
      // Two ways in, and the first is the real one. A release that carries
      // Route B provenance says so itself, from its own uploaded bytes, so the
      // branch is taken for the right releases even on a machine whose engine
      // has been switched to something else. The local-engine check stays as a
      // safety net for releases cut before provenance existed: without it, a
      // Route B release built without the flag would fall through to the
      // private AOT linker instead of getting the "not patchable, cut a new
      // release" diagnosis.
      if (!assetsOnly &&
          (hasRouteBReleaseProvenance(releaseSupplementDir) ||
              _engineSupportsIosCodePush())) {
        _verifyReleaseIsPatchable(releaseArtifactFile);
        // The release IS Route B. From here the only valid outcomes are a Route
        // B patch or an explicit refusal — never a fall through to the private
        // linker. Letting the legacy path catch a Route B release would leave
        // the old architecture as an accidental fallback, and it would fail
        // somewhere downstream with a message about a linker nobody asked for.
        final provenance = _readReleaseProvenance(releaseSupplementDir);
        _releaseAppPackageName = provenance.appPackageName;
        final releaseArtifacts = _verifyReleaseArtifacts(
          releaseSupplementDir,
          provenance,
        );
        // G4.1: THE DEFINES MUST MATCH, CHECKED BEFORE ANY COMPILATION.
        //
        // `const String.fromEnvironment` resolves at COMPILE time, so a patch
        // built with a different effective define set than its release does not
        // fail -- it bakes in a different constant and ships. Nothing
        // downstream can catch it, because by then the wrong value is already a
        // literal.
        //
        // Placed here deliberately: before the compiler is resolved, before
        // coverage,
        // before any kernel, bytecode or container exists. It is NOT before the
        // patch's own `flutter build ipa`, which runs in `buildPatchArtifact`
        // --
        // the release supplement, and so the release's provenance, is not
        // downloaded
        // until after that. Refusing ahead of that build means fetching the
        // supplement earlier in the patcher lifecycle, which is its own change;
        // that build alone produces nothing shippable.
        await _verifyBuildConfigAgrees(provenance);

        // P5-TARGET OPEN, logged and NOT gated. If a target difference is ever
        // shown to admit a semantic mismatch, this line is the evidence that
        // was already being recorded; until then, inequality is not unsafe and
        // saying so would refuse patches with no defect.
        _noteTargetProvenance(provenance);

        // P4.4. THE CONTRACT REVISION, before anything is compiled.
        //
        // A patch is only interpretable against one whole Route B contract --
        // analysis version, container format, probe revision, capability model.
        // A release cut under another revision may be perfectly fine and still
        // disagree with this CLI about what a patch MEANS, and every individual
        // check would pass while doing so.
        _verifyCompatibilityRevision(provenance);

        final compiler = await _resolveRouteBCompiler(provenance);
        _verifyReleaseKernelsAgree(compiler, releaseArtifacts);

        // COVERAGE BEFORE BYTECODE, deliberately. A patch that cannot be
        // represented has no business invoking a compiler, and more importantly
        // the ordering keeps failure attribution clean: a coverage rejection, a
        // compiler failure and a container failure are three different problems
        // and must never be reachable through one another.
        var coverage = _analyzeCoverage(compiler, releaseArtifacts);
        if (coverage.analysisVersion < routeBSelectorCallsAnalysisVersion) {
          // The analyzer ships in the release's compiler cell, and a cell below
          // 19 cannot see a call by name on a `dynamic` value, an instance
          // tear-off, an extension getter or a `for-in`: each can throw
          // NoSuchMethodError or abort the app at load, long after this command
          // reports success. A comment is not a gate, so this is one; the
          // opt-out is explicit and is recorded in the patch's metadata.
          if (!allowUncheckedSdkCalls) {
            logger.err(
              '''
This patch cannot be checked: this release's compiler cell predates the extension/dynamic-call check (analysis version ${coverage.analysisVersion}, needs $routeBSelectorCallsAnalysisVersion or later). Without it, a call by name on a dynamic value, an extension getter or an instance tear-off could crash the app after it installs the patch.

Update to a cell with analysis $routeBSelectorCallsAnalysisVersion+ (cut a new release), or pass --allow-unchecked-sdk-calls to publish this patch unchecked. The choice is recorded in the patch's metadata.

Nothing was uploaded.''',
            );
            throw ProcessExit(ExitCode.software.code);
          }
        }
        // A NEW CLASS, VARIABLE OR FILE is judged on the patched program before
        // tree shaking: the shaken one lacks what only the new code names, and
        // what an override answers to. Built when the analysis asks for it.
        final patchedFullKernel = coverage.additions.needsFullKernel
            ? _patchedFullKernel(compiler)
            : null;
        if (patchedFullKernel != null) {
          coverage = _analyzeCoverage(
            compiler,
            releaseArtifacts,
            patchedFullKernel: patchedFullKernel,
          );
        }
        // RETENTION, BEFORE THE VERDICT. A symbol the release did not keep is
        // the root cause of two different symptoms: a boot abort on the device,
        // and (for a dependency API the release never called) a coverage
        // rejection about a "new class" that sends the developer to the wrong
        // place. Asked first so the reason named is the real one. The producer
        // asks again, for the members it carries.
        final retention = _readRouteBRetention(releaseArtifacts, provenance);
        _refuseUnretained(coverage, retention);
        _refuseUncheckedAwaits(coverage, retention);
        if (coverage.verdict == RouteBVerdict.reject) {
          _refuseCoverage(coverage);
        }
        // A CHANGED DEPENDENCY, after the cheap refusals above and before the
        // inert verdict. The analysis above sees the app's own package only, so
        // an edit in a path dependency would otherwise publish a patch without
        // it, and say nothing; and a patch whose only edit is in a dependency
        // is inert to the app pass, so it is named here rather than as "no
        // change".
        _refuseDependencyChanges(compiler, releaseArtifacts);
        if (coverage.verdict != RouteBVerdict.accept) {
          _refuseCoverage(coverage);
        }

        // P4.1. WHAT THIS RELEASE STILL CONTAINS, as opposed to what it
        // granted. Asked of the cell's own probe against the release's own
        // profile, bound to the digest of the artifact downloaded just above.
        // Memoized: the carry loop below and the producer both ask.
        final survival = memoizeRouteBSurvival(
          _releaseSurvivalOracle(
            compiler: compiler,
            releaseArtifacts: releaseArtifacts,
            releaseArtifact: releaseArtifactFile,
            provenance: provenance,
          ),
        );

        // CARRY what holds a copy of a changed member: code that inlined it,
        // or folded its result, runs the release's body until it is replaced
        // too. The analyzer re-checks every carried member as if changed, so
        // one it cannot represent refuses here like any other.
        coverage = carryRouteBCompanions(
          initial: coverage,
          survival: survival,
          analyze: (carry) => _analyzeCoverage(
            compiler,
            releaseArtifacts,
            carry: carry,
            patchedFullKernel: patchedFullKernel,
          ),
          log: logger.detail,
        );
        if (coverage.verdict != RouteBVerdict.accept) {
          _refuseCoverage(coverage);
        }
        if (coverage.analysisVersion < routeBDeclarationsAnalysisVersion) {
          // The analyzer ships in the release's compiler cell, so only a
          // release cut on a newer cell can see these edits.
          logger.warn(
            '''This release's compiler cell predates analysis version $routeBDeclarationsAnalysisVersion. It does not check edits to constants, fields, constructors or class headers, and a patch ships without them. Check that this patch changes only method bodies.''',
          );
        }

        // ROUTE B SUPER: the patched body, for the compiler to verify against.
        //
        // CONDITIONAL ON THE ANALYSIS STRUCTURE, not on admission. Whether a
        // site may actually be carried is the producer's decision — it owns the
        // source argument gate and the release-evidence rule — and duplicating
        // that here to decide whether to build an artifact would be a second
        // admission implementation. A site can therefore cause this build and
        // then be refused; that is the correct trade.
        final patchedVerificationKernel = _patchedVerificationKernel(
          compiler,
          coverage,
        );

        final buildId = _readReleaseBuildId(releaseArtifactFile);
        routeBContainer = _produceRouteBContainer(
          compiler: compiler,
          coverage: coverage,
          // With the constants the patch changed, where it changed any.
          releaseImportKernel: coverage.additions.constants.isEmpty
              ? releaseArtifacts[routeBReleaseImportKernelFileName]!
              : _patchImportKernel(patchedFullKernel!),
          patchedVerificationKernel: patchedVerificationKernel,
          releaseBuildId: buildId,
          // WHAT THIS RELEASE GRANTED, from the release's own hash-verified
          // artifact. Absent for a release cut before manifests existed, and
          // the producer reads absence as "nothing provable" rather than as
          // permission — so an older release keeps working for everything that
          // worked before and refuses only the private references it cannot
          // vouch for.
          capabilities: _readReleaseCapabilities(releaseArtifacts),
          // G4.1. The release's own effective define set, already proven to
          // match this patch's by _verifyBuildConfigAgrees above, so the
          // replacement compiles with the constants the release compiled with.
          buildConfig: provenance.buildConfig,
          retention: retention,
          survival: survival,
          // P4.4 layers 1 and 3. What this patch is bound to, recorded IN the
          // published container so any later reader can check it rather than
          // having to trust that the names lined up.
          releaseEvidence: _releaseEvidence(
            provenance: provenance,
            releaseArtifacts: releaseArtifacts,
            buildId: buildId,
          ),
        );
      }

      if (routeBContainer != null) {
        return await _bundleRouteBContainer(routeBContainer);
      }

      // The returned bundles point at the diff or the patch build output,
      // never into the extracted release, so it can go once this returns.
      return await linkAndBundlePatch(
        releaseArtifactFile: releaseArtifactFile,
        releaseSupplementDir: releaseSupplementDir,
        podfileLockHash: shorebirdEnv.iosPodfileLockHash,
      );
    } finally {
      releaseXcarchiveDirectory.deleteTemporarySync();
      if (fallbackSupplementDirectory != null) {
        fallbackSupplementDirectory.deleteTemporarySync();
      }
    }
  }

  /// Whether the engine this patch is being built with can run Route B
  /// patches at all.
  ///
  /// Keyed on the `InterpretCall` symbol rather than on the engine revision:
  /// the revision is a sha1 of the Flutter binary and Xcode re-signs embedded
  /// frameworks, changing the file without changing what it can do.
  bool _engineSupportsIosCodePush() => isRouteBEngine(_engineBinary);

  /// The iOS release engine binary this patch builds with.
  File get _engineBinary => iosEngineBinaryInScope();

  /// The engine hash that must select the compiler cell, read from the
  /// release's own uploaded bytes.
  ///
  /// A release with no provenance is RELEASE-INCOMPATIBLE, not "tooling
  /// unavailable": nothing can be republished to make it patchable, because
  /// there is no way to learn which of the fifteen engines published under this
  /// Flutter revision built it. Guessing from the current environment is the
  /// exact failure this record exists to prevent — it would validate a cell
  /// whose every hash matched and whose lineage was wrong.
  RouteBReleaseProvenance _readReleaseProvenance(Directory supplement) {
    final RouteBReleaseProvenance? provenance;
    try {
      provenance = readRouteBReleaseProvenance(supplement);
    } on FormatException catch (error) {
      logger.err(
        '''
This release's Route B provenance could not be read: ${error.message}

Nothing was uploaded. Create a new release and patch that instead.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    if (provenance == null) {
      logger.err(
        '''
This release does not record which engine built it, so the compiler that must produce its patches cannot be identified.

Releases cut by this version of Shorebird record it automatically. Create a new
release with this engine and patch that instead. Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    return provenance;
  }

  /// Check every file the release says it uploaded, and hand back the ones
  /// the producer needs.
  ///
  /// Hashes, not presence. The supplement is uploaded as a second network call
  /// after the primary artifact, so a release can genuinely end up carrying a
  /// truncated one — and the release kernel's whole value is that it is the
  /// exact bytes this release compiled from, which a filename cannot establish.
  ///
  /// Filed as RELEASE-INCOMPATIBLE rather than tooling-invalid: the tooling is
  /// fine, the release's own bytes are not, and no republish fixes that.
  Map<String, File> _verifyReleaseArtifacts(
    Directory supplement,
    RouteBReleaseProvenance provenance,
  ) {
    // Two kernels, two jobs, both required. The AOT one is what coverage diffs
    // against; the --no-aot one is the only thing dart2bytecode --import-dill
    // can read. A release carrying one and not the other cannot be patched, and
    // the message says which is missing rather than "something is missing".
    const required = {
      routeBReleaseKernelFileName: 'the kernel it was compiled from',
      routeBReleaseImportKernelFileName:
          'the kernel a patch has to be compiled against',
    };
    final missing = required.entries
        .where((e) => !provenance.artifacts.containsKey(e.key))
        .toList();
    if (missing.isNotEmpty) {
      logger.err(
        '''
This release did not upload ${missing.map((e) => e.value).join(' or ')}, so a patch for it cannot be built.

Releases cut by this version of Shorebird upload both automatically; a release
whose build could not produce them says so at release time. Create a new release
with this engine and patch that instead. Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    try {
      return verifyRouteBReleaseArtifacts(supplement, provenance);
    } on RouteBReleaseArtifactException catch (error) {
      logger.err(
        '''
This release's uploaded artifacts do not match what it recorded: ${error.message}

Nothing was uploaded. Create a new release and patch that instead.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }
  }

  /// Refuse a release whose two kernels do not describe the same program.
  ///
  /// The release side already checked this, on the machine that cut the
  /// release. Checking it again here is not redundancy for its own sake: it
  /// turns "two files happened to exist and hash correctly" into "same release
  /// engine, same release inputs, two intentionally different lowering modes".
  /// The producer must never be able to compile against an import kernel that
  /// describes a different program from the one coverage analyzed.
  void _verifyReleaseKernelsAgree(
    RouteBCompiler compiler,
    Map<String, File> releaseArtifacts,
  ) {
    final agrees = routeBReleaseKernelBuilder.agreesWith(
      compiler: compiler,
      importKernel: releaseArtifacts[routeBReleaseImportKernelFileName]!,
      aotKernel: releaseArtifacts[routeBReleaseKernelFileName]!,
    );
    if (agrees) return;

    logger.err(
      '''
The two kernels this release uploaded do not describe the same program, so a patch compiled against one would not match the other.

Nothing was uploaded. Create a new release and patch that instead.''',
    );
    throw ProcessExit(ExitCode.software.code);
  }

  /// Record, without judging, whether the patch's target matches the release's.
  ///
  /// P5-TARGET OPEN: `--target` is not represented by the build-semantics
  /// authority, and the differential matrix produced no case where a target
  /// difference was accepted while changing executable semantics. So this is
  /// instrumentation for a future incident, not a gate.
  void _noteTargetProvenance(RouteBReleaseProvenance provenance) {
    final releaseTarget = provenance.releaseTarget;
    final patchTarget = target;
    if (releaseTarget == null) {
      logger.detail('[route-b] this release recorded no target');
      return;
    }
    if (releaseTarget == patchTarget) {
      logger.detail('[route-b] target matches the release ($releaseTarget)');
      return;
    }
    logger.detail(
      '[route-b] P5-TARGET OPEN: release target $releaseTarget, this patch '
      "invoked with ${patchTarget ?? '<default>'}. Recorded, not gated: no "
      'measurement has shown a target difference can admit a semantic '
      'mismatch that the release bindings accept.',
    );
  }

  /// Refuse a release cut under a different Route B contract revision.
  ///
  /// A missing revision is a release from before the field existed. It cannot
  /// be established retroactively, and an unproven prerequisite is not a
  /// satisfied one -- the same rule the snapshot profile follows.
  void _verifyCompatibilityRevision(RouteBReleaseProvenance provenance) {
    final recorded = provenance.compatibilityRevision;
    if (recorded == routeBCompatibilityRevision) return;
    logger.err(
      recorded == null
          ? '''
This release recorded no Route B contract revision, so it predates the checks this version of Shorebird performs before publishing a patch.

The release itself is fine and keeps running. It cannot receive a new Route B code patch, because the prerequisites cannot be established against it. Create a new release and patch that instead. Nothing was uploaded.'''
          : '''
This release was cut under Route B contract revision $recorded and this Shorebird publishes revision $routeBCompatibilityRevision.

A patch is only interpretable against one whole contract, so these cannot be mixed even when every individual check passes. Create a new release with this version and patch that instead. Nothing was uploaded.''',
    );
    throw ProcessExit(ExitCode.software.code);
  }

  /// P4.4 layer 1, assembled from the release's own hash-verified artifacts.
  RouteBReleaseEvidence _releaseEvidence({
    required RouteBReleaseProvenance provenance,
    required Map<String, File> releaseArtifacts,
    required String buildId,
  }) {
    String? digest(String name) => provenance.artifacts[name];
    return RouteBReleaseEvidence(
      // From the release's own bytes, not from the sidecar's claim about them.
      releaseBuildId: buildId,
      engineRevision: provenance.engineRevision,
      compatibilityRevision:
          provenance.compatibilityRevision ?? routeBCompatibilityRevision,
      releaseArtifactSha256: provenance.releaseArtifactSha256,
      snapshotProfileSha256: digest(routeBSnapshotProfileFileName),
      capabilityManifestSha256: digest(routeBCapabilityManifestFileName),
      defineFingerprint: provenance.buildConfig?.fingerprint,
    );
  }

  /// P4.1's gate, bound to the artifact this patch will be applied to.
  ///
  /// NEVER returns null. A release that uploaded no profile, or no binding, is
  /// not a release this question can be skipped for -- an absent gate is
  /// indistinguishable from a gate that passed, and the failure it would hide
  /// is the silent one. So the oracle answers UNKNOWN, which refuses and names
  /// the missing sidecar.
  ///
  /// That does mean a release cut before this evidence existed cannot be
  /// patched. It is the intended reading of the invariant: if the system
  /// publishes a patch, every mechanically knowable prerequisite has already
  /// been proven against the exact release artifact.
  RouteBSurvivalOracle _releaseSurvivalOracle({
    required RouteBCompiler compiler,
    required Map<String, File> releaseArtifacts,
    required File releaseArtifact,
    required RouteBReleaseProvenance provenance,
  }) {
    final profile = releaseArtifacts[routeBSnapshotProfileFileName];
    final binding = releaseArtifacts[routeBProfileBindingFileName];
    if (profile == null || binding == null) {
      final missing = profile == null
          ? routeBSnapshotProfileFileName
          : routeBProfileBindingFileName;
      logger.detail(
        '[route-b] this release uploaded no $missing, so whether a call site '
        'for a target survived cannot be established',
      );
      return (targets) => {
        for (final t in targets)
          t: RouteBSurvivalVerdict(
            survival: RouteBSurvival.unknown,
            instrumentResult: 'RELEASE_EVIDENCE_ABSENT',
            detail: 'this release uploaded no $missing',
          ),
      };
    }
    return cellSurvivalOracle(
      compiler: compiler,
      profile: profile,
      binding: binding,
      // From the BYTES, not from anything the release asserted about itself.
      releaseArtifactSha256: sha256
          .convert(releaseArtifact.readAsBytesSync())
          .toString(),
      cellId: provenance.engineRevision,
    );
  }

  /// The capability set the release recorded, or null if it recorded none.
  ///
  /// A manifest that is present but unreadable is treated as absent rather than
  /// as a hard failure: it can only ever WIDEN what a patch may do, so failing
  /// closed costs a private reference and failing open would grant one the
  /// release never emitted. The artifact is hash-verified before it gets here,
  /// so an unreadable one means a generator wrote something this build does not
  /// understand.
  RouteBCapabilities? _readReleaseCapabilities(
    Map<String, File> releaseArtifacts,
  ) {
    final manifest = releaseArtifacts[routeBCapabilityManifestFileName];
    if (manifest == null) return null;
    final capabilities = RouteBCapabilities.read(manifest);
    if (capabilities == null) {
      logger.detail(
        '[route-b] ${manifest.path} could not be read; private references '
        'will be refused for want of evidence',
      );
    }
    return capabilities;
  }

  /// What the release's dynamic interface kept, or null when it uploaded none
  /// this build can read. Null is not "kept everything": see
  /// [_refuseUnretained] and the producer.
  RouteBRetention? _readRouteBRetention(
    Map<String, File> releaseArtifacts,
    RouteBReleaseProvenance provenance,
  ) {
    // The release's own snapshot profile says which `dart:` instance members
    // it kept, which extension getters and setters (`Ext|get#x`, which no
    // interface lists) its own code called, and whether it holds a bare
    // `dart:core` class (`num`, `Null`) a patch names as a type. It is read
    // even under --allow-unchecked-sdk-calls: that flag skips the SDK
    // instance-member check only (`skipKeptCheck`). The other two still ask
    // the profile, and fail closed: a missing or unreadable profile refuses
    // an extension member (with the reason; one that does not match the
    // release's recorded hash is refused before this, by the provenance
    // check), and a readable one that lacks a predefined class refuses it,
    // since the loader would abort on it ("Unable to find class").
    final kept = RouteBSnapshotKept.read(
      releaseArtifacts[routeBSnapshotProfileFileName],
      expectedSha256: provenance.artifacts[routeBSnapshotProfileFileName],
    );
    if (allowUncheckedSdkCalls) {
      usedUncheckedSdkCalls = true;
      logger.warn(
        '--allow-unchecked-sdk-calls: this patch was not checked against what '
        "this release's snapshot kept of the dart: instance members it calls "
        '(or against the dynamic-call check, on a cell below analysis '
        '$routeBSelectorCallsAnalysisVersion, or the `await` check, on a cell '
        'below $routeBAwaitAnalysisVersion). This is recorded in the '
        "patch's metadata.",
      );
    }
    if (kept.problem != null) logger.detail('[route-b] ${kept.problem}');
    final retention = RouteBRetention.read(
      releaseArtifacts[routeBInterfaceFileName],
      capabilities: _readReleaseCapabilities(releaseArtifacts),
      kept: kept.kept,
      keptProblem: kept.problem,
      skipKeptCheck: allowUncheckedSdkCalls,
    );
    if (retention == null) {
      logger.detail(
        '[route-b] the release has no readable $routeBInterfaceFileName',
      );
    }
    return retention;
  }

  /// Refuse a patch whose analyzer cannot see an `await` (a cell below
  /// [routeBAwaitAnalysisVersion]) when this release allocates a `Future`
  /// subtype with no compiled `then`: awaiting one calls that `then`, so the
  /// patch might abort on the device. `--allow-unchecked-sdk-calls` skips it.
  void _refuseUncheckedAwaits(
    RouteBCoverage coverage,
    RouteBRetention? retention,
  ) {
    if (coverage.analysisVersion >= routeBAwaitAnalysisVersion ||
        allowUncheckedSdkCalls) {
      return;
    }
    // No readable interface also means no profile to ask: fail closed.
    final why = retention == null
        ? 'the release has no readable $routeBInterfaceFileName, so whether '
              'it kept `Future.then` cannot be checked'
        : retention.awaitUnchecked();
    if (why == null) return;
    logger.err(
      '''
This patch cannot be checked: this release's compiler cell predates the `await` check (analysis version ${coverage.analysisVersion}, needs $routeBAwaitAnalysisVersion or later), and this release has a `Future` that cannot be awaited safely ($why). Awaiting, returning or completing with a `Future` that is not from `async` code or the SDK calls its `then`, so a patch that does could crash the app after it installs.

The cell is chosen when the release is cut, so upgrading the CLI does not help: cut a new release with a cell of analysis $routeBAwaitAnalysisVersion+, or pass --allow-unchecked-sdk-calls to publish this patch unchecked. The choice is recorded in the patch's metadata.

Nothing was uploaded.''',
    );
    throw ProcessExit(ExitCode.software.code);
  }

  /// Refuse the whole patch when its analysis names a symbol the release did
  /// not keep, naming each carried member and the symbols it uses.
  ///
  /// A no-op for an analysis that lists no symbols (version 17 and earlier).
  void _refuseUnretained(RouteBCoverage coverage, RouteBRetention? retention) {
    final references = coverage.externalReferences;
    if (references == null) return;
    final reasons = <String, String>{
      for (final key in references.keys.toList()..sort())
        if (retention == null)
          key: routeBNoInterfaceReason
        else
          key: ?retention.refusalForTarget(coverage, key),
    };
    if (reasons.isEmpty) return;
    final buffer = StringBuffer()
      ..writeln(
        'This patch cannot be built: it uses code the release never used '
        'in its own code.',
      )
      ..writeln();
    for (final entry in reasons.entries) {
      buffer
        ..writeln('  ${entry.key}')
        ..writeln('      ${entry.value}');
    }
    buffer
      ..writeln()
      ..write(
        'The whole patch is refused, not the part that failed. Nothing was '
        'uploaded.',
      );
    logger.err(buffer.toString());
    throw ProcessExit(ExitCode.software.code);
  }

  /// Where the analysis writes the release's import kernel with the patch's
  /// constants in it.
  File _patchImportKernel(File patchedFullKernel) =>
      File(p.join(patchedFullKernel.parent.path, 'patch_import.dill'));

  /// Classify what changed, against the release's own kernel.
  ///
  /// [carry] is passed only when non-empty, so an analysis that carries nothing
  /// is the same invocation it was before carrying existed. [patchedFullKernel]
  /// is [_patchedFullKernel]'s.
  RouteBCoverage _analyzeCoverage(
    RouteBCompiler compiler,
    Map<String, File> releaseArtifacts, {
    Set<String> carry = const {},
    File? patchedFullKernel,
  }) {
    final patchKernel = File(appDillCopyPath);
    if (!patchKernel.existsSync()) {
      logger.err(
        '''Could not find the kernel this patch build produced at ${patchKernel.path}.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    try {
      final baseDill = releaseArtifacts[routeBReleaseKernelFileName]!;
      // The SAME breadth the release's interface generator and census used
      // (`package:<app>/`, from the same pubspec name). Without it the
      // analyzer treats every non-`dart:` library as the app, so a framework
      // member the release kept in its own library is reported as a changed
      // framework member and a patch that touches none is refused.
      // THE RELEASE'S name when it recorded one, not the working tree's: a
      // pubspec renamed since the release matches no library, and every
      // member would read as a changed framework member. An empty name is
      // refused rather than falling back to "every library is the app".
      final prefixes = routeBAppIncludePrefixes(_routeBAppPackageName());
      return carry.isEmpty && patchedFullKernel == null
          ? routeBCoverageAnalyzer.analyze(
              compiler: compiler,
              baseDill: baseDill,
              patchedDill: patchKernel,
              includePrefixes: prefixes,
            )
          : routeBCoverageAnalyzer.analyze(
              compiler: compiler,
              baseDill: baseDill,
              patchedDill: patchKernel,
              includePrefixes: prefixes,
              carry: carry,
              patchedFullDill: patchedFullKernel,
              releaseImportDill: patchedFullKernel == null
                  ? null
                  : releaseArtifacts[routeBReleaseImportKernelFileName],
              patchImportDill: patchedFullKernel == null
                  ? null
                  : _patchImportKernel(patchedFullKernel),
            );
    } on RouteBCompilerException catch (error) {
      logger.err(error.message);
      throw ProcessExit(ExitCode.software.code);
    } on FormatException catch (error) {
      logger.err(
        'The Route B coverage analysis could not be read: ${error.message}',
      );
      throw ProcessExit(ExitCode.software.code);
    }
  }

  /// The app's package name: THE RELEASE'S when it recorded one, not the
  /// working tree's, since a pubspec renamed since the release matches no
  /// library and every member would read as a changed framework member.
  ///
  /// A missing or empty name is refused rather than falling back to "every
  /// library is the app".
  String _routeBAppPackageName() {
    final packageName =
        _releaseAppPackageName ?? shorebirdEnv.getPubspecYaml()?.name;
    if (packageName == null || packageName.isEmpty) {
      logger.err(
        '''
Could not determine this app's package name (the release recorded none and pubspec.yaml has no name), so the patch cannot tell the app's code from the framework's.

Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }
    return packageName;
  }

  /// Refuse a patch whose build changed code outside the app's own package.
  ///
  /// A Route B patch carries the app's own libraries only: the release's
  /// census, interface and target manifest stop at `package:<app>/`. A changed
  /// dependency library (a path package next to the app, a git ref, another
  /// hosted version, localizations generated from .arb files) is never
  /// compared by [_analyzeCoverage], so it would be left out of the patch with
  /// nothing said, and the device would keep running the release's copy. One
  /// more analysis, over every package library on both sides, finds those
  /// edits; a package only one side has reads as removed (release only) or is
  /// refused by retention when the app calls it (patch only).
  ///
  /// Always run: the release records no lock file or dependency source hashes
  /// to prove nothing changed, and the pass costs well under a second.
  ///
  /// Fails closed: a package config that cannot be read, or an analysis that
  /// fails, refuses rather than skipping the check.
  void _refuseDependencyChanges(
    RouteBCompiler compiler,
    Map<String, File> releaseArtifacts,
  ) {
    final packageName = _routeBAppPackageName();
    final projectRoot = shorebirdEnv.getShorebirdProjectRoot()!;
    final packageConfig = File(
      p.join(projectRoot.path, '.dart_tool', 'package_config.json'),
    );
    final RouteBPackages packages;
    try {
      packages = readRouteBPackages(
        packageConfig: packageConfig,
        projectRoot: projectRoot,
        flutterRoot: shorebirdEnv.flutterDirectory,
      );
    } on FormatException catch (error) {
      logger.err('''
Could not list this app's dependencies, so the patch cannot check that none of them changed: ${error.message}

Run `flutter pub get` and try again. Nothing was uploaded.''');
      throw ProcessExit(ExitCode.software.code);
    }

    final RouteBCoverage coverage;
    try {
      coverage = routeBCoverageAnalyzer.analyze(
        compiler: compiler,
        baseDill: releaseArtifacts[routeBReleaseKernelFileName]!,
        patchedDill: File(appDillCopyPath),
        includePrefixes: routeBDependencyIncludePrefixes,
      );
    } on RouteBCompilerException catch (error) {
      logger.err(error.message);
      throw ProcessExit(ExitCode.software.code);
    } on FormatException catch (error) {
      logger.err(
        'The Route B dependency analysis could not be read: ${error.message}',
      );
      throw ProcessExit(ExitCode.software.code);
    }
    final changes = routeBDependencyChanges(
      coverage,
      appPackageName: packageName,
      flutterSdk: packages.flutterSdk,
    );
    if (changes.isNotEmpty) {
      logger.err(
        describeRouteBDependencyChanges(
          changes,
          packages: packages,
          appPackageName: packageName,
        ),
      );
      throw ProcessExit(ExitCode.software.code);
    }
    // BELOW ANALYSIS 14 AN EMPTY RESULT PROVES NOTHING. Such a cell compares
    // method bodies only, so an edited `const`, field, constructor or class
    // header in a dependency reads as no change. In the app that is a warning
    // (below); here it would be the same silent drop this pass exists to
    // prevent, so any package the patch could have edited refuses.
    final dependencies = routeBDependencyNames(
      packages,
      appPackageName: packageName,
    );
    if (coverage.analysisVersion < routeBDeclarationsAnalysisVersion &&
        dependencies.isNotEmpty) {
      logger.err(
        describeRouteBUncheckedDependencies(
          dependencies,
          analysisVersion: coverage.analysisVersion,
          appPackageName: packageName,
        ),
      );
      throw ProcessExit(ExitCode.software.code);
    }
  }

  /// Refuse the WHOLE patch, naming every target that cannot be carried.
  ///
  /// Never a subset. Shipping the representable part would leave the app
  /// running some functions from the patch and some from the release — a state
  /// nobody designed and nobody could reproduce.
  Never _refuseCoverage(RouteBCoverage coverage) {
    if (coverage.verdict == RouteBVerdict.inert) {
      logger.err(
        '''
Nothing in this patch differs from the release, so it would install and change nothing.

Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    logger.err(coverage.refusalMessage);
    throw ProcessExit(ExitCode.software.code);
  }

  /// The release identity a container must be stamped with.
  String _readReleaseBuildId(File releaseArtifactFile) {
    final buildId = readMachOBuildId(releaseArtifactFile.readAsBytesSync());
    if (buildId != null) return buildId;

    // Never "any identity". A container with no release stamp would be applied
    // to whatever it reached.
    logger.err(
      '''
This release's App binary carries no build ID, so a patch for it could not be tied to it.

Nothing was uploaded. Create a new release and patch that instead.''',
    );
    throw ProcessExit(ExitCode.software.code);
  }

  /// Resolve the compiler cell belonging to the release's engine.
  ///
  /// The two [RouteBCompilerProblem] cases are kept distinct all the way to the
  /// user because their remediations are opposites: *unavailable* means nothing
  /// was ever published for this engine, so a new release will not help;
  /// *invalid* means the release is fine and the TOOLING is corrupt, so cutting
  /// a new release would fix nothing. A download failure is a third thing again
  /// and says nothing about the cell.
  Future<RouteBCompiler> _resolveRouteBCompiler(
    RouteBReleaseProvenance provenance,
  ) async {
    // THE WARNING THAT USED TO LIVE HERE IS NOW A REFUSAL, over in
    // patch_command.dart (`_assertRouteBEngineIdentity`), and it runs twice:
    // before the patch build and again after it, because the build restamps
    // the cache.
    //
    // It said the bytecode "may fail to bind, on device, long after this
    // command reported success", and that we had not shown it. On 2026-08-12 it
    // was demonstrated on an iPhone 7: release `ee001fd7`, frontend `69f9831c`,
    // patch published and reported `code patch: 1`, app still running the
    // release's code. So the gate exists now, and it is deliberately NOT
    // repeated here — a warning printed beside a refusal reads as though the
    // mismatch were still a matter of degree.
    try {
      final compiler = await routeBCompilerResolver.resolve(
        engineRevision: provenance.engineRevision,
      );
      logger.detail(
        '[route-b] resolved compiler for engine '
        '${provenance.engineRevision}\n${compiler.provenance}',
      );
      return compiler;
    } on RouteBCompilerException catch (error) {
      logger.err(error.message);
      throw ProcessExit(ExitCode.software.code);
    } on RouteBCompilerDownloadException catch (error) {
      logger.err(error.message);
      throw ProcessExit(ExitCode.software.code);
    }
  }

  /// The patched program with nothing shaken out and the SDK linked in, which
  /// the analysis judges a patch's new declarations on.
  File _patchedFullKernel(RouteBCompiler compiler) {
    final output = File(
      p.join(shorebirdEnv.buildDirectory.path, 'route_b', 'patched_full.dill'),
    )..parent.createSync(recursive: true);
    final built = routeBReleaseKernelBuilder.build(
      compiler: compiler,
      projectRoot: projectRoot,
      entrypoint: target ?? p.join('lib', 'main.dart'),
      buildArgs: _patchBuildArgs,
      outputFile: output,
      flavor: _resolvedFlavor,
      linkPlatform: true,
    );
    if (built == null) {
      logger.err(
        '''
The kernel needed to check what this patch changes and adds could not be generated.

Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }
    return built;
  }

  /// Refuse to proceed when the Route B producer is not available.
  ///
  /// Reached only for a release that IS Route B capable and whose compiler cell
  /// has now been downloaded and validated, so falling back to the private AOT
  /// linker here would be wrong twice over: it cannot work (we cannot build
  /// `aot-tools.dill`), and it would quietly re-establish the old architecture
  /// as the default for exactly the releases that have moved off it.
  ///
  /// Everything upstream of this line is real. What is missing is the
  /// compilation, coverage analysis and packing that turn the resolved compiler
  /// into an SBRBPTCH container, so the message says exactly that rather than
  /// blaming tooling that is present and valid.
  /// A `--no-aot` kernel of the PATCHED sources, or null when none is needed.
  ///
  /// Built only when the analysis REPORTS a super site. An ordinary patch pays
  /// nothing: no extra kernel, and the compiler invocation is unchanged.
  ///
  /// The two patched kernels must describe the same patched world, so this is
  /// generated from the same project root and the same build arguments the
  /// patch's own build ran with, rather than from a restored release tree. The
  /// relationship is established by CONSTRUCTION and then checked semantically
  /// by the compiler's own site and fingerprint agreement — which is stronger
  /// than a manifest line asserting two files were meant to correspond.
  ///
  /// A fresh per-patch file, never a reusable cache entry: this lane has
  /// already produced enough stale-artifact readings.
  File? _patchedVerificationKernel(
    RouteBCompiler compiler,
    RouteBCoverage coverage,
  ) {
    // An instance helper's lowering (a key in `helpers`) is left out: a
    // helper that calls `super` is refused by the producer, so building the
    // kernel for it would only delay that refusal.
    final needed = coverage.lowering.entries.any(
      (e) =>
          !coverage.helpers.contains(e.key) &&
          e.value.superInvocations.isNotEmpty,
    );
    if (!needed) return null;

    // EARLY, before paying to build anything. The producer checks this again
    // and is the authority; this exists so an old cell fails fast and with the
    // same reason rather than after a kernel compile.
    if (!compiler.supportsDirectSuperDualKernel) {
      logger.err(
        '''
This patch changes a method containing a `super.` call, and the compiler this release resolves cannot carry one.

Cut a new release with a current engine and patch that instead. Nothing was
uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    final output = File(
      p.join(
        shorebirdEnv.buildDirectory.path,
        'route_b',
        'patched_verification.dill',
      ),
    )..parent.createSync(recursive: true);
    final built = routeBReleaseKernelBuilder.build(
      compiler: compiler,
      projectRoot: projectRoot,
      entrypoint: target ?? p.join('lib', 'main.dart'),
      buildArgs: _patchBuildArgs,
      outputFile: output,
      flavor: _resolvedFlavor,
    );
    if (built == null) {
      logger.err(
        '''
This patch changes a method containing a `super.` call, but the kernel needed to verify it could not be generated.

Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }
    return built;
  }

  /// Compile the replacement bodies and pack the container.
  ///
  /// A failure here is deliberately NOT a coverage rejection: coverage already
  /// said these targets can be carried, so the compiler or the recorded source
  /// span disagreeing is a toolchain problem. Reporting it as "your patch
  /// cannot be represented" would send someone to change their Dart.
  File _produceRouteBContainer({
    required RouteBCompiler compiler,
    required RouteBCoverage coverage,
    required File releaseImportKernel,
    required String releaseBuildId,
    File? patchedVerificationKernel,
    RouteBCapabilities? capabilities,
    RouteBBuildConfig? buildConfig,
    RouteBRetention? retention,
    RouteBSurvivalOracle? survival,
    RouteBReleaseEvidence? releaseEvidence,
  }) {
    final workingDirectory = Directory(
      p.join(shorebirdEnv.buildDirectory.path, 'route_b'),
    );
    final Uint8List bytes;
    try {
      bytes = routeBProducer.produce(
        compiler: compiler,
        coverage: coverage,
        releaseImportKernel: releaseImportKernel,
        patchedVerificationKernel: patchedVerificationKernel,
        releaseBuildId: releaseBuildId,
        workingDirectory: workingDirectory,
        projectRoot: projectRoot,
        capabilities: capabilities,
        buildConfig: buildConfig,
        retention: retention,
        survival: survival,
        releaseEvidence: releaseEvidence,
      );
    } on RouteBUnsupportedTarget catch (error) {
      logger.err(
        '''
This patch changes a function this version of Shorebird cannot yet turn into a replacement body:

  ${error.target}
      ${error.reason}

The whole patch is refused. This is not a problem with your release. Nothing was
uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }

    final container = File(p.join(workingDirectory.path, 'patch.sbrbptch'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    logger.detail(
      '[route-b] packed ${bytes.length} bytes for release $releaseBuildId '
      'at ${container.path}',
    );
    return container;
  }

  /// Refuse to build a code patch for a release that cannot accept one.
  ///
  /// This is a RELEASE-INCOMPATIBLE failure and it is deliberately distinct
  /// from "this patch cannot be represented": the remediation is to cut a new
  /// release, not to change the Dart being patched. Collapsing the two into a
  /// generic patch failure sends people to debug the wrong half.
  /// Refuses when this patch's effective build configuration differs from the
  /// release's.
  ///
  /// Compares the EFFECTIVE define set, never the command line: two invocations
  /// that supply the same defines in a different order compile to
  /// byte-identical kernels (measured by `probes/g41_define_semantics.sh`), so
  /// refusing on textual inequality would reject a patch with nothing wrong
  /// with it.
  ///
  /// The flavor this patch actually compiles with, by Flutter's precedence —
  /// mirroring `IosReleaser`'s getter of the same name, so the release half and
  /// the patch half resolve it identically.
  ///
  /// `--flavor` never arrives through the build args: `forwardedArgs` carries
  /// only `--dart-define=` and `--enable-experiment=`, and this CLI passes
  /// flavor to `buildIpa` as a separate parameter. So the patch side
  /// synthesized NO `FLUTTER_APP_FLAVOR` while a flavored release records a
  /// real one, and the configuration check refused the MATCHING case —
  /// `--flavor foo` patching a `--flavor foo` release — reporting a defines
  /// difference that was an artifact of the comparison, not of the programs.
  String? get _resolvedFlavor => RouteBBuildConfig.resolveFlavor(
    cliFlavor: flavor,
    pubspecFlutterSection: shorebirdEnv.getPubspecYaml()?.flutter,
  );

  /// [_resolvedFlavor], spelled the way the SHIPPED kernel will spell it.
  ///
  /// On iOS, Flutter does not put the token you typed into
  /// `FLUTTER_APP_FLAVOR`. It parses the flavor from the Xcode CONFIGURATION
  /// and returns the SCHEME's own casing (`common.dart`'s
  /// `_addFlavorToDartDefines`, `xcode_project.dart`'s
  /// `parseFlavorFromConfiguration`). So `--flavor foo` against a scheme named
  /// `Foo` ships a kernel compiled with `FLUTTER_APP_FLAVOR=Foo`.
  ///
  /// Route B compiles its own kernels, so using the token here would describe a
  /// DIFFERENT Dart program than the one that ships — the same defect G4.2
  /// closed for the define's KEY, still open in its VALUE. Resolved once and
  /// cached: the lookup shells out to `xcodebuild -list`.
  late final Future<String?> _appleFlavor = _resolveAppleFlavor();

  Future<String?> _resolveAppleFlavor() async {
    final resolved = _resolvedFlavor;
    if (resolved == null || resolved.isEmpty) return resolved;
    final root = shorebirdEnv.getFlutterProjectRoot();
    if (root == null) return resolved;
    return xcodeBuild.flavorScheme(
      projectPath: p.join(root.path, 'ios', 'Runner.xcodeproj'),
      flavor: resolved,
    );
  }

  Future<void> _verifyBuildConfigAgrees(
    RouteBReleaseProvenance provenance,
  ) async {
    final releaseConfig = provenance.buildConfig;
    final patchArgs = [...argResults.forwardedArgs, ...extraBuildArgs];
    final patchConfig = RouteBBuildConfig.fromBuildArgs(
      patchArgs,
      flavor: await _appleFlavor,
    );

    if (releaseConfig == null) {
      // P5.1. THIS USED TO WARN AND CONTINUE, which made absent evidence read
      // as agreement -- the one thing the P4 epoch rule forbids.
      //
      // It is also what the RELEASE side already intends. `ios_releaser`
      // records `buildConfig: null` only when this build's define expansion
      // DISAGREED with Flutter's own, and its comment says the patch side
      // treats that as "permanently not comparable". It did not; it warned and
      // proceeded.
      //
      // The legacy case is not this case. A release cut before configuration
      // provenance existed also predates the contract revision, and P4.4's
      // revision gate refuses it EARLIER with a message about the epoch. So
      // reaching here means a revision-capable release whose configuration
      // evidence is INCOMPLETE, which is corruption rather than age.
      logger.err(
        '''
${RouteBBuildSemanticsProblem.evidenceAbsent.wire}: this release carries no comparable build configuration, so this patch cannot be shown to compile with the same semantics.

The release records the Route B contract revision, so this is not an old release — its configuration evidence is missing or was never established. That happens when a release's --dart-define expansion disagreed with Flutter's own, in which case the release was marked unpatchable when it was cut${routeBUnfingerprintableOptions.isEmpty ? '' : ', or when it was built with ${routeBUnfingerprintableOptions.join(', ')}'}.

The release itself is fine and keeps running. Create a new release and patch that instead. Nothing was uploaded.''',
      );
      throw ProcessExit(ExitCode.software.code);
    }
    if (patchConfig == null) {
      logger.err(
        '''${RouteBBuildSemanticsProblem.patchUnfingerprintable.wire}: this patch was invoked with ${routeBUnfingerprintableOptions.join(', ')}, whose effective define set cannot be determined, so it cannot be shown to match the release's.''',
      );
      throw ProcessExit(ExitCode.usage.code);
    }
    if (releaseConfig.agreesWith(patchConfig)) {
      logger.detail(
        '[route-b] build configuration matches the release '
        '(fingerprint ${releaseConfig.fingerprint})',
      );
      return;
    }

    logger
      ..err('''
${RouteBBuildSemanticsProblem.mismatch.wire}: this patch's build configuration differs from the release's, so its compiled constants would not match the release it patches:

${releaseConfig.describeDifference(patchConfig)}

release fingerprint: ${releaseConfig.fingerprint}
patch fingerprint:   ${patchConfig.fingerprint}''')
      ..info(
        '''Re-run `shorebird patch` with the same --dart-define values the release was built with. Order and redundant repetitions do not matter; the effective values do.''',
      );
    throw ProcessExit(ExitCode.usage.code);
  }

  void _verifyReleaseIsPatchable(File releaseArtifactFile) {
    if (isPatchableRelease(releaseArtifactFile)) return;

    final counted = countPatchableCallSites(releaseArtifactFile);
    logger.err(
      '''
This release was not built with Route B patchable call sites (${counted.sites} sites, ${counted.perMiB.round()}/MiB), so it cannot accept a Dart code patch.

A patch built against it would install and report success without changing anything the app does.

Create a new release with this engine and patch that instead. Releases built by
this version of Shorebird request patchable call sites automatically.''',
    );
    throw ProcessExit(ExitCode.software.code);
  }

  @override
  Future<Directory?> assetsDirectory() async {
    // The locally built xcarchive, not the downloaded release one: these are
    // the assets this patch is shipping.
    final xcarchive = artifactManager.getXcarchiveDirectory();
    if (xcarchive == null) {
      logger.detail('Cannot resolve patch assets: no .xcarchive was built.');
      return null;
    }

    final app = artifactManager.getIosAppDirectory(
      xcarchiveDirectory: xcarchive,
    );
    if (app == null) {
      logger.detail(
        'Cannot resolve patch assets: no .app in ${xcarchive.path}',
      );
      return null;
    }

    return ArtifactManager.findFlutterAssetsDirectory(app);
  }

  /// Diffs the Route B [container] against a one-byte synthetic base and
  /// returns the signed arm64 bundle for it.
  ///
  /// The bytes the device must end up holding are the container itself:
  /// `hash` is taken from that file and `size` from the artifact, because
  /// check_hash() on device runs against the INFLATED result.
  Future<Map<Arch, PatchArtifactBundle>> _bundleRouteBContainer(
    File container,
  ) async {
    // The SAME differ every other platform uses, against a one-byte synthetic
    // base. The updater inflates every code artifact against the running
    // app's base snapshot — on iOS the four Dart blobs behind
    // SnapshotsDataHandle — and a container has nothing in common with those
    // bytes. Diffing against them would buy nothing AND force the producer to
    // reproduce the device's exact base, which needs `analyze_snapshot
    // --dump_blobs`, a Shorebird-fork tool we cannot build.
    //
    // Against a synthetic base the artifact is pure literal inserts, so
    // reconstruction never reads the base and is correct on any device. An
    // actually-empty base panics inside bidiff's suffix-array code, which is
    // why it is one zero byte rather than none.
    final syntheticBase = File(
      p.join(shorebirdEnv.buildDirectory.path, 'route_b_base'),
    )..writeAsBytesSync(Uint8List(1));
    final patchFile = File(
      await artifactManager.createDiff(
        releaseArtifactPath: syntheticBase.path,
        patchArtifactPath: container.path,
      ),
    );

    final hash = sha256.convert(container.readAsBytesSync()).toString();
    final hashSignature = await signHash(hash);

    return {
      Arch.arm64: PatchArtifactBundle(
        arch: 'aarch64',
        path: patchFile.path,
        hash: hash,
        size: patchFile.statSync().size,
        hashSignature: hashSignature,
        podfileLockHash: shorebirdEnv.iosPodfileLockHash,
      ),
    };
  }

  @override
  Future<String> extractReleaseVersionFromArtifact(File artifact) async {
    final archivePath = artifactManager.getXcarchiveDirectory()?.path;
    if (archivePath == null) _noXcarchiveFound();

    return readReleaseVersionFromInfoPlist(
      File(p.join(archivePath, 'Info.plist')),
      hint: passReleaseVersionHint,
    );
  }

  /// Logs that `flutter build ipa` left no .xcarchive where Shorebird looks
  /// for it and throws [ProcessExit].
  Never _noXcarchiveFound() {
    final archiveDirectory = p.join(
      shorebirdEnv.getShorebirdProjectRoot()!.path,
      'build',
      'ios',
      'archive',
    );
    throw CommandError(
      message:
          'No .xcarchive found in $archiveDirectory, where `flutter build '
          'ipa` writes it.',
      hint: 'Re-run with --verbose to see the build output.',
      exitCode: ExitCode.software,
    );
  }
}
