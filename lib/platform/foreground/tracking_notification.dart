import '../../app/timer_controller.dart';
import '../../core/duration_format.dart';

/// What a notification button press should do.
enum TrackingAction { toggle, stop, none }

class TrackingButton {
  const TrackingButton({required this.id, required this.label});

  final String id;
  final String label;
}

/// The Android ongoing notification for a given timer state.
///
/// Pure, and separate from the plugin, for the same reason [TrayPresentation]
/// is: this notification is the whole interaction surface once the app is in
/// the background, and the service that renders it cannot be driven from a
/// widget test.
///
/// It is the phone's answer to the tray, and it carries the same two controls
/// the tray menu does, because they are the two that matter without the window.
class TrackingNotification {
  const TrackingNotification._({
    required this.title,
    required this.text,
    required this.buttons,
  });

  final String title;
  final String text;
  final List<TrackingButton> buttons;

  static const toggleId = 'toggle';
  static const stopId = 'stop';

  /// The notification for [state], or null when nothing is running.
  ///
  /// Null rather than an idle notification: a foreground service exists to
  /// keep a *running* timer alive, and an ongoing notification that reports
  /// nothing is both undismissable and pointless.
  static TrackingNotification? of(TimerUiState state, {String? taskName}) {
    if (state.isIdle) return null;

    final name = taskName ?? 'Tracking';
    final target = state.session?.target;

    final elapsed = target == null
        ? DurationFormat.hms(state.worked)
        : DurationFormat.hms(
            (target - state.worked).isNegative
                ? state.worked - target
                : target - state.worked,
          );

    final parts = <String>[elapsed];
    if (target != null) {
      parts.add(
        (target - state.worked).isNegative
            ? 'over ${DurationFormat.compact(target)}'
            : 'left of ${DurationFormat.compact(target)}',
      );
    }
    // A Pomodoro break says so rather than "paused": the cycle resumes on its
    // own, and someone glancing at a lock screen decides whether to come back
    // on exactly that difference.
    if (state.isOnPomodoroBreak) {
      parts.add('on a break');
    } else if (state.isPaused) {
      parts.add('paused');
    }

    return TrackingNotification._(
      title: name,
      text: parts.join(' · '),
      buttons: [
        TrackingButton(
          id: toggleId,
          label: state.isPaused ? 'Resume' : 'Pause',
        ),
        const TrackingButton(id: stopId, label: 'Stop'),
      ],
    );
  }

  static TrackingAction actionFor(String buttonId) => switch (buttonId) {
        toggleId => TrackingAction.toggle,
        stopId => TrackingAction.stop,
        _ => TrackingAction.none,
      };
}
