import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/core/timer/timer_machine.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/session_repository.dart';

void main() {
  final t0 = DateTime.utc(2026, 8, 21, 9);

  late AppDatabase db;
  late SessionRepository repo;
  late FakeClock clock;
  late TimerMachine machine;
  late int counter;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    clock = FakeClock(t0);
    counter = 0;
    repo = SessionRepository(db, clock: clock);
    machine = TimerMachine(clock: clock, newId: () => 'id-${counter++}');
  });

  tearDown(() => db.close());

  /// Persists whatever a command produced, exactly as the app will.
  Future<void> persist(TimerResult result) async {
    if (result.ended != null) await repo.save(result.ended!);
    if (result.active != null) await repo.save(result.active!);
  }

  group('round trip', () {
    test('a session with breaks reloads with identical totals', () async {
      await persist(machine.start(taskId: 'math'));
      clock.advance(const Duration(minutes: 40));
      await persist(machine.pause());
      clock.advance(const Duration(minutes: 10));
      await persist(machine.resume());
      clock.advance(const Duration(minutes: 20));
      final ended = machine.stop().ended!;
      await repo.save(ended);

      final loaded = (await repo.byId(ended.id))!;
      final now = clock.now();

      expect(loaded.taskId, 'math');
      expect(loaded.mode, TimerMode.stopwatch);
      expect(loaded.workedAt(now), const Duration(hours: 1));
      expect(loaded.brokeAt(now), const Duration(minutes: 10));
      expect(loaded.segments.map((s) => s.kind),
          [SegmentKind.work, SegmentKind.breakTime, SegmentKind.work]);
      expect(loaded.segments.every((s) => s.startedAt.isUtc), isTrue);
    });

    test('a countdown target survives the round trip', () async {
      final started = machine
          .start(
            taskId: 'math',
            mode: TimerMode.countdown,
            target: const Duration(hours: 1),
          )
          .active!;
      await repo.save(started);

      final loaded = (await repo.byId(started.id))!;
      expect(loaded.mode, TimerMode.countdown);
      expect(loaded.target, const Duration(hours: 1));
    });

    test('saving repeatedly updates in place rather than duplicating',
        () async {
      await persist(machine.start(taskId: 'work'));
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(minutes: 1));
        await persist(machine.poll());
      }

      expect(await db.select(db.sessions).get(), hasLength(1));
      expect(await db.select(db.segments).get(), hasLength(1));
    });
  });

  group('discarded idle time', () {
    test('a dropped segment is tombstoned, not silently removed', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(minutes: 5));
      machine.reportIdle(const Duration(minutes: 30));
      await persist(machine.resolveIdle(
        IdleResolution.discard,
        idleFor: const Duration(minutes: 30),
      ));

      final rows = await db.select(db.segments).get();
      final tombstoned = rows.where((r) => r.deletedAt != null);

      expect(tombstoned, hasLength(1),
          reason: 'the abandoned work segment must propagate as a delete');
      expect(tombstoned.single.dirty, isTrue);

      final loaded = (await repo.byId(machine.session!.id))!;
      expect(loaded.segments, hasLength(1));
      expect(loaded.workedAt(clock.now()), Duration.zero);
    });
  });

  group('crash recovery', () {
    test('a session left open is found again on the next launch', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 3));

      // No stop(): the process died here.
      final orphans = await repo.unfinished();

      expect(orphans, hasLength(1));
      expect(orphans.single.taskId, 'work');
      expect(orphans.single.openSegment, isNotNull);
    });

    test('a finished session is not mistaken for a crash', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(minutes: 5));
      await repo.save(machine.stop().ended!);

      expect(await repo.unfinished(), isEmpty);
    });

    test('closeAt trims the open segment to the chosen end time', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 3));
      final orphan = (await repo.unfinished()).single;

      final closed = await repo.closeAt(orphan, t0.add(const Duration(hours: 1)));

      expect(closed.endedAt, t0.add(const Duration(hours: 1)));
      expect(closed.workedAt(clock.now()), const Duration(hours: 1));
      expect(await repo.unfinished(), isEmpty);
    });

    test('closeAt drops segments that began after the chosen end time',
        () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(minutes: 30));
      await persist(machine.pause());
      clock.advance(const Duration(minutes: 30));
      await persist(machine.resume());
      clock.advance(const Duration(hours: 5));

      final orphan = (await repo.unfinished()).single;
      final closed =
          await repo.closeAt(orphan, t0.add(const Duration(minutes: 30)));

      expect(closed.segments, hasLength(1));
      expect(closed.workedAt(clock.now()), const Duration(minutes: 30));
      expect(closed.brokeAt(clock.now()), Duration.zero);
    });

    test('closeAt refuses to end a session before it began', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 1));
      final orphan = (await repo.unfinished()).single;

      final closed =
          await repo.closeAt(orphan, t0.subtract(const Duration(days: 1)));

      expect(closed.endedAt, t0);
      expect(closed.workedAt(clock.now()), Duration.zero);
    });

    test('discard tombstones the session and all its segments', () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 3));
      final orphan = (await repo.unfinished()).single;

      await repo.discard(orphan);

      expect(await repo.unfinished(), isEmpty);
      expect(await repo.byId(orphan.id), isNull);
      expect((await db.select(db.sessions).get()).single.deletedAt, isNotNull);
      expect((await db.select(db.segments).get()).single.deletedAt, isNotNull);
    });
  });

  group('queries', () {
    test('recentTaskIds is ordered by most recently tracked', () async {
      for (final task in ['math', 'physics', 'math', 'admin']) {
        await persist(machine.start(taskId: task));
        clock.advance(const Duration(minutes: 10));
      }
      await repo.save(machine.stop().ended!);

      expect(await repo.recentTaskIds(limit: 3), ['admin', 'math', 'physics']);
    });

    test('segmentsOverlapping includes a session straddling the window edge',
        () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 4));
      await repo.save(machine.stop().ended!);

      // Window starts two hours into the session and ends after it.
      final found = await repo.segmentsOverlapping(
        t0.add(const Duration(hours: 2)),
        t0.add(const Duration(hours: 6)),
      );

      expect(found, hasLength(1));
      expect(found.single.taskId, 'work');
    });

    test('segmentsOverlapping excludes segments entirely outside the window',
        () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(hours: 1));
      await repo.save(machine.stop().ended!);

      final found = await repo.segmentsOverlapping(
        t0.add(const Duration(days: 1)),
        t0.add(const Duration(days: 2)),
      );

      expect(found, isEmpty);
    });

    test('an open segment counts toward the window it is still running in',
        () async {
      await persist(machine.start(taskId: 'work'));
      clock.advance(const Duration(minutes: 30));

      final found = await repo.segmentsOverlapping(
        t0,
        t0.add(const Duration(hours: 1)),
      );

      expect(found, hasLength(1));
      expect(found.single.isOpen, isTrue);
    });
  });
}
