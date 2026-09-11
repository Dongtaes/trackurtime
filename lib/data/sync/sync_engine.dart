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
