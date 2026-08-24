import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/screens/tracker/tracker_screen.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.memory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        // The real monitor probes X11 and then D-Bus. That is platform I/O
        // with no place in a widget test, and while it is outstanding the
        // controller has not been built, so the screen shows a spinner that
        // pumpAndSettle waits on forever.
        idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> pumpTracker(WidgetTester tester) async {
    // Resolve the controller before the first frame, mirroring main(), which
    // awaits it before runApp.
    await container.read(timerControllerProvider.future);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: TrackerScreen())),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('says nothing is running before anything has started', (
    tester,
  ) async {
    await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTracker(tester);

    expect(find.text('Nothing running'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);
  });

  testWidgets('an empty task tree offers a way out instead of a zeroed clock', (
    tester,
  ) async {
    await pumpTracker(tester);

    expect(find.byKey(const Key('tracker-empty')), findsOneWidget);
    expect(
      find.text('00:00:00'),
      findsNothing,
      reason: 'a clock with no task behind it reads as a broken app',
    );
    expect(
      find.byKey(const Key('tracker-empty-new-task')),
      findsOneWidget,
      reason: 'the first run has to lead somewhere from the screen it opens on',
    );
  });

  testWidgets('the empty state creates a task and starts tracking it', (
    tester,
  ) async {
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('tracker-empty-new-task')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('task-name-field')), 'Math');
    await tester.tap(find.byKey(const Key('task-name-save')));
    await tester.pumpAndSettle();

    expect(find.text('Math'), findsWidgets);
    expect(
      find.byKey(const Key('toggle')),
      findsOneWidget,
      reason: 'the new task is running, so there is something to pause',
    );
  });

  testWidgets('picking Pomodoro starts a Pomodoro and shows the phase',
      (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Pomodoro'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('start-${task.id}')));
    await tester.pumpAndSettle();

    final state = container.read(timerStateProvider).value!;
    expect(state.session!.mode, TimerMode.pomodoro);
    expect(find.byKey(const Key('pomodoro-phase')), findsOneWidget);
    expect(find.text('Focus'), findsOneWidget,
        reason: 'a Pomodoro that looks like a stopwatch tells the user '
            'nothing about when the break arrives');
  });

  testWidgets('countdown asks for a target before it starts', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('start-${task.id}')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('countdown-field')), '45m');
    await tester.tap(find.byKey(const Key('countdown-start')));
    await tester.pumpAndSettle();

    final state = container.read(timerStateProvider).value!;
    expect(state.session!.mode, TimerMode.countdown);
    expect(state.session!.target, const Duration(minutes: 45));
  });

  testWidgets('cancelling the countdown dialog starts nothing', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('start-${task.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(container.read(timerStateProvider).value!.isIdle, isTrue,
        reason: 'falling back to a stopwatch would track something the user '
            'did not ask for');
  });

  testWidgets('a duration that does not parse is refused, not guessed at',
      (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('start-${task.id}')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('countdown-field')), '25mx');
    await tester.tap(find.byKey(const Key('countdown-start')));
    await tester.pumpAndSettle();

    expect(find.text('Try 25m, 90s or 1h30m.'), findsOneWidget);
    expect(container.read(timerStateProvider).value!.isIdle, isTrue);
  });

  testWidgets('the Pomodoro lengths can be edited and are persisted',
      (tester) async {
    await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Pomodoro'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pomodoro-settings-button')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pomodoro-work')), '50m');
    await tester.enterText(find.byKey(const Key('pomodoro-break')), '10m');
    await tester.tap(find.byKey(const Key('pomodoro-save')));
    await tester.pumpAndSettle();

    final saved =
        await container.read(settingsRepositoryProvider).pomodoroConfig();
    expect(saved.workLength, const Duration(minutes: 50));
    expect(saved.breakLength, const Duration(minutes: 10));
  });

  testWidgets('nonsense lengths are refused rather than defaulted',
      (tester) async {
    await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.text('Pomodoro'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pomodoro-settings-button')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pomodoro-work')), 'soon');
    await tester.tap(find.byKey(const Key('pomodoro-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pomodoro-settings')), findsOneWidget,
        reason: 'a zero-length phase would spin the machine through phases as '
            'fast as it ticks');
    final saved =
        await container.read(settingsRepositoryProvider).pomodoroConfig();
    expect(saved.workLength, const Duration(minutes: 25));
  });

  testWidgets('hides the controls when there is nothing to control', (
    tester,
  ) async {
    await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTracker(tester);

    expect(find.byKey(const Key('toggle')), findsNothing);
    expect(
      find.byKey(const Key('stop')),
      findsNothing,
      reason: 'a Stop button that stops nothing invites a confused click',
    );
  });

  testWidgets('starting a task from the picker runs it', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await pumpTracker(tester);

    await tester.tap(find.byKey(Key('start-${task.id}')));
    await tester.pumpAndSettle();

    expect(find.text('Math'), findsWidgets);
    expect(find.byKey(const Key('toggle')), findsOneWidget);

    final controller = await container.read(timerControllerProvider.future);
    expect(controller.state.isRunning, isTrue);
  });

  testWidgets('pausing and resuming from the buttons drives the timer', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('toggle')));
    await tester.pumpAndSettle();

    expect(controller.state.isPaused, isTrue);
    expect(find.text('Resume'), findsOneWidget);

    await tester.tap(find.byKey(const Key('toggle')));
    await tester.pumpAndSettle();

    expect(controller.state.isRunning, isTrue);
    expect(find.text('Pause'), findsOneWidget);
  });

  testWidgets('stopping returns the screen to its idle state', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('stop')));
    await tester.pumpAndSettle();

    expect(find.text('Nothing running'), findsOneWidget);
    expect(controller.state.isIdle, isTrue);
  });

  testWidgets('a countdown shows time remaining, not time elapsed', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(
      task.id,
      mode: TimerMode.countdown,
      target: const Duration(minutes: 25),
    );
    await pumpTracker(tester);

    final shown = tester.widget<Text>(find.byKey(const Key('elapsed'))).data!;

    // Real time passes between start and pump, so the exact second is not
    // predictable; what matters is that it counts down from the target rather
    // than up from zero.
    expect(
      shown,
      startsWith('00:24:5'),
      reason: 'a countdown showing elapsed time would read 00:00:0x here',
    );
    expect(find.textContaining('left of 25m'), findsOneWidget);
  });

  testWidgets('the running task cannot be started again from the picker', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpTracker(tester);

    final tile = tester.widget<ListTile>(find.byKey(Key('start-${task.id}')));

    expect(
      tile.enabled,
      isFalse,
      reason:
          'restarting the running task would silently split one session '
          'into two, which quietly changes what the day looks like',
    );
  });

  testWidgets('nested tasks are indented by their depth', (tester) async {
    final tasks = container.read(taskRepositoryProvider);
    final study = await tasks.create(name: 'Study');
    final math = await tasks.create(name: 'Math', parentId: study.id);
    await pumpTracker(tester);

    double leftPad(String id) {
      final tile = tester.widget<ListTile>(find.byKey(Key('start-$id')));
      return (tile.contentPadding! as EdgeInsets).left;
    }

    expect(leftPad(math.id), greaterThan(leftPad(study.id)));
  });
}
