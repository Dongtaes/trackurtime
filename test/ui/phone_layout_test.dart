import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/app.dart';
import 'package:trackurtime/ui/navigation.dart';

/// Every screen at phone size. A RenderFlex overflow throws in a widget test,
/// so these are assertions even where they only pump: the desktop layouts were
/// built against a 900x640 window and the reports header already overflowed by
/// 80 pixels the first time it was rendered at 400 wide.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.memory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> pumpPhone(WidgetTester tester) async {
    await container.read(timerControllerProvider.future);
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomeShell()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A tracked session so the reports screen renders its populated layout
  /// rather than the empty state, which is the wider of the two.
  Future<void> logSession() async {
    final task = await container.read(taskRepositoryProvider).create(
          name: 'Reading a rather long task name',
        );
    final from = DateTime.now().subtract(const Duration(hours: 3));
    final to = from.add(const Duration(hours: 2));

    await container.read(sessionRepositoryProvider).save(
          Session(
            id: 'ses',
            taskId: task.id,
            mode: TimerMode.stopwatch,
            startedAt: from.toUtc(),
            endedAt: to.toUtc(),
            segments: [
              Segment(
                id: 'seg',
                sessionId: 'ses',
                kind: SegmentKind.work,
                startedAt: from.toUtc(),
                endedAt: to.toUtc(),
              ),
            ],
          ),
        );
  }

  testWidgets('the tracker fits a phone', (tester) async {
    await logSession();
    await pumpPhone(tester);

    expect(find.byKey(const Key('elapsed')), findsOneWidget);
    expect(find.byKey(const Key('start-mode')), findsOneWidget);
  });

  testWidgets('the tasks screen fits a phone', (tester) async {
    await logSession();
    await pumpPhone(tester);

    container.read(sectionProvider.notifier).state = AppSection.tasks;
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('add-root-task')), findsOneWidget);
  });

  testWidgets('the reports screen fits a phone', (tester) async {
    await logSession();
    await pumpPhone(tester);

    container.read(sectionProvider.notifier).state = AppSection.reports;
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('day-bars')), findsOneWidget);
    expect(find.byKey(const Key('export-menu')), findsOneWidget);
    expect(find.byKey(const Key('summary-grid')), findsOneWidget,
        reason: 'four stats across a phone wrap "05:55:00" after the seventh '
            'character and leave the last zero on a line of its own');
    expect(find.byKey(const Key('summary-row')), findsNothing);
  });

  testWidgets('the settings screen fits a phone', (tester) async {
    await logSession();
    await pumpPhone(tester);

    container.read(sectionProvider.notifier).state = AppSection.settings;
    await tester.pumpAndSettle();

    expect(find.text('Sync'), findsOneWidget);
  });

  testWidgets('the reported week is never ellipsised away on a phone',
      (tester) async {
    await logSession();
    await pumpPhone(tester);

    container.read(sectionProvider.notifier).state = AppSection.reports;
    await tester.pumpAndSettle();

    final range = tester.widget<Text>(
      // Either "23 – 29 Aug" or "30 Aug – 5 Sep", depending on the week.
      find.textContaining(RegExp(r'^\d+ .*– .*\d')),
    );
    final painter = TextPainter(
      text: TextSpan(text: range.data, style: range.style),
      textDirection: TextDirection.ltr,
    )..layout();

    expect(painter.didExceedMaxLines, isFalse);
    expect(tester.getSize(find.byWidget(range)).width,
        greaterThanOrEqualTo(painter.width),
        reason: 'half of "23 Aug – 29 Aug" is the half that says which week');
  });
}
