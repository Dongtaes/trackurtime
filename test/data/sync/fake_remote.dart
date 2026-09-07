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
