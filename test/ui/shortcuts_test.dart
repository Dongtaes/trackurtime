import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/app.dart';
import 'package:trackurtime/ui/navigation.dart';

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

  /// A window wide enough for the rail. The narrow layout is a separate test:
  /// the shortcuts belong to the desktop half, where a keyboard exists.
  Future<void> pumpApp(WidgetTester tester) async {
    await container.read(timerControllerProvider.future);
    tester.view.physicalSize = const Size(1200, 900);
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

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool control = false,
    bool shift = false,
  }) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('a narrow window navigates with a bottom bar, not a rail',
      (tester) async {
    await container.read(timerControllerProvider.future);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomeShell()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('bottom-nav')), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(container.read(sectionProvider), AppSection.reports);
  });

  testWidgets('a wide window keeps the rail', (tester) async {
    await pumpApp(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byKey(const Key('bottom-nav')), findsNothing);
  });

  testWidgets('ctrl+digit switches section', (tester) async {
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.digit2, control: true);
    expect(container.read(sectionProvider), AppSection.tasks);

    await press(tester, LogicalKeyboardKey.digit3, control: true);
    expect(container.read(sectionProvider), AppSection.reports);

    await press(tester, LogicalKeyboardKey.digit1, control: true);
    expect(container.read(sectionProvider), AppSection.tracker);
  });

  testWidgets('space pauses and resumes the running session', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.space);
    expect(container.read(timerStateProvider).value!.isPaused, isTrue);

    await press(tester, LogicalKeyboardKey.space);
    expect(container.read(timerStateProvider).value!.isPaused, isFalse);
  });

  testWidgets('space with nothing running does nothing', (tester) async {
    await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.space);

    expect(
      container.read(timerStateProvider).value!.isIdle,
      isTrue,
      reason: 'guessing which task to start is wrong more often than right',
    );
  });

  testWidgets('ctrl+s stops the running session', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.keyS, control: true);

    expect(container.read(timerStateProvider).value!.isIdle, isTrue);
  });

  testWidgets('ctrl+arrow steps the reported week, never into the future', (
    tester,
  ) async {
    container.read(sectionProvider.notifier).state = AppSection.reports;
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.arrowLeft, control: true);
    expect(container.read(weekOffsetProvider), -1);

    await press(tester, LogicalKeyboardKey.arrowRight, control: true);
    await press(tester, LogicalKeyboardKey.arrowRight, control: true);
    expect(
      container.read(weekOffsetProvider),
      0,
      reason: 'an empty future week reads as lost data, not as the future',
    );
  });

  testWidgets('the week keys are inert outside the reports section', (
    tester,
  ) async {
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.arrowLeft, control: true);

    expect(
      container.read(weekOffsetProvider),
      0,
      reason: 'a key that silently changes an off-screen section is a trap',
    );
  });

  testWidgets('ctrl+n opens the new-task dialog, and space still types there', (
    tester,
  ) async {
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.keyN, control: true);
    expect(find.byKey(const Key('task-name-field')), findsOneWidget);
    expect(
      container.read(sectionProvider),
      AppSection.tasks,
      reason: 'the new task has to be visible once it exists',
    );

    // The dialog is pushed above the shortcuts, so a name with a space in it
    // is typed rather than pausing the timer behind the dialog.
    await tester.enterText(
      find.byKey(const Key('task-name-field')),
      'Chapter 3',
    );
    await tester.tap(find.byKey(const Key('task-name-save')));
    await tester.pumpAndSettle();

    expect(find.text('Chapter 3'), findsWidgets);
  });

  testWidgets('? lists the shortcuts', (tester) async {
    await pumpApp(tester);

    await press(tester, LogicalKeyboardKey.slash, shift: true);

    expect(find.byKey(const Key('shortcuts-dialog')), findsOneWidget);
    expect(find.text('Pause or resume'), findsOneWidget);
  });

  testWidgets('space still presses a focused button', (tester) async {
    final task = await container
        .read(taskRepositoryProvider)
        .create(name: 'Math');
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(task.id);
    await pumpApp(tester);

    // Tab to the Stop button, then Space. If the global toggle swallowed the
    // key, the session would pause instead of stopping.
    // The nearest Focus above the label is the button's own node.
    Focus.of(tester.element(find.text('Stop'))).requestFocus();
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.space);

    expect(
      container.read(timerStateProvider).value!.isIdle,
      isTrue,
      reason: 'Tab then Space has to press the focused control',
    );
  });
}
