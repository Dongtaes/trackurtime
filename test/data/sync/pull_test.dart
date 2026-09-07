import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/settings_repository.dart';
import 'package:trackurtime/data/sync/sync_engine.dart';

import 'fake_remote.dart';

Map<String, Object?> remoteTask(
  String id, {
  required String name,
  required int updatedAt,
  int? deletedAt,
}) =>
    {
      'id': id,
      'created_at': 1,
      'updated_at': updatedAt,
      'deleted_at': deletedAt,
      'device_id': 'other-device',
      'parent_id': null,
      'name': name,
      'color': null,
      'icon': null,
      'archived': false,
      'sort_order': 0,
    };

void main() {
  late AppDatabase db;
  late FakeRemote remote;
  late SyncEngine engine;

  setUp(() {
    db = AppDatabase.memory();
    remote = FakeRemote();
    engine = SyncEngine(
      db: db,
      remote: remote,
      settings: SettingsRepository(db),
    );
  });

  tearDown(() => db.close());

  Future<TaskRow?> task(String id) =>
      (db.select(db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  test('a remote row absent locally is inserted, and is not dirty', () async {
    remote.seed('tasks', remoteTask('t1', name: 'Math', updatedAt: 100));

    await engine.pull();

    final row = await task('t1');
    expect(row!.name, 'Math');
    expect(
      row.dirty,
      isFalse,
      reason: 'a row that came from the server is not owed back to it',
    );
  });

  test('an older remote row loses to a newer local one', () async {
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 200,
            name: 'Renamed here',
            dirty: const Value(true),
          ),
        );
    remote.seed('tasks', remoteTask('t1', name: 'Older', updatedAt: 100));

    await engine.pull();

    final row = await task('t1');
    expect(row!.name, 'Renamed here');
    expect(
      row.dirty,
      isTrue,
      reason: 'the local edit still has to reach the server',
    );
  });

  test('a newer remote row overwrites the local one', () async {
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 't1',
            createdAt: 1,
            updatedAt: 100,
            name: 'Old',
          ),
        );
    remote.seed('tasks', remoteTask('t1', name: 'New', updatedAt: 200));

    await engine.pull();

    expect((await task('t1'))!.name, 'New');
  });

  test('a tombstone propagates and is not resurrected', () async {
    remote.seed(
      'tasks',
      remoteTask('t1', name: 'Gone', updatedAt: 100, deletedAt: 150),
    );

    await engine.pull();
    await engine.pull();

    expect(
      (await task('t1'))!.deletedAt,
      150,
      reason: 'nothing is hard-deleted; the tombstone is the delete',
    );
  });

  test('applying the same page twice changes nothing', () async {
    remote.seed('tasks', remoteTask('t1', name: 'Math', updatedAt: 100));

    await engine.pull();
    final applied = await engine.pull();

    expect(applied, 0, reason: 'the cursor moved past that page');
    expect(await db.select(db.tasks).get(), hasLength(1));
  });

  test('the cursor advances on the server clock, not the row clock', () async {
    // A device 40 seconds fast writes updated_at values in the future.
    remote.seed('tasks', remoteTask('t1', name: 'Skewed', updatedAt: 9999999));
    await engine.pull();

    remote.seed('tasks', remoteTask('t2', name: 'Later', updatedAt: 100));
    await engine.pull();

    expect(
      await task('t2'),
      isNotNull,
      reason: 'cursoring on client time would have skipped this row forever',
    );
  });
}
