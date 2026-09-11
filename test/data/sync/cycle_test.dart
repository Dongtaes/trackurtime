import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/settings_repository.dart';
import 'package:trackurtime/data/sync/remote.dart';
import 'package:trackurtime/data/sync/sync_engine.dart';
import 'package:trackurtime/data/sync/sync_status.dart';

import 'fake_remote.dart';

/// Records the order of calls so the pull-before-push rule can be asserted.
class RecordingRemote extends FakeRemote {
  final List<String> calls = [];

  @override
  Future<List<RemoteRow>> selectSince(String table, DateTime? cursor,
      {int limit = 500}) {
    calls.add('pull:$table');
    return super.selectSince(table, cursor, limit: limit);
  }

  @override
  Future<void> upsert(String table, List<Map<String, Object?>> rows) {
    calls.add('push:$table');
    return super.upsert(table, rows);
  }
}

void main() {
  late AppDatabase db;
  late RecordingRemote remote;
  late SyncEngine engine;

  setUp(() {
    db = AppDatabase.memory();
    remote = RecordingRemote();
    engine = SyncEngine(
      db: db,
      remote: remote,
      settings: SettingsRepository(db),
    );
  });

  tearDown(() async {
    await engine.dispose();
    await db.close();
  });

  test('a cycle pulls before it pushes', () async {
    await engine.sync();

    final firstPush = remote.calls.indexWhere((c) => c.startsWith('push:'));
    final lastPull = remote.calls.lastIndexWhere((c) => c.startsWith('pull:'));
    if (firstPush != -1) {
      expect(
        lastPull,
        lessThan(firstPush),
        reason: 'pushing first uploads rows the pull is about to conflict '
            'with, and decides the merge on stale input',
      );
    }
  });

  test('two overlapping requests are one cycle', () async {
    final first = engine.sync();
    final second = engine.sync();
    await Future.wait([first, second]);

    final pulls = remote.calls.where((c) => c == 'pull:tasks').length;
    expect(
      pulls,
      1,
      reason: 'two concurrent cycles race on the cursor',
    );
  });

  test('a failure surfaces as an error status and keeps the app running',
      () async {
    remote.failWith = Exception('offline');

    await engine.sync();

    expect(engine.status.state, SyncState.error);
    expect(engine.status.message, contains('offline'));
  });

  test('a successful cycle records when it happened', () async {
    await engine.sync();

    expect(engine.status.state, SyncState.idle);
    expect(engine.status.lastSuccess, isNotNull);
  });
}
