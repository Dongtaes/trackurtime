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
