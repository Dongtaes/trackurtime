import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/entities/segment.dart';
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
        idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  /// A session a crash left open four hours ago.
  Future<Session> orphan() async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    final startedAt = DateTime.now().subtract(const Duration(hours: 4));
    final session = Session(
      id: 'orphan',
      taskId: task.id,
      mode: TimerMode.stopwatch,
      startedAt: startedAt,
      segments: [
        Segment(
          id: 'seg',
          sessionId: 'orphan',
          kind: SegmentKind.work,
          startedAt: startedAt,
        ),
      ],
    );
    await container.read(sessionRepositoryProvider).save(session);
    return session;
  }

  Future<void> pumpTracker(WidgetTester tester) async {
    final controller = await container.read(timerControllerProvider.future);
    await controller.loadRecovery();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: TrackerScreen())),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an orphaned session is offered keep, trim and discard',
      (tester) async {
    await orphan();
    await pumpTracker(tester);

    expect(find.byKey(const Key('recovery-banner')), findsOneWidget);
    expect(find.byKey(const Key('recovery-keep')), findsOneWidget);
    expect(find.byKey(const Key('recovery-trim')), findsOneWidget);
    expect(find.byKey(const Key('recovery-discard')), findsOneWidget);
  });

  testWidgets('trimming closes the session at the length the user gives',
      (tester) async {
    final open = await orphan();
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('recovery-trim')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('trim-field')), '90m');
    await tester.tap(find.byKey(const Key('trim-save')));
    await tester.pumpAndSettle();

    expect(await container.read(sessionRepositoryProvider).unfinished(), isEmpty);

    final closed = await container.read(sessionRepositoryProvider).byId(open.id);
    // Within a second, not exact: the stored timestamps are truncated to
    // milliseconds, so the round trip loses the sub-millisecond remainder.
    expect(
      closed!.endedAt!.difference(open.startedAt).inMilliseconds,
      closeTo(const Duration(minutes: 90).inMilliseconds, 1000),
      reason: 'the session has to end where the user said it ended, not now',
    );
  });

  testWidgets('a trim longer than the session invents time and is refused',
      (tester) async {
    await orphan();
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('recovery-trim')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('trim-field')), '9h');
    await tester.tap(find.byKey(const Key('trim-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Trimming only shortens'), findsOneWidget);
    expect(
      await container.read(sessionRepositoryProvider).unfinished(),
      hasLength(1),
      reason: 'a refused trim must leave the session open to decide again',
    );
  });

  testWidgets('nonsense in the trim field does not close the session',
      (tester) async {
    await orphan();
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('recovery-trim')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('trim-field')), 'a while');
    await tester.tap(find.byKey(const Key('trim-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Try 2h30m'), findsOneWidget);
    expect(
      await container.read(sessionRepositoryProvider).unfinished(),
      hasLength(1),
    );
  });

  testWidgets('keeping it closes the session where it stood', (tester) async {
    await orphan();
    await pumpTracker(tester);

    await tester.tap(find.byKey(const Key('recovery-keep')));
    await tester.pumpAndSettle();

    expect(await container.read(sessionRepositoryProvider).unfinished(), isEmpty);
    expect(find.byKey(const Key('recovery-banner')), findsNothing);
  });
}
