import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/core/timer/pomodoro_config.dart';
import 'package:trackurtime/core/timer/timer_effect.dart';
import 'package:trackurtime/core/timer/timer_machine.dart';

void main() {
  final t0 = DateTime.utc(2026, 8, 21, 9);

  late FakeClock clock;
  late int counter;

  String nextId() => 'id-${counter++}';

  TimerMachine build({
    PomodoroConfig pomodoro = const PomodoroConfig(),
    Duration idleThreshold = const Duration(minutes: 5),
  }) {
    return TimerMachine(
      clock: clock,
      newId: nextId,
      pomodoro: pomodoro,
      idleThreshold: idleThreshold,
    );
  }

  setUp(() {
    clock = FakeClock(t0);
    counter = 0;
  });

  group('lifecycle', () {
    test('starts idle', () {
      final m = build();
      expect(m.isIdle, isTrue);
      expect(m.session, isNull);
      expect(m.worked, Duration.zero);
    });

    test('start opens a session with one open work segment', () {
      final m = build();
      final result = m.start(taskId: 'math');

      final session = result.active!;
      expect(session.taskId, 'math');
      expect(session.mode, TimerMode.stopwatch);
      expect(session.startedAt, t0);
      expect(session.segments, hasLength(1));
      expect(session.segments.single.kind, SegmentKind.work);
      expect(session.segments.single.isOpen, isTrue);
      expect(m.isRunning, isTrue);
      expect(result.ended, isNull);
    });

    test('stop closes the open segment and ends the session', () {
      final m = build()..start(taskId: 'math');
      clock.advance(const Duration(minutes: 30));

      final ended = m.stop().ended!;
      expect(ended.endedAt, t0.add(const Duration(minutes: 30)));
      expect(ended.openSegment, isNull);
      expect(ended.workedAt(clock.now()), const Duration(minutes: 30));
      expect(m.isIdle, isTrue);
    });

    test('starting another task auto-stops the running one', () {
      final m = build()..start(taskId: 'math');
      clock.advance(const Duration(minutes: 20));

      final result = m.start(taskId: 'physics');

      expect(result.ended!.taskId, 'math');
      expect(result.ended!.workedAt(clock.now()), const Duration(minutes: 20));
      expect(result.active!.taskId, 'physics');
      expect(result.effects.single, isA<SessionAutoStopped>());
    });

    test('pause while idle is a programmer error', () {
      final m = build();
      expect(m.pause, throwsStateError);
      expect(m.stop, throwsStateError);
    });

    test('resume while already running is a programmer error', () {
      final m = build()..start(taskId: 'math');
      expect(m.resume, throwsStateError);
    });

    test('toggle starts, pauses, then resumes', () {
      final m = build();
      m.toggle(taskId: 'math');
      expect(m.isRunning, isTrue);

      m.toggle();
      expect(m.isPaused, isTrue);

      m.toggle();
      expect(m.isRunning, isTrue);
    });
  });

  group('elapsed time is derived, not accumulated', () {
    test('worked time follows the clock with no polling at all', () {
      final m = build()..start(taskId: 'work');

      // Simulates a suspended laptop: hours pass, the app runs no code.
      clock.advance(const Duration(hours: 8));

      expect(m.worked, const Duration(hours: 8));
    });

    test('polling repeatedly does not add time', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 5));

      for (var i = 0; i < 500; i++) {
        m.poll();
      }

      expect(m.worked, const Duration(minutes: 5));
    });

    test('a clock that jumps backwards never yields negative time', () {
      final m = build()..start(taskId: 'work');
      clock.setTo(t0.subtract(const Duration(hours: 1)));

      expect(m.worked, Duration.zero);
    });
  });

  group('pauses are recorded as breaks', () {
    test('pause closes work and opens a break', () {
      final m = build()..start(taskId: 'math');
      clock.advance(const Duration(hours: 1));

      final session = m.pause().active!;

      expect(session.segments, hasLength(2));
      expect(session.segments[0].kind, SegmentKind.work);
      expect(session.segments[0].isOpen, isFalse);
      expect(session.segments[1].kind, SegmentKind.breakTime);
      expect(session.segments[1].isOpen, isTrue);
      expect(m.isPaused, isTrue);
    });

    test('worked time freezes while paused and break time grows', () {
      final m = build()..start(taskId: 'math');
      clock.advance(const Duration(hours: 1));
      m.pause();
      clock.advance(const Duration(minutes: 10));

      expect(m.worked, const Duration(hours: 1));
      expect(m.onBreak, const Duration(minutes: 10));
    });

    test('the study case: 1h of work with a 10min break, then stopped', () {
      final m = build()..start(taskId: 'math', mode: TimerMode.countdown,
          target: const Duration(hours: 1));
      clock.advance(const Duration(minutes: 40));
      m.pause();
      clock.advance(const Duration(minutes: 10));
      m.resume();
      clock.advance(const Duration(minutes: 20));

      final ended = m.stop().ended!;
      final now = clock.now();

      expect(ended.workedAt(now), const Duration(hours: 1));
      expect(ended.brokeAt(now), const Duration(minutes: 10));
      expect(ended.spanAt(now), const Duration(minutes: 70));
      expect(ended.segments.map((s) => s.kind), [
        SegmentKind.work,
        SegmentKind.breakTime,
        SegmentKind.work,
      ]);
    });
  });

  group('countdown', () {
    test('announces the target exactly once and keeps running', () {
      final m = build()
        ..start(
          taskId: 'math',
          mode: TimerMode.countdown,
          target: const Duration(hours: 1),
        );

      clock.advance(const Duration(minutes: 59));
      expect(m.poll().effects, isEmpty);

      clock.advance(const Duration(minutes: 1));
      expect(m.poll().effects.single, isA<CountdownElapsed>());

      clock.advance(const Duration(minutes: 1));
      expect(m.poll().effects, isEmpty, reason: 'announced once, not per poll');
      expect(m.isRunning, isTrue, reason: 'countdown does not auto-stop');
    });

    test('overtime accrues past the target and remaining floors at zero', () {
      final m = build()
        ..start(
          taskId: 'math',
          mode: TimerMode.countdown,
          target: const Duration(hours: 1),
        );

      clock.advance(const Duration(minutes: 75));
      final now = clock.now();

      expect(m.session!.overtimeAt(now), const Duration(minutes: 15));
      expect(m.session!.remainingAt(now), Duration.zero);
    });

    test('a paused countdown does not consume its target', () {
      final m = build()
        ..start(
          taskId: 'math',
          mode: TimerMode.countdown,
          target: const Duration(hours: 1),
        );
      clock.advance(const Duration(minutes: 30));
      m.pause();
      clock.advance(const Duration(hours: 3));

      expect(m.session!.remainingAt(clock.now()), const Duration(minutes: 30));
      expect(m.poll().effects, isEmpty);
    });
  });

  group('pomodoro', () {
    const config = PomodoroConfig(
      workLength: Duration(minutes: 25),
      breakLength: Duration(minutes: 5),
      longBreakLength: Duration(minutes: 15),
      workPhasesPerLongBreak: 4,
    );

    test('advances work to break at the configured length', () {
      final m = build(pomodoro: config)
        ..start(taskId: 'math', mode: TimerMode.pomodoro);

      clock.advance(const Duration(minutes: 25));
      final result = m.poll();

      final effect = result.effects.single as PomodoroPhaseChanged;
      expect(effect.enteringBreak, isTrue);
      expect(effect.completedWorkPhases, 1);
      expect(effect.phaseLength, const Duration(minutes: 5));
      expect(m.isPaused, isTrue);
    });

    test('a late poll still puts the boundary at the true phase end', () {
      final m = build(pomodoro: config)
        ..start(taskId: 'math', mode: TimerMode.pomodoro);

      // Poll arrives 3 minutes after the phase actually ended.
      clock.advance(const Duration(minutes: 28));
      final session = m.poll().active!;

      expect(session.segments[0].endedAt, t0.add(const Duration(minutes: 25)));
      expect(session.workedAt(clock.now()), const Duration(minutes: 25));
      expect(session.brokeAt(clock.now()), const Duration(minutes: 3));
    });

    test('advances break back to work', () {
      final m = build(pomodoro: config)
        ..start(taskId: 'math', mode: TimerMode.pomodoro);

      clock.advance(const Duration(minutes: 25));
      m.poll();
      clock.advance(const Duration(minutes: 5));
      final effect = m.poll().effects.single as PomodoroPhaseChanged;

      expect(effect.enteringBreak, isFalse);
      expect(m.isRunning, isTrue);
    });

    test('the fourth work phase earns a long break', () {
      final m = build(pomodoro: config)
        ..start(taskId: 'math', mode: TimerMode.pomodoro);

      PomodoroPhaseChanged? last;
      for (var phase = 0; phase < 4; phase++) {
        clock.advance(const Duration(minutes: 25));
        last = m.poll().effects.single as PomodoroPhaseChanged;
        if (phase < 3) {
          clock.advance(const Duration(minutes: 5));
          m.poll();
        }
      }

      expect(last!.completedWorkPhases, 4);
      expect(last.phaseLength, const Duration(minutes: 15));
    });

    test('a manual pause is never auto-advanced', () {
      final m = build(pomodoro: config)
        ..start(taskId: 'math', mode: TimerMode.pomodoro);

      clock.advance(const Duration(minutes: 10));
      m.pause();
      clock.advance(const Duration(hours: 2));

      expect(m.poll().effects, isEmpty);
      expect(m.isPaused, isTrue, reason: 'the user decides when to come back');
    });
  });

  group('idle detection', () {
    test('an absence below the threshold says nothing', () {
      final m = build(idleThreshold: const Duration(minutes: 5))
        ..start(taskId: 'work');
      clock.advance(const Duration(minutes: 10));

      expect(m.reportIdle(const Duration(minutes: 2)).effects, isEmpty);
      expect(m.isAwaitingIdleResolution, isFalse);
    });

    test('one absence prompts once, not once per report', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 20));

      expect(m.reportIdle(const Duration(minutes: 6)).effects.single,
          isA<IdleDetected>());
      clock.advance(const Duration(minutes: 1));
      expect(m.reportIdle(const Duration(minutes: 7)).effects, isEmpty);
    });

    test('nothing is reported while paused', () {
      final m = build()..start(taskId: 'work');
      m.pause();
      expect(m.reportIdle(const Duration(minutes: 30)).effects, isEmpty);
    });

    test('keep leaves the work segment untouched', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 20));
      m.reportIdle(const Duration(minutes: 5));

      final session = m
          .resolveIdle(IdleResolution.keep, idleFor: const Duration(minutes: 5))
          .active!;

      expect(session.segments, hasLength(1));
      expect(session.workedAt(clock.now()), const Duration(minutes: 20));
      expect(m.isAwaitingIdleResolution, isFalse);
    });

    test('discard trims the work back to the start of the absence', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 15));
      m.reportIdle(const Duration(minutes: 5));

      final session = m
          .resolveIdle(IdleResolution.discard,
              idleFor: const Duration(minutes: 5))
          .active!;
      final now = clock.now();

      expect(session.workedAt(now), const Duration(minutes: 10));
      expect(session.brokeAt(now), Duration.zero);
      expect(session.idledAt(now), Duration.zero);
      expect(session.segments.last.isOpen, isTrue);
      expect(session.segments.last.startedAt, now);
    });

    test('asIdle records the absence and resumes work', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 15));
      m.reportIdle(const Duration(minutes: 5));

      final session = m
          .resolveIdle(IdleResolution.asIdle,
              idleFor: const Duration(minutes: 5))
          .active!;
      final now = clock.now();

      expect(session.workedAt(now), const Duration(minutes: 10));
      expect(session.idledAt(now), const Duration(minutes: 5));
      expect(session.segments.map((s) => s.kind), [
        SegmentKind.work,
        SegmentKind.idle,
        SegmentKind.work,
      ]);
    });

    test('an absence covering the whole segment leaves no work behind', () {
      final m = build()..start(taskId: 'work');
      clock.advance(const Duration(minutes: 5));
      m.reportIdle(const Duration(minutes: 30));

      final session = m
          .resolveIdle(IdleResolution.discard,
              idleFor: const Duration(minutes: 30))
          .active!;

      expect(session.workedAt(clock.now()), Duration.zero);
      expect(session.segments, hasLength(1));
      expect(session.segments.single.isOpen, isTrue);
    });
  });
}
