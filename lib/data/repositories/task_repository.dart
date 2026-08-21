import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/entities/task.dart';
import '../../core/entities/task_node.dart';
import '../db/database.dart';
import 'ids.dart';

/// Reads and writes the task tree.
///
/// Every write stamps `updatedAt` and sets `dirty`, and deletes are tombstones,
/// so the sync engine can be added later without touching this class.
class TaskRepository {
  TaskRepository(this._db, {Clock clock = const SystemClock(), IdGenerator? newId})
      : _clock = clock,
        _newId = newId ?? uuidV7;

  final AppDatabase _db;
  final Clock _clock;
  final IdGenerator _newId;

  int get _now => _clock.now().millisecondsSinceEpoch;

  // -------------------------------------------------------------------- read

  Future<List<Task>> allTasks({bool includeArchived = false}) async {
    final query = _db.select(_db.tasks)
      ..where((t) => t.deletedAt.isNull());
    if (!includeArchived) {
      query.where((t) => t.archived.equals(false));
    }
    final rows = await query.get();
    return rows.map(_toTask).toList();
  }

  /// The task forest, rebuilt whenever any task changes.
  Stream<List<TaskNode>> watchTree({bool includeArchived = false}) {
    final query = _db.select(_db.tasks)..where((t) => t.deletedAt.isNull());
    if (!includeArchived) {
      query.where((t) => t.archived.equals(false));
    }
    return query.watch().map((rows) => TaskNode.forest(rows.map(_toTask)));
  }

  Future<Task?> byId(String id) async {
    final row = await (_db.select(_db.tasks)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _toTask(row);
  }

  /// [taskId] plus every descendant, via a recursive walk down `parent_id`.
  ///
  /// The `depth < 64` guard is not about legitimate nesting — it stops a cycle
  /// introduced by a bad sync from spinning forever.
  Future<Set<String>> subtreeIds(String taskId) async {
    final rows = await _db
        .customSelect(
          '''
          WITH RECURSIVE tree(id, depth) AS (
            SELECT id, 0 FROM tasks WHERE id = ?1 AND deleted_at IS NULL
            UNION
            SELECT t.id, tree.depth + 1
              FROM tasks t
              JOIN tree ON t.parent_id = tree.id
             WHERE t.deleted_at IS NULL AND tree.depth < 64
          )
          SELECT id FROM tree
          ''',
          variables: [Variable<String>(taskId)],
          readsFrom: {_db.tasks},
        )
        .get();

    return rows.map((r) => r.read<String>('id')).toSet();
  }

  /// Root-to-task names, for breadcrumbs like `Study / Math / Chapter 3`.
  Future<List<Task>> ancestryOf(String taskId) async {
    final chain = <Task>[];
    var current = await byId(taskId);
    var guard = 0;

    while (current != null && guard++ < 64) {
      chain.insert(0, current);
      final parentId = current.parentId;
      current = parentId == null ? null : await byId(parentId);
    }
    return chain;
  }

  // ------------------------------------------------------------------- write

  Future<Task> create({
    required String name,
    String? parentId,
    int? color,
    String? icon,
  }) async {
    final id = _newId();
    final now = _now;
    final sortOrder = await _nextSortOrder(parentId);

    await _db.into(_db.tasks).insert(
          TasksCompanion.insert(
            id: id,
            createdAt: now,
            updatedAt: now,
            name: name,
            parentId: Value(parentId),
            color: Value(color),
            icon: Value(icon),
            sortOrder: Value(sortOrder),
          ),
        );

    return Task(
      id: id,
      name: name,
      parentId: parentId,
      color: color,
      icon: icon,
      sortOrder: sortOrder,
    );
  }

  Future<void> rename(String id, String name) =>
      _update(id, TasksCompanion(name: Value(name)));

  Future<void> setColor(String id, int? color) =>
      _update(id, TasksCompanion(color: Value(color)));

  Future<void> setArchived(String id, bool archived) =>
      _update(id, TasksCompanion(archived: Value(archived)));

  /// Reparents a task. Passing null makes it a root.
  ///
  /// Refuses to move a task into its own subtree, which would detach that
  /// subtree from the tree entirely and orphan every session under it.
  Future<void> move(String id, {String? newParentId}) async {
    if (newParentId != null) {
      if (newParentId == id) {
        throw ArgumentError('a task cannot be its own parent');
      }
      final descendants = await subtreeIds(id);
      if (descendants.contains(newParentId)) {
        throw ArgumentError('cannot move a task into its own subtree');
      }
    }

    await _update(
      id,
      TasksCompanion(
        parentId: Value(newParentId),
        sortOrder: Value(await _nextSortOrder(newParentId)),
      ),
    );
  }

  /// Writes the given order to a set of siblings.
  Future<void> reorder(List<String> orderedIds) async {
    await _db.transaction(() async {
      for (var i = 0; i < orderedIds.length; i++) {
        await _update(orderedIds[i], TasksCompanion(sortOrder: Value(i)));
      }
    });
  }

  /// Tombstones a task and its whole subtree.
  ///
  /// Sessions are left alone: their time really happened, and reports show
  /// them under the deleted task's last known name rather than losing hours.
  Future<void> delete(String id) async {
    final ids = await subtreeIds(id);
    if (ids.isEmpty) return;

    final now = _now;
    await (_db.update(_db.tasks)..where((t) => t.id.isIn(ids))).write(
      TasksCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  // ---------------------------------------------------------------- internal

  Future<void> _update(String id, TasksCompanion changes) async {
    await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
      changes.copyWith(
        updatedAt: Value(_now),
        dirty: const Value(true),
      ),
    );
  }

  Future<int> _nextSortOrder(String? parentId) async {
    final max = _db.tasks.sortOrder.max();
    final query = _db.selectOnly(_db.tasks)..addColumns([max]);
    query.where(parentId == null
        ? _db.tasks.parentId.isNull()
        : _db.tasks.parentId.equals(parentId));

    final row = await query.getSingleOrNull();
    return (row?.read(max) ?? -1) + 1;
  }

  Task _toTask(TaskRow row) => Task(
        id: row.id,
        name: row.name,
        parentId: row.parentId,
        color: row.color,
        icon: row.icon,
        archived: row.archived,
        sortOrder: row.sortOrder,
      );
}
