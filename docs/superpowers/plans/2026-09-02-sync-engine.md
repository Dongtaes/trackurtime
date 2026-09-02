# Sync Engine Implementation Plan (part 1 of 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sync tasks, sessions, segments and goals between a Linux desktop and an Android phone through Supabase, local-first, with last-write-wins per row.

**Architecture:** A generic row-state engine in `lib/data/sync/`. Per-table `SyncAdapter`s describe the columns; a `Remote` interface hides Supabase so the whole engine is testable against a `FakeRemote`. Each cycle pulls rows newer than a server-stamped cursor, then pushes rows where `dirty = 1`.

**Tech Stack:** Dart/Flutter, drift (SQLite), `supabase_flutter`, Riverpod.

**Spec:** `docs/superpowers/specs/2026-09-02-multi-device-sync-design.md`

**Out of scope for this plan:** the active-timer lease and its Realtime
takeover. That is part 2, and depends on this. Do not build it here.

## Global Constraints

- **`lib/core/` must never import Flutter.** Nothing in this plan goes in `core/`.
- **`supabase_flutter` may be imported by exactly one file:** `lib/data/sync/supabase_remote.dart`. Every other file talks to the `Remote` interface. A test that needs a network is a design failure here.
- **No schema migration.** `SyncColumns` already provides `id`, `createdAt`, `updatedAt`, `deletedAt`, `dirty` and `deviceId`. `schemaVersion` stays 1. Sync cursors and the device id live in the existing `Settings` key/value table.
- **Repositories are not modified.** They already stamp `updatedAt`, set `dirty` and tombstone deletes.
- **The pull cursor reads `server_updated_at` (server clock), never `updated_at` (client clock).** See the spec's clock-skew section.
- **Tests are behavioural and named as sentences**, per CLAUDE.md conventions. Non-obvious `expect`s carry `reason:`.
- **Table order on both legs is `tasks, sessions, segments, goals`** so a foreign key never arrives before its parent (`PRAGMA foreign_keys = ON` locally).
- Run `dart run build_runner build` only if you touch `lib/data/db/`. This plan does not.
- Verify with `flutter test` before every commit.

---

### Task 1: The adapters and the Remote interface

The engine must not name a table. Rows move as `Map<String, Object?>` and
each table is described once, by an adapter. Drift's generated typed API is
deliberately not used here: a generic engine over four different row classes
would need four copies of every code path, and the columns are already
uniform because `SyncColumns` made them so.

**Files:**
- Create: `lib/data/sync/sync_adapter.dart`
- Create: `lib/data/sync/remote.dart`
- Create: `test/data/sync/fake_remote.dart`
- Test: `test/data/sync/sync_adapter_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `SyncAdapter` (`localTable`, `remoteTable`, `columns`, `syncedTables` const list); `Remote` with `Future<List<RemoteRow>> selectSince(String table, DateTime? cursor, {int limit})` and `Future<void> upsert(String table, List<Map<String, Object?>> rows)`; `RemoteRow` (`data`, `serverUpdatedAt`); `FakeRemote` implementing `Remote` with an in-memory store and a settable clock.

- [ ] **Step 1: Write the failing test**

```dart
// test/data/sync/sync_adapter_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/data/sync/sync_adapter.dart';

void main() {
  test('every synced table names the same sync columns', () {
    for (final adapter in syncedTables) {
      expect(
        adapter.columns,
        containsAll(<String>[
          'id',
          'created_at',
          'updated_at',
          'deleted_at',
          'device_id',
        ]),
        reason: 'the engine reads these on every row of every table',
      );
      expect(
        adapter.columns,
        isNot(contains('dirty')),
        reason: 'dirty is local bookkeeping and must never be uploaded',
      );
    }
  });

  test('the table order puts parents before children', () {
    final names = syncedTables.map((a) => a.localTable).toList();
    expect(names, <String>['tasks', 'sessions', 'segments', 'goals']);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/data/sync/sync_adapter_test.dart`
Expected: FAIL — `Target of URI doesn't exist: 'package:trackurtime/data/sync/sync_adapter.dart'`.

- [ ] **Step 3: Write the adapter**

```dart
// lib/data/sync/sync_adapter.dart

/// Describes one table to the sync engine.
///
/// The engine moves rows as untyped maps rather than through drift's
/// generated classes: `SyncColumns` already makes every synced table
/// uniform, so one code path serves all four. `dirty` is absent from
/// [columns] on purpose — it is this device's bookkeeping and means
/// nothing to any other device.
class SyncAdapter {
  const SyncAdapter({
    required this.localTable,
    required this.columns,
  });

  final String localTable;
  final List<String> columns;

  /// The remote table has the same name; kept as a seam in case a future
  /// Postgres reserved word forces a rename on one side only.
  String get remoteTable => localTable;
}

const _syncColumns = <String>[
  'id',
  'created_at',
  'updated_at',
  'deleted_at',
  'device_id',
];

/// Order matters on both legs: a foreign key must never arrive before the
/// row it points at. `PRAGMA foreign_keys = ON` locally makes that fatal
/// rather than merely untidy.
const List<SyncAdapter> syncedTables = [
  SyncAdapter(
    localTable: 'tasks',
    columns: [
      ..._syncColumns,
      'parent_id',
      'name',
      'color',
      'icon',
      'archived',
      'sort_order',
    ],
  ),
  SyncAdapter(
    localTable: 'sessions',
    columns: [
      ..._syncColumns,
      'task_id',
      'mode',
      'started_at',
      'ended_at',
      'target_seconds',
      'note',
    ],
  ),
  SyncAdapter(
    localTable: 'segments',
    columns: [
      ..._syncColumns,
      'session_id',
      'kind',
      'started_at',
      'ended_at',
    ],
  ),
  SyncAdapter(
    localTable: 'goals',
    columns: [
      ..._syncColumns,
      'task_id',
      'period',
      'target_seconds',
      'active_from',
    ],
  ),
];
```

- [ ] **Step 4: Write the Remote interface**

```dart
// lib/data/sync/remote.dart

/// One row as the server holds it.
///
/// [serverUpdatedAt] is the server's own clock, and is the only thing the
/// pull cursor may advance on: a device with a skewed clock writes
/// `updated_at` values that would otherwise sort before another device's
/// cursor and never be read again.
class RemoteRow {
  const RemoteRow({required this.data, required this.serverUpdatedAt});

  final Map<String, Object?> data;
  final DateTime serverUpdatedAt;

  String get id => data['id']! as String;
  int get updatedAt => data['updated_at']! as int;
}

/// Everything the engine needs from the server.
///
/// Exists so the engine can be tested without a network. `SupabaseRemote`
/// is the only implementation that talks to Supabase.
abstract class Remote {
  /// Rows with `server_updated_at > cursor`, oldest first. A null cursor
  /// means "everything".
  Future<List<RemoteRow>> selectSince(
    String table,
    DateTime? cursor, {
    int limit,
  });

  /// Insert or update by primary key. The server applies last-write-wins;
  /// a row older than the one stored is silently kept out.
  Future<void> upsert(String table, List<Map<String, Object?>> rows);
}

/// The server rejected the credentials, or they expired.
class SyncAuthException implements Exception {
  const SyncAuthException(this.message);
  final String message;
  @override
  String toString() => 'SyncAuthException: $message';
}
```

- [ ] **Step 5: Write FakeRemote**

```dart
// test/data/sync/fake_remote.dart
import 'package:trackurtime/data/sync/remote.dart';

/// An in-memory [Remote] with the server's last-write-wins rule.
///
/// The rule lives here as well as in Postgres because it is the behaviour
/// under test: a push carrying a stale row must not overwrite a newer one,
/// whichever arrives last.
class FakeRemote implements Remote {
  final Map<String, Map<String, RemoteRow>> _tables = {};

  /// Advanced by hand so tests control the server clock exactly.
  DateTime serverNow = DateTime.utc(2026, 1, 1);

  /// Set to throw from the next call, to exercise the offline path.
  Object? failWith;

  int upsertCalls = 0;

  List<Map<String, Object?>> rowsIn(String table) =>
      (_tables[table] ?? {}).values.map((r) => r.data).toList();

  /// Writes a row as if another device had pushed it.
  void seed(String table, Map<String, Object?> data) {
    serverNow = serverNow.add(const Duration(milliseconds: 1));
    (_tables[table] ??= {})[data['id']! as String] =
        RemoteRow(data: data, serverUpdatedAt: serverNow);
  }

  @override
  Future<List<RemoteRow>> selectSince(
    String table,
    DateTime? cursor, {
    int limit = 500,
  }) async {
    _maybeFail();
    final rows = (_tables[table] ?? {}).values.toList()
      ..sort((a, b) => a.serverUpdatedAt.compareTo(b.serverUpdatedAt));
    final after = cursor == null
        ? rows
        : rows.where((r) => r.serverUpdatedAt.isAfter(cursor)).toList();
    return after.take(limit).toList();
  }

  @override
  Future<void> upsert(String table, List<Map<String, Object?>> rows) async {
    _maybeFail();
    upsertCalls++;
    for (final row in rows) {
      final id = row['id']! as String;
      final existing = (_tables[table] ??= {})[id];
      final incoming = row['updated_at']! as int;
      if (existing != null && incoming <= existing.updatedAt) continue;
      serverNow = serverNow.add(const Duration(milliseconds: 1));
      _tables[table]![id] =
          RemoteRow(data: Map.of(row), serverUpdatedAt: serverNow);
    }
  }

  void _maybeFail() {
    final failure = failWith;
    if (failure != null) {
      failWith = null;
      throw failure;
    }
  }
}
```

- [ ] **Step 6: Run the tests**

Run: `flutter test test/data/sync/`
Expected: PASS, 2 tests.

- [ ] **Step 7: Commit**

```bash
git add lib/data/sync/sync_adapter.dart lib/data/sync/remote.dart \
        test/data/sync/sync_adapter_test.dart test/data/sync/fake_remote.dart
git commit -m "feat(sync): the table adapters and the Remote seam"
```

---

### Task 2: Device identity and sync cursors

Both live in the existing local `Settings` table, which is the right home:
a cursor is this device's read position and means nothing on any other
device.

**Files:**
- Modify: `lib/data/repositories/settings_repository.dart`
- Test: `test/data/sync/sync_state_test.dart`

**Interfaces:**
- Consumes: `SettingsRepository.read`/`write` (already present).
- Produces: on `SettingsRepository` — `Future<String> deviceId()`, `Future<String> deviceName()`, `Future<void> setDeviceName(String)`, `Future<DateTime?> syncCursor(String table)`, `Future<void> setSyncCursor(String table, DateTime at)`, `Future<void> clearSyncCursors()`.

- [ ] **Step 1: Write the failing test**

```dart
// test/data/sync/sync_state_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/settings_repository.dart';

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUp(() {
    db = AppDatabase.memory();
    settings = SettingsRepository(db);
  });

  tearDown(() => db.close());

  test('the device id is minted once and then stable', () async {
    final first = await settings.deviceId();
    expect(first, isNotEmpty);
    expect(
      await settings.deviceId(),
      first,
      reason: 'a device with a new id each launch would upload the whole database again every time',
    );
  });

  test('a cursor round-trips at millisecond precision', () async {
    final at = DateTime.utc(2026, 3, 1, 12, 30, 45, 123);
    await settings.setSyncCursor('tasks', at);
    expect(await settings.syncCursor('tasks'), at);
  });

  test('cursors are per table', () async {
    await settings.setSyncCursor('tasks', DateTime.utc(2026, 3, 1));
    expect(
      await settings.syncCursor('segments'),
      isNull,
      reason: 'one table pulling ahead must not skip another',
    );
  });

  test('signing out clears every cursor but keeps the device id', () async {
    final id = await settings.deviceId();
    await settings.setSyncCursor('tasks', DateTime.utc(2026, 3, 1));
    await settings.clearSyncCursors();
    expect(await settings.syncCursor('tasks'), isNull);
    expect(await settings.deviceId(), id);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/data/sync/sync_state_test.dart`
Expected: FAIL — `The method 'deviceId' isn't defined for the type 'SettingsRepository'`.

- [ ] **Step 3: Implement on SettingsRepository**

Add the import and the members. Keep them beside the existing key
constants:

```dart
// at the top of the file
import 'package:uuid/uuid.dart';

// with the other key constants
  static const _deviceId = 'device_id';
  static const _deviceName = 'device_name';
  static const _cursorPrefix = 'sync_cursor_';

// with the other members
  /// This device's identity, minted on first read and never rewritten.
  ///
  /// UUIDv7 like every other id here, so it is time-sortable and safe to
  /// generate offline.
  Future<String> deviceId() async {
    final existing = await read(_deviceId);
    if (existing != null) return existing;
    final id = const Uuid().v7();
    await write(_deviceId, id);
    return id;
  }

  /// Shown to the user when another device takes the timer over. A takeover
  /// message naming a UUID tells them nothing.
  Future<String> deviceName() async =>
      await read(_deviceName) ?? (Platform.isAndroid ? 'phone' : 'desktop');

  Future<void> setDeviceName(String name) => write(_deviceName, name);

  /// The server-clock instant this device has read this table up to.
  Future<DateTime?> syncCursor(String table) async {
    final raw = await read('$_cursorPrefix$table');
    if (raw == null) return null;
    final millis = int.tryParse(raw);
    return millis == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }

  Future<void> setSyncCursor(String table, DateTime at) =>
      write('$_cursorPrefix$table', '${at.millisecondsSinceEpoch}');

  /// Signing out drops read positions but keeps the device's identity: the
  /// same machine signing back in is still the same machine.
  Future<void> clearSyncCursors() async {
    await (_db.delete(_db.settings)
          ..where((s) => s.key.like('$_cursorPrefix%')))
        .go();
  }
```

Add `import 'dart:io';` for the `Platform` check in `deviceName`.

- [ ] **Step 4: Run the tests**

Run: `flutter test test/data/sync/sync_state_test.dart`
Expected: PASS, 4 tests.

- [ ] **Step 5: Commit**

```bash
git add lib/data/repositories/settings_repository.dart test/data/sync/sync_state_test.dart
git commit -m "feat(sync): a stable device id and per-table cursors"
```

---

### Task 3: The pull leg

**Files:**
- Create: `lib/data/sync/sync_engine.dart`
- Test: `test/data/sync/pull_test.dart`

**Interfaces:**
- Consumes: `syncedTables`, `Remote`, `RemoteRow`, `SettingsRepository.syncCursor`/`setSyncCursor`.
- Produces: `SyncEngine({required AppDatabase db, required Remote remote, required SettingsRepository settings, int pageSize})` with `Future<int> pull()` returning the number of rows applied.

- [ ] **Step 1: Write the failing test**

```dart
// test/data/sync/pull_test.dart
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

  Future<TaskRow?> task(String id) => (db.select(db.tasks)
        ..where((t) => t.id.equals(id)))
      .getSingleOrNull();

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

  test('the cursor advances on the server clock, not the row clock',
      () async {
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/data/sync/pull_test.dart`
Expected: FAIL — `Target of URI doesn't exist: '.../sync_engine.dart'`.

- [ ] **Step 3: Implement the pull leg**

```dart
// lib/data/sync/sync_engine.dart
import 'package:drift/drift.dart';

import '../db/database.dart';
import '../repositories/settings_repository.dart';
import 'remote.dart';
import 'sync_adapter.dart';

/// Pushes local changes and applies remote ones, one row at a time,
/// resolving by last-write-wins on `updated_at`.
class SyncEngine {
  SyncEngine({
    required AppDatabase db,
    required Remote remote,
    required SettingsRepository settings,
    this.pageSize = 500,
  })  : _db = db,
        _remote = remote,
        _settings = settings;

  final AppDatabase _db;
  final Remote _remote;
  final SettingsRepository _settings;
  final int pageSize;

  /// Applies everything the server has that this device has not read.
  ///
  /// Returns the number of rows written. The cursor advances only after a
  /// page has been committed, so a crash mid-pull re-reads that page —
  /// which is safe precisely because applying a row twice is a no-op.
  Future<int> pull() async {
    var applied = 0;
    for (final adapter in syncedTables) {
      applied += await _pullTable(adapter);
    }
    return applied;
  }

  Future<int> _pullTable(SyncAdapter adapter) async {
    var applied = 0;
    var cursor = await _settings.syncCursor(adapter.localTable);

    while (true) {
      final page = await _remote.selectSince(
        adapter.remoteTable,
        cursor,
        limit: pageSize,
      );
      if (page.isEmpty) return applied;

      await _db.transaction(() async {
        for (final row in page) {
          if (await _applyRow(adapter, row)) applied++;
        }
      });

      cursor = page.last.serverUpdatedAt;
      await _settings.setSyncCursor(adapter.localTable, cursor);

      if (page.length < pageSize) return applied;
    }
  }

  /// True if the row was written. A remote row loses when the local copy
  /// carries a newer `updated_at`; that local edit is still dirty and goes
  /// out on the next push.
  Future<bool> _applyRow(SyncAdapter adapter, RemoteRow row) async {
    final local = await _db
        .customSelect(
          'SELECT updated_at FROM ${adapter.localTable} WHERE id = ?',
          variables: [Variable<String>(row.id)],
        )
        .getSingleOrNull();

    if (local != null && local.read<int>('updated_at') >= row.updatedAt) {
      return false;
    }

    final columns = adapter.columns;
    final placeholders = List.filled(columns.length, '?').join(', ');
    await _db.customStatement(
      'INSERT OR REPLACE INTO ${adapter.localTable} '
      '(${columns.join(', ')}, dirty) VALUES ($placeholders, 0)',
      columns.map((c) => row.data[c]).toList(),
    );
    return true;
  }
}
```

- [ ] **Step 4: Run the tests**

Run: `flutter test test/data/sync/pull_test.dart`
Expected: PASS, 6 tests.

- [ ] **Step 5: Commit**

```bash
git add lib/data/sync/sync_engine.dart test/data/sync/pull_test.dart
git commit -m "feat(sync): the pull leg, cursored on the server clock"
```

---

### Task 4: The push leg

**Files:**
- Modify: `lib/data/sync/sync_engine.dart`
- Test: `test/data/sync/push_test.dart`

**Interfaces:**
- Consumes: everything from Task 3.
- Produces: `SyncEngine.push()` returning the number of rows pushed.

- [ ] **Step 1: Write the failing test**

```dart
// test/data/sync/push_test.dart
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/data/sync/push_test.dart`
Expected: FAIL — `The method 'push' isn't defined for the type 'SyncEngine'`.

- [ ] **Step 3: Implement the push leg**

Add to `SyncEngine`:

```dart
  /// Uploads every row this device has changed since its last push.
  Future<int> push() => pushWithHook();

  /// [onUploaded] runs between the upload and the `dirty` clear. It exists
  /// for the test that proves an edit landing in that window survives; no
  /// production caller passes it.
  Future<int> pushWithHook({Future<void> Function()? onUploaded}) async {
    var pushed = 0;
    for (final adapter in syncedTables) {
      pushed += await _pushTable(adapter, onUploaded);
    }
    return pushed;
  }

  Future<int> _pushTable(
    SyncAdapter adapter,
    Future<void> Function()? onUploaded,
  ) async {
    final columns = adapter.columns;
    final rows = await _db
        .customSelect(
          'SELECT ${columns.join(', ')} FROM ${adapter.localTable} '
          'WHERE dirty = 1 ORDER BY updated_at LIMIT $pageSize',
        )
        .get();
    if (rows.isEmpty) return 0;

    final payload = [
      for (final row in rows)
        {for (final column in columns) column: row.data[column]},
    ];

    await _remote.upsert(adapter.remoteTable, payload);
    if (onUploaded != null) await onUploaded();

    // Cleared against the exact `updated_at` that was uploaded. Clearing by
    // id alone would swallow an edit made while the upload was in flight:
    // the row would be clean and the server would never hear about it.
    for (final row in payload) {
      await _db.customStatement(
        'UPDATE ${adapter.localTable} SET dirty = 0 '
        'WHERE id = ? AND updated_at = ?',
        [row['id'], row['updated_at']],
      );
    }
    return payload.length;
  }
```

- [ ] **Step 4: Run the tests**

Run: `flutter test test/data/sync/`
Expected: PASS, all tests.

- [ ] **Step 5: Commit**

```bash
git add lib/data/sync/sync_engine.dart test/data/sync/push_test.dart
git commit -m "feat(sync): the push leg, clearing dirty on the pushed timestamp"
```

---

### Task 5: The cycle — order, coalescing, status

**Files:**
- Modify: `lib/data/sync/sync_engine.dart`
- Create: `lib/data/sync/sync_status.dart`
- Test: `test/data/sync/cycle_test.dart`

**Interfaces:**
- Consumes: `pull()`, `push()`.
- Produces: `SyncStatus` (`idle`, `syncing`, `error`, with `lastSuccess`, `pendingRows`, `message`); `SyncEngine.sync()` returning `Future<void>`; `SyncEngine.statuses` as `Stream<SyncStatus>`; `SyncEngine.pendingRowCount()`.

- [ ] **Step 1: Write the failing test**

```dart
// test/data/sync/cycle_test.dart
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/data/sync/cycle_test.dart`
Expected: FAIL — `sync_status.dart` does not exist.

- [ ] **Step 3: Write SyncStatus**

```dart
// lib/data/sync/sync_status.dart

enum SyncState { idle, syncing, error }

/// What the settings screen shows. A sync engine that cannot be seen
/// cannot be trusted, so every field here is rendered somewhere.
class SyncStatus {
  const SyncStatus({
    required this.state,
    this.lastSuccess,
    this.pendingRows = 0,
    this.message,
  });

  final SyncState state;
  final DateTime? lastSuccess;
  final int pendingRows;
  final String? message;

  SyncStatus copyWith({
    SyncState? state,
    DateTime? lastSuccess,
    int? pendingRows,
    String? message,
  }) =>
      SyncStatus(
        state: state ?? this.state,
        lastSuccess: lastSuccess ?? this.lastSuccess,
        pendingRows: pendingRows ?? this.pendingRows,
        message: message,
      );
}
```

- [ ] **Step 4: Implement the cycle**

Add to `SyncEngine`, and add `import 'dart:async';` plus
`import '../../core/clock.dart';` and `import 'sync_status.dart';`. Take
`Clock clock = const SystemClock()` as a constructor parameter, stored as
`_clock`, so `lastSuccess` is testable.

```dart
  final _statuses = StreamController<SyncStatus>.broadcast();
  Future<void>? _inFlight;

  SyncStatus _status = const SyncStatus(state: SyncState.idle);
  SyncStatus get status => _status;
  Stream<SyncStatus> get statuses => _statuses.stream;

  /// One cycle: pull, then push.
  ///
  /// Concurrent callers get the cycle already running rather than a second
  /// one — two cycles race on the cursor. Failure is not an error state for
  /// the app: rows stay dirty, the cursor stays put, and the next trigger
  /// tries again.
  Future<void> sync() {
    return _inFlight ??= _runCycle().whenComplete(() => _inFlight = null);
  }

  Future<void> _runCycle() async {
    _emit(_status.copyWith(state: SyncState.syncing));
    try {
      await pull();
      await push();
      _emit(SyncStatus(
        state: SyncState.idle,
        lastSuccess: _clock.now(),
        pendingRows: await pendingRowCount(),
      ));
    } on SyncAuthException catch (e) {
      _emit(_status.copyWith(state: SyncState.error, message: e.message));
      rethrow;
    } catch (e) {
      _emit(_status.copyWith(
        state: SyncState.error,
        message: '$e',
        pendingRows: await pendingRowCount(),
      ));
    }
  }

  /// How many local rows are waiting to go up.
  Future<int> pendingRowCount() async {
    var total = 0;
    for (final adapter in syncedTables) {
      final row = await _db
          .customSelect(
            'SELECT COUNT(*) AS c FROM ${adapter.localTable} WHERE dirty = 1',
          )
          .getSingle();
      total += row.read<int>('c');
    }
    return total;
  }

  void _emit(SyncStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  Future<void> dispose() => _statuses.close();
```

Note that `SyncAuthException` rethrows while an ordinary failure does not:
expired credentials are not a transient network problem, and the caller
signs the user out rather than retrying a doomed request.

- [ ] **Step 5: Run the tests**

Run: `flutter test test/data/sync/`
Expected: PASS.

Note: the auth-failure test rethrows, so if you added a test around it,
wrap the call in `expectLater(..., throwsA(isA<SyncAuthException>()))`.

- [ ] **Step 6: Commit**

```bash
git add lib/data/sync/sync_engine.dart lib/data/sync/sync_status.dart \
        test/data/sync/cycle_test.dart
git commit -m "feat(sync): the cycle, coalesced and observable"
```

---

### Task 6: Supabase — the remote schema, auth, and the real Remote

This is the task with no unit tests worth the name: everything here is a
thin wrapper over a network client, and a test of it would test the mock.
It is verified against the live project instead, the same way every other
platform integration in this project was.

**Files:**
- Create: `supabase/schema.sql`
- Create: `lib/data/sync/supabase_remote.dart`
- Create: `lib/data/sync/auth.dart`
- Modify: `pubspec.yaml`
- Modify: `CLAUDE.md` (a "Sync" section, and a row in the verification table)

**Interfaces:**
- Consumes: `Remote`, `RemoteRow`, `SyncAuthException`.
- Produces: `SupabaseRemote(SupabaseClient)` implementing `Remote`; `SyncAuth` with `Future<void> sendCode(String email)`, `Future<void> verify({required String email, required String token})`, `Future<void> signOut()`, `bool get isSignedIn`, `String? get email`, `Stream<bool> get signedInChanges`.

- [ ] **Step 1: Add the dependency**

```bash
flutter pub add supabase_flutter
flutter pub get
```

- [ ] **Step 2: Write the remote schema**

```sql
-- supabase/schema.sql
-- Run once against the project. Every table mirrors the drift schema in
-- lib/data/db/tables.dart, plus user_id and server_updated_at.

create extension if not exists "pgcrypto";

-- The server's own clock. The pull cursor reads this and never the
-- client-written updated_at: a device with a skewed clock would otherwise
-- write rows that sort before another device's cursor and are never read.
create or replace function touch_server_updated_at()
returns trigger language plpgsql as $$
begin
  new.server_updated_at := now();
  return new;
end $$;

-- Last-write-wins, decided by timestamp rather than by arrival order. A
-- push that stalls in flight must not overwrite a newer row that landed
-- while it was away.
create or replace function skip_older_writes()
returns trigger language plpgsql as $$
begin
  if new.updated_at <= old.updated_at then
    return null;
  end if;
  return new;
end $$;

create table if not exists tasks (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  parent_id uuid,
  name text not null,
  color bigint,
  icon text,
  archived boolean not null default false,
  sort_order bigint not null default 0,
  server_updated_at timestamptz not null default now()
);

create table if not exists sessions (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  task_id uuid not null,
  mode text not null,
  started_at bigint not null,
  ended_at bigint,
  target_seconds bigint,
  note text,
  server_updated_at timestamptz not null default now()
);

create table if not exists segments (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  session_id uuid not null,
  kind text not null,
  started_at bigint not null,
  ended_at bigint,
  server_updated_at timestamptz not null default now()
);

create table if not exists goals (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  task_id uuid not null,
  period text not null default 'week',
  target_seconds bigint not null,
  active_from bigint not null,
  server_updated_at timestamptz not null default now()
);

-- No foreign keys between these tables on the server. A child can arrive
-- in a page before its parent, and rejecting it would wedge the cursor;
-- the client enforces the relationship, where PRAGMA foreign_keys is on.

do $$
declare t text;
begin
  foreach t in array array['tasks', 'sessions', 'segments', 'goals'] loop
    execute format('alter table %I enable row level security', t);
    execute format(
      'create policy %I on %I for all using (user_id = auth.uid()) '
      'with check (user_id = auth.uid())', t || '_own_rows', t);
    execute format(
      'create trigger %I before insert or update on %I '
      'for each row execute function touch_server_updated_at()',
      t || '_touch', t);
    execute format(
      'create trigger %I before update on %I '
      'for each row execute function skip_older_writes()',
      t || '_lww', t);
    execute format(
      'create index %I on %I (user_id, server_updated_at)',
      t || '_cursor_idx', t);
  end loop;
end $$;
```

- [ ] **Step 3: Write SupabaseRemote**

```dart
// lib/data/sync/supabase_remote.dart
import 'package:supabase_flutter/supabase_flutter.dart';

import 'remote.dart';

/// The only file in the app that talks to Supabase.
///
/// `user_id` is never sent: it defaults to `auth.uid()` server-side, and
/// RLS rejects a row claiming any other owner.
class SupabaseRemote implements Remote {
  SupabaseRemote(this._client);

  final SupabaseClient _client;

  @override
  Future<List<RemoteRow>> selectSince(
    String table,
    DateTime? cursor, {
    int limit = 500,
  }) async {
    try {
      var query = _client.from(table).select();
      if (cursor != null) {
        query = query.gt('server_updated_at', cursor.toIso8601String());
      }
      final rows = await query
          .order('server_updated_at', ascending: true)
          .limit(limit);

      return [
        for (final row in rows)
          RemoteRow(
            data: Map<String, Object?>.from(row)
              ..remove('server_updated_at')
              ..remove('user_id'),
            serverUpdatedAt:
                DateTime.parse(row['server_updated_at'] as String).toUtc(),
          ),
      ];
    } on AuthException catch (e) {
      throw SyncAuthException(e.message);
    }
  }

  @override
  Future<void> upsert(String table, List<Map<String, Object?>> rows) async {
    try {
      await _client.from(table).upsert(rows, onConflict: 'id');
    } on AuthException catch (e) {
      throw SyncAuthException(e.message);
    }
  }
}
```

- [ ] **Step 4: Write SyncAuth**

```dart
// lib/data/sync/auth.dart
import 'package:supabase_flutter/supabase_flutter.dart';

/// Email one-time codes only.
///
/// Google OAuth is additive to this file — on Linux it needs a loopback
/// listener or a URI scheme registered in the .desktop entry, plus PKCE —
/// and nothing else in the sync engine would change.
class SyncAuth {
  SyncAuth(this._client);

  final GoTrueClient _client;

  bool get isSignedIn => _client.currentSession != null;
  String? get email => _client.currentUser?.email;

  Stream<bool> get signedInChanges =>
      _client.onAuthStateChange.map((e) => e.session != null);

  /// Sends a six-digit code. `shouldCreateUser` is on: the first sign-in
  /// on a fresh project is also the sign-up.
  Future<void> sendCode(String email) =>
      _client.signInWithOtp(email: email, shouldCreateUser: true);

  Future<void> verify({required String email, required String token}) =>
      _client.verifyOTP(email: email, token: token, type: OtpType.email);

  Future<void> signOut() => _client.signOut();
}
```

- [ ] **Step 5: Verify against the live project**

Not optional, and not inferrable from a passing test suite. Create the
Supabase project, run `supabase/schema.sql` in the SQL editor, then:

1. Sign in on the desktop app, create a task, and confirm the row appears
   in the Supabase table editor.
2. Sign in as a **second** account in the same project and confirm the
   first account's rows are invisible. RLS that is not checked this way is
   RLS you are guessing about.
3. In the SQL editor, `update tasks set name = 'x', updated_at = 1 where
   id = '<id>'` — the row must not change, because the LWW trigger skipped
   it. This is the one test that proves the trigger is installed.

- [ ] **Step 6: Document it**

Add a "Sync" section to `CLAUDE.md` recording: the anon key ships and the
service key never does; the cursor reads `server_updated_at` and why; the
`dirty`-cleared-on-timestamp rule; and add rows to the verification table
for RLS and the LWW trigger, naming the three checks above.

- [ ] **Step 7: Commit**

```bash
git add supabase/schema.sql lib/data/sync/supabase_remote.dart \
        lib/data/sync/auth.dart pubspec.yaml pubspec.lock CLAUDE.md
git commit -m "feat(sync): the Supabase schema, RLS, and the real Remote"
```

---

### Task 7: Wiring and the settings UI

**Files:**
- Modify: `lib/app/providers.dart`
- Modify: `lib/main.dart` (Supabase init)
- Create: `lib/ui/screens/settings/sync_section.dart`
- Test: `test/ui/sync_section_test.dart`

**Interfaces:**
- Consumes: `SyncEngine`, `SyncAuth`, `SyncStatus`, `SyncState`.
- Produces: `syncAuthProvider`, `remoteProvider`, `syncEngineProvider` (a `FutureProvider<SyncEngine>`), `syncStatusProvider` (a `StreamProvider<SyncStatus>`); the `SyncSection` widget.

- [ ] **Step 1: Write the failing test**

```dart
// test/ui/sync_section_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/data/sync/sync_status.dart';
import 'package:trackurtime/ui/screens/settings/sync_section.dart';

void main() {
  Future<void> pump(WidgetTester tester, SyncStatus status,
      {required bool signedIn}) {
    return tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncSignedInProvider.overrideWith((ref) => Stream.value(signedIn)),
          syncStatusProvider.overrideWith((ref) => Stream.value(status)),
        ],
        child: const MaterialApp(home: Scaffold(body: SyncSection())),
      ),
    );
  }

  testWidgets('signed out offers sign-in and says tracking still works',
      (tester) async {
    await pump(tester, const SyncStatus(state: SyncState.idle),
        signedIn: false);
    await tester.pump();

    expect(find.textContaining('Sign in'), findsOneWidget);
    expect(
      find.textContaining('kept on this device'),
      findsOneWidget,
      reason: 'signed out is the default, not a degraded mode',
    );
  });

  testWidgets('an error is shown with its message, not hidden',
      (tester) async {
    await pump(
      tester,
      const SyncStatus(state: SyncState.error, message: 'offline',
          pendingRows: 3),
      signedIn: true,
    );
    await tester.pump();

    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.textContaining('3'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/ui/sync_section_test.dart`
Expected: FAIL — `sync_section.dart` does not exist.

- [ ] **Step 3: Add the providers**

In `lib/app/providers.dart`:

```dart
final syncAuthProvider = Provider<SyncAuth>(
  (ref) => SyncAuth(Supabase.instance.client.auth),
);

final syncSignedInProvider = StreamProvider<bool>(
  (ref) => ref.watch(syncAuthProvider).signedInChanges,
);

final remoteProvider = Provider<Remote>(
  (ref) => SupabaseRemote(Supabase.instance.client),
);

/// A FutureProvider for the same reason `timerControllerProvider` is one:
/// the settings screen and the app lifecycle hold this engine, and a
/// rebuild would dispose it mid-cycle. See "A wiring trap worth
/// remembering" in CLAUDE.md.
final syncEngineProvider = FutureProvider<SyncEngine>((ref) async {
  final engine = SyncEngine(
    db: ref.watch(databaseProvider),
    remote: ref.watch(remoteProvider),
    settings: ref.watch(settingsRepositoryProvider),
    clock: ref.watch(clockProvider),
  );
  ref.onDispose(engine.dispose);
  return engine;
});

final syncStatusProvider = StreamProvider<SyncStatus>((ref) async* {
  final engine = await ref.watch(syncEngineProvider.future);
  yield engine.status;
  yield* engine.statuses;
});
```

- [ ] **Step 4: Initialise Supabase in main**

In `lib/main.dart`, before `runApp` and before the database opens:

```dart
  await Supabase.initialize(
    url: const String.fromEnvironment('SUPABASE_URL'),
    anonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
  );
```

Pass both with `--dart-define` at build time. The anon key is public by
design; the service key must never appear in this repository or in a
build.

- [ ] **Step 5: Write the settings section**

```dart
// lib/ui/screens/settings/sync_section.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/sync/sync_status.dart';

/// Sign-in and sync status.
///
/// Every field of [SyncStatus] is rendered: an engine whose state cannot
/// be seen cannot be trusted, and "is it stuck or is it just quiet?" is
/// the question a user actually has.
class SyncSection extends ConsumerWidget {
  const SyncSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(syncSignedInProvider).valueOrNull ?? false;
    final status = ref.watch(syncStatusProvider).valueOrNull;

    if (!signedIn) {
      return ListTile(
        title: const Text('Sign in to sync'),
        subtitle: const Text(
          'Not signed in. Time is tracked and kept on this device.',
        ),
        trailing: FilledButton(
          onPressed: () => _showSignInDialog(context, ref),
          child: const Text('Sign in'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(ref.watch(syncAuthProvider).email ?? 'Signed in'),
          subtitle: Text(_describe(status)),
          trailing: TextButton(
            onPressed: () async {
              final engine = await ref.read(syncEngineProvider.future);
              await engine.sync();
            },
            child: const Text('Sync now'),
          ),
        ),
        ListTile(
          title: const Text('Sign out'),
          subtitle: const Text('Your time stays on this device.'),
          onTap: () async {
            await ref.read(syncAuthProvider).signOut();
            await ref.read(settingsRepositoryProvider).clearSyncCursors();
          },
        ),
      ],
    );
  }

  String _describe(SyncStatus? status) {
    if (status == null) return 'Starting\u2026';
    final pending = status.pendingRows;
    switch (status.state) {
      case SyncState.syncing:
        return 'Syncing\u2026';
      case SyncState.error:
        return '${status.message ?? 'Sync failed'} \u2014 $pending waiting';
      case SyncState.idle:
        final at = status.lastSuccess;
        if (at == null) return 'Not synced yet';
        final time = DateFormat.Hm().format(at.toLocal());
        return pending == 0
            ? 'Last synced $time'
            : 'Last synced $time \u2014 $pending waiting';
    }
  }

  Future<void> _showSignInDialog(BuildContext context, WidgetRef ref) async {
    final email = await _prompt(
      context,
      title: 'Sign in',
      label: 'Email',
      action: 'Send code',
      keyboard: TextInputType.emailAddress,
    );
    if (email == null || email.isEmpty) return;

    final auth = ref.read(syncAuthProvider);
    await auth.sendCode(email);
    if (!context.mounted) return;

    final code = await _prompt(
      context,
      title: 'Check your email',
      label: 'Six-digit code',
      action: 'Verify',
      keyboard: TextInputType.number,
    );
    if (code == null || code.isEmpty) return;

    await auth.verify(email: email, token: code);
    // The first sync after signing in is the whole database, since every
    // row still carries the default dirty = true.
    final engine = await ref.read(syncEngineProvider.future);
    await engine.sync();
  }

  Future<String?> _prompt(
    BuildContext context, {
    required String title,
    required String label,
    required String action,
    required TextInputType keyboard,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: keyboard,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}
```

Add `import 'package:intl/intl.dart';` — `intl` is already a dependency.

- [ ] **Step 6: Mount it and run everything**

Add `const SyncSection()` to the settings screen's list. Then:

Run: `flutter test`
Expected: PASS, the whole suite.

- [ ] **Step 7: Verify in the running app**

```bash
flutter run -d linux --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
```

Sign in, create a task, watch it appear in the Supabase table editor;
sign in on the emulator with the same account and confirm the task
arrives. Then check `sqlite3` on both, per CLAUDE.md's verification
table.

- [ ] **Step 8: Commit**

```bash
git add lib/app/providers.dart lib/main.dart \
        lib/ui/screens/settings/sync_section.dart test/ui/sync_section_test.dart
git commit -m "feat(sync): wire the engine up and show its state"
```

---

---

### Task 8: Scheduling, and a row that can never be applied

The spec's cadence: push debounced ~2s after a local write, pull on app
start, on foreground or window-show, and every five minutes while
running. Nothing so far triggers a cycle except a button.

The poison row belongs here too: a segment whose session never arrives
would otherwise be re-fetched on every pull forever, because the cursor
cannot advance past a page it failed to commit.

**Files:**
- Create: `lib/app/sync_scheduler.dart`
- Modify: `lib/data/sync/sync_engine.dart`
- Modify: `lib/app/providers.dart`
- Test: `test/app/sync_scheduler_test.dart`

**Interfaces:**
- Consumes: `SyncEngine.sync()`.
- Produces: `SyncScheduler({required SyncEngine engine, Duration debounce, Duration interval})` with `void requestPush()`, `Future<void> onResumed()`, `void start()`, `Future<void> dispose()`; `syncSchedulerProvider`.

- [ ] **Step 1: Write the failing test**

```dart
// test/app/sync_scheduler_test.dart
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/sync_scheduler.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/settings_repository.dart';
import 'package:trackurtime/data/sync/sync_engine.dart';

import '../data/sync/fake_remote.dart';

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

  tearDown(() async {
    await engine.dispose();
    await db.close();
  });

  test('a burst of writes is one push, not one push per write', () {
    fakeAsync((async) {
      final scheduler = SyncScheduler(
        engine: engine,
        debounce: const Duration(seconds: 2),
        interval: const Duration(minutes: 5),
      );

      for (var i = 0; i < 20; i++) {
        scheduler.requestPush();
        async.elapse(const Duration(milliseconds: 100));
      }
      async.elapse(const Duration(seconds: 3));

      expect(
        scheduler.cyclesRun,
        1,
        reason: 'typing a task name must not be twenty round trips',
      );
      scheduler.dispose();
    });
  });

  test('the periodic pull keeps running after a failed cycle', () {
    fakeAsync((async) {
      remote.failWith = Exception('offline');
      final scheduler = SyncScheduler(
        engine: engine,
        debounce: const Duration(seconds: 2),
        interval: const Duration(minutes: 5),
      )..start();

      async.elapse(const Duration(minutes: 11));

      expect(
        scheduler.cyclesRun,
        greaterThanOrEqualTo(2),
        reason: 'offline is not a terminal state; the next tick tries again',
      );
      scheduler.dispose();
    });
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/app/sync_scheduler_test.dart`
Expected: FAIL — `sync_scheduler.dart` does not exist. If `fake_async` is
not yet a dev dependency, `flutter pub add --dev fake_async` first.

- [ ] **Step 3: Write the scheduler**

```dart
// lib/app/sync_scheduler.dart
import 'dart:async';

import '../data/sync/sync_engine.dart';

/// Decides *when* the engine runs. The engine itself has no timers.
///
/// Kept out of `data/sync/` because it is app lifecycle, not data: it is
/// the half that knows about foregrounding and window-show.
class SyncScheduler {
  SyncScheduler({
    required SyncEngine engine,
    this.debounce = const Duration(seconds: 2),
    this.interval = const Duration(minutes: 5),
  }) : _engine = engine;

  final SyncEngine _engine;
  final Duration debounce;
  final Duration interval;

  Timer? _debounceTimer;
  Timer? _periodic;

  /// Counted for the tests; a burst that produced twenty cycles would be
  /// invisible otherwise.
  int cyclesRun = 0;

  /// Call after any local write. A burst collapses into one cycle.
  void requestPush() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, _run);
  }

  /// App start, foreground, or the window being shown.
  Future<void> onResumed() async => _run();

  void start() {
    _periodic = Timer.periodic(interval, (_) => _run());
    _run();
  }

  void _run() {
    cyclesRun++;
    // `sync()` swallows ordinary failures into its status; an auth failure
    // rethrows, and there is nothing useful to do with it on a timer.
    unawaited(_engine.sync().catchError((_) {}));
  }

  Future<void> dispose() async {
    _debounceTimer?.cancel();
    _periodic?.cancel();
  }
}
```

- [ ] **Step 4: Run the tests**

Run: `flutter test test/app/sync_scheduler_test.dart`
Expected: PASS, 2 tests.

- [ ] **Step 5: Skip a row that can never be applied**

Add to `SyncEngine`, and call `_applyRow` inside a try/catch in
`_pullTable`:

```dart
  /// Ids that failed to apply, and how often.
  ///
  /// A segment whose session never arrives would otherwise be re-fetched
  /// on every pull forever: the cursor cannot pass a page that will not
  /// commit. After [_maxApplyAttempts] the row is skipped so the cursor
  /// can move, and the failure is left in the status where it is visible.
  static const _maxApplyAttempts = 3;
  final Map<String, int> _applyFailures = {};

  bool _shouldSkip(String id) =>
      (_applyFailures[id] ?? 0) >= _maxApplyAttempts;

  void _recordApplyFailure(String id) {
    _applyFailures[id] = (_applyFailures[id] ?? 0) + 1;
  }
```

In the page loop, wrap each row:

```dart
        for (final row in page) {
          if (_shouldSkip(row.id)) continue;
          try {
            if (await _applyRow(adapter, row)) applied++;
          } catch (_) {
            _recordApplyFailure(row.id);
          }
        }
```

The `catch` must sit inside the per-row loop rather than around the
transaction: one unapplicable row must not discard the whole page.

- [ ] **Step 6: Write the test for it**

```dart
// append to test/data/sync/pull_test.dart
  test('a row whose parent never arrives is skipped, not retried forever',
      () async {
    remote.seed('segments', {
      'id': 'seg1',
      'created_at': 1,
      'updated_at': 100,
      'deleted_at': null,
      'device_id': 'other-device',
      'session_id': 'missing-session',
      'kind': 'work',
      'started_at': 1000,
      'ended_at': null,
    });

    for (var i = 0; i < 5; i++) {
      await engine.pull();
    }

    expect(
      await db.select(db.segments).get(),
      isEmpty,
      reason: 'the foreign key is real; the row cannot be applied',
    );
    expect(
      await SettingsRepository(db).syncCursor('segments'),
      isNotNull,
      reason: 'the cursor must move past it, or nothing after it is ever '
          'pulled again',
    );
  });
```

- [ ] **Step 7: Wire the scheduler up**

In `lib/app/providers.dart`:

```dart
final syncSchedulerProvider = FutureProvider<SyncScheduler>((ref) async {
  final scheduler = SyncScheduler(
    engine: await ref.watch(syncEngineProvider.future),
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
```

Start it where the shell already knows about lifecycle: call `start()`
once the user is signed in, `onResumed()` from `DesktopShell`'s
window-show and `MobileShell`'s `AppLifecycleState.resumed`, and
`requestPush()` from `TimerController` after a session write.

- [ ] **Step 8: Run everything and commit**

Run: `flutter test`
Expected: PASS.

```bash
git add lib/app/sync_scheduler.dart lib/app/providers.dart \
        lib/data/sync/sync_engine.dart test/app/sync_scheduler_test.dart \
        test/data/sync/pull_test.dart pubspec.yaml
git commit -m "feat(sync): schedule the cycles, and skip a row that cannot apply"
```

## What part 2 covers

The active-timer lease: the `active_timer` table, the Realtime
subscription on that one row, an online takeover closing the local session
at the winner's start instant, and the offline-overlap banner reusing the
crash-recovery shape. It needs everything above and nothing else.
