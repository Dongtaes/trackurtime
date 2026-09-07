
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/clock.dart';
import '../../core/timer/pomodoro_config.dart';
import '../db/database.dart';

/// Device-local preferences. Not synced: the idle threshold and hotkey belong
/// to the machine, not the account.
class SettingsRepository {
  SettingsRepository(this._db, {Clock clock = const SystemClock()})
      : _clock = clock;

  final AppDatabase _db;
  final Clock _clock;

  static const _idleThreshold = 'idle_threshold_seconds';
  static const _idleEnabled = 'idle_enabled';
  static const _pomodoroWork = 'pomodoro_work_seconds';
  static const _pomodoroBreak = 'pomodoro_break_seconds';
  static const _pomodoroLongBreak = 'pomodoro_long_break_seconds';
  static const _pomodoroPerLongBreak = 'pomodoro_phases_per_long_break';
  static const _closeToTray = 'close_to_tray';
  static const _hotkey = 'global_hotkey';
  static const _themeMode = 'theme_mode';
  static const _firstWeekday = 'first_weekday';
  static const _deviceId = 'device_id';
  static const _deviceName = 'device_name';
  static const _cursorPrefix = 'sync_cursor_';

  Future<String?> read(String key) async {
    final row = await (_db.select(_db.settings)
          ..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> write(String key, String value) async {
    await _db.into(_db.settings).insertOnConflictUpdate(
          SettingRow(
            key: key,
            value: value,
            updatedAt: _clock.now().millisecondsSinceEpoch,
          ),
        );
  }

  Future<int> _int(String key, int fallback) async {
    final raw = await read(key);
    return raw == null ? fallback : (int.tryParse(raw) ?? fallback);
  }

  Future<bool> _bool(String key, {required bool fallback}) async {
    final raw = await read(key);
    return raw == null ? fallback : raw == 'true';
  }

  Future<PomodoroConfig> pomodoroConfig() async => PomodoroConfig(
        workLength: Duration(seconds: await _int(_pomodoroWork, 25 * 60)),
        breakLength: Duration(seconds: await _int(_pomodoroBreak, 5 * 60)),
        longBreakLength:
            Duration(seconds: await _int(_pomodoroLongBreak, 15 * 60)),
        workPhasesPerLongBreak: await _int(_pomodoroPerLongBreak, 4),
      );

  Future<void> savePomodoroConfig(PomodoroConfig config) async {
    await write(_pomodoroWork, '${config.workLength.inSeconds}');
    await write(_pomodoroBreak, '${config.breakLength.inSeconds}');
    await write(_pomodoroLongBreak, '${config.longBreakLength.inSeconds}');
    await write(_pomodoroPerLongBreak, '${config.workPhasesPerLongBreak}');
  }

  Future<Duration> idleThreshold() async =>
      Duration(seconds: await _int(_idleThreshold, 5 * 60));

  Future<void> saveIdleThreshold(Duration value) =>
      write(_idleThreshold, '${value.inSeconds}');

  Future<bool> idleDetectionEnabled() =>
      _bool(_idleEnabled, fallback: true);

  Future<void> saveIdleDetectionEnabled(bool value) =>
      write(_idleEnabled, '$value');

  Future<bool> closeToTray() => _bool(_closeToTray, fallback: true);

  Future<void> saveCloseToTray(bool value) => write(_closeToTray, '$value');

  Future<String> hotkey() async => await read(_hotkey) ?? 'control+alt+t';

  Future<void> saveHotkey(String value) => write(_hotkey, value);

  Future<String> themeMode() async => await read(_themeMode) ?? 'system';

  Future<void> saveThemeMode(String value) => write(_themeMode, value);

  Future<int> firstWeekday() => _int(_firstWeekday, DateTime.monday);

  Future<void> saveFirstWeekday(int value) => write(_firstWeekday, '$value');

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
          ..where((s) =>
              (s.key as Expression<String>).like('$_cursorPrefix%')))
        .go();
  }
}
