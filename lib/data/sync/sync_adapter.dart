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
