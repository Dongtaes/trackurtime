import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/providers.dart';
import 'app/sync_config.dart';
import 'app/timer_controller.dart';
import 'data/db/database.dart';
import 'core/timer/timer_effect.dart';
import 'platform/foreground/tracking_notification.dart';
import 'platform/foreground/tracking_service.dart';
import 'platform/notifications/notification_content.dart';
import 'platform/notifications/notification_service.dart';
import 'ui/app.dart';

/// The Android half of startup.
///
/// Everything the desktop shell wires up outside the widget tree — tray,
/// window, socket — has no counterpart here. What replaces them is one thing:
/// a foreground service, because Android will otherwise kill the process with
/// a session still running, which is exactly what the first emulator run did.
Future<void> runMobileApp() async {
  // Before runApp: the service isolate answers button presses by posting to
  // this port, and a press can arrive before the first frame.
  FlutterForegroundTask.initCommunicationPort();

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(AppDatabase(openAppDatabase())),
    ],
  );

  final controller = await container.read(timerControllerProvider.future);
  await controller.initialise();

  // Reading this once is what keeps the scheduler it builds alive for the
  // container's whole lifetime -- see the matching comment in
  // app_desktop.dart. Gated on syncIsConfigured because syncSchedulerProvider
  // reaches Supabase.instance, which is never initialised without the
  // build-time defines.
  if (syncIsConfigured) {
    await container.read(syncSchedulerProvider.future);
  }

  final shell = MobileShell(container: container, controller: controller);
  await shell.start();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const TrackUrTimeApp(),
    ),
  );
}

/// Keeps the foreground service in step with the timer.
///
/// The desktop equivalent is the tray half of `DesktopShell`, and the shape is
/// deliberately the same: one listener on the controller's states, one pure
/// presentation, one platform object that renders it.
class MobileShell {
  MobileShell({
    required this.container,
    required this.controller,
    TrackingService? service,
    NotificationService? notifications,
  })  : _service = service ?? createTrackingService(),
        _notifications = notifications ?? createNotificationService();

  final ProviderContainer container;
  final TimerController controller;
  final TrackingService _service;
  final NotificationService _notifications;

  StreamSubscription<TimerUiState>? _states;
  StreamSubscription<TimerEffect>? _effects;

  Future<void> start() async {
    await _service.attach(_onAction);
    await _notifications.initialise();
    await _render(controller.state);
    _states = controller.states.listen(_render);
    // The ongoing notification says what is running; these say what just
    // happened. A countdown reaching zero is the reason someone set one, and
    // it cannot be delivered by a notification the user has learned to ignore.
    _effects = controller.effects.listen(_notify);
  }

  Future<void> stop() async {
    await _states?.cancel();
    await _effects?.cancel();
    await _service.dispose();
  }

  Future<void> _notify(TimerEffect effect) async {
    final content = NotificationContent.of(effect, taskName: await _taskName());
    if (content != null) await _notifications.show(content);
  }

  Future<void> _render(TimerUiState state) async {
    await _service.render(
      TrackingNotification.of(state, taskName: await _taskName()),
    );
  }

  /// Resolves the task name, which the state only carries as an id.
  Future<String?> _taskName() async {
    final taskId = controller.state.taskId;
    if (taskId == null) return null;

    return (await container.read(taskRepositoryProvider).byId(taskId))?.name;
  }

  void _onAction(TrackingAction action) {
    switch (action) {
      case TrackingAction.toggle:
        controller.toggle();
      case TrackingAction.stop:
        controller.stop();
      case TrackingAction.none:
        break;
    }
  }
}
