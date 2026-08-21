import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/entities/goal.dart';
import '../db/database.dart';
import 'ids.dart';

/// Reads and writes weekly goals.
///
/// Like every other repository here: writes stamp `updatedAt` and set `dirty`,
/// deletes are tombstones, so the sync engine can arrive later without a
/// migration.
class GoalRepository {
  GoalRepository(
    this._db, {
    Clock clock = const SystemClock(),
    IdGenerator? newId,
  })  : _clock = clock,
        _newId = newId ?? uuidV7;

  final AppDatabase _db;
  final Clock _clock;
  final IdGenerator _newId;

  int get _now => _clock.now().millisecondsSinceEpoch;

  /// Every live goal, at most one per task — the most recently active one.
  Future<List<Goal>> active({DateTime? asOf}) async {
    final at = (asOf ?? _clock.now()).millisecondsSinceEpoch;

    final rows = await (_db.select(_db.goals)
          ..where((g) => g.deletedAt.isNull() & g.activeFrom.isSmallerOrEqualValue(at))
          ..orderBy([(g) => OrderingTerm.desc(g.activeFrom)]))
        .get();

    // Several rows can exist per task because changing a target writes a new
    // one rather than rewriting history. The newest that has taken effect wins.
    final byTask = <String, Goal>{};
    for (final row in rows) {
      byTask.putIfAbsent(row.taskId, () => _toGoal(row));
    }
    return byTask.values.toList();
  }

  Future<Goal?> forTask(String taskId, {DateTime? asOf}) async {
    final goals = await active(asOf: asOf);
    return goals.where((g) => g.taskId == taskId).firstOrNull;
  }

  Stream<List<Goal>> watchActive() =>
      (_db.select(_db.goals)..where((g) => g.deletedAt.isNull()))
          .watch()
          .asyncMap((_) => active());

  /// Sets a task's weekly target, replacing any target already in force this
  /// week rather than stacking a second row on the same day.
  Future<Goal> setWeekly(String taskId, Duration target) async {
    final now = _clock.now();
    final existing = await forTask(taskId, asOf: now);

    if (existing != null && _sameInstant(existing.activeFrom, now)) {
      await (_db.update(_db.goals)..where((g) => g.id.equals(existing.id)))
          .write(GoalsCompanion(
        targetSeconds: Value(target.inSeconds),
        updatedAt: Value(_now),
        dirty: const Value(true),
      ));
      return existing.copyWith(target: target);
    }

    final goal = Goal(
      id: _newId(),
      taskId: taskId,
      target: target,
      activeFrom: now,
    );

    await _db.into(_db.goals).insert(GoalsCompanion.insert(
          id: goal.id,
          taskId: taskId,
          targetSeconds: target.inSeconds,
          activeFrom: now.millisecondsSinceEpoch,
          createdAt: _now,
          updatedAt: _now,
        ));

    return goal;
  }

  /// Tombstones the goal. Time already tracked is untouched.
  Future<void> clear(String taskId) async {
    await (_db.update(_db.goals)
          ..where((g) => g.taskId.equals(taskId) & g.deletedAt.isNull()))
        .write(GoalsCompanion(
      deletedAt: Value(_now),
      updatedAt: Value(_now),
      dirty: const Value(true),
    ));
  }

  static bool _sameInstant(DateTime a, DateTime b) =>
      a.toUtc().millisecondsSinceEpoch == b.toUtc().millisecondsSinceEpoch;

  Goal _toGoal(GoalRow row) => Goal(
        id: row.id,
        taskId: row.taskId,
        target: Duration(seconds: row.targetSeconds),
        activeFrom: DateTime.fromMillisecondsSinceEpoch(row.activeFrom, isUtc: true),
      );
}
