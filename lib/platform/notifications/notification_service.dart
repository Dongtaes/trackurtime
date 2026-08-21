import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_content.dart';

/// Raises desktop notifications, or does nothing where there is nowhere to
/// raise them.
abstract class NotificationService {
  Future<void> initialise();

  Future<void> show(NotificationContent content);
}

class NoNotificationService implements NotificationService {
  const NoNotificationService();

  @override
  Future<void> initialise() async {}

  @override
  Future<void> show(NotificationContent content) async {}
}

/// Linux notifications, delivered over D-Bus by `flutter_local_notifications`.
///
/// Failures are reported and swallowed. A desktop with no notification daemon
/// is unusual but legal, and a missing popup must never interrupt tracking —
/// the same rule the idle monitor follows.
class LinuxNotificationService implements NotificationService {
  LinuxNotificationService();

  final _plugin = FlutterLocalNotificationsPlugin();
  var _ready = false;
  var _nextId = 0;

  @override
  Future<void> initialise() async {
    try {
      _ready = await _plugin.initialize(
            const InitializationSettings(
              linux: LinuxInitializationSettings(
                defaultActionName: 'Open TrackUrTime',
              ),
            ),
          ) ??
          false;
    } catch (e) {
      stderr.writeln('notifications: initialise failed: $e');
      _ready = false;
    }
  }

  @override
  Future<void> show(NotificationContent content) async {
    if (!_ready) return;
    try {
      // Each notification gets a fresh id so a break announcement does not
      // replace the "time is up" the user has not read yet.
      await _plugin.show(_nextId++, content.title, content.body, null);
    } catch (e) {
      stderr.writeln('notifications: show failed: $e');
    }
  }
}

NotificationService createNotificationService() =>
    Platform.isLinux ? LinuxNotificationService() : const NoNotificationService();
