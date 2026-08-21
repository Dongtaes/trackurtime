import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/screens/tasks/tasks_screen.dart';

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

  Future<void> pumpTasks(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TasksScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an empty tree explains what tasks are for', (tester) async {
    await pumpTasks(tester);

    expect(find.text('No tasks yet.'), findsOneWidget);
    expect(find.textContaining('Study'), findsOneWidget);
  });

  testWidgets('adding a task puts it in the tree', (tester) async {
    await pumpTasks(tester);

    await tester.tap(find.byKey(const Key('add-root-task')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('task-name-field')), 'Study');
    await tester.tap(find.byKey(const Key('task-name-save')));
    await tester.pumpAndSettle();

    expect(find.text('Study'), findsOneWidget);
    expect((await container.read(taskRepositoryProvider).allTasks()).length, 1);
  });

  testWidgets('a blank name creates nothing', (tester) async {
    await pumpTasks(tester);

    await tester.tap(find.byKey(const Key('add-root-task')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task-name-save')));
    await tester.pumpAndSettle();

    expect(
      (await container.read(taskRepositoryProvider).allTasks()),
      isEmpty,
      reason: 'an unnamed task is unidentifiable in every later screen',
    );
  });

  testWidgets('nested tasks render indented under their parent', (tester) async {
    final tasks = container.read(taskRepositoryProvider);
    final study = await tasks.create(name: 'Study');
    final math = await tasks.create(name: 'Math', parentId: study.id);
    await pumpTasks(tester);

    double leftPad(String id) {
      final tile = tester.widget<ListTile>(find.byKey(Key('task-$id')));
      return (tile.contentPadding! as EdgeInsets).left;
    }

    expect(leftPad(math.id), greaterThan(leftPad(study.id)));
  });

  testWidgets('the play button starts tracking that task', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await container.read(timerControllerProvider.future);
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('track-${task.id}')));
    await tester.pumpAndSettle();

    final controller = await container.read(timerControllerProvider.future);
    expect(controller.state.taskId, task.id);
    expect(controller.state.isRunning, isTrue);
  });

  testWidgets('renaming updates the row', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${task.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('task-name-field')), 'Mathematics');
    await tester.tap(find.byKey(const Key('task-name-save')));
    await tester.pumpAndSettle();

    expect(find.text('Mathematics'), findsOneWidget);
    expect(find.text('Math'), findsNothing);
  });

  testWidgets('deleting a leaf does not stop to ask', (tester) async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${task.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Math'), findsNothing);
  });

  testWidgets('deleting a parent warns how many tasks go with it',
      (tester) async {
    final tasks = container.read(taskRepositoryProvider);
    final study = await tasks.create(name: 'Study');
    await tasks.create(name: 'Math', parentId: study.id);
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${study.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.textContaining('1 nested task'), findsOneWidget,
        reason: 'the row on screen gives no clue that deleting it takes the '
            'whole subtree with it');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Study'), findsOneWidget);
    expect(find.text('Math'), findsOneWidget);
  });
}
