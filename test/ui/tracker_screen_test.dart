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
