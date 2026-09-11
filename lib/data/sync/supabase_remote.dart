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
      final rows =
          await query.order('server_updated_at', ascending: true).limit(limit);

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
