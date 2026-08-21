/// Reports how long the machine has been without user input.
///
/// An interface because every OS answers this differently and some cannot
/// answer at all. [NoIdleMonitor] is the honest fallback: idle detection is a
/// convenience, and losing it must never take the timer down with it.
abstract class IdleMonitor {
  /// Time since the last keyboard or pointer input, or null when the platform
  /// cannot tell us.
  Future<Duration?> idleTime();

  /// Whether this monitor can actually report anything, so the UI can hide the
  /// idle settings rather than offer a switch that does nothing.
  bool get isSupported;

  void dispose() {}
}

class NoIdleMonitor implements IdleMonitor {
  const NoIdleMonitor();

  @override
  bool get isSupported => false;

  @override
  Future<Duration?> idleTime() async => null;

  @override
  void dispose() {}
}
