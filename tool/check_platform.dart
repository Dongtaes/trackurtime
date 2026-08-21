// Diagnostic for the platform integrations that are known to vary by desktop.
// Run with: dart run tool/check_platform.dart
import 'dart:io';

import 'package:trackurtime/platform/idle/idle_monitor.dart';

Future<void> main() async {
  stdout.writeln('Session: ${Platform.environment['XDG_SESSION_TYPE']} '
      'on ${Platform.environment['XDG_CURRENT_DESKTOP']}');

  final monitor = await createIdleMonitor();
  stdout.writeln('Idle monitor: ${monitor.runtimeType} '
      '(supported: ${monitor.isSupported})');

  if (monitor.isSupported) {
    for (var i = 0; i < 3; i++) {
      stdout.writeln('  idle for: ${await monitor.idleTime()}');
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
  monitor.dispose();
}
