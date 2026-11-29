@Tags(['integration'])
library;

import 'dart:io';

import 'package:code_push_server/src/config.dart';
import 'package:code_push_server/src/domain.dart';
import 'package:code_push_server/src/repository.dart';
import 'package:test/test.dart';

/// Two platform rollbacks of one patch, at the same time, must both land.
///
/// A `platforms` request reads a channel row and splits it. Under Postgres
/// READ COMMITTED, without the per-patch advisory lock, both requests read the
/// unsplit row and one write was lost: both answered 200 and the other
/// platform stayed live. Needs only `INTEGRATION=1` and a Postgres database in
/// `DATABASE_URL`:
///
///   INTEGRATION=1 DATABASE_URL=postgres://cps:pw@localhost:5432/db \
///   dart test --tags integration test/integration/platform_rollback_pg_test.dart
void main() {
  final env = Platform.environment;
  final url = env['DATABASE_URL'] ?? '';
  final skip = env['INTEGRATION'] != '1' || url.isEmpty
      ? 'opt-in: set INTEGRATION=1 and DATABASE_URL'
      : null;

  test('concurrent rollbacks of different platforms both land', () async {
    final cfg = Config.fromEnv({'DATABASE_URL': url});
    final a = await Repository.open(cfg);
    final b = await Repository.open(cfg);
    try {
      final app = await a.createApp('pg-platforms', 1);
      final rel = await a.createRelease(
        appId: app.appId,
        version: '1.0.0+1',
        flutterRevision: 'abc',
      );
      final ch = await a.createChannel(app.appId, 'stable');
      for (var i = 0; i < 20; i++) {
        final p = await a.createPatch(app.appId, rel.id);
        for (final platform in ['android', 'ios']) {
          final art = await a.createArtifact(
            ownerKind: 'patch',
            ownerId: p.id,
            arch: 'aarch64',
            platform: platform,
            hash: 'h-$platform-${p.id}',
            size: 10,
          );
          await a.setArtifactStatus(art.id, ArtifactStatus.verified);
        }
        await a.promote(ch.id, p.id);
        await Future.wait([
          a.rollbackAndRestore(p.id, platforms: {'android'}),
          b.rollbackAndRestore(p.id, platforms: {'ios'}),
        ]);
        expect(await a.rolledBackPlatforms(p.id), {
          'android',
          'ios',
        }, reason: 'patch ${p.id}: a rollback was lost');
        expect(await a.activeChannelRowsForPatch(ch.id, p.id), isEmpty);
      }
    } finally {
      await a.db.close();
      await b.db.close();
    }
  }, skip: skip);
}
