import 'dart:async';
import 'dart:io';

import 'package:mason_logger/mason_logger.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/artifact_builder/artifact_builder.dart';
import 'package:shorebird_cli/src/artifact_builder/build_trace_session.dart';
import 'package:shorebird_cli/src/build_history.dart';
import 'package:shorebird_cli/src/cache.dart';
import 'package:shorebird_cli/src/code_push_client_wrapper.dart';
import 'package:shorebird_cli/src/command_error.dart';
import 'package:shorebird_cli/src/commands/release/release.dart';
import 'package:shorebird_cli/src/common_arguments.dart';
import 'package:shorebird_cli/src/config/config.dart';
import 'package:shorebird_cli/src/dart_sdk_compatibility.dart';
import 'package:shorebird_cli/src/extensions/arg_results.dart';
import 'package:shorebird_cli/src/extensions/string.dart';
import 'package:shorebird_cli/src/flutter_build_options.dart';
import 'package:shorebird_cli/src/flutter_pin.dart';
import 'package:shorebird_cli/src/json_output.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/metadata/metadata.dart';
import 'package:shorebird_cli/src/patch_verification.dart';
import 'package:shorebird_cli/src/path_flutter.dart';
import 'package:shorebird_cli/src/platform.dart';
import 'package:shorebird_cli/src/platform/platform.dart';
import 'package:shorebird_cli/src/release_type.dart';
import 'package:shorebird_cli/src/runtime_endpoint.dart';
import 'package:shorebird_cli/src/shorebird_command.dart';
import 'package:shorebird_cli/src/shorebird_documentation.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';
import 'package:shorebird_cli/src/shorebird_flutter.dart';
import 'package:shorebird_cli/src/shorebird_validator.dart';
import 'package:shorebird_cli/src/third_party/flutter_tools/lib/flutter_tools.dart';
import 'package:shorebird_cli/src/toolchain_coherence.dart';
import 'package:shorebird_cli/src/version.dart';
import 'package:shorebird_code_push_client/shorebird_code_push_client.dart';
import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';

/// A function that resolves a [Releaser] for a given [ReleaseType].
typedef ResolveReleaser = Releaser Function(ReleaseType releaseType);

/// {@template release_command}
/// Creates a new app release for the specified platform(s).
/// {@endtemplate}
class ReleaseCommand extends ShorebirdCommand {
  /// {@macro release_command}
  ReleaseCommand({ResolveReleaser? resolveReleaser}) {
    _resolveReleaser = resolveReleaser ?? getReleaser;
    argParser
      ..addMultiOption(
        CommonArguments.dartDefineArg.name,
        abbr: 'D',
        splitCommas: false,
        help: CommonArguments.dartDefineArg.description,
      )
      ..addMultiOption(
        CommonArguments.dartDefineFromFileArg.name,
        help: CommonArguments.dartDefineFromFileArg.description,
      )
      ..addOption(
        'target',
        abbr: 't',
        help: 'The main entrypoint file of the application.',
      )
      ..addOption(
        'flavor',
        help: 'The product flavor to use when building the app.',
      )
      ..addOption(
        CommonArguments.buildNameArg.name,
        help: CommonArguments.buildNameArg.description,
        defaultsTo: CommonArguments.buildNameArg.defaultValue,
      )
      ..addOption(
        CommonArguments.buildNumberArg.name,
        help: CommonArguments.buildNumberArg.description,
        defaultsTo: CommonArguments.buildNumberArg.defaultValue,
      )
      ..addFlag(
        'codesign',
        help: 'Codesign the app bundle or XCFrameworks (iOS only).',
        defaultsTo: true,
      )
      ..addFlag(
        'dry-run',
        abbr: 'n',
        negatable: false,
        help: 'Validate but do not upload the release.',
      )
      ..addOption(
        CommonArguments.exportOptionsPlistArg.name,
        help: CommonArguments.exportOptionsPlistArg.description,
      )
      ..addOption(
        CommonArguments.exportMethodArg.name,
        allowed: ExportMethod.values.map((e) => e.argName),
        help: CommonArguments.exportMethodArg.description,
        allowedHelp: {
          for (final method in ExportMethod.values)
            method.argName: method.description,
        },
      )
      ..addOption(
        'flutter-version',
        help: '''
The Flutter version to use when building the app (e.g: 3.16.3), or a
major.minor prefix (e.g. 3.38) for the newest one Shorebird serves.
Defaults to flutter_version in the nearest shorebird.yaml, then the
Flutter this Shorebird uses.
This option also accepts Flutter commit hashes (e.g. 611a4066f1).
Also accepts the following special values:
  * "latest" builds using the Flutter this Shorebird uses, ignoring any pin.
  * "system" uses the version reported by the `flutter` on your PATH.
  * "fvm" uses the version fvm resolves for this project.''',
      )
      ..addOption(
        'artifact',
        help:
            '''The type of artifact to generate. Only relevant for Android releases.''',
        allowed: ['aab', 'apk'],
        defaultsTo: 'aab',
        allowedHelp: {
          'aab': 'Android App Bundle',
          'apk': 'Android Package Kit',
        },
      )
      ..addMultiOption(
        'platforms',
        abbr: 'p',
        help: 'The platform(s) to build this release for.',
        allowed: ReleaseType.values.map((e) => e.cliName).toList(),
      )
      ..addFlag(
        'split-per-abi',
        help:
            'Whether to split the APKs per ABIs (Android only). '
            'To learn more, see: https://developer.android.com/studio/build/configure-apk-splits#configure-abi-split',
        hide: true,
        negatable: false,
      )
      ..addFlag(
        CommonArguments.confirmArg.name,
        help: CommonArguments.confirmArg.description,
        negatable: false,
        hide: true,
      )
      ..addFlag(
        CommonArguments.noConfirmArg.name,
        help: CommonArguments.noConfirmArg.description,
        negatable: false,
        hide: true,
      )
      ..addOption(
        'release-version',
        help:
            '''
The version of this module build (e.g. "$releaseVersionExample"), a new one
for each build you release. Required for aar and ios-framework only.
Flutter $minimumModuleReleaseVersionFlutterVersion and later build it into the module, so its patches
reach every app that embeds it, whatever that app's version. With an earlier
Flutter, it must equal the version of the app that embeds the module.''',
      )
      ..addMultiOption(
        'target-platform',
        help: 'The target platform(s) for which the app is compiled.',
        defaultsTo: Arch.values.map((arch) => arch.targetPlatformCliArg),
        allowed: Arch.values.map((arch) => arch.targetPlatformCliArg),
      )
      ..addOption(
        CommonArguments.publicKeyArg.name,
        help: CommonArguments.publicKeyArg.description,
      )
      ..addOption(
        CommonArguments.publicKeyCmd.name,
        help: CommonArguments.publicKeyCmd.description,
      )
      ..addFlag(
        CommonArguments.patchSigningArg.name,
        defaultsTo: true,
        help: CommonArguments.patchSigningArg.description,
      )
      ..addOption(
        CommonArguments.splitDebugInfoArg.name,
        help: CommonArguments.splitDebugInfoArg.description,
      )
      ..addFlag(
        CommonArguments.obfuscateArg.name,
        help: CommonArguments.obfuscateArg.description,
        negatable: false,
      )
      ..addOption(
        CommonArguments.ddMaxBytesArg.name,
        defaultsTo: '10000',
        hide: true,
        help: CommonArguments.ddMaxBytesArg.description,
      )
      ..addFlutterBuildOptions();
  }

  late final ResolveReleaser _resolveReleaser;

  @override
  String get description =>
      'Creates a shorebird release for the provided target platforms.';

  @override
  String get name => 'release';

  @override
  String get usageFooter => flutterBuildOptionsUsage('release');

  @override
  Future<int> run() async {
    final releaseTypes = releaseTypesOrUsageError(
      siblingCommand: 'releases',
      versionHint: _versionHint,
    );

    // One Release can carry several platforms, so releases are collected by
    // id: each platform's pass re-fetches the release, and the last fetch is
    // the one whose platform statuses are complete.
    final releases = <int, Release>{};
    for (final releaseType in releaseTypes) {
      final releaser = _resolveReleaser(releaseType);
      final Release release;
      try {
        release = await _recordReleaseRun(releaser);
      } finally {
        // Whatever ended this platform's release (a failed build, a refusal,
        // a failed publish or upload, an exception), the temporary symbols
        // directory goes with it.
        releaser.disposeTemporarySymbols();
      }
      releases[release.id] = release;
    }

    if (isJsonMode) {
      emitJsonSuccess({
        'app_id': appId,
        'platforms': [
          for (final type in releaseTypes) type.releasePlatform.name,
        ],
        'releases': [for (final release in releases.values) release.toJson()],
      });
    }

    return ExitCode.success.code;
  }

  /// The build history record of the platform being released, if [run] is
  /// releasing.
  BuildRun? _buildRun;

  /// [shorebirdEnv] with the Flutter the release is built with, once it is
  /// known.
  ShorebirdEnv? _releaseShorebirdEnv;

  /// Creates the release for [releaser] with [createRelease], recording the
  /// run in the app's build history.
  Future<Release> _recordReleaseRun(Releaser releaser) {
    _releaseShorebirdEnv = null;
    final run = _buildRun = buildHistory.start(
      command: BuildRunCommand.release,
      platform: releaser.releaseType.releasePlatform,
      dryRun: results['dry-run'] == true,
    );
    return buildHistory.record(
      run,
      () => createRelease(releaser),
      // Described with the release's Flutter, as the published release is.
      metadata: () => runScoped(
        () async => (await _releaseMetadata(releaser)).toJson(),
        values: {
          if (_releaseShorebirdEnv case final env?)
            shorebirdEnvRef.overrideWith(() => env),
        },
      ),
    );
  }

  /// Returns a [Releaser] for the given [ReleaseType].
  @visibleForTesting
  Releaser getReleaser(ReleaseType releaseType) {
    switch (releaseType) {
      case ReleaseType.aar:
        return AarReleaser(argResults: results, flavor: flavor, target: target);
      case ReleaseType.android:
        return AndroidReleaser(
          argResults: results,
          flavor: flavor,
          target: target,
        );
      case ReleaseType.ios:
        return IosReleaser(argResults: results, flavor: flavor, target: target);
      case ReleaseType.iosFramework:
        return IosFrameworkReleaser(
          argResults: results,
          flavor: flavor,
          target: target,
        );
      case ReleaseType.linux:
        return LinuxReleaser(
          argResults: results,
          flavor: flavor,
          target: target,
        );
      case ReleaseType.macos:
        return MacosReleaser(
          argResults: results,
          flavor: flavor,
          target: target,
        );
      case ReleaseType.windows:
        return WindowsReleaser(
          argResults: results,
          flavor: flavor,
          target: target,
        );
    }
  }

  /// The shorebird app ID for the current project.
  String get appId => shorebirdEnv.getShorebirdYaml()!.getAppId(flavor: flavor);

  /// The build flavor, if provided.
  String? get flavor => results.findOption('flavor', argParser: argParser);

  /// `--release-version` is only valid for aar and ios-framework releases;
  /// other platforms take their version from `--build-name` and
  /// `--build-number` (or the pubspec).
  String? _versionHint(String version) {
    final platform = results.rest.first;
    if (platform == ReleaseType.aar.cliName ||
        platform == ReleaseType.iosFramework.cliName) {
      return null;
    }
    final plus = version.indexOf('+');
    if (plus == -1) return 'Did you mean --build-name=$version?';
    return 'Did you mean --build-name=${version.substring(0, plus)} '
        '--build-number=${version.substring(plus + 1)}?';
  }

  /// The target script, if provided.
  late final String? target = resolveTarget();

  /// The Flutter pin this release builds with: `--flutter-version`, else
  /// the nearest shorebird.yaml's `flutter_version`. Null when nothing pins
  /// it and the CLI's own Flutter is used.
  late final FlutterPin? flutterPin = _findFlutterPin();

  FlutterPin? _findFlutterPin() {
    final FlutterPin? pin;
    try {
      pin = findFlutterPin(
        cwd: _flutterPinCwd,
        flag: results['flutter-version'] as String?,
      );
    } on FlutterPinFormatException catch (error) {
      throw CommandError(message: error.message, exitCode: ExitCode.config);
    }
    // The flag keeps its own special values (latest, system, fvm) and the
    // suffixed branch names it has always taken.
    if (pin != null && pin.source != FlutterPinSource.flag) {
      if (pin.formatError case final error?) {
        throw CommandError(
          message: '$error (${pin.sourceDescription})',
          hint: 'Run: shorebird flutter versions list',
          exitCode: ExitCode.config,
        );
      }
    }
    return pin;
  }

  Directory get _flutterPinCwd =>
      shorebirdEnv.getFlutterProjectRoot() ?? Directory.current;

  /// The shorebird.yaml pin that applies without `--flutter-version`, for
  /// hints. Null when there is none or it can't be read.
  FlutterPin? _shorebirdYamlPin() {
    try {
      return findFlutterPin(cwd: _flutterPinCwd);
    } on FlutterPinFormatException {
      return null;
    }
  }

  /// The Flutter version asked for: [flutterPin]'s value, or `latest` (the
  /// CLI's own Flutter) when nothing pins one.
  String get flutterVersionArg => flutterPin?.value ?? 'latest';

  /// How to choose another Flutter, for hints: where the pin came from.
  String get _changeFlutterVersionHint => switch (flutterPin) {
    FlutterPin(source: FlutterPinSource.shorebirdYaml, :final origin) =>
      'Change $flutterVersionKey in $origin',
    _ => 'Change --flutter-version',
  };

  bool _fetchedRemoteRefs = false;

  /// Fetches the Flutter refs at most once per command, so a version pinned
  /// since the last fetch is found.
  Future<void> _fetchRemoteRefsOnce() async {
    if (_fetchedRemoteRefs) return;
    _fetchedRemoteRefs = true;
    await shorebirdFlutter.fetchRemoteRefs();
  }

  String? _resolvedFlutterVersionArg;

  /// [flutterVersionArg] with the "system" and "fvm" aliases resolved to a
  /// concrete Flutter version (e.g. `3.32.4`) by asking that Flutter which
  /// version it is. Any other value is returned unchanged.
  ///
  /// The resolved version is then looked up like any other, so we build with
  /// Shorebird's fork at the matching version, and a version Shorebird doesn't
  /// support fails the same way an explicitly requested one does.
  ///
  /// The lookup is only performed once per command.
  Future<String> resolveFlutterVersionArg() async {
    if (_resolvedFlutterVersionArg case final resolved?) return resolved;

    final String command;
    final Future<String?> Function() getVersion;
    switch (flutterVersionArg) {
      case 'system':
        command = 'flutter --version';
        getVersion = shorebirdFlutter.getSystemVersion;
      case 'fvm':
        // `getFvmVersion` may ask fvm more than one thing, so name the tool
        // rather than a single command line.
        command = 'fvm';
        getVersion = shorebirdFlutter.getFvmVersion;
      default:
        if (flutterPin case final pin? when pin.isPrefix) {
          return _resolvedFlutterVersionArg = await _resolvePrefix(pin);
        }
        // An exact version in shorebird.yaml that is the CLI's own Flutter
        // means the CLI's pinned build, as its prefix does. An explicit
        // --flutter-version keeps resolving through flutter_release.
        if (flutterPin case final pin?
            when pin.source == FlutterPinSource.shorebirdYaml &&
                pin.formatError == null &&
                !pin.isPrefix &&
                RegExp(r'^\d+\.\d+\.\d+$').hasMatch(pin.value)) {
          if (await _ownRevisionCovering(pin, (own) => own == pin.value)
              case final revision?) {
            return _resolvedFlutterVersionArg = revision;
          }
        }
        return _resolvedFlutterVersionArg = flutterVersionArg;
    }

    final String? version;
    try {
      version = await getVersion();
    } on Exception catch (error) {
      throw CommandError(
        message:
            'Unable to determine the Flutter version from `$command`: '
            '$error',
        hint: _passFlutterVersionHint,
        exitCode: ExitCode.software,
      );
    }

    if (version == null) {
      throw CommandError(
        message:
            'Unable to parse a Flutter version from the output of `$command`.',
        hint: _passFlutterVersionHint,
        exitCode: ExitCode.software,
      );
    }

    logger.info('Using Flutter $version, as reported by `$command`.');
    return _resolvedFlutterVersionArg = version;
  }

  /// The self-hosted Flutter this CLI is pinned to lives on a suffixed cell
  /// branch (selfhost/3.50.1-cell-...), not under flutter_release/, so
  /// getVersions never names it and `flutter_release/X.Y.Z` is the plain
  /// branch it was cut from, which has none of this deployment's engine.
  /// Returns the CLI's own revision when its version satisfies [covers], and
  /// says so; null otherwise.
  Future<String?> _ownRevisionCovering(
    FlutterPin pin,
    bool Function(String ownVersion) covers,
  ) async {
    final ownRevision = shorebirdEnv.flutterRevision;
    String? ownVersion;
    try {
      ownVersion = await shorebirdFlutter.getVersionForRevision(
        flutterRevision: ownRevision,
      );
    } on Exception catch (error) {
      logger.detail('Unable to name the version of $ownRevision: $error');
    }
    try {
      // A cell sits on no flutter_release branch, so the lookup above names
      // nothing for it; its selfhost/X.Y.Z-cell-* branch does.
      ownVersion ??= await shorebirdFlutter.getCellVersionForRevision(
        flutterRevision: ownRevision,
      );
    } on Exception catch (error) {
      logger.detail('Unable to find the cell branch of $ownRevision: $error');
    }
    if (ownVersion == null) {
      logger.warn(
        'Unable to name the version of the Flutter this Shorebird is pinned '
        'to ($ownRevision). ${pin.value} (${pin.sourceDescription}) '
        'resolves to the plain flutter_release revision, not that Flutter.',
      );
      return null;
    }
    if (!covers(ownVersion)) return null;
    logger.info(
      'Flutter ${pin.value} (${pin.sourceDescription}) is the Flutter this '
      'Shorebird is pinned to: using revision '
      '${shorebirdFlutter.shortRevisionString(ownRevision)}.',
    );
    return ownRevision;
  }

  /// The newest Flutter Shorebird serves that [pin], a `major.minor`
  /// prefix, covers.
  Future<String> _resolvePrefix(FlutterPin pin) async {
    await _fetchRemoteRefsOnce();
    final List<String> versions;
    try {
      versions = await shorebirdFlutter.getVersions();
    } on Exception catch (error) {
      throw CommandError(
        message: 'Unable to list Flutter versions to resolve $pin: $error',
        hint: 'Run: shorebird flutter versions list',
        exitCode: ExitCode.software,
      );
    }
    // A prefix that covers the CLI's own Flutter means that Flutter.
    if (await _ownRevisionCovering(
          pin,
          (own) => own.startsWith('${pin.value}.'),
        )
        case final revision?) {
      return revision;
    }
    final matching = versions.where((v) => v.startsWith('${pin.value}.'));
    if (matching.isEmpty) {
      throw CommandError(
        message:
            'Shorebird serves no Flutter ${pin.value}.x '
            '(${pin.sourceDescription}).',
        hint:
            '$_changeFlutterVersionHint. The version (or X.Y) of the Flutter '
            'this Shorebird is pinned to picks the pinned build; any other '
            'version needs a revision the server has an engine for. '
            'Run: shorebird flutter versions list',
        exitCode: ExitCode.software,
      );
    }
    // getVersions lists oldest first.
    return matching.last;
  }

  /// The hint for a `--flutter-version` (`system`, `fvm`) whose version
  /// could not be read.
  static const _passFlutterVersionHint =
      'Pass a version with --flutter-version=<version> instead. '
      'Run: shorebird flutter versions list';

  /// The build name specified via `--build-name`.
  String? get buildName =>
      results[CommonArguments.buildNameArg.name] as String?;

  /// The build number specified via `--build-number.
  String? get buildNumber =>
      results[CommonArguments.buildNumberArg.name] as String?;

  /// The workflow to create a new release for a Shorebird app.
  ///
  /// Returns the published [Release]. A dry run does not return: it exits
  /// the process with success once the build has been checked.
  ///
  /// Expectations for methods invoked by this command:
  ///  - They clean up their own [Progress]es when they fail.
  ///  - They report a failure by throwing a [CommandError] (or a
  ///    [ProcessExit] when a callee already reported it), never another
  ///    exception.
  @visibleForTesting
  Future<Release> createRelease(Releaser releaser) async {
    await releaser.assertPreconditions();
    await assertArgsAreValid(releaser);
    await _validateFlavors(releaser);

    // BEFORE anything is built or fetched. A self-hosted workflow must not be
    // able to publish a release whose runtime points at upstream Shorebird:
    // the app would ask api.shorebird.dev for patches to an app that exists
    // only here, be offered nothing, and report no error. Absence of a
    // base_url still means "use Shorebird's service" for an upstream workflow,
    // which this does not touch.
    runtimeEndpoint.assertShippable();

    await cache.updateAll();

    // This command handles logging, we don't need to provide our own
    // progress, error logs, etc.
    final app = await codePushClientWrapper.getApp(appId: appId);
    releaser.crashReportingEnabled = app.crashReportingEnabled;
    _buildRun
      ?..appId = appId
      ..buildFlags = buildHistory.buildFlags(results, target: target);
    _assertSigningAllowedByPolicy(app);
    final targetFlutterRevision = await _installTargetFlutter(releaser);

    // Captured BEFORE entering any scope. Building it inside the override
    // closure resolves `shorebirdEnv` from the scope being defined, so
    // copyWith recurses into itself -- that overflowed the stack.
    final releaseFlutterShorebirdEnv = _releaseShorebirdEnv = shorebirdEnv
        .copyWith(flutterRevisionOverride: targetFlutterRevision);

    // COHERENCE COMES AFTER SELECTION AND HYDRATION, and the order is the whole
    // point. It used to run first, against whatever revision happened to be
    // pinned, and before the target revision's engine artifacts existed -- so a
    // correctly published cell was refused with
    // `COHERENCE_UNDETERMINABLE: .../engine/ios-release/gen_snapshot_arm64 is
    // missing` on a fresh checkout the bootstrap had just created. An absent
    // engine is not an incoherent one; it is an engine nobody had fetched yet.
    //
    // Still BEFORE any artifact is produced, which is what the check is for: a
    // mixed toolchain ships releases that cannot be patched and kernels that
    // abort the mandatory profile step, and both were previously discovered
    // only after publication.
    //
    // Asserted against the TARGET revision, not the ambient one, because
    // --flutter-version may select a different Flutter than the pin.
    await runScoped(
      () async => toolchainCoherence.assertCoherent(
        releasePlatform: releaser.releaseType.releasePlatform,
      ),
      values: {shorebirdEnvRef.overrideWith(() => releaseFlutterShorebirdEnv)},
    );

    await _ensureRequestedVersionIsReleasable(
      releaser: releaser,
      flutterRevision: targetFlutterRevision,
    );

    return await runScoped(
      () => _buildAndPublishRelease(
        releaser: releaser,
        app: app,
        flutterRevision: targetFlutterRevision,
      ),
      values: {shorebirdEnvRef.overrideWith(() => releaseFlutterShorebirdEnv)},
    );
  }

  /// Exits before building if [app]'s enterprise requires patch signing and
  /// the release would be built without it (`--no-patch-signing`): the
  /// server refuses such a release, so building it would only waste the
  /// build.
  void _assertSigningAllowedByPolicy(AppMetadata app) {
    if (app.patchSigningRequired != true || results.patchSigningEnabled) {
      return;
    }
    throw CommandError(
      message:
          '${app.enterpriseName ?? 'Your enterprise'} requires patch '
          "signing, so a release can't be built without it.",
      hint:
          'Release again without '
          '--no-${CommonArguments.patchSigningArg.name}.',
      exitCode: ExitCode.noPerm,
    );
  }

  /// Exits with [ExitCode.config] if [flavor] doesn't match the project's
  /// flavors for [releaser]'s platform.
  Future<void> _validateFlavors(Releaser releaser) async {
    try {
      await shorebirdValidator.validateFlavors(
        flavorArg: flavor,
        releasePlatform: releaser.releaseType.releasePlatform,
      );
    } on ValidationFailedException catch (e) {
      throw PreconditionFailedExit(e);
    }
  }

  /// Resolves the Flutter revision to release with, installs it, and returns
  /// it.
  Future<String> _installTargetFlutter(Releaser releaser) async {
    final targetFlutterRevision = await resolveTargetFlutterRevision();
    try {
      await shorebirdFlutter.installRevision(
        revision: targetFlutterRevision,
        releasePlatform: releaser.releaseType.releasePlatform,
      );
    } on Exception {
      throw ProcessExit(ExitCode.software.code);
    }
    return targetFlutterRevision;
  }

  /// If a user explicitly specified --build-name (and optionally
  /// --build-number), we ensure that the version is releasable to avoid
  /// unnecessarily waiting for a build.
  Future<void> _ensureRequestedVersionIsReleasable({
    required Releaser releaser,
    required String flutterRevision,
  }) async {
    final version = buildName;
    if (version == null) return;
    await ensureVersionIsReleasable(
      version: buildNumber != null ? '$version+$buildNumber' : version,
      flutterRevision: flutterRevision,
      releaser: releaser,
    );
  }

  /// Builds the release with [flutterRevision] and publishes it. Runs with
  /// [shorebirdEnv] scoped to [flutterRevision].
  Future<Release> _buildAndPublishRelease({
    required Releaser releaser,
    required AppMetadata app,
    required String flutterRevision,
  }) async {
    await cache.updateAll();

    // After updateAll, so the cache is populated, and before anything invokes
    // Flutter. A frontend/backend mismatch here builds cleanly and fails on the
    // device instead.
    try {
      dartSdkCompatibility.validate();
    } on DartSdkMismatchException catch (error) {
      throw CommandError(message: '$error', exitCode: ExitCode.config);
    } on WithdrawnEngineException catch (error) {
      throw CommandError(message: '$error', exitCode: ExitCode.config);
    }

    await _assertPatchVerificationChecksSignatures();

    // Set up build tracing for this platform before any flutter build /
    // aot_tools / gen_snapshot call runs. Version-gated inside
    // prepareBuildTrace — a no-op on older Flutter pins. Finalized at
    // the end of finalizeRelease, after upload, so uploaded metadata
    // reflects the whole command.
    await artifactBuilder.prepareBuildTrace(
      platform: releaser.releaseType.releasePlatform.name,
    );

    final releaseArtifact = await _buildReleaseArtifacts(releaser);
    final releaseVersion = await releaser.getReleaseVersion(
      releaseArtifactRoot: releaseArtifact,
    );
    _warnIfVersionNameIsEmpty(releaseVersion);

    // Ensure we can create a release from what we've built.
    await ensureVersionIsReleasable(
      version: releaseVersion,
      flutterRevision: flutterRevision,
      releaser: releaser,
    );

    if (results['dry-run'] == true) {
      _exitDryRun(
        releaser: releaser,
        releaseVersion: releaseVersion,
        flutterRevision: flutterRevision,
      );
    }

    await printReleaseSummary(
      app: app,
      releaseVersion: releaseVersion,
      flutterVersion: flutterRevision,
      releasePlatform: releaser.releaseType.releasePlatform,
      signing: releaser.signing,
    );

    final release = await _publishRelease(
      releaser: releaser,
      app: app,
      releaseVersion: releaseVersion,
    );
    return _refreshReleaseForJson(release);
  }

  /// Exits with [ExitCode.config] if shorebird.yaml asks for
  /// `patch_verification: install_only` on a Flutter build whose updater
  /// never checks patch signatures in that mode (since updater#352).
  /// Runs with [shorebirdEnv] scoped to the release's Flutter revision.
  Future<void> _assertPatchVerificationChecksSignatures() async {
    final patchVerification = shorebirdEnv
        .getShorebirdYaml()
        ?.patchVerification;
    if (patchVerification != PatchVerification.installOnly) return;
    if (!installOnlySkipsSignatureCheck(shorebirdEnv.shorebirdEngineRevision)) {
      return;
    }
    final flutterVersion = await shorebirdFlutter.getVersionAndRevision();
    final failure = ValidationFailedException(
      message:
          '`patch_verification: install_only` in shorebird.yaml does not '
          'check patch signatures with Flutter $flutterVersion.',
      hint:
          'Remove `patch_verification` from shorebird.yaml (or set it to '
          '`strict`), so patches are verified each time the app launches, or '
          'release with a Flutter '
          'version that checks signatures in install_only mode, such as '
          '--flutter-version=3.41.8.',
    );
    logger
      ..err(failure.message)
      ..info(failure.hint);
    throw PreconditionFailedExit(failure);
  }

  /// Warns when [releaseVersion] has a build number but no version name
  /// (e.g. `+4280`), which happens when the app is built with an empty
  /// versionName or CFBundleShortVersionString. Such a release works and can
  /// be patched, but it has no readable version and won't line up with the
  /// same build on other platforms.
  void _warnIfVersionNameIsEmpty(String releaseVersion) {
    if (!releaseVersion.trim().startsWith('+')) return;
    logger.warn(
      'The release version "$releaseVersion" has a build number but no '
      "version name, so it has no readable version and won't match the same "
      'build on other platforms. It still works and can be patched.\n'
      'Check that --build-name, if passed, is not empty (e.g. an unset CI '
      'variable), and that versionName in android/app/build.gradle (or '
      'build.gradle.kts) or CFBundleShortVersionString in Info.plist is not '
      'set from something empty.',
    );
  }

  /// Builds the release artifacts, exiting with [ExitCode.software] if the
  /// build fails.
  Future<FileSystemEntity> _buildReleaseArtifacts(Releaser releaser) async {
    final flutterVersionString = await shorebirdFlutter.getVersionAndRevision();
    logger.info(
      '''Building ${releaser.artifactDisplayName} with Flutter $flutterVersionString''',
    );
    try {
      return await releaser.buildReleaseArtifacts();
    } on ArtifactBuildException catch (e) {
      _buildRun?.failWith(BuildRunFailureReason.buildFailed);
      throw CommandError(
        message: e.message,
        hint: e.fixRecommendation.isNullOrEmpty ? null : e.fixRecommendation,
        exitCode: ExitCode.software,
      );
    } on ProcessExit {
      // A step before the build (such as fetching the patch signing key)
      // already reported why it stopped, and an ApiErrorExit carries the
      // server's error for --json.
      rethrow;
    } on Exception catch (e) {
      _buildRun?.failWith(BuildRunFailureReason.buildFailed);
      throw CommandError(
        message: 'Failed to build release artifacts: $e',
        exitCode: ExitCode.software,
      );
    }
  }

  /// Reports that a dry run found no issues and exits with success.
  Never _exitDryRun({
    required Releaser releaser,
    required String releaseVersion,
    required String flutterRevision,
  }) {
    if (isJsonMode) {
      emitJsonSuccess({
        'dry_run': true,
        'app_id': appId,
        'platform': releaser.releaseType.releasePlatform.name,
        'release_version': releaseVersion,
        'flutter_revision': flutterRevision,
      });
    } else {
      logger
        ..info('No issues detected.')
        ..info('The server may enforce additional checks.');
    }
    throw ProcessExit(ExitCode.success.code);
  }

  /// Creates or reuses the release for [releaseVersion], uploads its
  /// artifacts, marks it active, and tells the user how to patch it.
  Future<Release> _publishRelease({
    required Releaser releaser,
    required AppMetadata app,
    required String releaseVersion,
  }) async {
    final release = await getOrCreateRelease(
      version: releaseVersion,
      releasePlatform: releaser.releaseType.releasePlatform,
    );
    _buildRun?.releaseId = release.id;
    await prepareRelease(release: release, releaser: releaser);
    await blameFailureOn(
      _buildRun,
      BuildRunFailureReason.uploadFailed,
      () async {
        await releaser.uploadReleaseArtifacts(release: release, appId: appId);
        await releaser.uploadSupplementArtifact(
          appId: appId,
          releaseId: release.id,
        );
        if (app.crashReportingEnabled) {
          await releaser.uploadSymbolArtifacts(
            appId: appId,
            releaseId: release.id,
          );
        }
      },
    );
    await finalizeRelease(release: release, releaser: releaser);

    logger
      ..success('''

✅ Published Release ${release.version}!''')
      ..info(releaser.postReleaseInstructions);

    printPatchInstructions(
      releaser: releaser,
      releaseVersion: releaseVersion,
      releaseType: releaser.releaseType,
      flavor: flavor,
      target: target,
    );
    return release;
  }

  /// Returns [release] as it is now, for the JSON envelope.
  ///
  /// The Release in hand predates finalizeRelease, so its status for this
  /// platform still reads draft. A caller reading the envelope should see the
  /// release as it is now, which costs one fetch and is only paid when there
  /// is an envelope to fill.
  ///
  /// Best-effort, because by this point the release is published: a refresh
  /// that fails must not turn a run that succeeded into a failed one.
  /// getRelease would do exactly that -- it exits the process, and does it
  /// with a message about publishing patches, which is not what the user just
  /// ran. Falling back to the release in hand costs the envelope a stale
  /// status, no more.
  Future<Release> _refreshReleaseForJson(Release release) async {
    if (!isJsonMode) return release;
    try {
      final refreshed = await codePushClientWrapper.maybeGetRelease(
        appId: appId,
        releaseVersion: release.version,
      );
      return refreshed ?? release;
    } on Exception {
      return release;
    }
  }

  /// Validates arguments that are common to all release types.
  Future<void> assertArgsAreValid(Releaser releaser) async {
    assertPublicKeyArgsValid();

    final shorebirdYaml = shorebirdEnv.getShorebirdYaml();
    final hasPublicKey =
        results.wasParsed(CommonArguments.publicKeyArg.name) ||
        results.wasParsed(CommonArguments.publicKeyCmd.name);
    // REFUSED, not warned, and refused HERE rather than at patch time.
    //
    // The self-hosted updater has no production install-time signature
    // verification: the only code that verifies an InstallOnly patch lives
    // behind #[cfg(test)]. So a release cut with this mode produces clients
    // that never verify a patch, whatever a later patch command does -- and a
    // refusal at patch time cannot repair a client already in the field.
    //
    // Checked before the unsigned warning so a command that is going to fail
    // for an unsupported verification mode does not also emit signing noise.
    if (shorebirdEnv.hostedEnvironment == null &&
        shorebirdYaml?.patchVerification == PatchVerification.installOnly) {
      logger.err(
        '''
patch_verification: install_only is unsupported by the self-hosted updater
because production install-time signature verification is not implemented.
Use patch_verification: strict.''',
      );
      throw ProcessExit(ExitCode.config.code);
    }

    // A self-hosted control plane has no Shorebird-managed signing key to
    // embed (see Releaser.resolvePatchSigningKey), so without a key of the
    // user's own the release verifies nothing. Refuse it here, before the
    // build, rather than after: --no-patch-signing is the explicit way to
    // ship unsigned.
    if (!hasPublicKey &&
        shorebirdEnv.hostedEnvironment == null &&
        results.patchSigningEnabled) {
      throw selfHostedUnsignedReleaseError();
    }
    if (hasPublicKey && !results.patchSigningEnabled) {
      usageException(
        '--no-${CommonArguments.patchSigningArg.name} builds a release whose '
        'patches are unsigned, so it cannot be combined with '
        '--${CommonArguments.publicKeyArg.name} or '
        '--${CommonArguments.publicKeyCmd.name}.',
      );
    }
    if (shorebirdYaml?.patchVerification != null &&
        !results.patchSigningEnabled) {
      logger.warn(
        'patch_verification is set in shorebird.yaml but '
        '--no-${CommonArguments.patchSigningArg.name} builds a release whose '
        'patches are unsigned.\n'
        'patch_verification configuration will have no effect.',
      );
    }

    // The Flutter version this release will be built with: the CLI's pinned
    // revision unless --flutter-version says otherwise.
    final version = await shorebirdFlutter.resolveFlutterVersion(
      flutterVersionArg == 'latest'
          ? shorebirdEnv.flutterRevision
          : await resolveFlutterVersionArg(),
    );
    final minimumFlutterVersion = releaser.minimumFlutterVersion;
    if (version != null && !version.satisfiesFloor(minimumFlutterVersion)) {
      final cliName = releaser.releaseType.cliName;
      throw CommandError(
        message:
            'At least Flutter $minimumFlutterVersion is required to release '
            'with `$cliName` (see $supportedFlutterVersionsUrl).',
        hint: switch (flutterPin?.source) {
          _ when flutterVersionArg == 'latest' => null,
          FlutterPinSource.flag => switch (_shorebirdYamlPin()) {
            final yamlPin? =>
              'Use --flutter-version=$minimumFlutterVersion or later, or drop '
                  'it to release with Flutter ${yamlPin.value} '
                  '(${yamlPin.sourceDescription}).',
            null =>
              'Drop --flutter-version to release with the latest supported '
                  'Flutter. Run: ${releaser.releaseType.releaseCommand()}',
          },
          _ => '$_changeFlutterVersionHint to $minimumFlutterVersion or later.',
        },
      );
    }

    if (releaser.useObfuscation &&
        patchesLinkAgainstRelease(releaser.releaseType.releasePlatform) &&
        version != null &&
        !version.satisfiesFloor(minimumObfuscationFlutterVersion)) {
      throw CommandError(
        message:
            'Obfuscation on '
            '${releaser.releaseType.releasePlatform.displayName} '
            'requires Flutter $minimumObfuscationFlutterVersion or later '
            '(current: $version).',
        hint:
            'Run: ${releaser.releaseType.releaseCommand()} --obfuscate '
            '--flutter-version=$minimumObfuscationFlutterVersion',
        exitCode: ExitCode.unavailable,
      );
    }

    // Ask the releaser to assert its own args are valid.
    await releaser.assertArgsAreValid();
  }

  /// Determines which Flutter version to use for the release. This will be
  /// either the version specified by the user or the version provided by
  /// [shorebirdEnv]. Will exit with [ExitCode.software] if the version
  /// specified by the user is not found/supported.
  Future<String> resolveTargetFlutterRevision() async {
    final revision = await _resolveTargetFlutterRevision();
    await _reportFlutterSource(revision);
    return revision;
  }

  Future<String> _resolveTargetFlutterRevision() async {
    if (flutterVersionArg == 'latest') return shorebirdEnv.flutterRevision;

    final versionOrHash = await resolveFlutterVersionArg();

    // Fetch the latest remote refs so that release branch pointers
    // (e.g. flutter_release/3.38.5) are up to date.
    await _fetchRemoteRefsOnce();

    final String? revision;
    try {
      revision = await shorebirdFlutter.resolveFlutterRevision(versionOrHash);
    } on Exception catch (error) {
      throw CommandError(
        message:
            'Unable to determine the revision for Flutter $versionOrHash: '
            '$error',
        hint: 'Run: shorebird flutter versions list',
        exitCode: ExitCode.software,
      );
    }

    if (revision == null) {
      throw CommandError(
        message:
            'Flutter $versionOrHash${_pinSuffix()} is not available to '
            'Shorebird. To request it, open an issue at '
            'https://github.com/shorebirdtech/shorebird/issues/new.',
        hint: 'Run: shorebird flutter versions list',
        exitCode: ExitCode.software,
      );
    }

    return revision;
  }

  /// Where a pin that didn't come from the flag came from, for messages
  /// about the version it names: ` (from shorebird.yaml)`.
  String _pinSuffix() => switch (flutterPin) {
    final pin? when pin.source != FlutterPinSource.flag =>
      ' (${pin.sourceDescription})',
    _ => '',
  };

  /// Says which Flutter this release builds with and where that came from.
  Future<void> _reportFlutterSource(String revision) async {
    // These already said where their version came from.
    if (flutterVersionArg == 'system' || flutterVersionArg == 'fvm') return;
    String? version;
    try {
      version = await shorebirdFlutter.getVersionForRevision(
        flutterRevision: revision,
      );
    } on Exception catch (error) {
      logger.detail('Unable to name the version of Flutter $revision: $error');
    }
    final label = version ?? shorebirdFlutter.shortRevisionString(revision);
    final pin = flutterPin;
    final source = switch (pin) {
      null => 'default, no project pin',
      FlutterPin(value: 'latest') => 'default, from --flutter-version=latest',
      _ => pin.sourceDescription,
    };
    logger.info('Using Flutter $label ($source)');
    if (pin == null && version != null) _warnAboutPathFlutter(version);
  }

  /// Warns when the `flutter` on PATH, which the project's own `flutter`
  /// commands run, is a different version than [version], the one this
  /// unpinned release builds with. Silent when that version can't be read.
  void _warnAboutPathFlutter(String version) {
    // The search follows the POSIX shims; Windows has none yet.
    if (platform.isWindows) return;
    final shorebirdBin = p.join(shorebirdEnv.shorebirdRoot.path, 'bin');
    final pathFlutter = findPathFlutter(
      path: platform.environment['PATH'] ?? '',
      shorebirdBin: shorebirdBin,
      cwd: Directory.current.path,
    );
    if (pathFlutter == null || pathFlutter.version == version) return;
    final majorMinor = pathFlutter.majorMinor;
    final pin = majorMinor == null
        ? flutterVersionKey
        : '$flutterVersionKey: $majorMinor';
    // Only Shorebird's own `flutter` follows the pin, so it has to come
    // first on PATH.
    final order = pathFlutter.afterShorebirdBin
        ? ''
        : ' and put $shorebirdBin ahead of '
              '${p.dirname(pathFlutter.executable)} on your PATH';
    logger.warn(
      'flutter on your PATH is ${pathFlutter.version} '
      '(${pathFlutter.executable}); this release builds with $version '
      '(default, no project pin). Pin with $pin in shorebird.yaml$order '
      'to use one Flutter for both.',
    );
  }

  /// Asserts that a release with version [version] can be released using
  /// flutter revision [flutterRevision]. If a release has already been
  /// published with the given [version] for [releaser]'s platform (unless
  /// [Releaser.addsToActiveRelease] allows adding to it), or if a release
  /// already exists with [version] but was compiled with a different Flutter
  /// revision, an error will be thrown.
  Future<void> ensureVersionIsReleasable({
    required String version,
    required String flutterRevision,
    required Releaser releaser,
  }) async {
    final releasePlatform = releaser.releaseType.releasePlatform;
    final existingRelease = await codePushClientWrapper.maybeGetRelease(
      appId: appId,
      releaseVersion: version,
    );

    if (existingRelease != null) {
      if (!existingRelease.isActiveOn(releasePlatform) ||
          !await releaser.addsToActiveRelease(existingRelease)) {
        codePushClientWrapper.ensureReleaseIsNotActive(
          release: existingRelease,
          platform: releasePlatform,
        );
      }

      // All artifacts associated with a given release must be built
      // with the same Flutter revision.
      if (existingRelease.flutterRevision != flutterRevision) {
        final flutterVersion = await shorebirdFlutter.getVersionForRevision(
          flutterRevision: flutterRevision,
        );

        final formattedCurrentReleaseVersion = shorebirdFlutter.formatVersion(
          revision: flutterRevision,
          version: flutterVersion,
        );

        final formattedExistingReleaseVersion = shorebirdFlutter.formatVersion(
          revision: existingRelease.flutterRevision,
          version: existingRelease.flutterVersion,
        );

        _buildRun?.failWith(BuildRunFailureReason.releaseIncompatible);
        throw CommandError(
          message:
              'Release $version was built with Flutter '
              '$formattedExistingReleaseVersion, not '
              '$formattedCurrentReleaseVersion. All platforms of a release '
              'must use the same Flutter.',
          hint:
              'Re-run with '
              '--flutter-version=${existingRelease.flutterRevision}, or bump '
              'the release version to use another Flutter.',
          exitCode: ExitCode.software,
        );
      }
    }
  }

  /// Prints a summary of the release to be created.
  Future<void> printReleaseSummary({
    required AppMetadata app,
    required String releaseVersion,
    required String flutterVersion,
    required ReleasePlatform releasePlatform,
    ArtifactSigningRequest? signing,
  }) async {
    final flutterVersionString = await shorebirdFlutter.getVersionAndRevision();
    // TODO(bryanoltman): include archs in the summary for android
    // (and other platforms?)
    final summary = [
      '''📱 App: ${lightCyan.wrap(app.displayName)} ${lightCyan.wrap('(${app.appId})')}''',
      if (flavor != null) '🍧 Flavor: ${lightCyan.wrap(flavor)}',
      '📦 Release Version: ${lightCyan.wrap(releaseVersion)}',
      '🕹️  Platform: ${lightCyan.wrap(releasePlatform.name)}',
      '🐦 Flutter Version: ${lightCyan.wrap(flutterVersionString)}',
      if (signing?.mode == ReleaseSigningMode.managed)
        '🔏 Patch Signing: ${lightCyan.wrap('Shorebird-managed key')}'
      else if (signing?.mode == ReleaseSigningMode.customer)
        '🔏 Patch Signing: ${lightCyan.wrap('your key')}'
      else if (signing?.mode == ReleaseSigningMode.unsigned)
        '🔏 Patch Signing: ${yellow.wrap('off')}',
    ];

    logger.info('''

${styleBold.wrap(lightGreen.wrap('🚀 Ready to create a new release!'))}

${summary.join('\n')}
''');

    // A requested confirmation must not approve itself: `logger.confirm`
    // throws InteractivePromptRequiredException (exit 64) when nothing can
    // answer, so this refuses rather than publishing unattended.
    if (results[CommonArguments.confirmArg.name] == true &&
        !logger.confirm(
          'Would you like to continue?',
          defaultValue: true,
          hint:
              'Re-run with a TTY, or drop --confirm to proceed without '
              'confirmation.',
        )) {
      // Declining a confirmation the user asked for is not a failure: the
      // fork's CLI exited 0 with an info line, and scripts that run with
      // --confirm rely on that. Only the non-TTY refusal above is an error
      // (exit 64).
      logger.info('Aborting.');
      throw ProcessExit(ExitCode.success.code);
    }
  }

  /// Fetches the release with version [version] from the server or creates a
  /// new release if none exists.
  Future<Release> getOrCreateRelease({
    required String version,
    required ReleasePlatform releasePlatform,
  }) async {
    return await codePushClientWrapper.maybeGetRelease(
          appId: appId,
          releaseVersion: version,
        ) ??
        await codePushClientWrapper.createRelease(
          appId: appId,
          version: version,
          flutterRevision: shorebirdEnv.flutterRevision,
          platform: releasePlatform,
        );
  }

  /// Prepares the release by updating the release status to draft.
  ///
  /// A release already active on this platform (one this run adds another
  /// architecture to, see [Releaser.addsToActiveRelease]) stays active, so
  /// its devices keep getting patches while this run uploads.
  Future<void> prepareRelease({
    required Release release,
    required Releaser releaser,
  }) async {
    if (release.isActiveOn(releaser.releaseType.releasePlatform)) return;
    await codePushClientWrapper.updateReleaseStatus(
      appId: appId,
      releaseId: release.id,
      platform: releaser.releaseType.releasePlatform,
      status: ReleaseStatus.draft,
    );
  }

  /// Finalizes the release by updating the status to active.
  Future<void> finalizeRelease({
    required Release release,
    required Releaser releaser,
  }) async {
    // Write the build-trace summary now, after the release artifact has been
    // uploaded, so aggregate timings reflect the full command. No-op when
    // tracing wasn't set up (older Flutter pin).
    artifactBuilder.writeBuildTraceSummary();

    final updatedMetadata = await _releaseMetadata(releaser);
    _buildRun?.metadata = updatedMetadata.toJson();
    await codePushClientWrapper.updateReleaseStatus(
      appId: appId,
      releaseId: release.id,
      platform: releaser.releaseType.releasePlatform,
      status: ReleaseStatus.active,
      metadata: updatedMetadata.toJson(),
    );
  }

  /// The metadata sent with the release, describing how [releaser] built
  /// it. Must run with [shorebirdEnv] scoped to the release's Flutter.
  Future<UpdateReleaseMetadata> _releaseMetadata(Releaser releaser) {
    final hasPublicKey =
        results.wasParsed(CommonArguments.publicKeyArg.name) ||
        results.wasParsed(CommonArguments.publicKeyCmd.name);
    final baseMetadata = UpdateReleaseMetadata(
      releasePlatform: releaser.releaseType.releasePlatform,
      flutterVersionOverride: flutterVersionArg,
      includesPublicKey: hasPublicKey,
      environment: BuildEnvironmentMetadata(
        flutterRevision: shorebirdEnv.flutterRevision,
        operatingSystem: platform.operatingSystem,
        operatingSystemVersion: platform.operatingSystemVersion,
        shorebirdVersion: packageVersion,
        shorebirdYaml: shorebirdEnv.getShorebirdYaml()!,
        usesShorebirdCodePushPackage: shorebirdEnv.usesShorebirdCodePushPackage,
        // The ENGINE that produced this, so the control plane can say WHICH
        // engine did — flutterRevision cannot, since two cells can share one
        // Flutter revision and differ in capability.
        engineRevision: shorebirdEnv.shorebirdEngineRevision,
      ),
      // Attach the build-trace summary if the build produced one.
      // Null for older Flutter pins without the --shorebird-trace flag
      // or when trace parsing failed; uploader sends null-as-omitted.
      buildTraceSummary: buildTraceSession.summary?.toJson(),
    );
    return releaser.updatedReleaseMetadata(baseMetadata);
  }

  /// Instructions explaining how to patch the release that was just created.
  void printPatchInstructions({
    required Releaser releaser,
    required String releaseVersion,
    required ReleaseType releaseType,
    String? flavor,
    String? target,
  }) {
    final baseCommand = [
      'shorebird patch',
      '--platforms=${releaseType.cliName}',
      if (flavor != null) '--flavor=$flavor',
      if (target != null) '--target=$target',
    ].join(' ');
    logger.info(
      '''To create a patch for this release, run ${lightCyan.wrap('$baseCommand --release-version=$releaseVersion')}''',
    );
  }
}
