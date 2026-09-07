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
