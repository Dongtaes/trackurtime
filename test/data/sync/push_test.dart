import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/settings_repository.dart';
import 'package:trackurtime/data/sync/sync_engine.dart';

import 'fake_remote.dart';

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

  Future<void> insertTask(String id, String name, int updatedAt) =>
      db.into(db.tasks).insert(
            TasksCompanion.insert(
              id: id,
              createdAt: 1,
              updatedAt: updatedAt,
              name: name,
              dirty: const Value(true),
            ),
          );

  test('a dirty row is uploaded and then clean', () async {
    await insertTask('t1', 'Math', 100);

    await engine.push();

    expect(remote.rowsIn('tasks').single['name'], 'Math');
    final row = await (db.select(db.tasks)..where((t) => t.id.equals('t1')))
        .getSingle();
    expect(row.dirty, isFalse);
  });

  test('a clean row is not uploaded again', () async {
    await insertTask('t1', 'Math', 100);
    await engine.push();
    remote.upsertCalls = 0;

    await engine.push();

    expect(remote.upsertCalls, 0);
  });

  test('an edit made during an in-flight push stays dirty', () async {
    await insertTask('t1', 'Math', 100);

    // The push reads updated_at = 100. Simulate the user editing the row
    // while that request is in flight by bumping it before dirty is cleared.
    await engine.pushWithHook(onUploaded: () async {
      await (db.update(db.tasks)..where((t) => t.id.equals('t1'))).write(
        const TasksCompanion(name: Value('Renamed'), updatedAt: Value(200)),
      );
    });

    final row = await (db.select(db.tasks)..where((t) => t.id.equals('t1')))
        .getSingle();
    expect(
      row.dirty,
      isTrue,
      reason: 'clearing dirty on the row rather than on the pushed '
          'updated_at would lose this edit forever',
    );
  });

  test('rows go up parents first', () async {
    await insertTask('parent', 'Study', 100);
    await db.into(db.sessions).insert(
          SessionsCompanion.insert(
            id: 's1',
            createdAt: 1,
            updatedAt: 100,
            taskId: 'parent',
            mode: 'stopwatch',
            startedAt: 1000,
            dirty: const Value(true),
          ),
        );

    await engine.push();

    expect(remote.rowsIn('tasks'), hasLength(1));
    expect(remote.rowsIn('sessions'), hasLength(1));
  });

  test('a failed push leaves the rows dirty', () async {
    await insertTask('t1', 'Math', 100);
    remote.failWith = Exception('offline');

    await expectLater(engine.push(), throwsA(isA<Exception>()));

    final row = await (db.select(db.tasks)..where((t) => t.id.equals('t1')))
        .getSingle();
    expect(row.dirty, isTrue);
  });
}
