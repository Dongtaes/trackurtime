/// Duration formatting shared by the tray, notifications and the UI.
///
/// It lives in `core/` because that is the only layer all three can import —
/// `platform/` and `ui/` are siblings. It is pure string formatting with no
/// Flutter dependency, which keeps `core/`'s rule intact.
class DurationFormat {
  const DurationFormat._();

  /// `HH:MM:SS`, with hours allowed past 24 rather than wrapping.
  ///
  /// A timer left running over a weekend must not appear to restart, so this
  /// never rolls over into days.
  static String hms(Duration d) {
    final value = d.isNegative ? Duration.zero : d;
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    return '${_two(hours)}:${_two(minutes)}:${_two(seconds)}';
  }

  /// `1 h 5 min`, for prose in notifications.
  static String readable(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    if (hours == 0) return '$minutes min';
    if (minutes == 0) return '$hours h';
    return '$hours h $minutes min';
  }

  /// `1h 5m`, for compact labels where space is tight.
  static String compact(Duration d) {
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return '${d.inSeconds}s';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
