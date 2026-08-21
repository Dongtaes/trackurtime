import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/task_node.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  late int counter;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    counter = 0;
    repo = TaskRepository(
      db,
      clock: FakeClock(DateTime.utc(2026, 8, 21, 9)),
      newId: () => 't${counter++}',
    );
  });

  tearDown(() => db.close());

  /// Study -> Math -> Chapter 3, plus Work -> Client A.
  Future<Map<String, String>> seed() async {
    final study = await repo.create(name: 'Study');
    final math = await repo.create(name: 'Math', parentId: study.id);
    final chapter = await repo.create(name: 'Chapter 3', parentId: math.id);
    final work = await repo.create(name: 'Work');
    final client = await repo.create(name: 'Client A', parentId: work.id);
    return {
      'study': study.id,
      'math': math.id,
      'chapter': chapter.id,
      'work': work.id,
      'client': client.id,
    };
  }

  group('tree shape', () {
    test('nests to arbitrary depth', () async {
      final ids = await seed();
      final forest = TaskNode.forest(await repo.allTasks());

      expect(forest.map((n) => n.task.name), ['Study', 'Work']);

      final study = forest.first;
      expect(study.depth, 0);
      expect(study.children.single.task.name, 'Math');
      expect(study.children.single.children.single.task.name, 'Chapter 3');
      expect(study.children.single.children.single.depth, 2);
      expect(study.subtree.map((n) => n.id),
          [ids['study'], ids['math'], ids['chapter']]);
    });

    test('sort order is assigned per parent, not globally', () async {
      final root = await repo.create(name: 'Root');
      final a = await repo.create(name: 'A', parentId: root.id);
      final b = await repo.create(name: 'B', parentId: root.id);
      final other = await repo.create(name: 'Other');

      expect(a.sortOrder, 0);
      expect(b.sortOrder, 1);
      expect(other.sortOrder, 1, reason: 'roots have their own sequence');
      expect(root.sortOrder, 0);
    });

    test('reorder writes the given sibling order', () async {
      final root = await repo.create(name: 'Root');
      final a = await repo.create(name: 'A', parentId: root.id);
      final b = await repo.create(name: 'B', parentId: root.id);
      final c = await repo.create(name: 'C', parentId: root.id);

      await repo.reorder([c.id, a.id, b.id]);

      final forest = TaskNode.forest(await repo.allTasks());
      expect(forest.single.children.map((n) => n.task.name), ['C', 'A', 'B']);
    });

    test('a task whose parent is gone surfaces as a root, never invisible',
        () async {
      final orphan = await repo.create(name: 'Orphan', parentId: 'missing-id');
      final forest = TaskNode.forest(await repo.allTasks());

      expect(forest.map((n) => n.id), contains(orphan.id));
      expect(forest.single.depth, 0);
    });

    test('watchTree emits a rebuilt forest on every change', () async {
      final root = await repo.create(name: 'Study');
      final stream = repo.watchTree();

      // Arm the expectation first: the write below is what drives the stream.
      final expectation = expectLater(
        stream,
        emitsThrough(predicate<List<TaskNode>>(
          (forest) =>
              forest.length == 1 && forest.single.children.length == 1,
          'Study with one child',
        )),
      );

      await repo.create(name: 'Math', parentId: root.id);
      await expectation;
    });
  });

  group('subtree queries', () {
    test('subtreeIds walks the whole branch', () async {
      final ids = await seed();

      expect(await repo.subtreeIds(ids['study']!),
          {ids['study'], ids['math'], ids['chapter']});
      expect(await repo.subtreeIds(ids['chapter']!), {ids['chapter']});
      expect(await repo.subtreeIds('nonexistent'), isEmpty);
    });

    test('ancestryOf reads root-first for breadcrumbs', () async {
      final ids = await seed();
      final chain = await repo.ancestryOf(ids['chapter']!);

      expect(chain.map((t) => t.name), ['Study', 'Math', 'Chapter 3']);
    });

    test('deep nesting does not blow up the recursive query', () async {
      var parentId = (await repo.create(name: 'L0')).id;
      final rootId = parentId;
      for (var i = 1; i < 30; i++) {
        parentId = (await repo.create(name: 'L$i', parentId: parentId)).id;
      }

      expect(await repo.subtreeIds(rootId), hasLength(30));
    });
  });

  group('moving', () {
    test('reparents onto another branch', () async {
      final ids = await seed();
      await repo.move(ids['math']!, newParentId: ids['work']!);

      final forest = TaskNode.forest(await repo.allTasks());
      final work = forest.firstWhere((n) => n.task.name == 'Work');

      expect(work.children.map((n) => n.task.name), contains('Math'));
      expect(await repo.ancestryOf(ids['chapter']!).then((c) => c.map((t) => t.name)),
          ['Work', 'Math', 'Chapter 3']);
    });

    test('promotes a task to a root', () async {
      final ids = await seed();
      await repo.move(ids['math']!, newParentId: null);

      final forest = TaskNode.forest(await repo.allTasks());
      expect(forest.map((n) => n.task.name), containsAll(['Study', 'Work', 'Math']));
    });

    test('refuses to move a task into its own subtree', () async {
      final ids = await seed();

      expect(
        () => repo.move(ids['study']!, newParentId: ids['chapter']!),
        throwsArgumentError,
        reason: 'would detach the whole branch from the tree',
      );
      expect(
        () => repo.move(ids['study']!, newParentId: ids['study']!),
        throwsArgumentError,
      );
    });
  });

  group('archiving and deleting', () {
    test('archived tasks are hidden by default and visible on request',
        () async {
      final ids = await seed();
      await repo.setArchived(ids['work']!, true);

      expect((await repo.allTasks()).map((t) => t.name), isNot(contains('Work')));
      expect((await repo.allTasks(includeArchived: true)).map((t) => t.name),
          contains('Work'));
    });

    test('delete tombstones the whole subtree', () async {
      final ids = await seed();
      await repo.delete(ids['study']!);

      final remaining = (await repo.allTasks(includeArchived: true))
          .map((t) => t.name)
          .toList();
      expect(remaining, ['Work', 'Client A']);
      expect(await repo.byId(ids['chapter']!), isNull);
    });

    test('a tombstoned row is retained for sync, not erased', () async {
      final ids = await seed();
      await repo.delete(ids['client']!);

      final rows = await db.select(db.tasks).get();
      final row = rows.firstWhere((r) => r.id == ids['client']);
      expect(row.deletedAt, isNotNull);
      expect(row.dirty, isTrue);
    });
  });

  test('every write marks the row dirty and stamps updatedAt', () async {
    final task = await repo.create(name: 'Study');
    await db.customStatement(
      'UPDATE tasks SET dirty = 0, updated_at = 0 WHERE id = ?',
      [task.id],
    );

    await repo.rename(task.id, 'Studying');

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals(task.id)))
        .getSingle();
    expect(row.name, 'Studying');
    expect(row.dirty, isTrue);
    expect(row.updatedAt, DateTime.utc(2026, 8, 21, 9).millisecondsSinceEpoch);
  });
}
