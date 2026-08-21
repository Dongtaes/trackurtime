import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/app/timer_controller.dart';
import 'package:trackurtime/platform/tray/tray_presentation.dart';

Session _session({
  String taskId = 'task-1',
  bool paused = false,
  Duration? target,
}) {
  return Session(
    id: 's1',
    taskId: taskId,
    mode: target == null ? TimerMode.stopwatch : TimerMode.countdown,
    startedAt: DateTime.utc(2026, 8, 21, 9),
    target: target,
    segments: [
      Segment(
        id: 'seg1',
        sessionId: 's1',
        kind: paused ? SegmentKind.breakTime : SegmentKind.work,
        startedAt: DateTime.utc(2026, 8, 21, 9),
      ),
    ],
  );
}

void main() {
  group('icon', () {
    test('each timer state gets its own icon', () {
      final idle = TrayPresentation.of(const TimerUiState());
      final running = TrayPresentation.of(
        TimerUiState(session: _session(), worked: const Duration(minutes: 1)),
      );
      final paused = TrayPresentation.of(
        TimerUiState(session: _session(paused: true)),
      );

      expect({idle.iconPath, running.iconPath, paused.iconPath}, hasLength(3),
          reason: 'the icon is the only at-a-glance state indicator, since '
              'Linux has no tray tooltip');
    });
  });

  group('title', () {
    test('shows the task name and elapsed time while running', () {
      final presentation = TrayPresentation.of(
        TimerUiState(
          session: _session(),
          worked: const Duration(hours: 0, minutes: 42, seconds: 13),
        ),
        taskName: 'Math',
      );

      expect(presentation.title, 'Math — 00:42:13');
    });

    test('counts past a day without wrapping to zero', () {
      final presentation = TrayPresentation.of(
        TimerUiState(
          session: _session(),
          worked: const Duration(hours: 26, minutes: 5, seconds: 4),
        ),
        taskName: 'Math',
      );

      expect(presentation.title, 'Math — 26:05:04',
          reason: 'an 8-hour workday timer left running over a weekend must '
              'not silently restart its display');
    });

    test('says so when paused', () {
      final presentation = TrayPresentation.of(
        TimerUiState(
          session: _session(paused: true),
          worked: const Duration(minutes: 5),
        ),
        taskName: 'Math',
      );

      expect(presentation.title, 'Math — 00:05:00 (paused)');
    });

    test('falls back to the task id when the name is not loaded yet', () {
      final presentation = TrayPresentation.of(
        TimerUiState(session: _session(taskId: 'task-1')),
      );

      expect(presentation.title, startsWith('task-1'));
    });

    test('is just the app name when idle', () {
      expect(TrayPresentation.of(const TimerUiState()).title, 'TrackUrTime');
    });

    test('a countdown shows time remaining, not time elapsed', () {
      final presentation = TrayPresentation.of(
        TimerUiState(
          session: _session(target: const Duration(minutes: 25)),
          worked: const Duration(minutes: 10),
        ),
        taskName: 'Math',
      );

      expect(presentation.title, 'Math — 00:15:00 left');
    });

    test('an overrun countdown keeps counting up, marked as over', () {
      final presentation = TrayPresentation.of(
        TimerUiState(
          session: _session(target: const Duration(minutes: 25)),
          worked: const Duration(minutes: 30),
        ),
        taskName: 'Math',
      );

      expect(presentation.title, 'Math — 00:05:00 over',
          reason: 'the design says a countdown notifies at zero and keeps '
              'accruing; the tray has to show that overtime honestly');
    });
  });

  group('menu', () {
    test('the first item is the status, and it is not clickable', () {
      final presentation = TrayPresentation.of(
        TimerUiState(session: _session(), worked: const Duration(minutes: 1)),
        taskName: 'Math',
      );

      expect(presentation.items.first.label, presentation.title);
      expect(presentation.items.first.enabled, isFalse,
          reason: 'with no tooltip and no click event on Linux, the status has '
              'to live in the menu, but it is a label rather than an action');
    });

    test('offers Pause while running and Resume while paused', () {
      final running = TrayPresentation.of(TimerUiState(session: _session()));
      final paused =
          TrayPresentation.of(TimerUiState(session: _session(paused: true)));

      expect(running.items.map((i) => i.label), contains('Pause'));
      expect(paused.items.map((i) => i.label), contains('Resume'));
    });

    test('hides Pause and Stop when there is nothing to pause or stop', () {
      final idle = TrayPresentation.of(const TimerUiState());
      final labels = idle.items.map((i) => i.label);

      expect(labels, isNot(contains('Pause')));
      expect(labels, isNot(contains('Stop')));
    });

    test('lists recent tasks to start, newest first', () {
      final presentation = TrayPresentation.of(
        const TimerUiState(),
        recentTasks: const [
          TrayTask(id: 't1', name: 'Math'),
          TrayTask(id: 't2', name: 'Client A'),
        ],
      );

      final starts =
          presentation.items.where((i) => i.action == TrayAction.startTask);

      expect(starts.map((i) => i.label), ['Math', 'Client A']);
      expect(starts.map((i) => i.taskId), ['t1', 't2']);
    });

    test('always offers Show window and Quit', () {
      for (final state in [
        const TimerUiState(),
        TimerUiState(session: _session()),
        TimerUiState(session: _session(paused: true)),
      ]) {
        final actions = TrayPresentation.of(state).items.map((i) => i.action);

        expect(actions, contains(TrayAction.showWindow));
        expect(actions, contains(TrayAction.quit),
            reason: 'close-to-tray means the menu is the only way out of the '
                'app once the window is hidden');
      }
    });

    test('never emits two separators in a row or a trailing one', () {
      // Menu sections come and go with the timer state, so the separators
      // between them have to be computed, not hardcoded.
      for (final state in [
        const TimerUiState(),
        TimerUiState(session: _session()),
        TimerUiState(session: _session(paused: true)),
      ]) {
        final items = TrayPresentation.of(state).items;

        expect(items.last.isSeparator, isFalse);
        for (var i = 1; i < items.length; i++) {
          expect(items[i].isSeparator && items[i - 1].isSeparator, isFalse,
              reason: 'doubled separators in $state');
        }
      }
    });
  });
}
