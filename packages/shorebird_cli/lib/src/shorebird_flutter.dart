// cspell:words precaching
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/artifact_builder/shorebird_tracer.dart';
import 'package:shorebird_cli/src/cache_pruning.dart';
import 'package:shorebird_cli/src/executables/executables.dart';
import 'package:shorebird_cli/src/extensions/version.dart';
import 'package:shorebird_cli/src/flutter_version_constraints.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/platform.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';
import 'package:shorebird_cli/src/shorebird_process.dart';
import 'package:shorebird_code_push_protocol/shorebird_code_push_protocol.dart';

/// A reference to a [ShorebirdFlutter] instance.
final shorebirdFlutterRef = create(ShorebirdFlutter.new);

/// The [ShorebirdFlutter] instance available in the current zone.
ShorebirdFlutter get shorebirdFlutter => read(shorebirdFlutterRef);

/// {@template shorebird_flutter}
/// Helps manage the Flutter installation used by Shorebird.
/// {@endtemplate}
class ShorebirdFlutter {
  /// {@macro shorebird_flutter}
  const ShorebirdFlutter();

  /// The executable name.
  static const executable = 'flutter';

  /// The fvm executable name, used to ask fvm which Flutter version a project
  /// is pinned to.
  static const fvmExecutable = 'fvm';

  /// The `flutter precache` arguments that hydrate the engine artifacts a
  /// release for [releasePlatform] actually needs.
  ///
  /// TARGET-SPECIFIC, and that is a correctness requirement rather than an
  /// optimisation. Precaching unconditionally with `--android` makes an iOS
  /// release depend on Android engine artifacts it will never use, and a cell
  /// that legitimately owns only the iOS toolchain then cannot be installed at
  /// all: `android-arm64-release/` is an overlay-owned path, so a miss is a
  /// loud 404 rather than a silent fall-through. Measured 2026-09-02 against
  /// cell d4c0dbc2 -- a macos-ios cell -- where it 404'd every fresh install.
  ///
  /// A null [releasePlatform] means "no particular target", which keeps the
  /// historical behaviour for callers that are not installing for a release.
  static List<String> precacheArgsFor(ReleasePlatform? releasePlatform) =>
      switch (releasePlatform) {
        ReleasePlatform.ios => const ['--ios'],
        ReleasePlatform.android => const ['--android'],
        ReleasePlatform.macos => const ['--macos'],
        ReleasePlatform.windows => const ['--windows'],
        ReleasePlatform.linux => const ['--linux'],
        null => ['--android', if (platform.isMacOS) '--ios'],
      };

  /// Arguments to pass to `flutter precache` when no target is specified.
  List<String> get precacheArgs => precacheArgsFor(null);

  String _workingDirectory({String? revision}) {
    revision ??= shorebirdEnv.flutterRevision;
    return p.join(shorebirdEnv.flutterDirectory.parent.path, revision);
  }

  /// Marker written once `flutter precache` has succeeded for an installed
  /// revision.
  static const precacheStampName = '.shorebird_precache';

  /// Local branch name checked out for cached Flutter revisions so
  /// `flutter_tools` resolves feature flags with `stable` defaults instead of
  /// `[user-branch]`.
  static const flutterBranchName = 'stable';

  /// Suffix identifying a directory an install is still writing into.
  static const _stagingSuffix = '.tmp';

  /// How long a staging directory must have existed before another install
  /// treats it as abandoned rather than as a peer's work in progress.
  static const _stagingMaxAge = Duration(days: 1);

  /// Names a directory the sweep can reclaim once it is old enough.
  ///
  /// The creation time is carried in the name rather than read back from the
  /// filesystem. A directory's mtime is not a dependable record: an unrelated
  /// write can bump it, a rename does not touch it at all, and what it means
  /// varies across platforms. This name is written once, by this code, and
  /// never changes afterwards.
  String _reclaimablePath(String path, {String? tag}) {
    final stamp = clock.now().millisecondsSinceEpoch;
    return '${[path, '$pid', ?tag].join('.')}.$stamp$_stagingSuffix';
  }

  /// Reads back the time [_reclaimablePath] wrote into [name], or null if
  /// [name] was not written by it.
  DateTime? _reclaimableSince({required String name, required String prefix}) {
    if (!name.startsWith(prefix) || !name.endsWith(_stagingSuffix)) return null;
    final stamp = name
        .substring(prefix.length, name.length - _stagingSuffix.length)
        .split('.')
        .last;
    final millis = int.tryParse(stamp);
    if (millis == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  /// Clones and checks out [revision], publishing it at [targetDirectory]
  /// only once both have succeeded.
  ///
  /// The work happens in a directory private to this process, so a run that
  /// dies partway leaves that behind rather than a half-written
  /// [targetDirectory]. Nothing infers completeness from the contents of a
  /// checkout, and no existing install is ever deleted to make room.
  Future<void> _cloneAndCheckout({
    required Directory targetDirectory,
    required String revision,
    required String? version,
  }) async {
    final installProgress = logger.progress(
      'Installing Flutter $version (${shortRevisionString(revision)})',
    );

    // Carries this instant, so no earlier run's staging directory can share
    // the name and no directory has to be cleared before the clone.
    final stagingDirectory = Directory(_reclaimablePath(targetDirectory.path));
    try {
      // Traced: the clone is a multi-hundred-megabyte transfer and is
      // one of the two dominant costs of a cold start. It happens in a
      // git subprocess, so nothing else in the trace can see it.
      await shorebirdTracer.setupSpan(
        phase: SetupPhase.flutterInstall,
        body: () async {
          // Clone the Shorebird Flutter repo into the staging directory.
          await git.clone(
            url: shorebirdEnv.flutterGitUrl,
            outputDirectory: stagingDirectory.path,
            // Flutter has paths over Windows' 260-character limit. Setting
            // core.longpaths in the clone's own config lets the checkout
            // write them without a machine-wide (admin) git setting.
            args: [
              '--filter=tree:0',
              '--no-checkout',
              '--config',
              'core.longpaths=true',
            ],
          );

          // Check out on a local `stable` branch so flutter_tools resolves
          // feature flags with stable defaults instead of `[user-branch]`.
          await git.checkout(
            directory: stagingDirectory.path,
            revision: revision,
            branch: flutterBranchName,
          );

          stagingDirectory.renameSync(targetDirectory.path);
        },
      );
      installProgress.complete();
    } catch (error) {
      // Another process publishing the same revision first is not a failure.
      // The winner's checkout is as good, so adopt it. A directory that is
      // demonstrably unusable is not a peer's finished work, so it does not
      // count: the shell bootstrap clones into this path in place, and
      // adopting it mid-clone would precache and stamp a partial checkout.
      final published =
          targetDirectory.existsSync() && !_isUnusableInstall(targetDirectory);
      if (published) {
        installProgress.complete();
        deleteIgnoringErrors(stagingDirectory);
        return;
      }

      final short = shortRevisionString(revision);
      installProgress.fail('Failed to install Flutter $version ($short)');
      logger.err('$error');
      deleteIgnoringErrors(stagingDirectory);
      rethrow;
    }
  }

  /// Removes staging directories left by runs that were killed before they
  /// could publish.
  ///
  /// Publishing by rename means an interrupted install strands its staging
  /// directory instead of poisoning the target, so something has to reclaim
  /// it. A concurrent install's staging directory is indistinguishable from a
  /// stranded one except by age, so only entries older than [_stagingMaxAge]
  /// are removed. A clone finishes in minutes.
  ///
  /// A name this code did not write is left alone, so an unparseable or
  /// unrecognized sibling is never a candidate.
  void _reclaimStrandedStagingDirectories(Directory targetDirectory) {
    _reclaimStaleDirectories(
      parent: targetDirectory.parent,
      prefix: '${p.basename(targetDirectory.path)}.',
    );
  }

  /// Removes every directory in [parent] that [_reclaimablePath] named, under
  /// [prefix], more than [_stagingMaxAge] ago.
  void _reclaimStaleDirectories({
    required Directory parent,
    required String prefix,
  }) {
    final cutoff = clock.now().subtract(_stagingMaxAge);

    final List<FileSystemEntity> siblings;
    try {
      siblings = parent.listSync();
    } on FileSystemException {
      return;
    }

    for (final sibling in siblings.whereType<Directory>()) {
      final since = _reclaimableSince(
        name: p.basename(sibling.path),
        prefix: prefix,
      );
      if (since == null || since.isAfter(cutoff)) continue;
      deleteIgnoringErrors(sibling);
    }
  }

  /// Whether [directory] definitely does not hold a usable install.
  ///
  /// A finished checkout always contains the Flutter launcher, so its absence
  /// is proof the directory is unusable. The converse does not hold, which is
  /// why this only ever condemns a directory and never certifies one: a
  /// checkout interrupted after the launcher was written looks identical to a
  /// finished one from the outside. Installs published by [_cloneAndCheckout]
  /// do not need certifying, since a partial one is never published at all.
  bool _isUnusableInstall(Directory directory) {
    if (!directory.existsSync()) return false;
    final launcher = platform.isWindows ? 'flutter.bat' : 'flutter';
    return !File(p.join(directory.path, 'bin', launcher)).existsSync();
  }

  /// The directory Flutter [revision] is installed in, whether or not it is
  /// there yet.
  Directory installDirectory({required String revision}) =>
      Directory(_workingDirectory(revision: revision));

  /// Whether [revision] has a finished checkout in [installDirectory].
  ///
  /// [_cloneAndCheckout] publishes a checkout only once it is complete, and a
  /// directory without the Flutter launcher is an older, interrupted install.
  /// This does not ask for [precacheStampName]: the pinned revision is
  /// installed by the shell bootstrap, which never runs precache.
  bool isInstalled({required String revision}) {
    final directory = installDirectory(revision: revision);
    return directory.existsSync() && !_isUnusableInstall(directory);
  }

  /// Moves an unusable install out of the way so a fresh one can take its
  /// place, and hands the remains to [_reclaimStrandedStagingDirectories].
  ///
  /// Renamed rather than deleted because a launcher-less directory is also
  /// what the shell bootstrap's in-place `git clone --no-checkout` looks like
  /// while it runs, and there is no lock this side can take to tell the two
  /// apart. A rename never destroys bytes another process is still writing.
  /// The new name stamps this instant, so the sweep's age gate starts from
  /// the rename rather than from whenever the directory was first written.
  void _discardUnusableInstall(Directory directory) {
    try {
      directory.renameSync(_reclaimablePath(directory.path, tag: 'old'));
    } on PathNotFoundException {
      // A peer condemned it first. Its absence is the outcome wanted here.
      return;
    } on FileSystemException catch (error) {
      final exception = CacheCorruptedException(
        'Could not move ${directory.path} aside: $error.',
        remedy: 'Remove ${directory.path} and run this command again.',
      );
      logger.err('$exception');
      throw exception;
    }
  }

  /// Ensures an existing Flutter checkout sits on local branch
  /// [flutterBranchName] at [revision] and clears any stale
  /// `bin/cache/flutter.version.json` left from a detached checkout.
  Future<void> _ensureStableBranch(
    Directory targetDirectory, {
    required String revision,
  }) async {
    String? branch;
    try {
      branch = await git.currentBranch(directory: targetDirectory);
    } on ProcessException {
      // `git symbolic-ref HEAD` exits non-zero when HEAD is detached.
      branch = null;
    }

    if (branch != flutterBranchName) {
      await git.checkout(
        directory: targetDirectory.path,
        revision: revision,
        branch: flutterBranchName,
      );
      _clearStaleVersionFile(targetDirectory, force: true);
    } else {
      _clearStaleVersionFile(targetDirectory, force: false);
    }
  }

  /// Removes `bin/cache/flutter.version.json` when [force] is true or when the
  /// cached file does not record channel [flutterBranchName].
  void _clearStaleVersionFile(
    Directory targetDirectory, {
    required bool force,
  }) {
    final versionFile = File(
      p.join(targetDirectory.path, 'bin', 'cache', 'flutter.version.json'),
    );
    if (!versionFile.existsSync()) return;
    if (!force) {
      try {
        final decoded = jsonDecode(versionFile.readAsStringSync());
        if (decoded is Map<String, dynamic> &&
            decoded['channel'] == flutterBranchName) {
          return;
        }
      } on Object {
        // Unreadable or malformed; remove so Flutter regenerates it.
      }
    }
    try {
      versionFile.deleteSync();
    } on PathNotFoundException {
      // Already removed (e.g. by a concurrent process).
    } on FileSystemException catch (error) {
      logger.detail('Failed to remove ${versionFile.path}: $error');
    }
  }

  /// Install the provided Flutter [revision].
  ///
  /// Installing is two steps, each with its own durable record, so an
  /// interrupted run resumes instead of leaving state that later runs mistake
  /// for a finished install.
  ///
  /// The checkout records itself by existing: [_cloneAndCheckout] publishes
  /// the target directory with a rename, so it is either a finished checkout
  /// or absent. Precaching records itself with [precacheStampName].
  /// Precache is idempotent, so a missing stamp re-runs it rather than
  /// re-cloning.
  ///
  /// Directories left by versions that installed in place predate that
  /// guarantee, so a demonstrably unusable one is discarded and reinstalled
  /// rather than sending the user to `shorebird cache clean`, which would
  /// take every other installed revision with it.
  ///
  /// Precache runs on install as a convenience so the first build is not
  /// unexpectedly slow. A precache failure is treated as a corrupted install:
  /// Flutter's stamp-based cache will otherwise trust a partial extraction and
  /// surface the missing artifact later as an opaque Gradle error (see
  /// shorebirdtech/shorebird#3783).
  ///
  /// Selecting a revision for [releasePlatform] guarantees that platform's
  /// engine artifacts exist BEFORE anything tries to establish engine
  /// identity: a checkout existing is evidence that a checkout exists, not that
  /// the target engine does. So the precache record is per platform, and it
  /// also names the engine it was made for (`bin/internal/engine.version`),
  /// because this fork's tooling rewrites that file to switch experimental
  /// engines under one pinned Flutter revision, and a precache for one engine
  /// proves nothing about another's artifacts.
  Future<void> installRevision({
    required String revision,
    ReleasePlatform? releasePlatform,
  }) async {
    final targetDirectory = Directory(_workingDirectory(revision: revision));
    final precacheStamp = File(
      p.join(
        targetDirectory.path,
        releasePlatform == null
            ? precacheStampName
            : '$precacheStampName.${releasePlatform.name}',
      ),
    );

    // Runs ahead of the already-installed early return below. A run killed
    // mid-clone publishes on its retry, and nothing would ever clone that
    // revision again to reclaim what the killed run left behind.
    _reclaimStrandedStagingDirectories(targetDirectory);

    final isUnusable = _isUnusableInstall(targetDirectory);
    if (!isUnusable &&
        targetDirectory.existsSync() &&
        precacheStamp.existsSync() &&
        _precacheStampMatchesEngine(precacheStamp, targetDirectory)) {
      await _ensureStableBranch(targetDirectory, revision: revision);
      markUsed(targetDirectory);
      return;
    }

    // Read the version before condemning anything. getVersionForRevision runs
    // git in the active revision's checkout, which is this very directory
    // whenever the revision being installed is the active one.
    final version = await getVersionForRevision(flutterRevision: revision);

    if (isUnusable) {
      logger.info(
        '''Flutter ${shortRevisionString(revision)} is incompletely installed. Reinstalling it.''',
      );
      _discardUnusableInstall(targetDirectory);
    }

    final isCheckedOut = targetDirectory.existsSync();

    if (!isCheckedOut) {
      await _cloneAndCheckout(
        targetDirectory: targetDirectory,
        revision: revision,
        version: version,
      );
    } else {
      await _ensureStableBranch(targetDirectory, revision: revision);
    }

    final precacheProgress = logger.progress(
      'Running ${lightCyan.wrap('flutter precache')}',
    );

    final precacheArguments = ['precache', ...precacheArgsFor(releasePlatform)];

    // Flutter's launcher derives FLUTTER_ROOT from its own script path, so
    // `workingDirectory` cannot aim precache at [revision]. The vended binary
    // path is what decides which cache is warmed, and it resolves from the
    // ambient revision, which is the active one rather than [revision]:
    // callers install before entering their own override scope.
    final targetShorebirdEnv = shorebirdEnv.copyWith(
      flutterRevisionOverride: revision,
    );

    // A Flutter fork that traces its artifact downloads writes one span
    // per download here; older ones ignore the variable. The command's
    // trace file doesn't exist yet (ArtifactBuilder.prepareBuildTrace
    // makes it after install), so the spans go through shorebirdTracer.
    // Without a temp directory precache runs untraced: telemetry never
    // fails an install.
    final downloadTraceDir = _createTempDirectoryOrNull(
      'shorebird_precache_trace',
    );
    final downloadTrace = downloadTraceDir == null
        ? null
        : File(p.join(downloadTraceDir.path, 'trace.json'));

    final ShorebirdProcessResult result;
    try {
      // Traced: precache downloads the engine artifacts for every target
      // platform (hundreds of MB) from FLUTTER_STORAGE_BASE_URL. It runs
      // in the flutter subprocess, so this span is its whole time; the
      // download spans it writes to [downloadTrace] break it down.
      result = await shorebirdTracer.setupSpan(
        phase: SetupPhase.flutterPrecache,
        args: {'argv': precacheArguments.join(' ')},
        body: () async {
          try {
            return await runScoped(
              () => process.run(
                executable,
                precacheArguments,
                workingDirectory: targetDirectory.path,
                environment: {
                  TraceEnvironment.downloadTraceFile: ?downloadTrace?.path,
                },
              ),
              values: {shorebirdEnvRef.overrideWith(() => targetShorebirdEnv)},
            );
          } finally {
            // A failed precache's downloads are kept too: they say where
            // it got to.
            if (downloadTraceDir != null) {
              shorebirdTracer.mergeEventsFromFile(downloadTrace!);
              _deleteQuietly(downloadTraceDir);
            }
          }
        },
      );
    } on Exception catch (error) {
      precacheProgress.fail('Failed to precache Flutter $version');
      // The checkout itself is intact and precache re-runs on a missing
      // stamp, so retrying is the whole repair.
      final exception = CacheCorruptedException(
        'Failed to precache Flutter $version: $error.',
        remedy: 'Run this command again to retry the precache.',
      );
      logger.err('$exception');
      throw exception;
    }
    if (result.exitCode != ExitCode.success.code) {
      precacheProgress.fail('Failed to precache Flutter $version');
      final stderr = '${result.stderr}'.trim();
      final exception = CacheCorruptedException(
        'flutter precache exited with code ${result.exitCode}: $stderr.',
        remedy: 'Run this command again to retry the precache.',
      );
      logger.err('$exception');
      throw exception;
    }
    try {
      precacheStamp.writeAsStringSync(_engineVersionOf(targetDirectory));
    } on FileSystemException catch (error) {
      precacheProgress.fail('Failed to precache Flutter $version');
      final exception = CacheCorruptedException(
        'Failed to record the precache for Flutter $version: $error.',
        remedy: 'Make sure ${precacheStamp.path} is writable and retry.',
      );
      logger.err('$exception');
      throw exception;
    }
    precacheProgress.complete();
    markUsed(targetDirectory);
  }

  /// The engine version [flutterDirectory]'s checkout currently names, or the
  /// empty string when it cannot be read.
  String _engineVersionOf(Directory flutterDirectory) {
    final file = File(
      p.join(flutterDirectory.path, 'bin', 'internal', 'engine.version'),
    );
    try {
      return file.existsSync() ? file.readAsStringSync().trim() : '';
    } on FileSystemException {
      return '';
    }
  }

  /// Whether [stamp] was written for the engine [flutterDirectory] names now.
  bool _precacheStampMatchesEngine(File stamp, Directory flutterDirectory) {
    try {
      return stamp.readAsStringSync().trim() ==
          _engineVersionOf(flutterDirectory);
    } on FileSystemException {
      return false;
    }
  }

  /// A new temp directory named after [prefix], or null if one can't be
  /// made (a read-only or full TMPDIR).
  Directory? _createTempDirectoryOrNull(String prefix) {
    try {
      return Directory.systemTemp.createTempSync(prefix);
    } on FileSystemException {
      return null;
    }
  }

  /// Deletes [directory], ignoring a failure: it's a temp directory, and
  /// a leftover one costs nothing.
  void _deleteQuietly(Directory directory) {
    try {
      directory.deleteSync(recursive: true);
      // coverage:ignore-start
    } on FileSystemException {
      // Left for the OS to clear.
    }
    // coverage:ignore-end
  }

  /// The installed revision whose Dart SDK is running this process, or null
  /// if the process is not running from the Flutter cache.
  ///
  /// The launcher runs the CLI on the pinned revision's Dart SDK. During
  /// `shorebird upgrade` that is the revision being upgraded away from, which
  /// is no longer the one `flutter.version` names.
  String? _runningRevision(Directory flutterCache) {
    final executable = platform.resolvedExecutable;
    // The executable's path has its symlinks resolved, and the cache's may
    // not (a symlinked Shorebird root), so compare against both spellings.
    final cachePaths = {
      flutterCache.path,
      if (flutterCache.existsSync()) flutterCache.resolveSymbolicLinksSync(),
    };
    for (final cachePath in cachePaths) {
      if (p.isWithin(cachePath, executable)) {
        return p.split(p.relative(executable, from: cachePath)).first;
      }
    }
    return null;
  }

  /// Removes installed Flutter revisions that have not been used within
  /// [unusedCacheMaxAge], and returns the revisions removed.
  ///
  /// Never removes the pinned revision or the one running this process, and
  /// records both as used, so a revision that stops being pinned gets the
  /// full [unusedCacheMaxAge] from then. Reads the pinned revision from
  /// [shorebirdEnv], so call this outside any `flutterRevisionOverride`
  /// scope; after `shorebird upgrade` it is the new pin.
  ///
  /// Each candidate is moved aside before it is deleted, so a delete that
  /// fails partway (a locked file on Windows) leaves a directory a later
  /// sweep reclaims rather than a half-deleted install at the revision's
  /// path. Another process that starts using a revision between the age
  /// check and the move loses its install and reinstalls on its next run.
  List<String> pruneUnusedRevisions() {
    final flutterCache = shorebirdEnv.flutterDirectory.parent;
    if (!flutterCache.existsSync()) return const [];

    final protected = {
      shorebirdEnv.flutterRevision,
      ?_runningRevision(flutterCache),
    };
    for (final revision in protected) {
      final directory = Directory(p.join(flutterCache.path, revision));
      if (directory.existsSync()) markUsed(directory);
    }

    final removed = <String>[];
    for (final entity in flutterCache.listSync().whereType<Directory>()) {
      final revision = p.basename(entity.path);
      if (protected.contains(revision)) continue;
      if (!isUnusedRevisionDirectory(entity)) continue;

      final Directory condemned;
      try {
        condemned = entity.renameSync(
          _reclaimablePath(entity.path, tag: 'unused'),
        );
      } on FileSystemException catch (error) {
        logger.detail('Failed to move aside ${entity.path}: $error');
        continue;
      }
      logger.detail(
        'Removing Flutter ${shortRevisionString(revision)}, unused for '
        '${unusedCacheMaxAge.inDays} days.',
      );
      deleteIgnoringErrors(condemned);
      removed.add(revision);
    }

    // Whatever a failed delete above, or an earlier run, left behind.
    _reclaimStaleDirectories(parent: flutterCache, prefix: '');

    return removed;
  }

  /// Returns the current system Flutter version.
  /// Throws a [ProcessException] if the version check fails.
  /// Returns `null` if the version check succeeds but the version cannot be
  /// parsed.
  Future<String?> getSystemVersion() async {
    const args = ['--version'];
    final result = await process.run(executable, args, useVendedFlutter: false);

    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        args,
        '${result.stderr}',
        result.exitCode,
      );
    }

    return _parseVersion(result.stdout.toString());
  }

  /// Returns the Flutter version that fvm resolves for the current project.
  ///
  /// Asks fvm's JSON API (`fvm api project`) for the project's pinned version
  /// first: that reads the project's `.fvmrc` without touching the Flutter
  /// install, so it answers immediately and can't trigger a download.
  ///
  /// A project can pin a channel (e.g. `stable`) or a fork ref instead of a
  /// version number, and only the Flutter that resolves to knows which version
  /// it is, so in that case we fall back to `fvm flutter --version`. That can
  /// install Flutter first, which is slow and prints nothing while it runs, so
  /// we say what we're waiting on.
  ///
  /// Throws a [ProcessException] if the version check fails.
  /// Returns `null` if the version check succeeds but the version cannot be
  /// parsed.
  Future<String?> getFvmVersion() async {
    final projectRoot = shorebirdEnv.getShorebirdProjectRoot()?.path;

    final pinnedVersion = await _getFvmPinnedVersion(projectRoot);
    if (pinnedVersion != null && _releaseVersionRegex.hasMatch(pinnedVersion)) {
      return pinnedVersion;
    }

    final progress = logger.progress(
      pinnedVersion == null
          ? 'Asking fvm which Flutter version this project uses'
          : '''Asking fvm which Flutter version "$pinnedVersion" resolves to (fvm may need to install it first)''',
    );

    const args = [executable, '--version'];
    try {
      final result = await process.run(
        fvmExecutable,
        args,
        // fvm manages its own Flutter installs, so vending Shorebird's Flutter
        // here would report Shorebird's version rather than the project's.
        useVendedFlutter: false,
        workingDirectory: projectRoot,
      );

      if (result.exitCode != 0) {
        throw ProcessException(
          fvmExecutable,
          args,
          '${result.stderr}',
          result.exitCode,
        );
      }

      final version = _parseVersion(result.stdout.toString());
      progress.complete();
      return version;
    } on Exception {
      progress.fail();
      rethrow;
    }
  }

  /// Returns the raw Flutter version the project's `.fvmrc` pins, as reported
  /// by `fvm api project`.
  ///
  /// This is whatever the user wrote, so it may be a version number
  /// (`3.32.4`), a channel (`stable`), or a fork ref (`my-fork/3.32.4`).
  ///
  /// Returns `null` if fvm can't answer — older fvm versions have no `api`
  /// command, and the project may not be set up for fvm at all — so that
  /// callers can fall back to asking Flutter itself.
  Future<String?> _getFvmPinnedVersion(String? projectRoot) async {
    final result = await process.run(
      fvmExecutable,
      [
        'api',
        'project',
        if (projectRoot != null) ...['--path', projectRoot],
      ],
      useVendedFlutter: false,
      workingDirectory: projectRoot,
    );
    if (result.exitCode != 0) return null;

    final Object? decoded;
    try {
      decoded = jsonDecode(result.stdout.toString());
    } on FormatException {
      return null;
    }

    if (decoded is! Map<String, dynamic>) return null;
    final project = decoded['project'];
    if (project is! Map<String, dynamic>) return null;

    // `pinnedVersion` is fvm's parse of `config.flutter`; fall back to the raw
    // value in case a future fvm changes the shape of `pinnedVersion`.
    final pinnedVersion = project['pinnedVersion'];
    if (pinnedVersion is Map<String, dynamic> &&
        pinnedVersion['name'] is String) {
      return pinnedVersion['name'] as String;
    }
    final config = project['config'];
    if (config is Map<String, dynamic> && config['flutter'] is String) {
      return config['flutter'] as String;
    }
    return null;
  }

  /// Matches a concrete Flutter release version (e.g. `3.32.4`), as opposed to
  /// the channels and fork refs fvm also accepts as a pin.
  static final _releaseVersionRegex = RegExp(r'^\d+\.\d+\.\d+$');

  /// Parses the version number out of `flutter --version` output, which looks
  /// like:
  ///
  /// ```text
  /// Flutter 3.32.4 • channel stable • https://github.com/flutter/flutter.git
  /// Framework • revision 6fba2447e9 • 2025-06-12 19:03:56 -0700
  /// Engine • revision 8cd19e509d • 2025-06-12 16:30:12 -0700
  /// Tools • Dart 3.8.1 • DevTools 2.45.1
  /// ```
  ///
  /// Returns `null` if no version is found.
  static String? _parseVersion(String output) {
    final flutterVersionRegex = RegExp(r'Flutter (\d+.\d+.\d+)');
    return flutterVersionRegex.firstMatch(output)?.group(1);
  }

  /// Executes `flutter config --list` and returns the output as a map.
  Map<String, dynamic> getConfig() {
    final args = ['config', '--list'];
    final result = process.runSync(executable, args);
    // Gracefully handle errors (e.g. older Flutter versions that don't support
    // `flutter config --list`).
    if (result.exitCode != ExitCode.success.code) return <String, dynamic>{};
    final output = '${result.stdout}';
    final config = <String, dynamic>{};
    final lines = LineSplitter.split(output).toList();
    for (final line in lines.skip(1)) {
      final index = line.indexOf(':');
      if (index == -1) continue;
      final key = line.substring(0, index).trim();
      final value = line.substring(index + 1).trim();
      config[key] = value;
    }
    return config;
  }

  /// Converts a full git revision to a short revision string.
  String shortRevisionString(String revision) => revision.substring(0, 10);

  /// Given a revision and a version, formats them into a single string.
  ///
  /// e.g. 3.16.3 and b9b2390296b9b2390296 -> 3.16.3 (b9b2390296)
  String formatVersion({required String revision, required String? version}) {
    return '${version ?? 'unknown'} (${shortRevisionString(revision)})';
  }

  /// Returns the current Shorebird Flutter version and revision.
  /// Returns unknown if the version check fails.
  Future<String> getVersionAndRevision() async {
    late final String? version;

    try {
      version = await getVersionString();
    } on Exception {
      version = 'unknown';
    }

    return formatVersion(
      version: version,
      revision: shorebirdEnv.flutterRevision,
    );
  }

  /// Returns the current Shorebird Flutter version.
  /// Throws a [ProcessException] if the version check fails.
  /// Returns `null` if the version check succeeds but the version cannot be
  /// parsed.
  Future<String?> getVersionString() async {
    final flutterRevision = shorebirdEnv.flutterRevision;
    return getVersionForRevision(flutterRevision: flutterRevision);
  }

  /// The current Shorebird Flutter version as a [Version]. Returns null if the
  /// version cannot be parsed.
  Future<Version?> getVersion() async {
    final versionString = await getVersionString();
    if (versionString == null) {
      return null;
    }

    final Version version;
    try {
      version = Version.parse(versionString);
    } on FormatException {
      return null;
    }

    return version;
  }

  /// Returns the human readable version for a given git revision
  /// e.g. b9b2390296b9b2390296 -> 3.16.3
  Future<String?> getVersionForRevision({
    required String flutterRevision,
  }) async {
    final result = await git.forEachRef(
      contains: flutterRevision,
      format: '%(refname:short)',
      pattern: 'refs/remotes/origin/flutter_release/*',
      directory: _workingDirectory(),
    );

    return LineSplitter.split(result)
        .map((e) => e.replaceFirst('origin/flutter_release/', ''))
        .toList()
        .firstOrNull;
  }

  /// The version of a self-hosted cell [flutterRevision], from the
  /// `selfhost/X.Y.Z-cell-*` branch that contains it, e.g. 3.50.1.
  ///
  /// A cell is a flutter_release commit plus one more, so no
  /// `flutter_release/*` branch contains it and [getVersionForRevision]
  /// names nothing for it. Null when no such branch contains it.
  Future<String?> getCellVersionForRevision({
    required String flutterRevision,
  }) async {
    final result = await git.forEachRef(
      contains: flutterRevision,
      format: '%(refname:short)',
      pattern: 'refs/remotes/origin/selfhost/*',
      directory: _workingDirectory(),
    );
    for (final line in LineSplitter.split(result)) {
      final match = _cellBranchPattern.firstMatch(line);
      if (match != null) return match.group(1);
    }
    return null;
  }

  static final _cellBranchPattern = RegExp(
    r'^origin/selfhost/(\d+\.\d+\.\d+)-cell-',
  );

  /// Pattern for a valid git hash (4-40 hex characters).
  /// Git allows short hashes as long as they're unambiguous.
  static final _gitHashPattern = RegExp(r'^[0-9a-fA-F]{4,40}$');

  /// Translates [versionOrHash] into a Flutter revision. If this is a semver
  /// version, it will look up the git revision for that version. If not, it
  /// will check if it's a valid git hash that exists in the local Flutter repo.
  ///
  /// Returns the full hash if valid, or null if it's neither a valid semver
  /// version nor a valid git hash that exists locally.
  Future<String?> resolveFlutterRevision(String versionOrHash) async {
    final parsedVersion = tryParseVersion(versionOrHash);
    if (parsedVersion != null) {
      return getRevisionForVersion(versionOrHash);
    }

    // If we were unable to parse the version, check if it's a valid git hash.
    if (!_gitHashPattern.hasMatch(versionOrHash)) {
      return null;
    }

    // Verify the hash exists locally by resolving it to its full hash.
    try {
      final fullHash = await git.revParse(
        revision: versionOrHash,
        directory: _workingDirectory(),
      );
      return fullHash;
    } on ProcessException {
      return null;
    }
  }

  /// Translates [versionOrHash] into a Flutter [Version]. If [versionOrHash]
  /// is semver version string, it will simply parse that into a [Version]. If
  /// not, it will assume that the input is a git commit hash and attempt to
  /// map it to a Flutter version.
  Future<Version?> resolveFlutterVersion(String versionOrHash) async {
    final parsedVersion = tryParseVersion(versionOrHash);
    if (parsedVersion != null) {
      return parsedVersion;
    }

    try {
      // If we were unable to parse the version, assume it's a revision hash.
      final versionString = await getVersionForRevision(
        flutterRevision: versionOrHash,
      );
      return versionString != null ? tryParseVersion(versionString) : null;
    } on Exception {
      return null;
    }
  }

  /// Whether `gen_snapshot` should be invoked with `--strip` for a build
  /// targeting [platform] on the Flutter pin identified by [flutterRevision].
  ///
  /// On non-Android platforms (iOS, macOS, Linux, Windows, iOS framework,
  /// AAR), AGP is not in the pipeline, so we always pre-strip in gen_snapshot.
  ///
  /// On Android, the answer depends on the Flutter version: from 3.44 onward
  /// AGP performs the strip and emits the matching `.sym` companion;
  /// pre-stripping in gen_snapshot on those versions leaves AGP with nothing
  /// to strip and trips flutter_tools' post-build verification. See
  /// [libappStrippedByAgpConstraint].
  ///
  /// An unresolvable [flutterRevision] (e.g. a development branch) is treated
  /// as satisfying the constraint, since the alternative — pre-stripping —
  /// would fail the post-build check on any 3.44+ pin.
  Future<bool> shouldPreStripLibappInGenSnapshot({
    required ReleasePlatform platform,
    required String flutterRevision,
  }) async {
    if (platform != ReleasePlatform.android) return true;
    final version = await resolveFlutterVersion(flutterRevision);
    return !libappStrippedByAgpConstraint.isSatisfiedBy(
      version: version ?? libappStrippedByAgpConstraint.minVersion,
      revision: flutterRevision,
    );
  }

  /// Fetches the latest remote refs for the Flutter clone so that
  /// release branch pointers (e.g. `flutter_release/3.38.5`) are up to date.
  Future<void> fetchRemoteRefs() async {
    try {
      await git.fetch(directory: _workingDirectory());
    } on Exception {
      logger.warn(
        'Failed to fetch latest Flutter versions. '
        'Resolving with potentially stale data.',
      );
    }
  }

  /// Returns the git revision for the provided [version].
  /// e.g. 3.16.3 -> b9b23902966504a9778f4c07e3a3487fa84dcb2a
  Future<String?> getRevisionForVersion(String version) async {
    try {
      final result = await git.revParse(
        revision: 'refs/remotes/origin/flutter_release/$version',
        directory: _workingDirectory(),
      );
      return LineSplitter.split(result).toList().firstOrNull;
    } on ProcessException {
      return null;
    }
  }

  /// Get the list of Flutter versions for the given [revision], oldest
  /// first.
  ///
  /// Only full releases (`X.Y.Z`) are listed. Branches with a suffix, such as
  /// side versions (`3.47.9-sb.1`), release candidates (`3.38.10-rc`) or
  /// upstream pre-releases, stay usable by name with `--flutter-version` but
  /// aren't offered here. Versions are sorted by version number, not by name,
  /// so `3.47.10` comes after `3.47.9`.
  Future<List<String>> getVersions({String? revision}) async {
    final result = await git.forEachRef(
      format: '%(refname:short)',
      pattern: 'refs/remotes/origin/flutter_release/*',
      directory: _workingDirectory(revision: revision),
    );
    final versions = <Version>[];
    for (final line in LineSplitter.split(result)) {
      final name = line.replaceFirst('origin/flutter_release/', '');
      if (!_fullReleasePattern.hasMatch(name)) continue;
      versions.add(Version.parse(name));
    }
    versions.sort();
    return versions.map((v) => v.toString()).toList();
  }

  static final _fullReleasePattern = RegExp(r'^\d+\.\d+\.\d+$');
}
