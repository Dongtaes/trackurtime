import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/screens/tracker/tracker_screen.dart';

/// Reports whatever idle time the test asks for, so the prompt can be reached
/// without waiting five real minutes.
class _FakeIdleMonitor implements IdleMonitor {
  _FakeIdleMonitor(this.idle);

  Duration idle;

  @override
  bool get isSupported => true;

  @override
  Future<Duration?> idleTime() async => idle;

  @override
  void dispose() {}
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late _FakeIdleMonitor monitor;

  setUp(() {
    db = AppDatabase.memory();
    monitor = _FakeIdleMonitor(const Duration(minutes: 12));
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        idleMonitorProvider.overrideWith((ref) async => monitor),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  /// Starts a task, then has the controller notice the machine was unattended.
  Future<void> becomeIdle(WidgetTester tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await controller.checkIdle();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: TrackerScreen())),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an idle stretch asks what it was', (tester) async {
    await becomeIdle(tester);

    expect(find.byKey(const Key('idle-prompt')), findsOneWidget);
    expect(find.textContaining('12 min'), findsOneWidget);
  });

  testWidgets('the prompt offers all three answers, and no more',
      (tester) async {
    await becomeIdle(tester);

    expect(find.byKey(const Key('idle-keep')), findsOneWidget);
    expect(find.byKey(const Key('idle-away')), findsOneWidget);
    expect(find.byKey(const Key('idle-discard')), findsOneWidget);
  });

  testWidgets('keeping the time leaves the work segment alone', (tester) async {
    await becomeIdle(tester);
    final controller = await container.read(timerControllerProvider.future);
    final before = controller.state.session!.segments.length;

    await tester.tap(find.byKey(const Key('idle-keep')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('idle-prompt')), findsNothing);
    expect(controller.state.session!.segments.length, before,
        reason: 'keeping means the time counted as work; splitting the segment '
            'would change nothing visible but complicate the day timeline');
  });

  testWidgets('logging it as away records an idle segment', (tester) async {
    await becomeIdle(tester);
    final controller = await container.read(timerControllerProvider.future);

    await tester.tap(find.byKey(const Key('idle-away')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('idle-prompt')), findsNothing);
    expect(
      controller.state.session!.segments.any((s) => s.kind == SegmentKind.idle),
      isTrue,
      reason: 'away time is non-focused but distinct from a deliberate pause, '
          'which is why it has its own segment kind',
    );
  });

  testWidgets('answering the prompt lets tracking carry on', (tester) async {
    await becomeIdle(tester);
    final controller = await container.read(timerControllerProvider.future);

    await tester.tap(find.byKey(const Key('idle-discard')));
    await tester.pumpAndSettle();

    expect(controller.state.isRunning, isTrue,
        reason: 'the session survives the answer; only the unattended stretch '
            'is in question');
  });

  testWidgets('no prompt appears while the user is at the machine',
      (tester) async {
    monitor.idle = const Duration(seconds: 5);
    await becomeIdle(tester);

    expect(find.byKey(const Key('idle-prompt')), findsNothing);
  });
}
