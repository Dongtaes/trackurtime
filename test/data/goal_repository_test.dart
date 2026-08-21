import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/goal.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/goal_repository.dart';
import 'package:trackurtime/data/repositories/task_repository.dart';

void main() {
  late AppDatabase db;
  late FakeClock clock;
  late GoalRepository goals;
  late TaskRepository tasks;
  late int counter;

  setUp(() async {
    db = AppDatabase.memory();
    clock = FakeClock(DateTime.utc(2026, 8, 21, 9));
    counter = 0;
    goals = GoalRepository(db, clock: clock, newId: () => 'g${counter++}');
    tasks = TaskRepository(db, clock: clock, newId: () => 't${counter++}');
  });

  tearDown(() => db.close());

  test('a task with no goal has none', () async {
    final task = await tasks.create(name: 'Math');

    expect(await goals.forTask(task.id), isNull);
  });

  test('setting a target stores it', () async {
    final task = await tasks.create(name: 'Math');

    await goals.setWeekly(task.id, const Duration(hours: 10));

    expect((await goals.forTask(task.id))!.target, const Duration(hours: 10));
  });

  test('changing a target on the same day replaces it rather than stacking',
      () async {
    final task = await tasks.create(name: 'Math');

    await goals.setWeekly(task.id, const Duration(hours: 10));
    await goals.setWeekly(task.id, const Duration(hours: 12));

    expect((await goals.forTask(task.id))!.target, const Duration(hours: 12));
    expect((await goals.active()).length, 1,
        reason: 'two live goals for one task would make progress ambiguous');
  });

  test('a target changed later keeps the old one for earlier weeks', () async {
    final task = await tasks.create(name: 'Math');
    await goals.setWeekly(task.id, const Duration(hours: 10));

    clock.setTo(DateTime.utc(2026, 9, 1, 9));
    await goals.setWeekly(task.id, const Duration(hours: 20));

    final back = await goals.forTask(task.id, asOf: DateTime.utc(2026, 8, 25));

    expect(
      back!.target,
      const Duration(hours: 10),
      reason: 'rewriting the old row would silently restate what last month '
          'was measured against',
    );
    expect((await goals.forTask(task.id))!.target, const Duration(hours: 20));
  });

  test('a goal that has not taken effect yet is not applied', () async {
    final task = await tasks.create(name: 'Math');
    await goals.setWeekly(task.id, const Duration(hours: 10));

    expect(
      await goals.forTask(task.id, asOf: DateTime.utc(2026, 8, 20)),
      isNull,
    );
  });

  test('clearing a goal tombstones it rather than erasing it', () async {
    final task = await tasks.create(name: 'Math');
    await goals.setWeekly(task.id, const Duration(hours: 10));

    await goals.clear(task.id);

    expect(await goals.forTask(task.id), isNull);
    expect(
      await db.customSelect('SELECT COUNT(*) AS n FROM goals').getSingle(),
      isNotNull,
    );
    final row = await db
        .customSelect('SELECT deleted_at, dirty FROM goals LIMIT 1')
        .getSingle();
    expect(row.read<int?>('deleted_at'), isNotNull,
        reason: 'a hard delete would break the sync engine this schema was '
            'built for');
    expect(row.read<bool>('dirty'), isTrue);
  });

  test('every write stamps updatedAt and marks the row dirty', () async {
    final task = await tasks.create(name: 'Math');
    await goals.setWeekly(task.id, const Duration(hours: 10));

    final row = await db
        .customSelect('SELECT updated_at, dirty FROM goals LIMIT 1')
        .getSingle();

    expect(row.read<int>('updated_at'), clock.now().millisecondsSinceEpoch);
    expect(row.read<bool>('dirty'), isTrue);
  });

  group('progress', () {
    final goal = Goal(
      id: 'g1',
      taskId: 't1',
      target: const Duration(hours: 10),
      activeFrom: DateTime.utc(2026, 8, 17),
    );

    test('reports how much is left', () {
      final progress =
          GoalProgress(goal: goal, worked: const Duration(hours: 4));

      expect(progress.remaining, const Duration(hours: 6));
      expect(progress.isMet, isFalse);
      expect(progress.fraction, closeTo(0.4, 0.001));
    });

    test('a met goal reports no remainder', () {
      final progress =
          GoalProgress(goal: goal, worked: const Duration(hours: 10));

      expect(progress.isMet, isTrue);
      expect(progress.remaining, Duration.zero);
    });

    test('exceeding the target reports the excess but does not overflow the bar',
        () {
      final progress =
          GoalProgress(goal: goal, worked: const Duration(hours: 13));

      expect(progress.overBy, const Duration(hours: 3));
      expect(progress.fraction, 1.0,
          reason: 'a progress bar cannot draw past its track, but the overage '
              'still has to be reportable');
    });
  });
}
