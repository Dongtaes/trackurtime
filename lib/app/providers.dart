import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/reporting/aggregator.dart';
import '../core/entities/goal.dart';
import '../core/entities/task_node.dart';
import '../core/reporting/local_calendar.dart';
import '../core/reporting/time_report.dart';
import '../core/timer/pomodoro_config.dart';
import '../data/db/database.dart';
import '../data/repositories/goal_repository.dart';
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

/// Async, and deliberately so. Building the controller synchronously while
/// watching asynchronous settings and idle-monitor providers meant every one
/// of those resolving rebuilt this provider, disposing a controller that the
/// tray and the socket were still holding -- mid-session. Awaiting the
/// dependencies means the controller is constructed once, with real values,
/// and only rebuilds if the settings genuinely change.
final timerControllerProvider = FutureProvider<TimerController>((ref) async {
  final settings = await ref.watch(timerSettingsProvider.future);
  final idleMonitor = await ref.watch(idleMonitorProvider.future);

  final controller = TimerController(
    sessions: ref.watch(sessionRepositoryProvider),
    idleMonitor: idleMonitor,
    clock: ref.watch(clockProvider),
    pomodoro: settings.pomodoro,
    idleThreshold: settings.idleThreshold,
    idleDetectionEnabled: settings.idleDetectionEnabled,
  );

  ref.onDispose(controller.dispose);
  return controller;
});

/// The live timer state, refreshed every tick.
final timerStateProvider = StreamProvider<TimerUiState>((ref) async* {
  final controller = await ref.watch(timerControllerProvider.future);
  yield controller.state;
  yield* controller.states;
});

/// The task forest, rebuilt whenever any task changes.
final taskTreeProvider = StreamProvider((ref) {
  return ref.watch(taskRepositoryProvider).watchTree();
});

/// Which week the reports screen is showing: 0 is this week, -1 last week.
final weekOffsetProvider = StateProvider<int>((ref) => 0);

/// The window the report covers, as `[from, to)` in UTC instants.
final weekWindowProvider = Provider<({DateTime from, DateTime to})>((ref) {
  final calendar = ref.watch(calendarProvider);
  final clock = ref.watch(clockProvider);
  final offset = ref.watch(weekOffsetProvider);

  var from = calendar.startOfWeek(clock.now());
  // Stepping a day at a time through the calendar rather than adding
  // Duration(days: 7): a DST week is 167 or 169 hours long, and a fixed
  // arithmetic jump would drift the window off the local midnight boundary.
  for (var i = 0; i < offset.abs() * 7; i++) {
    from = offset < 0
        ? calendar.startOfDay(from.subtract(const Duration(hours: 12)))
        : calendar.startOfNextDay(from);
  }

  var to = from;
  for (var i = 0; i < 7; i++) {
    to = calendar.startOfNextDay(to);
  }

  return (from: from, to: to);
});

/// Changes when the report would actually look different: a session starting,
/// pausing or stopping, or another minute of tracked time accruing.
///
/// The report must NOT depend on `timerStateProvider` directly. That emits
/// every second, and a dependency change makes Riverpod reload the provider,
/// which paints a loading state over a screen full of numbers -- once a
/// second, which reads as flicker. Nothing on the report is finer-grained
/// than a minute anyway.
final reportRevisionProvider = Provider<String>((ref) {
  final state = ref.watch(timerStateProvider).valueOrNull;
  final session = state?.session;

  return [
    session?.id,
    session?.segments.length,
    session?.endedAt?.millisecondsSinceEpoch,
    state?.worked.inMinutes,
  ].join('|');
});

/// The week's report, recomputed when [reportRevisionProvider] changes, so a
/// running session's time appears as it accrues without redrawing constantly.
final weekReportProvider = FutureProvider<TimeReport>((ref) async {
  final window = ref.watch(weekWindowProvider);

  ref.watch(reportRevisionProvider);

  final segments = await ref
      .watch(sessionRepositoryProvider)
      .segmentsOverlapping(window.from, window.to);

  return ref.watch(aggregatorProvider).report(
        segments,
        now: ref.watch(clockProvider).now(),
        from: window.from,
        to: window.to,
      );
});

/// Per-task totals including descendants, which is what a parent row shows.
final weekTotalsByTaskProvider = FutureProvider<Map<String, Totals>>((ref) async {
  final report = await ref.watch(weekReportProvider.future);
  final tree = ref.watch(taskTreeProvider).valueOrNull ?? const <TaskNode>[];

  return ref.watch(aggregatorProvider).rollUp(report.directByTask, tree);
});

final goalRepositoryProvider = Provider<GoalRepository>(
  (ref) => GoalRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Goal progress for the week on screen, measured against subtree totals so a
/// goal on Study is met by time logged against Math.
final weekGoalsProvider = FutureProvider<List<GoalProgress>>((ref) async {
  final goals = await ref.watch(goalRepositoryProvider).active(
        asOf: ref.watch(weekWindowProvider).to,
      );
  if (goals.isEmpty) return const [];

  final totals = await ref.watch(weekTotalsByTaskProvider.future);

  return [
    for (final goal in goals)
      GoalProgress(
        goal: goal,
        worked: (totals[goal.taskId] ?? const Totals()).worked,
      ),
  ];
});
