import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/screens/reports/reports_screen.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  final now = DateTime(2026, 8, 19, 17);

  setUp(() {
    db = AppDatabase.memory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
        clockProvider.overrideWithValue(FakeClock(now)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> logWork({
    required String taskId,
    required DateTime from,
    required Duration length,
  }) async {
    final to = from.add(length);
    await container.read(sessionRepositoryProvider).save(
          Session(
            id: 'ses-${from.millisecondsSinceEpoch}',
            taskId: taskId,
            mode: TimerMode.stopwatch,
            startedAt: from.toUtc(),
            endedAt: to.toUtc(),
            segments: [
              Segment(
                id: 'seg-${from.millisecondsSinceEpoch}',
                sessionId: 'ses-${from.millisecondsSinceEpoch}',
                kind: SegmentKind.work,
                startedAt: from.toUtc(),
                endedAt: to.toUtc(),
              ),
            ],
          ),
        );
  }

  Future<void> pumpReports(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('says when there are no goals rather than showing an empty box',
      (tester) async {
    await pumpReports(tester);

    expect(find.text('No weekly goals yet.'), findsOneWidget);
  });

  testWidgets('a goal shows progress against the week', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await container
        .read(goalRepositoryProvider)
        .setWeekly(task.id, const Duration(hours: 10));
    await logWork(
      taskId: task.id,
      from: DateTime(2026, 8, 17, 9),
      length: const Duration(hours: 4),
    );
    await pumpReports(tester);

    expect(find.byKey(Key('goal-${task.id}')), findsOneWidget);
    expect(find.text('4h 0m of 10h 0m'), findsOneWidget);
    expect(find.text('6h 0m to go'), findsOneWidget);
  });

  testWidgets('a goal on a parent counts time logged against its children',
      (tester) async {
    final tasks = container.read(taskRepositoryProvider);
    final study = await tasks.create(name: 'Study');
    final math = await tasks.create(name: 'Math', parentId: study.id);

    await container
        .read(goalRepositoryProvider)
        .setWeekly(study.id, const Duration(hours: 10));
    await logWork(
      taskId: math.id,
      from: DateTime(2026, 8, 17, 9),
      length: const Duration(hours: 3),
    );
    await pumpReports(tester);

    expect(
      find.text('3h 0m of 10h 0m'),
      findsOneWidget,
      reason: 'every other total in the app rolls up the subtree; a goal that '
          'counted only direct time would disagree with the chart above it',
    );
  });

  testWidgets('a beaten goal reports by how much', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await container
        .read(goalRepositoryProvider)
        .setWeekly(task.id, const Duration(hours: 2));
    await logWork(
      taskId: task.id,
      from: DateTime(2026, 8, 17, 9),
      length: const Duration(hours: 3),
    );
    await pumpReports(tester);

    expect(find.text('+1h 0m'), findsOneWidget,
        reason: '"met" alone would throw away the interesting part of a week '
            'that went well');
  });

  testWidgets('goals can be set from the reports screen', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpReports(tester);

    await tester.tap(find.byKey(const Key('set-goal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-hours')), '8');
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();

    final goal = await container.read(goalRepositoryProvider).forTask(task.id);
    expect(goal!.target, const Duration(hours: 8));
    expect(find.text('0s of 8h 0m'), findsOneWidget);
  });

  testWidgets('a goal of zero hours removes the goal', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await container
        .read(goalRepositoryProvider)
        .setWeekly(task.id, const Duration(hours: 10));
    await pumpReports(tester);

    await tester.tap(find.byKey(Key('goal-edit-${task.id}')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-hours')), '0');
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();

    expect(
      await container.read(goalRepositoryProvider).forTask(task.id),
      isNull,
      reason: 'a goal of zero is a goal nobody can fail, so it means "no goal"',
    );
    expect(find.text('No weekly goals yet.'), findsOneWidget);
  });

  testWidgets('nonsense in the hours field does not create a broken goal',
      (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpReports(tester);

    await tester.tap(find.byKey(const Key('set-goal')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-hours')), 'soon');
    await tester.tap(find.byKey(const Key('goal-save')));
    await tester.pumpAndSettle();

    expect(await container.read(goalRepositoryProvider).forTask(task.id), isNull);
  });
}
