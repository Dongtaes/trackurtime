import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'tracking_notification.dart';

/// Keeps a running timer alive while the app is not on screen, and shows what
/// it is doing.
///
/// The desktop keeps tracking because the process outlives the window; Android
/// does not, which the first emulator run demonstrated by losing the session
/// to a force-stop. This is the platform's answer, and the notification it
/// posts is the phone's tray menu.
abstract class TrackingService {
  /// Registers the handler for the notification's buttons.
  Future<void> attach(void Function(TrackingAction action) onAction);

  /// Starts, updates or stops the service to match [notification]. Null stops
  /// it: nothing is running, so nothing needs keeping alive.
  Future<void> render(TrackingNotification? notification);

  Future<void> dispose();
}

/// What every platform without a foreground service gets.
///
/// Not an error, and not a warning: on Linux the process simply keeps running
/// with the window closed, which is the behaviour this service exists to buy
/// on Android.
class NoTrackingService implements TrackingService {
  const NoTrackingService();

  @override
  Future<void> attach(void Function(TrackingAction action) onAction) async {}

  @override
  Future<void> render(TrackingNotification? notification) async {}

  @override
  Future<void> dispose() async {}
}

TrackingService createTrackingService() =>
    Platform.isAndroid ? AndroidTrackingService() : const NoTrackingService();

/// The entry point the service isolate starts at. Must be top-level, and must
/// carry the pragma or tree shaking removes it from a release build.
@pragma('vm:entry-point')
void trackingServiceCallback() {
  FlutterForegroundTask.setTaskHandler(_TrackingTaskHandler());
}

/// Runs in the service isolate, which has no access to the timer at all.
///
/// It therefore does the only thing it can: forward button presses to the main
/// isolate, where the controller lives. Everything else about the notification
/// is pushed the other way, by `render`.
class _TrackingTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) =>
      FlutterForegroundTask.sendDataToMain(id);

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}

class AndroidTrackingService implements TrackingService {
  AndroidTrackingService();

  void Function(TrackingAction action)? _onAction;
  bool _initialised = false;

  @override
  Future<void> attach(void Function(TrackingAction action) onAction) async {
    _onAction = onAction;
    FlutterForegroundTask.addTaskDataCallback(_onData);

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'tracking',
        channelName: 'Tracking',
        channelDescription: 'Shows the running timer and its controls.',
        // The notification updates every second. Alerting on each one would
        // buzz the phone for an entire workday.
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        // No repeat event: nothing in the service isolate needs waking, because
        // the elapsed time is derived from timestamps and re-rendered by the
        // main isolate's own ticker.
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: false,
      ),
    );
    _initialised = true;
  }

  void _onData(Object data) {
    if (data is! String) return;
    _onAction?.call(TrackingNotification.actionFor(data));
  }

  @override
  Future<void> render(TrackingNotification? notification) async {
    if (!_initialised) return;

    if (notification == null) {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
      return;
    }

    final buttons = [
      for (final button in notification.buttons)
        NotificationButton(id: button.id, text: button.label),
    ];

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(
        notificationTitle: notification.title,
        notificationText: notification.text,
        notificationButtons: buttons,
      );
      return;
    }

    // Asked for here rather than at launch: the permission prompt makes sense
    // at the moment tracking starts and the notification is about to appear,
    // and a first run that opens with a permission dialog explains nothing.
    await _ensureNotificationPermission();

    await FlutterForegroundTask.startService(
      serviceId: 271,
      serviceTypes: [ForegroundServiceTypes.specialUse],
      notificationTitle: notification.title,
      notificationText: notification.text,
      notificationButtons: buttons,
      callback: trackingServiceCallback,
    );
  }

  Future<void> _ensureNotificationPermission() async {
    final permission = await FlutterForegroundTask.checkNotificationPermission();
    if (permission == NotificationPermission.granted) return;

    // A refusal is survivable: Android still keeps the process alive for the
    // service, the notification just does not show. Losing the timer would not
    // be survivable, which is why this never blocks the start.
    await FlutterForegroundTask.requestNotificationPermission();
  }

  @override
  Future<void> dispose() async {
    FlutterForegroundTask.removeTaskDataCallback(_onData);
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}
