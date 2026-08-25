import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/timer_controller.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/platform/foreground/tracking_notification.dart';

void main() {
  final startedAt = DateTime.utc(2026, 8, 25, 9);

  Session session({
    TimerMode mode = TimerMode.stopwatch,
    Duration? target,
    SegmentKind open = SegmentKind.work,
  }) =>
      Session(
        id: 'ses',
        taskId: 'task',
        mode: mode,
        startedAt: startedAt,
        target: target,
        segments: [
          Segment(
            id: 'seg',
            sessionId: 'ses',
            kind: open,
            startedAt: startedAt,
          ),
        ],
      );

  test('nothing running produces no notification at all', () {
    expect(TrackingNotification.of(const TimerUiState()), isNull,
        reason: 'an ongoing notification is undismissable, so one that '
            'reports nothing cannot be got rid of');
  });

  test('a running session shows the task and the elapsed time', () {
    final notification = TrackingNotification.of(
      TimerUiState(session: session(), worked: const Duration(minutes: 42)),
      taskName: 'Math',
    )!;

    expect(notification.title, 'Math');
    expect(notification.text, contains('00:42:00'));
  });

  test('the toggle button says what it will do', () {
    final running = TrackingNotification.of(
      TimerUiState(session: session()),
      taskName: 'Math',
    )!;
    expect(running.buttons.first.label, 'Pause');

    final paused = TrackingNotification.of(
      TimerUiState(session: session(open: SegmentKind.breakTime)),
      taskName: 'Math',
    )!;
    expect(paused.buttons.first.label, 'Resume');
    expect(paused.text, contains('paused'));
  });

  test('a Pomodoro break is not reported as a pause', () {
    final notification = TrackingNotification.of(
      TimerUiState(
        session: session(
          mode: TimerMode.pomodoro,
          target: const Duration(minutes: 25),
          open: SegmentKind.breakTime,
        ),
        worked: const Duration(minutes: 25),
      ),
      taskName: 'Math',
    )!;

    expect(notification.text, contains('on a break'));
    expect(notification.text, isNot(contains('paused')),
        reason: 'the cycle resumes on its own and a manual pause does not, '
            'which is what someone glancing at a lock screen decides on');
  });

  test('a countdown reports the time left, not the time spent', () {
    final notification = TrackingNotification.of(
      TimerUiState(
        session: session(
          mode: TimerMode.countdown,
          target: const Duration(minutes: 25),
        ),
        worked: const Duration(minutes: 10),
      ),
      taskName: 'Math',
    )!;

    expect(notification.text, contains('00:15:00'));
    expect(notification.text, contains('left of 25m'));
  });

  test('an overrun countdown counts up and says it is over', () {
    final notification = TrackingNotification.of(
      TimerUiState(
        session: session(
          mode: TimerMode.countdown,
          target: const Duration(minutes: 25),
        ),
        worked: const Duration(minutes: 30),
      ),
      taskName: 'Math',
    )!;

    expect(notification.text, contains('00:05:00'));
    expect(notification.text, contains('over 25m'));
  });

  test('button ids map to the actions they name', () {
    expect(TrackingNotification.actionFor(TrackingNotification.toggleId),
        TrackingAction.toggle);
    expect(TrackingNotification.actionFor(TrackingNotification.stopId),
        TrackingAction.stop);
    expect(TrackingNotification.actionFor('whatever'), TrackingAction.none,
        reason: 'an unknown id must do nothing rather than guess');
  });
}
