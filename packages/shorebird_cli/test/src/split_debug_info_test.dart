import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shorebird_cli/src/split_debug_info.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  useTempWorkingDirectory();
  group('splitDebugInfoDirectory', () {
    test('returns null when no --split-debug-info is passed', () {
      expect(splitDebugInfoDirectory(['--verbose']), isNull);
    });

    test('reads --split-debug-info=<dir>', () {
      expect(
        splitDebugInfoDirectory(['--split-debug-info=symbols']),
        'symbols',
      );
    });

    test('reads --split-debug-info <dir>', () {
      expect(
        splitDebugInfoDirectory(['--split-debug-info', 'symbols']),
        'symbols',
      );
    });

    test('returns the last one passed', () {
      expect(
        splitDebugInfoDirectory([
          '--split-debug-info=first',
          '--split-debug-info',
          'last',
        ]),
        'last',
      );
    });

    test('ignores a trailing --split-debug-info with no value', () {
      expect(splitDebugInfoDirectory(['--split-debug-info']), isNull);
    });
  });

  group('releaseRecordedSplitDebugInfo', () {
    late Directory supplement;
    setUp(() => supplement = Directory.systemTemp.createTempSync('sdi_test_'));
    tearDown(() => supplement.deleteSync(recursive: true));

    void write(String contents) => File(
      p.join(supplement.path, splitDebugInfoRecordFileName),
    ).writeAsStringSync(contents);

    test('is false without a supplement', () {
      expect(releaseRecordedSplitDebugInfo(null), isFalse);
    });

    test('is false for a release that recorded nothing', () {
      expect(releaseRecordedSplitDebugInfo(supplement), isFalse);
    });

    test('is false for an unreadable record', () {
      write('not json');
      expect(releaseRecordedSplitDebugInfo(supplement), isFalse);
    });

    test('round-trips what a release records', () {
      write(encodeSplitDebugInfoRecord(builtWithSplitDebugInfo: true));
      expect(releaseRecordedSplitDebugInfo(supplement), isTrue);
      write(encodeSplitDebugInfoRecord(builtWithSplitDebugInfo: false));
      expect(releaseRecordedSplitDebugInfo(supplement), isFalse);
    });
  });
}
