import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:platform/platform.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:scoped_deps/scoped_deps.dart';
import 'package:shorebird_cli/src/artifact_builder/artifact_builder.dart';
import 'package:shorebird_cli/src/artifact_manager.dart';
import 'package:shorebird_cli/src/code_push_client_wrapper.dart';
import 'package:shorebird_cli/src/code_signer.dart';
import 'package:shorebird_cli/src/commands/release/ios_releaser.dart';
import 'package:shorebird_cli/src/common_arguments.dart';
import 'package:shorebird_cli/src/config/config.dart';
import 'package:shorebird_cli/src/doctor.dart';
import 'package:shorebird_cli/src/engine_config.dart';
import 'package:shorebird_cli/src/executables/xcodebuild.dart';
import 'package:shorebird_cli/src/logging/logging.dart';
import 'package:shorebird_cli/src/metadata/metadata.dart';
import 'package:shorebird_cli/src/os/operating_system_interface.dart';
import 'package:shorebird_cli/src/platform/platform.dart';
import 'package:shorebird_cli/src/release_artifact_source.dart';
import 'package:shorebird_cli/src/release_type.dart';
import 'package:shorebird_cli/src/route_b_compiler.dart';
import 'package:shorebird_cli/src/route_b_compiler_cache.dart';
import 'package:shorebird_cli/src/route_b_provenance.dart';
import 'package:shorebird_cli/src/route_b_release_kernels.dart';
import 'package:shorebird_cli/src/shorebird_env.dart';
import 'package:shorebird_cli/src/shorebird_flutter.dart';
import 'package:shorebird_cli/src/shorebird_process.dart';
import 'package:shorebird_cli/src/shorebird_validator.dart';
import 'package:shorebird_cli/src/validators/validators.dart';
import 'package:shorebird_cli/src/version.dart';
import 'package:shorebird_code_push_client/shorebird_code_push_client.dart';
import 'package:test/test.dart';

import '../../helpers.dart';
import '../../matchers.dart';
import '../../mocks.dart';

/// A stand-in path for fallback values mocktail only needs to type-check.
const _nowhere = _NowhereFile();

class _NowhereFile implements File {
  const _NowhereFile();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

RouteBCompiler _cell(Directory dir) => RouteBCompiler(
  runtime: File(p.join(dir.path, 'dartaotruntime')),
  compilerSnapshot: File(p.join(dir.path, 'dart2bytecode.aot')),
  platformDill: File(p.join(dir.path, 'vm_platform.dill')),
  analyzer: File(p.join(dir.path, 'route_b_analyze.aot')),
  frontend: File(p.join(dir.path, 'route_b_gen_kernel.aot')),
  interfaceGenerator: File(
    p.join(dir.path, 'route_b_gen_dynamic_interface.aot'),
  ),
  releaseProbe: File(
    p.join(dir.path, 'route_b_release_probe.aot'),
  ),
  flutterPlatformDill: File(p.join(dir.path, 'flutter_platform_strong.dill')),
  provenance: 'engine revision  : engine-abc',
);

void main() {
  useTempWorkingDirectory();
  group(IosReleaser, () {
    late Apple apple;
    late ArgResults argResults;
    late ArtifactBuilder artifactBuilder;
    late ArtifactManager artifactManager;
    late CodePushClientWrapper codePushClientWrapper;
    late CodeSigner codeSigner;
    late Directory projectRoot;
    late Doctor doctor;
    late EngineConfig engineConfig;
    late FlavorValidator flavorValidator;
    late Progress progress;
    late ShorebirdLogger logger;
    late OperatingSystemInterface operatingSystemInterface;
    late RouteBCompilerResolver routeBCompilerResolver;
    late RouteBReleaseKernelBuilder routeBReleaseKernelBuilder;
    late ShorebirdProcess shorebirdProcess;
    late ShorebirdEnv shorebirdEnv;
    late ShorebirdFlutter shorebirdFlutter;
    late ShorebirdValidator shorebirdValidator;
    late XcodeBuild xcodeBuild;
    late IosReleaser iosReleaser;

    R runWithOverrides<R>(R Function() body) {
      return runScoped(
        body,
        values: {
          appleRef.overrideWith(() => apple),
          artifactBuilderRef.overrideWith(() => artifactBuilder),
          artifactManagerRef.overrideWith(() => artifactManager),
          codePushClientWrapperRef.overrideWith(() => codePushClientWrapper),
          codeSignerRef.overrideWith(() => codeSigner),
          doctorRef.overrideWith(() => doctor),
          engineConfigRef.overrideWith(() => engineConfig),
          loggerRef.overrideWith(() => logger),
          osInterfaceRef.overrideWith(() => operatingSystemInterface),
          processRef.overrideWith(() => shorebirdProcess),
          routeBCompilerResolverRef.overrideWith(() => routeBCompilerResolver),
          routeBReleaseKernelBuilderRef.overrideWith(
            () => routeBReleaseKernelBuilder,
          ),
          shorebirdEnvRef.overrideWith(() => shorebirdEnv),
          shorebirdFlutterRef.overrideWith(() => shorebirdFlutter),
          shorebirdValidatorRef.overrideWith(() => shorebirdValidator),
          xcodeBuildRef.overrideWith(() => xcodeBuild),
        },
      );
    }

    setUpAll(() {
      registerFallbackValue(Directory(''));
      registerFallbackValue(File(''));
      registerFallbackValue(ReleasePlatform.android);
      registerFallbackValue(
        const RouteBCompiler(
          runtime: _nowhere,
          compilerSnapshot: _nowhere,
          platformDill: _nowhere,
          analyzer: _nowhere,
          frontend: _nowhere,
          interfaceGenerator: _nowhere,
          releaseProbe: _nowhere,
          flutterPlatformDill: _nowhere,
          provenance: '',
        ),
      );
    });

    setUp(() {
      apple = MockApple();
      argResults = MockArgResults();
      // Managed signing, the default, is covered in releaser_test.dart.
      when(() => argResults['patch-signing']).thenReturn(false);
      artifactBuilder = MockArtifactBuilder();
      artifactManager = MockArtifactManager();
      codePushClientWrapper = MockCodePushClientWrapper();
      codeSigner = MockCodeSigner();
      when(
        () => codeSigner.canonicalPublicKeyPem(any()),
      ).thenAnswer(
        (invocation) => invocation.positionalArguments.single as String,
      );
      doctor = MockDoctor();
      flavorValidator = MockFlavorValidator();
      projectRoot = Directory.systemTemp.createTempSync();
      operatingSystemInterface = MockOperatingSystemInterface();
      progress = MockProgress();
      logger = MockShorebirdLogger();
      routeBCompilerResolver = MockRouteBCompilerResolver();
      routeBReleaseKernelBuilder = MockRouteBReleaseKernelBuilder();
      shorebirdProcess = MockShorebirdProcess();
      engineConfig = MockEngineConfig();
      shorebirdEnv = MockShorebirdEnv();
      shorebirdFlutter = MockShorebirdFlutter();
      shorebirdValidator = MockShorebirdValidator();
      xcodeBuild = MockXcodeBuild();

      when(() => argResults.rest).thenReturn([]);
      when(() => argResults.wasParsed(any())).thenReturn(false);
      when(() => argResults['flutter-version']).thenReturn('latest');

      // Route B: the releaser asks whether the cached iOS engine carries the
      // interpreter, to decide whether to request patchable call sites. An
      // empty temp dir has no engine, so the default here is "stock engine,
      // no patchable calls" — the behaviour every pre-existing test expects.
      when(
        () => shorebirdEnv.flutterDirectory,
      ).thenReturn(Directory.systemTemp.createTempSync('flutter'));

      when(() => logger.progress(any())).thenReturn(progress);

      iosReleaser = IosReleaser(
        argResults: argResults,
        flavor: null,
        target: null,
      );
    });

    group('releaseType', () {
      test('is ios', () {
        expect(iosReleaser.releaseType, ReleaseType.ios);
      });
    });

    group('minimumFlutterVersion', () {
      test('is 3.24.0', () {
        expect(iosReleaser.minimumFlutterVersion, Version(3, 24, 0));
      });
    });

    group('artifactDisplayName', () {
      test('has expected value', () {
        expect(iosReleaser.artifactDisplayName, 'iOS app');
      });
    });

    group('debugInfoFileNames', () {
      test('names the arm64 file the iOS build writes', () {
        expect(
          iosReleaser.debugInfoFileNames,
          equals({Arch.arm64: 'app.ios-arm64.symbols'}),
        );
      });
    });

    group('supplement', () {
      test('uploads under the platform supplement names', () {
        expect(iosReleaser.supplementPlatformSubdir, equals('ios'));
        expect(iosReleaser.supplementArtifactArch, equals('ios_supplement'));
      });
    });

    group('assertPreconditions', () {
      final flutterVersion = Version(3, 0, 0);

      setUp(() {
        when(() => doctor.iosCommandValidators).thenReturn([flavorValidator]);
        when(
          () => shorebirdFlutter.resolveFlutterVersion(any()),
        ).thenAnswer((_) async => flutterVersion);
        when(flavorValidator.validate).thenAnswer((_) async => []);
      });

      group('when validation fails', () {
        final exception = ValidationFailedException();

        setUp(() {
          when(
            () => shorebirdValidator.validatePreconditions(
              checkUserIsAuthenticated: any(named: 'checkUserIsAuthenticated'),
              checkShorebirdInitialized: any(
                named: 'checkShorebirdInitialized',
              ),
              validators: any(named: 'validators'),
              supportedOperatingSystems: any(
                named: 'supportedOperatingSystems',
              ),
            ),
          ).thenThrow(exception);
        });

        test('exits with code 70', () async {
          await expectLater(
            () => runWithOverrides(iosReleaser.assertPreconditions),
            exitsWithCode(exception.exitCode),
          );
          verify(
            () => shorebirdValidator.validatePreconditions(
              checkUserIsAuthenticated: true,
              checkShorebirdInitialized: true,
              validators: [flavorValidator],
              supportedOperatingSystems: {NativePlatform.macOS},
            ),
          ).called(1);
        });
      });
    });

    group('assertArgsAreValid', () {
      group('when release-version is passed', () {
        setUp(() {
          when(() => argResults.wasParsed('release-version')).thenReturn(true);
        });

        test('exits with an error saying the flag is unsupported', () async {
          await expectLater(
            () => runWithOverrides(iosReleaser.assertArgsAreValid),
            exitsWithError(
              message:
                  '--release-version is only supported for aar and '
                  'ios-framework releases.',
              hint:
                  'Remove --release-version. This release takes its version '
                  'from your pubspec.yaml.',
            ),
          );
        });
      });

      group('when --obfuscate is not passed', () {
        test('returns normally', () async {
          await expectLater(
            runWithOverrides(iosReleaser.assertArgsAreValid),
            completes,
          );
        });
      });

      group('when --export-options-plist is provided', () {
        late Directory tempDir;

        setUp(() {
          tempDir = Directory.systemTemp.createTempSync(
            'export_options_releaser_',
          );
        });

        tearDown(() {
          tempDir.deleteSync(recursive: true);
        });

        File writePlist(String body) {
          return File(p.join(tempDir.path, 'ExportOptions.plist'))
            ..writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
$body
</dict>
</plist>
''');
        }

        test(
          '''logs error and exits with usage when manageAppVersionAndBuildNumber is true''',
          () async {
            final file = writePlist(
              '<key>manageAppVersionAndBuildNumber</key><true/>',
            );
            when(
              () => argResults[CommonArguments.exportOptionsPlistArg.name],
            ).thenReturn(file.path);

            await expectLater(
              () => runWithOverrides(iosReleaser.assertArgsAreValid),
              exitsWithCode(ExitCode.usage),
            );
            verify(
              () => logger.err(
                any(that: contains('manageAppVersionAndBuildNumber')),
              ),
            ).called(1);
          },
        );
      });
    });

    group('buildReleaseArtifacts', () {
      const flutterVersionAndRevision = '3.10.6 (83305b5088)';
      const base64PublicKey = 'base64PublicKey';

      late Directory xcarchiveDirectory;
      late Directory iosAppDirectory;
      // The kernel `flutter build ipa` produced. A real file, because the
      // release's copy of it has to be byte-comparable against it.
      late File buildKernel;

      setUp(() {
        xcarchiveDirectory = Directory.systemTemp.createTempSync();
        iosAppDirectory = Directory.systemTemp.createTempSync();
        buildKernel = File(
          p.join(Directory.systemTemp.createTempSync().path, 'app.dill'),
        )..writeAsStringSync('APP-DILL-FROM-THIS-BUILD');
        when(() => argResults['codesign']).thenReturn(true);
        when(
          () => artifactBuilder.buildIpa(
            codesign: any(named: 'codesign'),
            flavor: any(named: 'flavor'),
            target: any(named: 'target'),
            args: any(named: 'args'),
          ),
        ).thenAnswer((_) async => AppleBuildResult(kernelFile: buildKernel));

        when(
          () => artifactManager.getIosAppDirectory(
            xcarchiveDirectory: any(named: 'xcarchiveDirectory'),
          ),
        ).thenReturn(iosAppDirectory);
        when(
          () => artifactManager.getXcarchiveDirectory(),
        ).thenReturn(xcarchiveDirectory);
        when(
          () => artifactManager.getIpa(),
        ).thenReturn(File(p.join(Directory.systemTemp.path, 'app.ipa')));

        when(
          () => codeSigner.base64PublicKeyFromPem(any()),
        ).thenReturn(base64PublicKey);

        when(
          () => shorebirdEnv.getShorebirdProjectRoot(),
        ).thenReturn(projectRoot);
        when(
          () => shorebirdFlutter.getVersionAndRevision(),
        ).thenAnswer((_) async => flutterVersionAndRevision);
      });

      group('when a patch signing key path is provided', () {
        setUp(() {
          final patchSigningPublicKeyFile = File(
            p.join(
              Directory.systemTemp.createTempSync().path,
              'patch-signing-public-key.pem',
            ),
          )..createSync(recursive: true);
          when(
            () => argResults[CommonArguments.publicKeyArg.name],
          ).thenReturn(patchSigningPublicKeyFile.path);
          when(
            () => argResults.wasParsed(CommonArguments.publicKeyArg.name),
          ).thenReturn(true);

          when(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: any(named: 'args'),
              base64PublicKey: any(named: 'base64PublicKey'),
              ddMaxBytes: any(named: 'ddMaxBytes'),
            ),
          ).thenAnswer(
            (_) async =>
                AppleBuildResult(kernelFile: File('/path/to/app.dill')),
          );
        });

        test(
          'encodes the patch signing public key and forward it to buildIpa',
          () async {
            await runWithOverrides(() => iosReleaser.buildReleaseArtifacts());

            verify(
              () => artifactBuilder.buildIpa(
                codesign: any(named: 'codesign'),
                flavor: any(named: 'flavor'),
                target: any(named: 'target'),
                args: any(named: 'args'),
                base64PublicKey: base64PublicKey,
              ),
            ).called(1);
          },
        );
      });

      group('when not codesigning', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(false);
        });

        test('logs warning about patching', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verify(
            () => logger.info(
              '''Building for device with codesigning disabled. You will have to manually codesign before deploying to device.''',
            ),
          ).called(1);
          verify(
            () => logger.warn(
              '''shorebird preview will not work for releases created with "--no-codesign". However, you can still preview your app by signing the generated .xcarchive in Xcode.''',
            ),
          ).called(1);
          verify(
            () => logger.warn(
              any(
                that: allOf(
                  contains('Manage Version and Build Number'),
                  contains('Patches will then fail to apply'),
                ),
              ),
            ),
          ).called(1);
        });
      });

      group('when --split-debug-info is passed', () {
        void buildWritesSymbols(String fixtureName) {
          when(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: any(named: 'args'),
            ),
          ).thenAnswer((_) async {
            File(
              p.join(fixturesDirectory, 'dsym', fixtureName),
            ).copySync(
              (File(
                p.join(projectRoot.path, 'symbols', 'app.ios-arm64.symbols'),
              )..createSync(recursive: true)).path,
            );
            return AppleBuildResult(kernelFile: File('/path/to/app.dill'));
          });
        }

        setUp(() {
          when(
            () => argResults.rest,
          ).thenReturn(['--split-debug-info', 'symbols']);
        });

        test('warns when the dSYM has no __debug_info', () async {
          buildWritesSymbols('no_debug_info.dwarf');

          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verify(
            () => logger.warn(
              any(
                that: allOf(
                  startsWith(
                    '${p.join('symbols', 'app.ios-arm64.symbols')} has no '
                    'Dart debug info',
                  ),
                  contains('Xcode 27'),
                ),
              ),
            ),
          ).called(1);
        });

        test('does not warn when the dSYM has __debug_info', () async {
          buildWritesSymbols('with_debug_info.dwarf');

          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verifyNever(
            () => logger.warn(any(that: contains('no Dart debug info'))),
          );
        });

        test('checks the --obfuscate default directory', () async {
          when(() => argResults.rest).thenReturn([]);
          when(() => argResults['obfuscate']).thenReturn(true);
          when(() => argResults.wasParsed('obfuscate')).thenReturn(true);
          when(() => shorebirdEnv.flutterRevision).thenReturn('deadbeef');
          when(
            () => shorebirdFlutter.shouldPreStripLibappInGenSnapshot(
              platform: any(named: 'platform'),
              flutterRevision: any(named: 'flutterRevision'),
            ),
          ).thenAnswer((_) async => true);
          when(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: any(named: 'args'),
            ),
          ).thenAnswer((_) async {
            File(
                p.join(
                  projectRoot.path,
                  'build',
                  'shorebird',
                  'obfuscation_map.json',
                ),
              )
              ..createSync(recursive: true)
              ..writeAsStringSync('{}');
            File(
              p.join(fixturesDirectory, 'dsym', 'no_debug_info.dwarf'),
            ).copySync(
              (File(
                p.join(
                  projectRoot.path,
                  'build',
                  'shorebird',
                  'symbols',
                  'app.ios-arm64.symbols',
                ),
              )..createSync(recursive: true)).path,
            );
            return AppleBuildResult(kernelFile: File('/path/to/app.dill'));
          });

          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verify(
            () => logger.warn(
              any(
                that: startsWith(
                  '${p.join('build', 'shorebird', 'symbols')}'
                  '${p.separator}app.ios-arm64.symbols has no Dart debug info',
                ),
              ),
            ),
          ).called(1);
        });

        test('does not warn when the build wrote no symbols file', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verifyNever(
            () => logger.warn(any(that: contains('no Dart debug info'))),
          );
        });
      });

      group('when platform was specified via arg results rest', () {
        setUp(() {
          when(() => argResults.rest).thenReturn(['ios', '--verbose']);
        });

        test('verifies artifacts exist and returns xcarchive path', () async {
          expect(
            await runWithOverrides(iosReleaser.buildReleaseArtifacts),
            equals(xcarchiveDirectory),
          );

          verify(() => artifactManager.getXcarchiveDirectory()).called(1);
          verify(
            () => artifactManager.getIosAppDirectory(
              xcarchiveDirectory: xcarchiveDirectory,
            ),
          ).called(1);
          verify(() => artifactBuilder.buildIpa(args: ['--verbose'])).called(1);
        });
      });

      test('verifies artifacts exist and returns xcarchive path', () async {
        expect(
          await runWithOverrides(iosReleaser.buildReleaseArtifacts),
          equals(xcarchiveDirectory),
        );

        verify(() => artifactManager.getXcarchiveDirectory()).called(1);
        verify(
          () => artifactManager.getIosAppDirectory(
            xcarchiveDirectory: xcarchiveDirectory,
          ),
        ).called(1);
      });

      // Route B: an engine that can run iOS Dart code push must produce a
      // release that can actually BE patched. The failure this guards is
      // silent — a patch installs, validates, resolves its target, attaches,
      // reports success, and the app behaves identically — so both halves are
      // tested: request the flag, then verify the shipped bytes.
      group('when the engine supports iOS Dart code push', () {
        late Directory flutterDirectory;
        late Directory cellDirectory;

        File engineBinary() => File(
          p.join(
            flutterDirectory.path,
            'bin',
            'cache',
            'artifacts',
            'engine',
            'ios-release',
            'Flutter.xcframework',
            'ios-arm64',
            'Flutter.framework',
            'Flutter',
          ),
        );

        /// Write an App binary containing [sites] patchable call sequences.
        /// Writes the `DART_DEFINES` line the way Flutter writes it — base64
        /// `K=V`, comma separated (`build_info.dart:396`) — into the file
        /// Flutter writes it to.
        ///
        /// This is the release's own answer about which defines it compiled
        /// with, and G4.1c reads it rather than reconstructing the values.
        void writeGeneratedXcconfig(Map<String, String> defines) {
          final encoded = defines.entries
              .map((e) => base64.encode(utf8.encode('${e.key}=${e.value}')))
              .join(',');
          File(
              p.join(projectRoot.path, 'ios', 'Flutter', 'Generated.xcconfig'),
            )
            ..createSync(recursive: true)
            ..writeAsStringSync('DART_DEFINES=$encoded\n');
        }

        void writeAppBinary({required int sites}) {
          final words = Uint32List(1024 * 32)
            ..fillRange(0, 1024 * 32, 0xD503201F);
          for (var i = 0; i < sites; i++) {
            words[i * 4] = 0xF840701E; // ldur lr, [r0, #7]
            words[i * 4 + 1] = 0xD63F03C0; // blr lr
          }
          File(
              p.join(
                iosAppDirectory.path,
                'Frameworks',
                'App.framework',
                'App',
              ),
            )
            ..createSync(recursive: true)
            ..writeAsBytesSync(words.buffer.asUint8List());
        }

        setUp(() {
          flutterDirectory = Directory.systemTemp.createTempSync('flutter');
          engineBinary()
            ..createSync(recursive: true)
            ..writeAsStringSync('...InterpretCall...');
          when(
            () => shorebirdEnv.flutterDirectory,
          ).thenReturn(flutterDirectory);
          writeAppBinary(sites: 4000);

          // The retention prepass now runs for EVERY Route B release, before
          // the build it must inform, so its tooling is stubbed for the whole
          // group rather than only where provenance is asserted.
          cellDirectory = Directory.systemTemp.createTempSync('cell');
          when(
            () => shorebirdEnv.shorebirdEngineRevision,
          ).thenReturn('engine-abc');
          when(() => shorebirdEnv.flutterRevision).thenReturn('flutter-def');
          when(
            () => shorebirdEnv.getShorebirdProjectRoot(),
          ).thenReturn(projectRoot);
          when(
            () => shorebirdEnv.buildDirectory,
          ).thenReturn(Directory(p.join(projectRoot.path, 'build')));
          // G4.1c. Every Route B release now asks Flutter for the defines it
          // injects BEFORE the prepass, because the prepass decides retention
          // and must describe the program that ships. The answer comes from the
          // `DART_DEFINES` line Flutter itself writes, so the group stubs the
          // `--config-only` pass that writes it and the file it lands in.
          //
          // Stubbed for the WHOLE group for the same reason `flavor` above is:
          // `_declareRetention` returns early when the answer cannot be read,
          // so without this every retention assertion below would pass
          // vacuously by never reaching the code it names.
          when(
            () => shorebirdEnv.getFlutterProjectRoot(),
          ).thenReturn(projectRoot);
          // Naming the project root above makes `_resolveAppleFlavor` reach
          // `xcodebuild -list` where it previously short-circuited, so the
          // group needs a default: the scheme is spelled like the token, which
          // is the ordinary Xcode case. The one test that exists BECAUSE the
          // two can diverge overrides this with 'Foo'.
          when(
            () => xcodeBuild.flavorScheme(
              projectPath: any(named: 'projectPath'),
              flavor: any(named: 'flavor'),
            ),
          ).thenAnswer(
            (invocation) async =>
                invocation.namedArguments[#flavor] as String? ?? '',
          );
          writeGeneratedXcconfig(const {
            'FLUTTER_VERSION': '3.44.8',
            'FLUTTER_ENGINE_REVISION': '11e5695710',
          });
          when(
            () => shorebirdProcess.run(
              any(),
              any(),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer(
            (_) async => const ShorebirdProcessResult(
              exitCode: 0,
              stdout: '',
              stderr: '',
            ),
          );
          when(
            () => routeBCompilerResolver.resolve(
              engineRevision: any(named: 'engineRevision'),
            ),
          ).thenAnswer((_) async => _cell(cellDirectory));
          // `flavor` is named in these stubs as a PREREQUISITE for the
          // flavored test below, and that is the whole of the claim. Every
          // OTHER test in this group builds an unflavored releaser by
          // construction (`flavor: null`, the `iosReleaser` at the top of the
          // file), so it matched these stubs perfectly well before `flavor`
          // was named here and matches them still: no pre-existing assertion
          // was silently skipping, and removing this line leaves them green.
          // What it unblocks is the new case: a releaser built with a flavor
          // matches neither stub unless they name it, both return null, and
          // `_declareRetention` returns before it reaches the
          // private-enumeration decision at all -- so the flavored path could
          // not be asserted on at all until these stubs admitted it.
          when(
            () => routeBReleaseKernelBuilder.buildPrepass(
              compiler: any(named: 'compiler'),
              projectRoot: any(named: 'projectRoot'),
              entrypoint: any(named: 'entrypoint'),
              buildArgs: any(named: 'buildArgs'),
              outputFile: any(named: 'outputFile'),
              flavor: any(named: 'flavor'),
              injectedDefines: any(named: 'injectedDefines'),
            ),
          ).thenAnswer((invocation) {
            final out = invocation.namedArguments[#outputFile] as File
              ..createSync(recursive: true);
            return out..writeAsStringSync('PREPASS-KERNEL');
          });
          when(
            () => routeBReleaseKernelBuilder.generateDynamicInterface(
              compiler: any(named: 'compiler'),
              prepassKernel: any(named: 'prepassKernel'),
              outputFile: any(named: 'outputFile'),
              sdkMembers: any(named: 'sdkMembers'),
              appPackageName: any(named: 'appPackageName'),
              privateEnumerationKernel: any(
                named: 'privateEnumerationKernel',
              ),
              manifestFile: any(named: 'manifestFile'),
              keepFlutterWidgets: any(named: 'keepFlutterWidgets'),
            ),
          ).thenAnswer((invocation) {
            final out = invocation.namedArguments[#outputFile] as File
              ..createSync(recursive: true);
            return out..writeAsStringSync('callable:\n');
          });
          when(
            () => routeBReleaseKernelBuilder.build(
              compiler: any(named: 'compiler'),
              projectRoot: any(named: 'projectRoot'),
              entrypoint: any(named: 'entrypoint'),
              buildArgs: any(named: 'buildArgs'),
              outputFile: any(named: 'outputFile'),
              flavor: any(named: 'flavor'),
              injectedDefines: any(named: 'injectedDefines'),
            ),
          ).thenAnswer((invocation) {
            final out = invocation.namedArguments[#outputFile] as File
              ..createSync(recursive: true);
            return out..writeAsStringSync('IMPORT-DILL-FROM-THIS-BUILD');
          });
          when(
            () => routeBReleaseKernelBuilder.agreesWith(
              compiler: any(named: 'compiler'),
              importKernel: any(named: 'importKernel'),
              aotKernel: any(named: 'aotKernel'),
              consequence: any(named: 'consequence'),
            ),
          ).thenReturn(true);
        });

        test('requests patchable call sites', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          final captured =
              verify(
                    () => artifactBuilder.buildIpa(
                      codesign: any(named: 'codesign'),
                      flavor: any(named: 'flavor'),
                      target: any(named: 'target'),
                      args: captureAny(named: 'args'),
                      base64PublicKey: any(named: 'base64PublicKey'),
                      ddMaxBytes: any(named: 'ddMaxBytes'),
                    ),
                  ).captured.single
                  as List<String>;

          expect(
            captured,
            contains('--extra-gen-snapshot-options=--patchable_static_calls'),
          );
        });

        test('logs the verified call sites at info level', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verify(
            () => logger.info(
              any(that: contains('verified 4000 patchable call sites')),
            ),
          ).called(1);
        });

        test('asks for a snapshot profile beside the patchable flag', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          // P4.1's evidence. Patchable call sites make a patch possible; the
          // profile records whether a call site actually survived for each
          // member. A release with the flag and no profile is patchable in
          // principle and unverifiable in practice, and the failure that hides
          // is the silent one: the patch attaches, reports success, and changes
          // nothing.
          final captured =
              verify(
                    () => artifactBuilder.buildIpa(
                      codesign: any(named: 'codesign'),
                      flavor: any(named: 'flavor'),
                      target: any(named: 'target'),
                      args: captureAny(named: 'args'),
                      base64PublicKey: any(named: 'base64PublicKey'),
                      ddMaxBytes: any(named: 'ddMaxBytes'),
                    ),
                  ).captured.single
                  as List<String>;

          expect(
            captured,
            contains(
              predicate<String>(
                (a) => a.startsWith(
                  '--extra-gen-snapshot-options='
                  '--write-v8-snapshot-profile-to=',
                ),
                'asks gen_snapshot to write a v8 snapshot profile',
              ),
            ),
          );
        });

        test('does not override an explicit choice', () async {
          when(() => argResults.rest).thenReturn([
            '--extra-gen-snapshot-options=--no-patchable_static_calls',
          ]);

          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          final captured =
              verify(
                    () => artifactBuilder.buildIpa(
                      codesign: any(named: 'codesign'),
                      flavor: any(named: 'flavor'),
                      target: any(named: 'target'),
                      args: captureAny(named: 'args'),
                      base64PublicKey: any(named: 'base64PublicKey'),
                      ddMaxBytes: any(named: 'ddMaxBytes'),
                    ),
                  ).captured.single
                  as List<String>;

          expect(
            captured,
            isNot(
              contains('--extra-gen-snapshot-options=--patchable_static_calls'),
            ),
          );
        });

        group('untabled overrides', () {
          File genSnapshot() => File(
            p.join(
              flutterDirectory.path,
              'bin',
              'cache',
              'artifacts',
              'engine',
              'ios-release',
              'gen_snapshot_arm64',
            ),
          );

          Future<List<String>> buildArgs() async {
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);
            return verify(
                  () => artifactBuilder.buildIpa(
                    codesign: any(named: 'codesign'),
                    flavor: any(named: 'flavor'),
                    target: any(named: 'target'),
                    args: captureAny(named: 'args'),
                    base64PublicKey: any(named: 'base64PublicKey'),
                    ddMaxBytes: any(named: 'ddMaxBytes'),
                  ),
                ).captured.single
                as List<String>;
          }

          test('asks for them when gen_snapshot defines the flag', () async {
            genSnapshot()
              ..createSync(recursive: true)
              ..writeAsStringSync('...route_b_untabled_overrides...');

            expect(
              await buildArgs(),
              contains(
                '--extra-gen-snapshot-options=--route_b_untabled_overrides',
              ),
            );
          });

          test('does not ask an older gen_snapshot for them', () async {
            // An older cell's compiler would stop at an unknown flag; its
            // releases keep refusing build() patches exactly as before.
            genSnapshot()
              ..createSync(recursive: true)
              ..writeAsStringSync('...patchable_static_calls...');

            expect(
              await buildArgs(),
              isNot(
                contains(
                  '--extra-gen-snapshot-options=--route_b_untabled_overrides',
                ),
              ),
            );
          });

          test('respects an explicit choice', () async {
            genSnapshot()
              ..createSync(recursive: true)
              ..writeAsStringSync('...route_b_untabled_overrides...');
            when(() => argResults.rest).thenReturn([
              '--extra-gen-snapshot-options=--no-route_b_untabled_overrides',
            ]);

            final args = await buildArgs();
            expect(
              args,
              isNot(
                contains(
                  '--extra-gen-snapshot-options=--route_b_untabled_overrides',
                ),
              ),
            );
            expect(
              args,
              contains(
                '--extra-gen-snapshot-options=--no-route_b_untabled_overrides',
              ),
            );
          });
        });

        // Compiler-cell selection at patch time must be release-relative.
        // Nothing else can carry the engine hash: `Release` records only the
        // Flutter revision, and fifteen engine hashes share this fork's one
        // pinned Flutter revision. So the release records it here, at the one
        // moment it is known to be true.
        group('retention', () {
          List<String> capturedBuildArgs() =>
              verify(
                    () => artifactBuilder.buildIpa(
                      codesign: any(named: 'codesign'),
                      flavor: any(named: 'flavor'),
                      target: any(named: 'target'),
                      args: captureAny(named: 'args'),
                      base64PublicKey: any(named: 'base64PublicKey'),
                      ddMaxBytes: any(named: 'ddMaxBytes'),
                    ),
                  ).captured.single
                  as List<String>;

          // THE VALUE, not just the key. On iOS Flutter spells
          // FLUTTER_APP_FLAVOR as the SCHEME, not as the token the user typed:
          // xcode_project.dart's parseFlavorFromConfiguration returns
          // schemeName. Route B compiles its own kernels, so passing the token
          // would describe a DIFFERENT Dart program than the one that ships —
          // G4.2 fixed the define's key and left its value divergent.
          //
          // This pins the WIRING. Reverting _appleFlavor to _resolvedFlavor
          // makes the prepass receive 'foo' and this test fails.
          test('compiles the prepass with the SCHEME spelling, not the '
              'typed flavor token', () async {
            when(
              () => shorebirdEnv.getFlutterProjectRoot(),
            ).thenReturn(projectRoot);
            when(
              () => xcodeBuild.flavorScheme(
                projectPath: any(named: 'projectPath'),
                flavor: any(named: 'flavor'),
              ),
            ).thenAnswer((_) async => 'Foo');

            final flavored = IosReleaser(
              argResults: argResults,
              flavor: 'foo',
              target: null,
            );
            await runWithOverrides(flavored.buildReleaseArtifacts);

            final captured = verify(
              () => routeBReleaseKernelBuilder.buildPrepass(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                flavor: captureAny(named: 'flavor'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).captured;
            expect(captured.first, equals('Foo'));
          });

          test('points the ONE real build at the generated '
              'interface', () async {
            // A kernel PREPASS, not a second IPA build. The interface has to be
            // generated from a kernel and the kernel comes from the build, so
            // the circle is broken with a frontend-only compile — and its
            // output must actually reach the build that ships.
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            verify(
              () => routeBReleaseKernelBuilder.buildPrepass(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).called(1);
            // ONE build. `capturedBuildArgs` verifies it exactly once, so a
            // second full build would fail here rather than pass silently.
            expect(
              capturedBuildArgs(),
              contains(
                predicate<String>(
                  (a) => a.startsWith(
                    // Hyphenated exactly like this. Flutter rejects
                    // `--extra-frontend-options` outright.
                    '--extra-front-end-options=--dynamic-interface=',
                  ),
                  'forwards the interface to frontend_server',
                ),
              ),
            );
          });

          test('retains SDK members BY NAME, never a whole library', () async {
            // A whole `dart:core` library item was measured at +310%. Named
            // members cost +0.006-0.009%. The generator can still do the
            // expensive thing via --sdk-libraries; a release must not.
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final members =
                verify(
                      () => routeBReleaseKernelBuilder.generateDynamicInterface(
                        compiler: any(named: 'compiler'),
                        prepassKernel: any(named: 'prepassKernel'),
                        outputFile: any(named: 'outputFile'),
                        sdkMembers: captureAny(named: 'sdkMembers'),
                        appPackageName: any(named: 'appPackageName'),
                        privateEnumerationKernel: any(
                          named: 'privateEnumerationKernel',
                        ),
                        manifestFile: any(named: 'manifestFile'),
                        keepFlutterWidgets: any(named: 'keepFlutterWidgets'),
                      ),
                    ).captured.single
                    as List<String>;

            expect(members, routeBRetainedSdkMembers);
            expect(members, contains('dart:core#DateTime.now'));
            expect(
              members,
              everyElement(predicate<String>((m) => m.contains('#'))),
            );
          });

          test('reports the tax on every release', () async {
            // Retention is release-time and every release pays it, so a
            // widening cannot go unnoticed.
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            verify(
              () => logger.info(
                any(that: contains('named SDK members')),
              ),
            ).called(1);
          });

          test('says the default set was kept, and how to widen it', () async {
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            verify(
              () => logger.info(
                any(
                  that: allOf(
                    contains('default set only'),
                    contains('keep_sdk_collection_methods: true'),
                  ),
                ),
              ),
            ).called(1);
          });

          group('when shorebird.yaml sets keep_sdk_collection_methods', () {
            setUp(() {
              when(() => shorebirdEnv.getShorebirdYaml()).thenReturn(
                const ShorebirdYaml(
                  appId: 'app',
                  keepSdkCollectionMethods: true,
                ),
              );
            });

            test('keeps the heavy set as well and says so', () async {
              await runWithOverrides(iosReleaser.buildReleaseArtifacts);

              final members =
                  verify(
                        () =>
                            routeBReleaseKernelBuilder.generateDynamicInterface(
                              compiler: any(named: 'compiler'),
                              prepassKernel: any(named: 'prepassKernel'),
                              outputFile: any(named: 'outputFile'),
                              sdkMembers: captureAny(named: 'sdkMembers'),
                              appPackageName: any(named: 'appPackageName'),
                              privateEnumerationKernel: any(
                                named: 'privateEnumerationKernel',
                              ),
                              manifestFile: any(named: 'manifestFile'),
                              keepFlutterWidgets: any(
                                named: 'keepFlutterWidgets',
                              ),
                            ),
                      ).captured.single
                      as List<String>;

              expect(members, hasLength(82));
              expect(members, contains('dart:core#Iterable.where'));
              expect(members, containsAll(routeBRetainedSdkMembers));
              verify(
                () => logger.info(
                  any(that: contains('plus the heavy collection methods')),
                ),
              ).called(1);
            });
          });

          test('passes on keep_flutter_widgets and says so', () async {
            when(() => shorebirdEnv.getShorebirdYaml()).thenReturn(
              const ShorebirdYaml(appId: 'app', keepFlutterWidgets: true),
            );
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            verify(
              () => routeBReleaseKernelBuilder.generateDynamicInterface(
                compiler: any(named: 'compiler'),
                prepassKernel: any(named: 'prepassKernel'),
                outputFile: any(named: 'outputFile'),
                sdkMembers: any(named: 'sdkMembers'),
                appPackageName: any(named: 'appPackageName'),
                privateEnumerationKernel: any(
                  named: 'privateEnumerationKernel',
                ),
                manifestFile: any(named: 'manifestFile'),
                keepFlutterWidgets: true,
              ),
            ).called(1);
            verify(
              () => logger.info(
                any(that: contains('every Flutter widget in the app')),
              ),
            ).called(1);
          });

          test('builds anyway when retention cannot be declared', () async {
            // The app is fine and installable; what is lost is the ability to
            // patch it with a body that names a symbol. Refusing to publish
            // would be the wrong trade.
            when(
              () => routeBReleaseKernelBuilder.buildPrepass(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).thenReturn(null);

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            expect(
              capturedBuildArgs(),
              isNot(
                contains(
                  predicate<String>(
                    (a) => a.contains('--dynamic-interface='),
                  ),
                ),
              ),
            );
          });
        });

        group('route_b.json provenance', () {
          late Directory supplementDirectory;

          setUp(() {
            supplementDirectory = Directory.systemTemp.createTempSync(
              'supplement',
            );
            when(
              () => artifactManager.getReleaseSupplementDirectory(
                platformSubdir: any(named: 'platformSubdir'),
                create: any(named: 'create'),
              ),
            ).thenReturn(supplementDirectory);
            when(
              () => shorebirdEnv.shorebirdEngineRevision,
            ).thenReturn('engine-abc');
            when(() => shorebirdEnv.flutterRevision).thenReturn('flutter-def');

            // The frontend writes the import kernel; stubbed to the same
            // contract, since running a real gen_kernel here would test the
            // engine rather than the releaser.
            when(
              () => routeBReleaseKernelBuilder.build(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).thenAnswer((invocation) {
              final out = invocation.namedArguments[#outputFile] as File;
              return out..writeAsStringSync('IMPORT-DILL-FROM-THIS-BUILD');
            });
            when(
              () => routeBReleaseKernelBuilder.agreesWith(
                compiler: any(named: 'compiler'),
                importKernel: any(named: 'importKernel'),
                aotKernel: any(named: 'aotKernel'),
                consequence: any(named: 'consequence'),
              ),
            ).thenReturn(true);
          });

          test('records the engine that built the release', () async {
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            );
            expect(provenance, isNotNull);
            expect(provenance!.engineRevision, 'engine-abc');
            expect(provenance.flutterRevision, 'flutter-def');
            // Evidence, not a gate: the patch side re-counts from the shipped
            // bytes rather than believing this.
            expect(provenance.patchableCallSites, 4000);
          });

          test('captures the kernel THIS build compiled', () async {
            // Not a kernel regenerated from the same source later: coverage
            // diffs the patch against these exact bytes, so a regenerated base
            // would answer "what differs from a kernel I just built" instead of
            // "what differs from what shipped".
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            )!;
            expect(
              provenance.artifacts,
              contains(routeBReleaseKernelFileName),
            );

            final captured = File(
              p.join(supplementDirectory.path, routeBReleaseKernelFileName),
            );
            expect(captured.readAsStringSync(), buildKernel.readAsStringSync());
            expect(
              provenance.artifacts[routeBReleaseKernelFileName],
              sha256.convert(buildKernel.readAsBytesSync()).toString(),
            );
            // And the pair verifies as a unit, which is what the patch side
            // does before trusting either.
            expect(
              () => verifyRouteBReleaseArtifacts(
                supplementDirectory,
                provenance,
              ),
              returnsNormally,
            );
          });

          test('captures the import kernel from the RELEASE engine', () async {
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            // Resolved by engine hash, so both kernels come from one frontend
            // lineage as a matter of structure rather than of who built.
            verify(
              () => routeBCompilerResolver.resolve(
                engineRevision: 'engine-abc',
              ),
            ).called(1);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            )!;
            expect(
              provenance.artifacts.keys,
              containsAll([
                routeBReleaseKernelFileName,
                routeBReleaseImportKernelFileName,
              ]),
            );
            expect(
              () => verifyRouteBReleaseArtifacts(
                supplementDirectory,
                provenance,
              ),
              returnsNormally,
            );
          });

          test("compiles it for the release's own entrypoint", () async {
            when(() => argResults['target']).thenReturn(null);
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            // TWO import kernels are compiled now, not one: an early one before
            // the interface, whose only job is the private-enumeration
            // agreement check, and the supplement copy after the real build.
            // Every one of them must use the release's own entrypoint -- a
            // guess at the entrypoint in either would describe a different
            // program, which is the whole failure this test exists to catch.
            // Asserting over all of them is stronger than the previous
            // `.single`, not weaker.
            final entrypoints = verify(
              () => routeBReleaseKernelBuilder.build(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: captureAny(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).captured.cast<String>();
            expect(entrypoints, isNotEmpty);
            expect(entrypoints, everyElement(p.join('lib', 'main.dart')));
          });

          test('records no import kernel when it cannot be built', () async {
            // e.g. --dart-define-from-file, whose values cannot be carried
            // across faithfully. The release is still fine; it is just not
            // patchable, and the patch side names which kernel is missing.
            when(
              () => routeBReleaseKernelBuilder.build(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).thenReturn(null);

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            )!;
            expect(
              provenance.artifacts,
              isNot(contains(routeBReleaseImportKernelFileName)),
            );
          });

          // THE FALLBACK PATH, and the invariant it protects: a disagreement
          // may REDUCE PATCHABILITY and must never turn into a failed release.
          //
          // Enumerating private members from the import kernel means building
          // it before `flutter build ipa`, which is what makes a divergence
          // dangerous -- without a fallback it would surface as a failed
          // release inside the CFE rather than as a refused patch.
          test(
            'enumerates privates from the import kernel when they agree',
            () {
              return runWithOverrides(iosReleaser.buildReleaseArtifacts).then((
                _,
              ) {
                final kernel =
                    verify(
                          () => routeBReleaseKernelBuilder
                              .generateDynamicInterface(
                                compiler: any(named: 'compiler'),
                                prepassKernel: any(named: 'prepassKernel'),
                                outputFile: any(named: 'outputFile'),
                                sdkMembers: any(named: 'sdkMembers'),
                                appPackageName: any(named: 'appPackageName'),
                                privateEnumerationKernel: captureAny(
                                  named: 'privateEnumerationKernel',
                                ),
                                manifestFile: any(named: 'manifestFile'),
                                keepFlutterWidgets: any(
                                  named: 'keepFlutterWidgets',
                                ),
                              ),
                        ).captured.single
                        as File?;
                expect(kernel, isNotNull);

                final evidence = readRouteBReleaseProvenance(
                  supplementDirectory,
                )!;
                expect(
                  evidence.artifacts,
                  contains(routeBRetentionEvidenceFileName),
                );
              });
            },
          );

          test('threads the defines FLUTTER injected into '
              'EVERY kernel', () async {
            // G4.1c, and the defect it pins is not a flavored edge case.
            // Measured on a clean `flutter create` app with no flavor and no
            // `--dart-define` at all, the shipped release still receives six
            // defines (FLUTTER_VERSION and siblings) that no Route B kernel had
            // — and Route B's OWN coverage analyzer reports `main` as CHANGED
            // between a prepass compiled with them and one compiled without.
            //
            // Asserting over ALL THREE call sites rather than one is what makes
            // this discriminate: the prepass decides retention, the early
            // import kernel is the private-enumeration source, and the
            // supplement copy is what a patch binds against. A kernel missing
            // from this list is a kernel describing a different program.
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            const expected = {
              'FLUTTER_VERSION': '3.44.8',
              'FLUTTER_ENGINE_REVISION': '11e5695710',
            };

            final prepassDefines = verify(
              () => routeBReleaseKernelBuilder.buildPrepass(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                flavor: any(named: 'flavor'),
                injectedDefines: captureAny(named: 'injectedDefines'),
              ),
            ).captured;
            expect(prepassDefines, [expected]);

            final importDefines = verify(
              () => routeBReleaseKernelBuilder.build(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                flavor: any(named: 'flavor'),
                injectedDefines: captureAny(named: 'injectedDefines'),
              ),
            ).captured;
            // Two: the early enumeration source and the supplement copy. Pinned
            // as a count so a fourth call site cannot appear without either
            // carrying the map or failing here.
            expect(importDefines, hasLength(2));
            expect(importDefines, everyElement(expected));
          });

          test(
            "declines retention when Flutter's answer cannot be read",
            () async {
              // THE CONTROL that makes the test above mean something, and the
              // safety property of the whole seam: an unreadable answer must
              // NOT collapse into "no injected defines". Compiling the prepass
              // with an empty set is exactly the bug being closed, done
              // silently — so the release proceeds (it is a good, installable
              // release) and simply declares no retention.
              File(
                p.join(
                  projectRoot.path,
                  'ios',
                  'Flutter',
                  'Generated.xcconfig',
                ),
              ).deleteSync();

              await runWithOverrides(iosReleaser.buildReleaseArtifacts);

              verifyNever(
                () => routeBReleaseKernelBuilder.buildPrepass(
                  compiler: any(named: 'compiler'),
                  projectRoot: any(named: 'projectRoot'),
                  entrypoint: any(named: 'entrypoint'),
                  buildArgs: any(named: 'buildArgs'),
                  outputFile: any(named: 'outputFile'),
                  flavor: any(named: 'flavor'),
                  injectedDefines: any(named: 'injectedDefines'),
                ),
              );
              verify(
                () => logger.warn(
                  any(
                    that: contains(
                      'Could not read the defines Flutter injects into this '
                      'build',
                    ),
                  ),
                ),
              ).called(1);
            },
          );

          test('compiles EVERY import kernel with the flavor', () async {
            // THE DEFECT THIS PINS. 25f8a3b8 threaded the resolved flavor into
            // "all three places that decide what a patch is checked and bound
            // against" -- but cd453304 had already added a fourth, the EARLY
            // import kernel, and it was missed.
            //
            // Why it matters more than an ordinary omission: that kernel is the
            // private-ENUMERATION source. Without the define a flavored release
            // would name its private surface from a kernel compiled against a
            // different Dart program than the one it shipped, and would then
            // check that kernel against a prepass that does carry the define.
            //
            // Asserting over ALL the build calls rather than one is what makes
            // this discriminate: a single-element `contains` would have passed
            // against the broken code, because the OTHER call site was already
            // correct.
            final flavored = IosReleaser(
              argResults: argResults,
              flavor: 'prod',
              target: null,
            );

            await runWithOverrides(flavored.buildReleaseArtifacts);

            final flavors = verify(
              () => routeBReleaseKernelBuilder.build(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                flavor: captureAny(named: 'flavor'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).captured;
            // Two: the early one before the interface, and the supplement copy
            // after the real build. Pinned as a count so a future call site
            // cannot be added without either carrying the flavor or failing
            // here.
            expect(flavors, hasLength(2));
            expect(flavors, everyElement('prod'));

            // And the prepass, which decides retention, agrees with them.
            final prepassFlavors = verify(
              () => routeBReleaseKernelBuilder.buildPrepass(
                compiler: any(named: 'compiler'),
                projectRoot: any(named: 'projectRoot'),
                entrypoint: any(named: 'entrypoint'),
                buildArgs: any(named: 'buildArgs'),
                outputFile: any(named: 'outputFile'),
                flavor: captureAny(named: 'flavor'),
                injectedDefines: any(named: 'injectedDefines'),
              ),
            ).captured;
            expect(prepassFlavors, everyElement('prod'));
          });

          test(
            'falls back to the prepass, and still releases, on disagreement',
            () async {
              // The early check and the late one are the same helper, so
              // stubbing it false exercises both: private enumeration falls
              // back AND the import kernel is dropped. The release must still
              // succeed.
              when(
                () => routeBReleaseKernelBuilder.agreesWith(
                  compiler: any(named: 'compiler'),
                  importKernel: any(named: 'importKernel'),
                  aotKernel: any(named: 'aotKernel'),
                  consequence: any(named: 'consequence'),
                ),
              ).thenReturn(false);

              await runWithOverrides(iosReleaser.buildReleaseArtifacts);

              // Narrower, not failed: the interface was still generated, and
              // with NO private-enumeration kernel.
              final kernel =
                  verify(
                        () =>
                            routeBReleaseKernelBuilder.generateDynamicInterface(
                              compiler: any(named: 'compiler'),
                              prepassKernel: any(named: 'prepassKernel'),
                              outputFile: any(named: 'outputFile'),
                              sdkMembers: any(named: 'sdkMembers'),
                              appPackageName: any(named: 'appPackageName'),
                              privateEnumerationKernel: captureAny(
                                named: 'privateEnumerationKernel',
                              ),
                              manifestFile: any(named: 'manifestFile'),
                              keepFlutterWidgets: any(
                                named: 'keepFlutterWidgets',
                              ),
                            ),
                      ).captured.single
                      as File?;
              expect(kernel, isNull);

              // And the reason is recorded rather than inferred later.
              final evidence = File(
                p.join(
                  supplementDirectory.path,
                  routeBRetentionEvidenceFileName,
                ),
              );
              expect(evidence.existsSync(), isTrue);
              final recorded =
                  jsonDecode(evidence.readAsStringSync())
                      as Map<String, dynamic>;
              expect(recorded['privateEnumerationSource'], 'prepass');
              expect(recorded['importPrepassAgreement'], 'failed');
              expect(recorded['fallbackReason'], isNotNull);
            },
          );

          test('captures the capability manifest the '
              'generator wrote', () async {
            // WHAT THE PATCH SIDE GATES ON. A private reference is accepted
            // against this file and nothing else, so a release that generated
            // one and did not upload it would refuse every private patch while
            // looking correctly configured.
            //
            // In `artifacts` rather than merely on disk: its hash is then
            // provenance-covered like every other release artifact, and a
            // manifest editable between release and patch would be a way to
            // grant capabilities the release never emitted.
            when(
              () => routeBReleaseKernelBuilder.generateDynamicInterface(
                compiler: any(named: 'compiler'),
                prepassKernel: any(named: 'prepassKernel'),
                outputFile: any(named: 'outputFile'),
                sdkMembers: any(named: 'sdkMembers'),
                appPackageName: any(named: 'appPackageName'),
                privateEnumerationKernel: any(
                  named: 'privateEnumerationKernel',
                ),
                manifestFile: any(named: 'manifestFile'),
                keepFlutterWidgets: any(named: 'keepFlutterWidgets'),
              ),
            ).thenAnswer((invocation) {
              (invocation.namedArguments[#manifestFile] as File?)
                ?..createSync(recursive: true)
                ..writeAsStringSync('{"policy":"p2"}');
              final out = invocation.namedArguments[#outputFile] as File
                ..createSync(recursive: true);
              return out..writeAsStringSync('callable:\n');
            });

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            )!;
            expect(
              provenance.artifacts,
              contains(routeBCapabilityManifestFileName),
            );
            expect(
              File(
                p.join(
                  supplementDirectory.path,
                  routeBCapabilityManifestFileName,
                ),
              ).existsSync(),
              isTrue,
            );
          });

          test('records no manifest when the generator wrote none', () async {
            // A generator too old to know `--manifest` succeeds and writes
            // nothing. Recording the name anyway would advertise a capability
            // artifact the release does not have, and the patch side would then
            // fail verification rather than fall back to refusing privates.
            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            expect(
              readRouteBReleaseProvenance(supplementDirectory)!.artifacts,
              isNot(contains(routeBCapabilityManifestFileName)),
            );
          });

          test(
            'drops an import kernel that disagrees with the AOT one',
            () async {
              // Forwarding the release's inputs correctly is a promise until it
              // is checked. A kernel that describes a different program must
              // not be advertised as this release's.
              when(
                () => routeBReleaseKernelBuilder.agreesWith(
                  compiler: any(named: 'compiler'),
                  importKernel: any(named: 'importKernel'),
                  aotKernel: any(named: 'aotKernel'),
                  consequence: any(named: 'consequence'),
                ),
              ).thenReturn(false);

              await runWithOverrides(iosReleaser.buildReleaseArtifacts);

              final provenance = readRouteBReleaseProvenance(
                supplementDirectory,
              )!;
              expect(
                provenance.artifacts,
                isNot(contains(routeBReleaseImportKernelFileName)),
              );
              expect(
                File(
                  p.join(
                    supplementDirectory.path,
                    routeBReleaseImportKernelFileName,
                  ),
                ).existsSync(),
                isFalse,
              );
            },
          );

          test('records no kernel when the build produced none', () async {
            // Not fatal at release time: the release is still installable. It
            // simply cannot be patched, and the patch side says so by name.
            buildKernel.deleteSync();

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            final provenance = readRouteBReleaseProvenance(
              supplementDirectory,
            )!;
            expect(provenance.artifacts, isEmpty);
            verify(
              () => logger.warn(
                any(that: contains("Could not capture this release's kernel")),
              ),
            ).called(1);
          });

          test('records it even when the caller asked for the flag', () async {
            // The flag's provenance and the engine's provenance are different
            // facts. Someone passing --patchable_static_calls themselves still
            // produced a release only one engine can compile patches for.
            when(() => argResults.rest).thenReturn([
              '--extra-gen-snapshot-options=--patchable_static_calls',
            ]);

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            expect(
              readRouteBReleaseProvenance(supplementDirectory)?.engineRevision,
              'engine-abc',
            );
          });

          test('records nothing on a stock engine', () async {
            engineBinary().writeAsStringSync('...no interpreter here...');

            await runWithOverrides(iosReleaser.buildReleaseArtifacts);

            expect(readRouteBReleaseProvenance(supplementDirectory), isNull);
          });
        });

        group('when the built app has no patchable call sites', () {
          setUp(() => writeAppBinary(sites: 2));

          test('fails rather than publishing an unpatchable release', () async {
            await expectLater(
              () => runWithOverrides(iosReleaser.buildReleaseArtifacts),
              exitsWithCode(ExitCode.software),
            );
            verify(
              () => logger.err(
                any(that: contains('accepts patches and ignores them')),
              ),
            ).called(1);
          });
        });
      });

      group('when xcarchive not found after build', () {
        setUp(() {
          when(() => artifactManager.getXcarchiveDirectory()).thenReturn(null);
        });

        test(
          'exits with an error saying the .xcarchive was not found',
          () async {
            await expectLater(
              () => runWithOverrides(iosReleaser.buildReleaseArtifacts),
              exitsWithError(
                message:
                    'Unable to find the .xcarchive directory in the iOS build '
                    'output.',
                hint: 'Re-run with --verbose to see the build output.',
                exitCode: ExitCode.software,
              ),
            );
          },
        );
      });

      group('when app not found after build', () {
        setUp(() {
          when(
            () => artifactManager.getIosAppDirectory(
              xcarchiveDirectory: any(named: 'xcarchiveDirectory'),
            ),
          ).thenReturn(null);
        });

        test('exits with an error saying the .app was not found', () async {
          await expectLater(
            () => runWithOverrides(iosReleaser.buildReleaseArtifacts),
            exitsWithError(
              message: 'Unable to find the .app directory in the .xcarchive.',
              hint: 'Re-run with --verbose to see the build output.',
              exitCode: ExitCode.software,
            ),
          );
        });
      });

      group('when an app extension version does not match the app', () {
        setUp(() {
          String plist(String shortVersion, String version) =>
              '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleShortVersionString</key>
	<string>$shortVersion</string>
	<key>CFBundleVersion</key>
	<string>$version</string>
</dict>
</plist>
''';

          File(
            p.join(iosAppDirectory.path, 'Info.plist'),
          ).writeAsStringSync(plist('1.15.67', '250'));
          final extensionDirectory = Directory(
            p.join(
              iosAppDirectory.path,
              'PlugIns',
              'NotificationService.appex',
            ),
          )..createSync(recursive: true);
          File(
            p.join(extensionDirectory.path, 'Info.plist'),
          ).writeAsStringSync(plist('1.15.32', '250'));
        });

        test('warns but does not fail the release', () async {
          expect(
            await runWithOverrides(iosReleaser.buildReleaseArtifacts),
            equals(xcarchiveDirectory),
          );

          verify(
            () => logger.warn(
              any(
                that: allOf(
                  contains('NotificationService.appex'),
                  contains('ITMS-90473'),
                ),
              ),
            ),
          ).called(1);
        });
      });

      group('when codesigning and ipa not found after build', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(true);
          when(() => artifactManager.getIpa()).thenReturn(null);
        });

        test('exits with an error saying no .ipa was exported', () async {
          await expectLater(
            () => runWithOverrides(iosReleaser.buildReleaseArtifacts),
            exitsWithError(
              message: contains('`flutter build ipa` exported no .ipa'),
              hint: contains('Run: shorebird release ios --no-codesign'),
              exitCode: ExitCode.software,
            ),
          );
        });
      });

      group(
        'when codesigning and the ipa is left over from an earlier build',
        () {
          // The defect this exists for: `flutter build ipa` exits 0 when its
          // export step fails, build/ios/ipa is not cleared between runs, and a
          // presence check is then satisfied by the PREVIOUS release's .ipa.
          // One release published with its predecessor's artifact before this
          // check existed.
          late File staleIpa;

          setUp(() {
            when(() => argResults['codesign']).thenReturn(true);
            staleIpa =
                File(p.join(projectRoot.path, 'build', 'ios', 'ipa', 'a.ipa'))
                  ..createSync(recursive: true)
                  ..setLastModifiedSync(
                    xcarchiveDirectory.statSync().modified.subtract(
                      const Duration(hours: 1),
                    ),
                  );
            when(() => artifactManager.getIpa()).thenReturn(staleIpa);
          });

          test('refuses to release it', () async {
            await expectLater(
              () => runWithOverrides(iosReleaser.buildReleaseArtifacts),
              exitsWithError(
                message: contains(
                  'Found an .ipa older than the .xcarchive this build just '
                  'produced',
                ),
                exitCode: ExitCode.software,
              ),
            );
          });
        },
      );

      group('when codesigning and the ipa is from this build', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(true);
          when(() => artifactManager.getIpa()).thenReturn(
            File(p.join(projectRoot.path, 'build', 'ios', 'ipa', 'a.ipa'))
              ..createSync(recursive: true)
              ..setLastModifiedSync(
                xcarchiveDirectory.statSync().modified.add(
                  const Duration(seconds: 5),
                ),
              ),
          );
        });

        test('releases it', () async {
          expect(
            await runWithOverrides(iosReleaser.buildReleaseArtifacts),
            equals(xcarchiveDirectory),
          );
        });
      });

      group('when not codesigning and ipa not found after build', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(false);
          when(() => artifactManager.getIpa()).thenReturn(null);
        });

        test('does not check for the ipa and returns xcarchive path', () async {
          expect(
            await runWithOverrides(iosReleaser.buildReleaseArtifacts),
            equals(xcarchiveDirectory),
          );

          verifyNever(() => artifactManager.getIpa());
        });
      });

      group('when --obfuscate is passed', () {
        setUp(() {
          when(() => argResults['obfuscate']).thenReturn(true);
          when(() => argResults.wasParsed('obfuscate')).thenReturn(true);
          when(() => shorebirdEnv.flutterRevision).thenReturn('deadbeef');
          // iOS always pre-strips in gen_snapshot (AGP isn't in the pipeline).
          when(
            () => shorebirdFlutter.shouldPreStripLibappInGenSnapshot(
              platform: any(named: 'platform'),
              flutterRevision: any(named: 'flutterRevision'),
            ),
          ).thenAnswer((_) async => true);
          // By default, simulate the build creating the obfuscation map.
          when(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: any(named: 'args'),
            ),
          ).thenAnswer((_) async {
            final mapPath = p.join(
              projectRoot.path,
              'build',
              'shorebird',
              'obfuscation_map.json',
            );
            File(mapPath)
              ..createSync(recursive: true)
              ..writeAsStringSync('{}');
            return AppleBuildResult(
              kernelFile: File('/path/to/app.dill'),
            );
          });
        });

        test('injects --save-obfuscation-map into build args', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          final captured = verify(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: captureAny(named: 'args'),
            ),
          ).captured;

          final args = captured.last as List<String>;
          expect(
            args.any(
              (a) => a.startsWith(
                '--extra-gen-snapshot-options=--save-obfuscation-map=',
              ),
            ),
            isTrue,
          );
        });

        test('auto-defaults --split-debug-info when not provided', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          final captured = verify(
            () => artifactBuilder.buildIpa(
              codesign: any(named: 'codesign'),
              flavor: any(named: 'flavor'),
              target: any(named: 'target'),
              args: captureAny(named: 'args'),
            ),
          ).captured;

          final args = captured.last as List<String>;
          expect(
            args.any(
              (a) => a.startsWith('--split-debug-info='),
            ),
            isTrue,
          );
        });

        test('logs detail about map location', () async {
          await runWithOverrides(iosReleaser.buildReleaseArtifacts);

          verify(
            () => logger.detail(
              any(that: startsWith('Obfuscation map saved to')),
            ),
          ).called(1);
        });
      });
    });

    group('getReleaseVersion', () {
      late Directory xcarchiveDirectory;

      setUp(() {
        xcarchiveDirectory = Directory.systemTemp.createTempSync();
      });

      group('when plist does not exist', () {
        test('exits with an error naming the missing file', () async {
          await expectLater(
            () => runWithOverrides(
              () => iosReleaser.getReleaseVersion(
                releaseArtifactRoot: xcarchiveDirectory,
              ),
            ),
            exitsWithError(
              message:
                  'No Info.plist file found at '
                  '${p.join(xcarchiveDirectory.path, 'Info.plist')}',
              exitCode: ExitCode.software,
            ),
          );
        });
      });

      group('when plist contains version number', () {
        setUp(() {
          File(p.join(xcarchiveDirectory.path, 'Info.plist'))
            ..createSync()
            ..writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>ApplicationProperties</key>
	<dict>
		<key>ApplicationPath</key>
		<string>Applications/Runner.app</string>
		<key>Architectures</key>
		<array>
			<string>arm64</string>
		</array>
		<key>CFBundleIdentifier</key>
		<string>com.shorebird.timeShift</string>
		<key>CFBundleShortVersionString</key>
		<string>1.2.3</string>
		<key>CFBundleVersion</key>
		<string>1</string>
	</dict>
	<key>ArchiveVersion</key>
	<integer>2</integer>
	<key>Name</key>
	<string>Runner</string>
	<key>SchemeName</key>
	<string>Runner</string>
</dict>
</plist>''');
        });

        test('returns version number from plist', () async {
          expect(
            await runWithOverrides(
              () => iosReleaser.getReleaseVersion(
                releaseArtifactRoot: xcarchiveDirectory,
              ),
            ),
            equals('1.2.3+1'),
          );
        });
      });
    });

    group('releaseArtifactSources', () {
      const codesign = true;
      const podfileLockContent = 'podfile-lock';

      late Directory xcarchiveDirectory;
      late Directory iosAppDirectory;

      setUp(() {
        when(() => argResults['codesign']).thenReturn(codesign);
        when(
          () => shorebirdEnv.getShorebirdProjectRoot(),
        ).thenReturn(projectRoot);

        xcarchiveDirectory = Directory.systemTemp.createTempSync();
        iosAppDirectory = Directory.systemTemp.createTempSync();

        when(
          artifactManager.getXcarchiveDirectory,
        ).thenReturn(xcarchiveDirectory);
        when(
          () => artifactManager.getIosAppDirectory(
            xcarchiveDirectory: any(named: 'xcarchiveDirectory'),
          ),
        ).thenReturn(iosAppDirectory);
        when(
          () => shorebirdEnv.iosPodfileLockHash,
        ).thenReturn('${sha256.convert(utf8.encode(podfileLockContent))}');
      });

      test('returns the xcarchive and the Runner.app', () async {
        final result = await runWithOverrides(
          () => iosReleaser.releaseArtifactSources(),
        );

        final podfileLockHash =
            '${sha256.convert(utf8.encode(podfileLockContent))}';
        expect(
          result,
          equals([
            ReleaseArtifactSource(
              path: xcarchiveDirectory.absolute.path,
              packaging: ReleaseArtifactPackaging.xcarchive,
              name: 'xcarchive',
              arch: 'xcarchive',
              platform: ReleasePlatform.ios,
              canSideload: false,
              podfileLockHash: podfileLockHash,
            ),
            ReleaseArtifactSource(
              path: iosAppDirectory.absolute.path,
              packaging: ReleaseArtifactPackaging.zip,
              name: 'runner.app',
              arch: 'runner',
              platform: ReleasePlatform.ios,
              canSideload: codesign,
              podfileLockHash: podfileLockHash,
            ),
          ]),
        );
      });
    });

    group('updatedReleaseMetadata', () {
      const flutterRevision = '853d13d954df3b6e9c2f07b72062f33c52a9a64b';
      const operatingSystem = 'macOS';
      const operatingSystemVersion = '11.0.0';
      const xcodeVersion = '123';
      const flutterVersionOverride = '1.2.3';
      const metadata = UpdateReleaseMetadata(
        releasePlatform: ReleasePlatform.ios,
        flutterVersionOverride: flutterVersionOverride,
        includesPublicKey: false,
        environment: BuildEnvironmentMetadata(
          flutterRevision: flutterRevision,
          operatingSystem: operatingSystem,
          operatingSystemVersion: operatingSystemVersion,
          shorebirdVersion: packageVersion,
          shorebirdYaml: ShorebirdYaml(appId: 'app-id'),
          usesShorebirdCodePushPackage: true,
        ),
      );

      setUp(() {
        when(() => xcodeBuild.version()).thenAnswer((_) async => xcodeVersion);
      });

      test('returns expected metadata', () async {
        expect(
          runWithOverrides(() => iosReleaser.updatedReleaseMetadata(metadata)),
          completion(
            const UpdateReleaseMetadata(
              releasePlatform: ReleasePlatform.ios,
              flutterVersionOverride: flutterVersionOverride,
              includesPublicKey: false,
              environment: BuildEnvironmentMetadata(
                flutterRevision: flutterRevision,
                operatingSystem: operatingSystem,
                operatingSystemVersion: operatingSystemVersion,
                shorebirdVersion: packageVersion,
                shorebirdYaml: ShorebirdYaml(appId: 'app-id'),
                usesShorebirdCodePushPackage: true,
                xcodeVersion: xcodeVersion,
              ),
            ),
          ),
        );
      });
    });

    group('postReleaseInstructions', () {
      late Directory xcarchiveDirectory;

      setUp(() {
        xcarchiveDirectory = Directory.systemTemp.createTempSync();
        when(
          () => artifactManager.getXcarchiveDirectory(),
        ).thenReturn(xcarchiveDirectory);
      });

      group('when codesigning', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(true);
        });

        test('prints ipa upload steps', () {
          expect(
            runWithOverrides(() => iosReleaser.postReleaseInstructions),
            equals('''

Your next step is to upload your app to App Store Connect.

To upload to the App Store, do one of the following:
    1. Open ${lightCyan.wrap(p.relative(xcarchiveDirectory.path))} in Xcode and use the "Distribute App" flow.
    2. Drag and drop the ${lightCyan.wrap('build/ios/ipa/*.ipa')} bundle into the Apple Transporter macOS app (https://apps.apple.com/us/app/transporter/id1450874784).
    3. Run ${lightCyan.wrap('xcrun altool --upload-app --type ios -f ${p.relative('build/ios/ipa/*.ipa')} --apiKey your_api_key --apiIssuer your_issuer_id')}.
       See "man altool" for details about how to authenticate with the App Store Connect API key.
'''),
          );
        });
      });

      group('when not codesigning', () {
        setUp(() {
          when(() => argResults['codesign']).thenReturn(false);
        });

        test('prints xcarchive upload steps', () {
          expect(
            runWithOverrides(() => iosReleaser.postReleaseInstructions),
            equals('''

Your next step is to submit the archive at ${lightCyan.wrap(p.relative(xcarchiveDirectory.path))} to the App Store using Xcode.

You can open the archive in Xcode by running:
    ${lightCyan.wrap('open ${p.relative(xcarchiveDirectory.path)}')}

${styleBold.wrap('Make sure to uncheck "Manage Version and Build Number" in the Distribute App dialog.')}
If left checked, Xcode will rewrite the build number in the uploaded IPA, so the version that ships will not match the one Shorebird recorded for this release, and patches will fail to apply.
'''),
          );
        });
      });
    });
  }, testOn: 'mac-os');
}
