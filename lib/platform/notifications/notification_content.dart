import '../../core/timer/timer_effect.dart';

/// The text of a desktop notification.
///
/// Separate from the plugin so the wording is testable — on Linux the
/// notification goes out over D-Bus to whatever daemon the desktop runs, and
/// there is no way to assert what it looked like after the fact.
class NotificationContent {
  const NotificationContent({required this.title, required this.body});

  final String title;
  final String body;

  /// The notification for [effect], or null when the effect should stay quiet.
  static NotificationContent? of(TimerEffect effect, {String? taskName}) {
    final task = taskName ?? 'this task';

    switch (effect) {
      case CountdownElapsed():
        return NotificationContent(
          title: 'Time is up',
          // The session deliberately does not auto-stop, so saying only "done"
          // would imply tracking had ended when it has not.
          body: 'You hit your target on $task. Still running — overtime is '
              'being tracked separately.',
        );

      case PomodoroPhaseChanged(:final enteringBreak, :final phaseLength):
        return enteringBreak
            ? NotificationContent(
                title: 'Break time',
                body: 'Take ${_readable(phaseLength)} away from $task.',
              )
            : NotificationContent(
                title: 'Back to work',
                body: '${_readable(phaseLength)} on $task.',
              );

      case IdleDetected(:final idleFor):
        return NotificationContent(
          title: 'Still there?',
          body: 'No input for ${_readable(idleFor)} while tracking $task. '
              'Open TrackUrTime to keep, discard, or log it as a break.',
        );

      case SessionAutoStopped():
        // The user caused this by starting another task. They know.
        return null;
    }
  }

  /// `1 h 5 min`, not `1:05:00.000000`.
  static String _readable(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    if (hours == 0) return '$minutes min';
    if (minutes == 0) return '$hours h';
    return '$hours h $minutes min';
  }
}
