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

  /// A Wednesday, so the week window has days on both sides of it.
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

  /// Writes a finished session straight to the repository, which is what the
  /// report reads. Going through the controller would tie the fixture to the
  /// current time rather than the fake clock's week.
  Future<void> logSession({
    required String taskId,
    required DateTime from,
    required DateTime to,
    Duration breakAfter = Duration.zero,
  }) async {
    final segments = <Segment>[
      Segment(
        id: 'seg-${from.millisecondsSinceEpoch}',
        sessionId: 'ses-${from.millisecondsSinceEpoch}',
        kind: SegmentKind.work,
        startedAt: from.toUtc(),
        endedAt: to.toUtc(),
      ),
      if (breakAfter > Duration.zero)
        Segment(
          id: 'brk-${from.millisecondsSinceEpoch}',
          sessionId: 'ses-${from.millisecondsSinceEpoch}',
          kind: SegmentKind.breakTime,
          startedAt: to.toUtc(),
          endedAt: to.add(breakAfter).toUtc(),
        ),
    ];

    await container
        .read(sessionRepositoryProvider)
        .save(
          Session(
            id: 'ses-${from.millisecondsSinceEpoch}',
            taskId: taskId,
            mode: TimerMode.stopwatch,
            startedAt: from.toUtc(),
            endedAt: to.add(breakAfter).toUtc(),
            segments: segments,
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

  testWidgets('an untracked week says so instead of drawing nothing', (
    tester,
  ) async {
    await pumpReports(tester);

    expect(find.byKey(const Key('empty-week')), findsOneWidget);
    expect(find.text('Nothing tracked yet this week'), findsOneWidget);
    expect(
      find.byKey(const Key('day-bars')),
      findsOneWidget,
      reason:
          'the empty chart is still drawn, so the week reads as empty '
          'rather than as a screen that failed to load',
    );
  });

  testWidgets('the week total sums the sessions in it', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 17, 9),
      to: DateTime(2026, 8, 17, 11),
    );
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 18, 9),
      to: DateTime(2026, 8, 18, 9, 30),
    );
    await pumpReports(tester);

    expect(find.text('02:30:00'), findsWidgets);
  });

  testWidgets('breaks are counted apart from focused time', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 17, 9),
      to: DateTime(2026, 8, 17, 10),
      breakAfter: const Duration(minutes: 15),
    );
    await pumpReports(tester);

    // The stat renders its label then its value, so the value is the second
    // Text inside it.
    final worked = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const Key('total-worked')),
            matching: find.byType(Text),
          )
          .at(1),
    );

    expect(
      worked.data,
      '01:00:00',
      reason: 'a break counted as work would inflate every total in the app',
    );
    expect(find.text('00:15:00'), findsWidgets);
  });

  testWidgets('a parent task shows the time logged against its children', (
    tester,
  ) async {
    final tasks = container.read(taskRepositoryProvider);
    final study = await tasks.create(name: 'Study');
    final math = await tasks.create(name: 'Math', parentId: study.id);

    await logSession(
      taskId: math.id,
      from: DateTime(2026, 8, 17, 9),
      to: DateTime(2026, 8, 17, 10),
    );
    await pumpReports(tester);

    expect(
      find.byKey(Key('task-total-${study.id}')),
      findsOneWidget,
      reason:
          'a parent with no direct time still owns its subtree total; '
          'hiding it would make Study look untouched',
    );
    expect(find.byKey(Key('task-total-${math.id}')), findsOneWidget);
  });

  testWidgets('the week can be stepped backwards but not into the future', (
    tester,
  ) async {
    await pumpReports(tester);

    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('week-forward')))
          .onPressed,
      isNull,
      reason:
          'an empty chart for next week reads as lost data, not as the '
          'future',
    );

    await tester.tap(find.byKey(const Key('week-back')));
    await tester.pumpAndSettle();

    expect(find.text('This week'), findsNothing);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('week-forward')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('stepping back a week shows that week, not this one', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 11, 9),
      to: DateTime(2026, 8, 11, 10),
    );
    await pumpReports(tester);

    expect(find.byKey(const Key('empty-week')), findsOneWidget);
    expect(find.text('Nothing tracked yet this week'), findsOneWidget);

    await tester.tap(find.byKey(const Key('week-back')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('task-total-${task.id}')), findsOneWidget);
    expect(find.text('01:00:00'), findsWidgets);
  });

  testWidgets('the daily average divides by days tracked, not by seven', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 17, 9),
      to: DateTime(2026, 8, 17, 11),
    );
    await pumpReports(tester);

    expect(
      find.text('02:00:00'),
      findsWidgets,
      reason:
          'one day tracked for two hours averages two hours, not the '
          '17 minutes a seven-day divisor would report',
    );
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('a running timer does not blank the report every second', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpReports(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);

    // What the one-second ticker does: emit a new timer state. The report
    // depends on that state, so a careless dependency turns every tick into a
    // reload, and a reload with no retained value paints the loading spinner
    // over the whole screen -- once a second, which reads as flicker.
    await controller.tick();
    await tester.pump();

    expect(
      find.byType(CircularProgressIndicator),
      findsNothing,
      reason:
          'the report must keep showing the previous numbers while it '
          'recomputes, or the screen strobes while a timer runs',
    );
    expect(find.byKey(const Key('day-bars')), findsOneWidget);
  });

  testWidgets('the hours axis never labels two heights the same', (
    tester,
  ) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    // Ninety minutes: the case that made fl_chart pick a half-hour interval,
    // which the whole-hour label rendered as "0h 0h 1h 1h".
    await logSession(
      taskId: task.id,
      from: DateTime(2026, 8, 19, 9),
      to: DateTime(2026, 8, 19, 10, 30),
    );

    await pumpReports(tester);

    final labels = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .where((d) => d != null && RegExp(r'^\d+h$').hasMatch(d))
        .toList();

    expect(labels, isNotEmpty, reason: 'the axis is labelled at all');
    expect(
      labels.toSet().length,
      labels.length,
      reason: 'a repeated label means two grid lines claim the same time: '
          'found $labels',
    );
  });
}
