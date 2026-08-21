import 'package:drift/drift.dart';

/// Columns every synced row carries.
///
/// Rows are never hard-deleted: [deletedAt] is a tombstone, so a delete on one
/// device propagates instead of being resurrected by the next pull. [dirty]
/// marks rows the local device has changed since its last successful push.
mixin SyncColumns on Table {
  TextColumn get id => text()();

  /// UTC milliseconds.
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  /// Which device last wrote this row. Diagnostic only; conflict resolution
  /// uses [updatedAt].
  TextColumn get deviceId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A node in the task tree, at any depth.
///
/// [parentId] is a plain adjacency list; subtree rollups use a recursive CTE
/// rather than a closure table, which is ample at personal-data scale and
/// keeps writes to a single row.
@DataClassName('TaskRow')
class Tasks extends Table with SyncColumns {
  TextColumn get parentId => text().nullable()();
  TextColumn get name => text().withLength(min: 1, max: 200)();

  /// ARGB. Null inherits from the nearest ancestor that sets one.
  IntColumn get color => integer().nullable()();
  TextColumn get icon => text().nullable()();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

@DataClassName('SessionRow')
class Sessions extends Table with SyncColumns {
  TextColumn get taskId => text()();

  /// `stopwatch` | `countdown` | `pomodoro`.
  TextColumn get mode => text()();
  IntColumn get startedAt => integer()();
  IntColumn get endedAt => integer().nullable()();
  IntColumn get targetSeconds => integer().nullable()();
  TextColumn get note => text().nullable()();
}

/// The atomic unit of tracked time. Focused time is the sum of `work` rows.
@DataClassName('SegmentRow')
class Segments extends Table with SyncColumns {
  TextColumn get sessionId => text()();

  /// `work` | `breakTime` | `idle`.
  TextColumn get kind => text()();
  IntColumn get startedAt => integer()();
  IntColumn get endedAt => integer().nullable()();
}

@DataClassName('GoalRow')
class Goals extends Table with SyncColumns {
  TextColumn get taskId => text()();

  /// `week` for now; the column exists so `day` and `month` need no migration.
  TextColumn get period => text().withDefault(const Constant('week'))();
  IntColumn get targetSeconds => integer()();
  IntColumn get activeFrom => integer()();
}

/// Key/value application settings. Local to the device, so no sync columns.
@DataClassName('SettingRow')
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {key};
}
