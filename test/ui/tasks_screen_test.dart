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

  testWidgets('a task can be moved among its siblings', (tester) async {
    final repo = container.read(taskRepositoryProvider);
    await repo.create(name: 'Alpha');
    final beta = await repo.create(name: 'Beta');
    await repo.create(name: 'Gamma');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${beta.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up'));
    await tester.pumpAndSettle();

    final rows = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title! as Text).data)
        .toList();
    expect(rows, ['Beta', 'Alpha', 'Gamma']);
  });

  testWidgets('the ends of a sibling group cannot be moved past', (tester) async {
    final repo = container.read(taskRepositoryProvider);
    final alpha = await repo.create(name: 'Alpha');
    await repo.create(name: 'Beta');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${alpha.id}')));
    await tester.pumpAndSettle();

    final up = tester.widget<PopupMenuItem<String>>(
      find.widgetWithText(PopupMenuItem<String>, 'Move up'),
    );
    expect(up.enabled, isFalse,
        reason: 'a move that cannot happen must not look available');
  });

  testWidgets('reordering is per sibling group, not across the whole tree',
      (tester) async {
    final repo = container.read(taskRepositoryProvider);
    final study = await repo.create(name: 'Study');
    await repo.create(name: 'Math', parentId: study.id);
    final physics = await repo.create(name: 'Physics', parentId: study.id);
    await repo.create(name: 'Chores');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${physics.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up'));
    await tester.pumpAndSettle();

    final rows = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title! as Text).data)
        .toList();
    expect(rows, ['Study', 'Physics', 'Math', 'Chores'],
        reason: 'Physics moved among its own siblings and stayed under Study');
  });

  testWidgets('a task can be given a colour and have it cleared again',
      (tester) async {
    final repo = container.read(taskRepositoryProvider);
    final task = await repo.create(name: 'Math');
    await pumpTasks(tester);

    await tester.tap(find.byKey(Key('menu-${task.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Colour'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('colour-4280191205')));
    await tester.pumpAndSettle();

    expect((await repo.byId(task.id))!.color, 0xFF1E88E5);

    await tester.tap(find.byKey(Key('menu-${task.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Colour'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('colour-clear')));
    await tester.pumpAndSettle();

    expect((await repo.byId(task.id))!.color, isNull,
        reason: 'clearing is not cancelling: a task with no colour inherits');
  });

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
