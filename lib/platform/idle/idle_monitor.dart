import 'dart:io';

import 'mutter_idle_monitor.dart';
import 'x11_idle_monitor.dart';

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

/// The best idle monitor this machine can provide.
///
/// X11 first: MIT-SCREEN-SAVER is desktop-independent and needs no round trip
/// to another process. Mutter second: it answers under Wayland, where X11
/// cannot, but only on GNOME. Then the honest no-op, which every caller must
/// already handle because Wayland-on-KDE and headless sessions land there.
///
/// Both probes are Linux-only and are skipped elsewhere. On Android the X11
/// probe is a `dlopen` that cannot succeed and the Mutter probe is a session
/// bus that does not exist, and the second one is the dangerous half: its
/// failure is a D-Bus connection attempt on every launch, in front of the
/// `await` that the first frame waits on.
Future<IdleMonitor> createIdleMonitor() async {
  if (!Platform.isLinux) return const NoIdleMonitor();

  return X11IdleMonitor.create() ??
      await MutterIdleMonitor.create() ??
      const NoIdleMonitor();
}
