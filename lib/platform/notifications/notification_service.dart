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

/// Android notifications, on a channel of their own.
///
/// Separate from the tracking notification the foreground service posts: that
/// one is ongoing, silent and always present while a session runs, and these
/// are one-shot alerts that are meant to interrupt — a countdown reaching zero
/// is the entire reason someone set one. Putting both on one channel would
/// force the user to choose between being buzzed every second and never being
/// told the time was up.
class AndroidNotificationService implements NotificationService {
  AndroidNotificationService();

  final _plugin = FlutterLocalNotificationsPlugin();
  var _ready = false;
  var _nextId = 0;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'alerts',
      'Timer alerts',
      channelDescription:
          'Countdowns reaching their target, Pomodoro phase changes.',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  @override
  Future<void> initialise() async {
    try {
      _ready = await _plugin.initialize(
            const InitializationSettings(
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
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
      // A fresh id each time, for the same reason as on Linux: a break
      // announcement must not replace a "time is up" nobody has read yet.
      await _plugin.show(_nextId++, content.title, content.body, _details);
    } catch (e) {
      stderr.writeln('notifications: show failed: $e');
    }
  }
}

NotificationService createNotificationService() {
  if (Platform.isLinux) return LinuxNotificationService();
  if (Platform.isAndroid) return AndroidNotificationService();
  return const NoNotificationService();
}
