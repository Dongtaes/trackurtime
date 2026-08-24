import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/timer_controller.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/core/timer/pomodoro_config.dart';
import 'package:trackurtime/core/timer/timer_effect.dart';
import 'package:trackurtime/core/timer/timer_machine.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/data/repositories/session_repository.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';

/// An idle monitor a test can dial to any value.
class ScriptedIdleMonitor implements IdleMonitor {
  Duration? value;

  @override
  bool get isSupported => true;

  @override
  Future<Duration?> idleTime() async => value;

  @override
  void dispose() {}
}

void main() {
  final t0 = DateTime.utc(2026, 8, 21, 9);

  late AppDatabase db;
  late SessionRepository sessions;
  late FakeClock clock;
  late ScriptedIdleMonitor idle;
  late TimerController controller;
  late int counter;

  TimerController buildController({
    PomodoroConfig pomodoro = const PomodoroConfig(),
    Duration idleThreshold = const Duration(minutes: 5),
  }) {
    return TimerController(
      sessions: sessions,
      idleMonitor: idle,
      clock: clock,
      pomodoro: pomodoro,
      idleThreshold: idleThreshold,
      newId: () => 'id-${counter++}',
    );
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    clock = FakeClock(t0);
    counter = 0;
    sessions = SessionRepository(db, clock: clock);
    idle = ScriptedIdleMonitor();
    controller = buildController();
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
  });

  group('persistence on every transition', () {
    test('starting writes the session immediately', () async {
      await controller.start('math');

      final stored = await sessions.unfinished();
      expect(stored, hasLength(1));
      expect(stored.single.taskId, 'math');
    });

    test('a pause is on disk before the app could crash', () async {
      await controller.start('math');
      clock.advance(const Duration(minutes: 30));
      await controller.pause();

      final stored = (await sessions.unfinished()).single;
      expect(stored.segments, hasLength(2));
      expect(stored.segments.last.kind, SegmentKind.breakTime);
    });

    test('stopping leaves nothing unfinished', () async {
      await controller.start('math');
      clock.advance(const Duration(hours: 1));
      await controller.stop();

      expect(await sessions.unfinished(), isEmpty);
      expect(controller.state.isIdle, isTrue);
    });

    test('switching tasks persists both the closed and the new session',
        () async {
      await controller.start('math');
      clock.advance(const Duration(minutes: 20));
      await controller.start('physics');

      expect(await sessions.recentTaskIds(), ['physics', 'math']);
      expect((await sessions.unfinished()).single.taskId, 'physics');
    });
  });

  group('displayed state', () {
    test('worked time is recomputed on each tick, not accumulated', () async {
      await controller.start('work');
      clock.advance(const Duration(hours: 2));
      await controller.tick();

      expect(controller.state.worked, const Duration(hours: 2));

      // Ticking again at the same instant must not add anything.
      await controller.tick();
      expect(controller.state.worked, const Duration(hours: 2));
    });

    test('remaining counts down against a countdown target', () async {
      await controller.start('math',
          mode: TimerMode.countdown, target: const Duration(hours: 1));
      clock.advance(const Duration(minutes: 20));
      await controller.tick();

      expect(controller.state.remaining, const Duration(minutes: 40));
    });

    test('state changes are published to listeners', () async {
      final seen = <bool>[];
      final sub = controller.states.listen((s) => seen.add(s.isRunning));

      await controller.start('work');
      await controller.pause();
      await controller.resume();
      await pumpEventQueue();
      await sub.cancel();

      expect(seen, [true, false, true]);
    });
  });

  group('idle handling', () {
    test('a short absence produces no prompt', () async {
      await controller.start('work');
      clock.advance(const Duration(minutes: 30));
      idle.value = const Duration(minutes: 2);

      await controller.checkIdle();

      expect(controller.state.idlePrompt, isNull);
    });

    test('a long absence prompts once', () async {
      await controller.start('work');
      clock.advance(const Duration(minutes: 30));
      idle.value = const Duration(minutes: 12);

      await controller.checkIdle();
      expect(controller.state.idlePrompt!.idleFor, const Duration(minutes: 12));

      await controller.checkIdle();
      expect(controller.state.idlePrompt!.idleFor, const Duration(minutes: 12),
          reason: 'still the same absence, not a second prompt');
    });

    test('discarding the absence trims the time and clears the prompt',
        () async {
      await controller.start('work');
      clock.advance(const Duration(minutes: 30));
      idle.value = const Duration(minutes: 10);
      await controller.checkIdle();

      await controller.resolveIdle(IdleResolution.discard);

      expect(controller.state.idlePrompt, isNull);
      expect(controller.state.worked, const Duration(minutes: 20));

      final stored = (await sessions.unfinished()).single;
      expect(stored.workedAt(clock.now()), const Duration(minutes: 20));
    });

    test('keeping the absence leaves the time alone', () async {
      await controller.start('work');
      clock.advance(const Duration(minutes: 30));
      idle.value = const Duration(minutes: 10);
      await controller.checkIdle();

      await controller.resolveIdle(IdleResolution.keep);

      expect(controller.state.worked, const Duration(minutes: 30));
    });

    test('nothing is asked while the timer is paused', () async {
      await controller.start('work');
      await controller.pause();
      idle.value = const Duration(hours: 1);

      await controller.checkIdle();

      expect(controller.state.idlePrompt, isNull);
    });
  });

  group('effects reach the UI', () {
    test('a countdown reaching its target is announced', () async {
      final effects = <TimerEffect>[];
      final sub = controller.effects.listen(effects.add);

      await controller.start('math',
          mode: TimerMode.countdown, target: const Duration(minutes: 25));
      clock.advance(const Duration(minutes: 25));
      await controller.tick();
      await pumpEventQueue();
      await sub.cancel();

      expect(effects.whereType<CountdownElapsed>(), hasLength(1));
    });

    test('a pomodoro phase change is announced and persisted', () async {
      controller.dispose();
      controller = buildController(
        pomodoro: const PomodoroConfig(
          workLength: Duration(minutes: 25),
          breakLength: Duration(minutes: 5),
        ),
      );

      final effects = <TimerEffect>[];
      final sub = controller.effects.listen(effects.add);

      await controller.start('math', mode: TimerMode.pomodoro);
      clock.advance(const Duration(minutes: 25));
      await controller.tick();
      await pumpEventQueue();
      await sub.cancel();

      final change = effects.whereType<PomodoroPhaseChanged>().single;
      expect(change.enteringBreak, isTrue);
      expect((await sessions.unfinished()).single.segments, hasLength(2));
    });

    test('the phase countdown is derived, so a dropped tick does not skew it',
        () async {
      controller.dispose();
      controller = buildController(
        pomodoro: const PomodoroConfig(workLength: Duration(minutes: 25)),
      );

      await controller.start('math', mode: TimerMode.pomodoro);
      clock.advance(const Duration(minutes: 10));
      await controller.tick();

      expect(controller.state.phaseRemaining, const Duration(minutes: 15));
      expect(controller.state.isPomodoro, isTrue);
    });

    test('an elapsed work phase becomes a break the cycle will end itself',
        () async {
      controller.dispose();
      controller = buildController(
        pomodoro: const PomodoroConfig(
          workLength: Duration(minutes: 25),
          breakLength: Duration(minutes: 5),
        ),
      );

      await controller.start('math', mode: TimerMode.pomodoro);
      clock.advance(const Duration(minutes: 25));
      await controller.tick();

      expect(controller.state.completedWorkPhases, 1);
      expect(controller.state.isOnPomodoroBreak, isTrue);
      expect(controller.state.phaseRemaining, const Duration(minutes: 5),
          reason: 'the break countdown restarts at the break length');
    });

    test('a pause the user asked for is not reported as a cycle break',
        () async {
      controller.dispose();
      controller = buildController(
        pomodoro: const PomodoroConfig(workLength: Duration(minutes: 25)),
      );

      await controller.start('math', mode: TimerMode.pomodoro);
      clock.advance(const Duration(minutes: 5));
      await controller.pause();

      expect(controller.state.isPaused, isTrue);
      expect(controller.state.isOnPomodoroBreak, isFalse,
          reason: 'a manual pause waits to be told to resume, so the UI must '
              'not promise it comes back on its own');
    });
  });

  group('crash recovery', () {
    Future<Session> orphanedSession() async {
      await controller.start('work');
      clock.advance(const Duration(hours: 3));
      controller.dispose();
      controller = buildController();
      return (await sessions.unfinished()).single;
    }

    test('an orphaned session is surfaced on launch', () async {
      await orphanedSession();
      await controller.loadRecovery();

      expect(controller.state.recovery, hasLength(1));
      expect(controller.state.recovery.single.taskId, 'work');
    });

    test('recovering closes it at the chosen time and clears the prompt',
        () async {
      final orphan = await orphanedSession();
      await controller.loadRecovery();

      await controller.recoverSession(orphan,
          endAt: t0.add(const Duration(hours: 1)));

      expect(controller.state.recovery, isEmpty);
      expect(await sessions.unfinished(), isEmpty);

      final closed = (await sessions.byId(orphan.id))!;
      expect(closed.workedAt(clock.now()), const Duration(hours: 1));
    });

    test('discarding removes it entirely', () async {
      final orphan = await orphanedSession();
      await controller.loadRecovery();

      await controller.discardSession(orphan);

      expect(controller.state.recovery, isEmpty);
      expect(await sessions.byId(orphan.id), isNull);
    });
  });
}
