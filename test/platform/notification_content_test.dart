import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/core/timer/timer_effect.dart';
import 'package:trackurtime/platform/notifications/notification_content.dart';

Session _session({Duration? target}) => Session(
      id: 's1',
      taskId: 'task-1',
      mode: target == null ? TimerMode.stopwatch : TimerMode.countdown,
      startedAt: DateTime.utc(2026, 8, 21, 9),
      target: target,
      segments: [
        Segment(
          id: 'seg1',
          sessionId: 's1',
          kind: SegmentKind.work,
          startedAt: DateTime.utc(2026, 8, 21, 9),
        ),
      ],
    );

void main() {
  test('a finished countdown says so and names the task', () {
    final content = NotificationContent.of(
      CountdownElapsed(_session(target: const Duration(minutes: 25))),
      taskName: 'Math',
    );

    expect(content, isNotNull);
    expect(content!.title, 'Time is up');
    expect(content.body, contains('Math'));
  });

  test('a countdown notification says the timer is still running', () {
    final content = NotificationContent.of(
      CountdownElapsed(_session(target: const Duration(minutes: 25))),
      taskName: 'Math',
    );

    expect(
      content!.body.toLowerCase(),
      contains('still running'),
      reason: 'the design has a countdown keep accruing overtime rather than '
          'auto-stopping, so a notification that only said "done" would '
          'mislead the user into thinking tracking had ended',
    );
  });

  test('entering a Pomodoro break announces the break length', () {
    final content = NotificationContent.of(
      PomodoroPhaseChanged(
        session: _session(),
        enteringBreak: true,
        completedWorkPhases: 2,
        phaseLength: const Duration(minutes: 5),
      ),
      taskName: 'Math',
    );

    expect(content!.title, 'Break time');
    expect(content.body, contains('5 min'));
  });

  test('leaving a Pomodoro break announces the work length', () {
    final content = NotificationContent.of(
      PomodoroPhaseChanged(
        session: _session(),
        enteringBreak: false,
        completedWorkPhases: 2,
        phaseLength: const Duration(minutes: 25),
      ),
      taskName: 'Math',
    );

    expect(content!.title, 'Back to work');
    expect(content.body, contains('25 min'));
  });

  test('an idle stretch reports how long, and that it is waiting on an answer',
      () {
    final content = NotificationContent.of(
      IdleDetected(
        idleSince: DateTime.utc(2026, 8, 21, 9),
        idleFor: const Duration(minutes: 12),
      ),
      taskName: 'Math',
    );

    expect(content!.title, 'Still there?');
    expect(content.body, contains('12 min'));
  });

  test('an auto-stopped session is not announced', () {
    final content = NotificationContent.of(
      SessionAutoStopped(_session()),
      taskName: 'Math',
    );

    expect(
      content,
      isNull,
      reason: 'auto-stop happens because the user just started another task, '
          'so they already know; a popup for it would be noise',
    );
  });

  test('durations read as minutes, not as Dart Duration.toString()', () {
    final content = NotificationContent.of(
      IdleDetected(
        idleSince: DateTime.utc(2026, 8, 21, 9),
        idleFor: const Duration(hours: 1, minutes: 5),
      ),
      taskName: 'Math',
    );

    expect(content!.body, contains('1 h 5 min'));
    expect(content.body, isNot(contains('1:05:00.000000')));
  });

  test('a missing task name does not produce a null in the text', () {
    final content = NotificationContent.of(
      CountdownElapsed(_session(target: const Duration(minutes: 25))),
    );

    expect(content!.body, isNot(contains('null')));
  });
}
