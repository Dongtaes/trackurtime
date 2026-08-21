import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/reporting/aggregator.dart';
import '../core/reporting/local_calendar.dart';
import '../core/timer/pomodoro_config.dart';
import '../data/db/database.dart';
import '../data/repositories/session_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/task_repository.dart';
import '../platform/idle/idle_monitor.dart';
import 'timer_controller.dart';

/// Overridden in `main` with the opened database, and in tests with an
/// in-memory one.
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('databaseProvider must be overridden'),
);

final clockProvider = Provider<Clock>((ref) => const SystemClock());

final calendarProvider =
    Provider<LocalCalendar>((ref) => const SystemCalendar());

final aggregatorProvider = Provider<Aggregator>(
  (ref) => Aggregator(calendar: ref.watch(calendarProvider)),
);

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

final sessionRepositoryProvider = Provider<SessionRepository>(
  (ref) => SessionRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

// Async because picking the monitor may involve a D-Bus round trip to Mutter
// (the Wayland path). Callers that cannot wait should treat a pending value as
// NoIdleMonitor: idle detection is a convenience, never a gate on tracking.
final idleMonitorProvider = FutureProvider<IdleMonitor>((ref) async {
  final monitor = await createIdleMonitor();
  ref.onDispose(monitor.dispose);
  return monitor;
});

/// Settings loaded once at startup; the controller is rebuilt when they change.
final timerSettingsProvider = FutureProvider<TimerSettings>((ref) async {
  final settings = ref.watch(settingsRepositoryProvider);
  return TimerSettings(
    pomodoro: await settings.pomodoroConfig(),
    idleThreshold: await settings.idleThreshold(),
    idleDetectionEnabled: await settings.idleDetectionEnabled(),
  );
});

class TimerSettings {
  const TimerSettings({
    required this.pomodoro,
    required this.idleThreshold,
    required this.idleDetectionEnabled,
  });

  final PomodoroConfig pomodoro;
  final Duration idleThreshold;
  final bool idleDetectionEnabled;
}

final timerControllerProvider = Provider<TimerController>((ref) {
  final settings = ref.watch(timerSettingsProvider).valueOrNull;

  final controller = TimerController(
    sessions: ref.watch(sessionRepositoryProvider),
    idleMonitor:
        ref.watch(idleMonitorProvider).valueOrNull ?? const NoIdleMonitor(),
    clock: ref.watch(clockProvider),
    pomodoro: settings?.pomodoro ?? const PomodoroConfig(),
    idleThreshold: settings?.idleThreshold ?? const Duration(minutes: 5),
    idleDetectionEnabled: settings?.idleDetectionEnabled ?? true,
  );

  ref.onDispose(controller.dispose);
  return controller;
});

/// The live timer state, refreshed every tick.
final timerStateProvider = StreamProvider<TimerUiState>((ref) {
  final controller = ref.watch(timerControllerProvider);
  return controller.states;
});

/// The task forest, rebuilt whenever any task changes.
final taskTreeProvider = StreamProvider((ref) {
  return ref.watch(taskRepositoryProvider).watchTree();
});
