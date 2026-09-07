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
      reason: 'a device with a new id each launch would upload the whole '
          'database again every time',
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
