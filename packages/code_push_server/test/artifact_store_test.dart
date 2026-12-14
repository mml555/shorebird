import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_push_server/src/artifact_store.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  group('FilesystemArtifactStore.put', () {
    late Directory tmp;
    late FilesystemArtifactStore store;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cps_store');
      store = FilesystemArtifactStore(
        Directory('${tmp.path}/artifacts')..createSync(),
        Directory('${tmp.path}/staging')..createSync(),
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('is atomic: a reader never sees a partial object', () async {
      const size = 48 * 1024 * 1024;
      final bytes = List<int>.filled(size, 7);
      final target = File('${tmp.path}/artifacts/patch/1/tok');
      await store.put('patch/1/tok', [1, 2, 3]);

      var done = false;
      final writing = store.put('patch/1/tok', bytes).whenComplete(() {
        done = true;
      });
      final seen = <int>{};
      while (!done) {
        try {
          seen.add(target.lengthSync());
        } on FileSystemException {
          // Missing is also a state a reader must not see mid-write.
          seen.add(-1);
        }
        await Future<void>.delayed(Duration.zero);
      }
      await writing;

      // Old object, then the whole new one; never empty, missing or a prefix.
      expect(seen.difference({3, size}), isEmpty);
      expect(target.lengthSync(), size);
    });

    test(
      'the sweep removes old temp files and keeps young ones and objects',
      () async {
        await store.put('patch/1/tok', [1, 2, 3]);
        final dir = '${tmp.path}/artifacts/patch/1';
        final old = File('$dir/tok.tmp-0123456789abcdef')
          ..writeAsBytesSync([1]);
        old.setLastModifiedSync(
          DateTime.now().subtract(const Duration(days: 3)),
        );
        final young = File('$dir/tok.tmp-fedcba9876543210')
          ..writeAsBytesSync([1]);

        await FilesystemArtifactStore.sweepTempFiles(
          Directory('${tmp.path}/artifacts'),
        );

        expect(old.existsSync(), isFalse);
        expect(young.existsSync(), isTrue);
        expect(File('$dir/tok').existsSync(), isTrue);
      },
    );

    test('the sweep never deletes objects because of the data path', () async {
      // A data directory whose own path contains `.tmp-` must not make every
      // object look like a temp file.
      final root = Directory('${tmp.path}/app.tmp-1/artifacts')
        ..createSync(recursive: true);
      final odd = FilesystemArtifactStore(
        root,
        Directory('${tmp.path}/staging2')..createSync(),
      );
      await odd.put('patch/1/tok', [1, 2, 3]);
      File(
        '${root.path}/patch/1/tok',
      ).setLastModifiedSync(DateTime.now().subtract(const Duration(days: 9)));

      await FilesystemArtifactStore.sweepTempFiles(root);

      expect(File('${root.path}/patch/1/tok').existsSync(), isTrue);
    });

    test('leaves no temp file behind', () async {
      await store.put('patch/1/tok', [1, 2, 3]);
      final names = Directory(
        '${tmp.path}/artifacts/patch/1',
      ).listSync().map((e) => e.uri.pathSegments.last).toList();
      expect(names, ['tok']);
    });
  });

  group('streaming', () {
    late Directory tmp;
    late FilesystemArtifactStore store;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cps_stream');
      store = FilesystemArtifactStore(
        Directory('${tmp.path}/artifacts')..createSync(),
        Directory('${tmp.path}/staging')..createSync(),
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    List<String> scratch() => Directory('${tmp.path}/staging')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .where((n) => n.startsWith('spool-'))
        .toList();

    test('verify streams: size, hash, and the same reasons', () async {
      final bytes = utf8.encode('streamed object');
      final hash = sha256.convert(bytes).toString();
      await store.put('k', bytes);
      expect(
        await store.verify('k', hash, bytes.length, checkHash: true),
        isNull,
      );
      expect(
        await store.verify('k', hash, bytes.length + 1, checkHash: true),
        'size mismatch: got ${bytes.length}, expected ${bytes.length + 1}',
      );
      final other = sha256.convert([1]).toString();
      expect(
        await store.verify('k', other, bytes.length, checkHash: true),
        'hash mismatch: got $hash, expected $other',
      );
      // Without the hash check a wrong hash passes; size is still checked.
      expect(
        await store.verify('k', other, bytes.length, checkHash: false),
        isNull,
      );
      expect(
        await store.verify('k', other, 0, checkHash: false),
        isNull,
        reason: 'a size of 0 means unchecked',
      );
    });

    test('spool, stage in two chunks, commit and verify', () async {
      final bytes = List<int>.generate(300000, (i) => i % 251);
      Stream<List<int>> body(List<int> b) async* {
        for (var i = 0; i < b.length; i += 65536) {
          yield b.sublist(i, i + 65536 > b.length ? b.length : i + 65536);
        }
      }

      final first = await store.spoolChunk(
        body(bytes.sublist(0, 100000)),
        max: 300000,
      );
      expect(first.length, 100000);
      await store.stageSpooled('tok', 0, first);
      final rest = await store.spoolChunk(
        body(bytes.sublist(100000)),
        max: 300000,
      );
      await store.stageSpooled('tok', 100000, rest);
      expect(store.stagedSize('tok'), bytes.length);
      expect(scratch(), isEmpty);
      await store.commitStaged('tok', 'patch/1/tok');
      expect(
        await store.verify(
          'patch/1/tok',
          sha256.convert(bytes).toString(),
          bytes.length,
          checkHash: true,
        ),
        isNull,
      );
      // A retry from an earlier offset replaces the tail.
      final again = await store.spoolChunk(body([9, 9, 9]), max: 10);
      await store.stageSpooled('tok', 299998, again);
      expect(store.stagedSize('tok'), 300001);
    });

    test('spool stops at the limit and leaves no scratch file', () async {
      Stream<List<int>> body() async* {
        yield List<int>.filled(10, 1);
        yield List<int>.filled(10, 1);
        fail('read past the limit');
      }

      await expectLater(
        store.spoolChunk(body(), max: 15),
        throwsA(isA<SpoolLimitExceeded>()),
      );
      expect(scratch(), isEmpty);
    });

    test('spool removes its scratch file when the body fails', () async {
      Stream<List<int>> body() async* {
        yield [1, 2, 3];
        throw const SocketException('client went away');
      }

      await expectLater(
        store.spoolChunk(body(), max: 100),
        throwsA(isA<SocketException>()),
      );
      expect(scratch(), isEmpty);
    });

    test('putFile writes atomically from a file', () async {
      final src = File('${tmp.path}/src')..writeAsBytesSync([4, 5, 6]);
      await store.putFile('a/b', src);
      expect(File('${tmp.path}/artifacts/a/b').readAsBytesSync(), [4, 5, 6]);
      expect(src.existsSync(), isTrue);
    });

    test('stageSpooled at an offset past the staged bytes appends', () async {
      final c = await store.spoolChunk(Stream.value([7, 8]), max: 10);
      await store.stageSpooled('gap', 5, c);
      expect(store.stagedSize('gap'), 2);
      expect(scratch(), isEmpty);
    });

    test('staging is refused while the token is being committed', () async {
      await store.stageSpooled(
        'busy',
        0,
        await store.spoolChunk(Stream.value([1, 2, 3]), max: 10),
      );
      // Spool first: awaiting it after the commit starts lets a fast commit
      // finish before the writes below, and then nothing is busy. Both
      // writes check the busy mark when called, so call them before any
      // await.
      final c = await store.spoolChunk(Stream.value([9]), max: 10);
      final commit = store.commitStaged('busy', 'k/busy');
      await Future.wait([
        expectLater(
          store.stageSpooled('busy', 3, c),
          throwsA(isA<StagingBusy>()),
        ),
        expectLater(
          store.stageChunk('busy', 3, [9]),
          throwsA(isA<StagingBusy>()),
        ),
      ]);
      await commit;
      expect(File('${tmp.path}/artifacts/k/busy').readAsBytesSync(), [1, 2, 3]);
      expect(scratch(), isEmpty, reason: 'the refused chunk is discarded');
      // Free again once the commit is over.
      await store.stageSpooled(
        'busy',
        3,
        await store.spoolChunk(Stream.value([4]), max: 10),
      );
      expect(store.stagedSize('busy'), 4);
    });

    test('a stalled body times out and leaves no scratch file', () async {
      final never = StreamController<List<int>>()..add([1]);
      addTearDown(never.close);
      await expectLater(
        store.spoolChunk(
          never.stream,
          max: 10,
          idle: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(scratch(), isEmpty);
    });

    test('the sweep removes old scratch files only', () async {
      final dir = '${tmp.path}/staging';
      final old = File('$dir/spool-0123456789abcdef.chunk')
        ..writeAsBytesSync([1]);
      old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      final young = File('$dir/spool-fedcba9876543210.chunk')
        ..writeAsBytesSync([1]);
      final partial = File('$dir/tok.partial')..writeAsBytesSync([1]);
      await sweepSpool(Directory(dir));
      expect(old.existsSync(), isFalse);
      expect(young.existsSync(), isTrue);
      expect(partial.existsSync(), isTrue);
    });
  });
}
