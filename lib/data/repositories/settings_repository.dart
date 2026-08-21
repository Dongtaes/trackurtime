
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
}
