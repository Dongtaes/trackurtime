import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'app/providers.dart';
import 'app/sync_config.dart';
import 'app/timer_controller.dart';
import 'core/duration_format.dart';
import 'core/entities/session.dart';
import 'core/timer/timer_effect.dart';
import 'data/db/database.dart';
import 'platform/autostart/autostart_service.dart';
import 'platform/instance/duration_syntax.dart';
import 'platform/instance/single_instance.dart';
import 'platform/notifications/notification_content.dart';
import 'platform/notifications/notification_service.dart';
import 'platform/tray/tray_presentation.dart';
import 'platform/tray/tray_service.dart';
import 'ui/app.dart';

/// The desktop half of startup: the window, the tray, and the single-instance
/// socket that doubles as the global-hotkey transport under Wayland.
///
/// Note that `trackurtime <command>` never reaches here: linux/runner/main.cc
/// forwards it over the socket and exits before the engine starts, because a
/// keybinding that costs 1.1s of engine boot per press is not a hotkey. This
/// side owns the serving half only.
Future<void> runDesktopApp(List<String> args) async {
  final socketPath = SingleInstance.defaultSocketPath();

  await windowManager.ensureInitialized();

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(AppDatabase(openAppDatabase())),
    ],
  );
  final controller = await container.read(timerControllerProvider.future);
  await controller.initialise();

  // Nothing else holds this provider, and it is a plain (non-autoDispose)
  // one: reading it once here is what keeps the scheduler it builds alive
  // for the container's whole lifetime, the same trick timerControllerProvider
  // relies on above. Gated on syncIsConfigured because syncSchedulerProvider
  // reaches syncSignedInProvider, which reaches Supabase.instance -- absent
  // without the build-time defines.
  if (syncIsConfigured) {
    await container.read(syncSchedulerProvider.future);
  }

  final app = DesktopShell(
    container: container,
    controller: controller,
    // Autostart launches with --minimized so a login does not throw a
    // window at the user; the tray is the point.
    startHidden: args.contains('--minimized'),
  );

  final instance = await SingleInstance.bind(
    socketPath: socketPath,
    onCommand: app.handleCommand,
  );

  // Losing the race means another copy is already running: raise its window
  // and quit rather than tracking time twice.
  if (instance == null) {
    await SingleInstance.send(socketPath, 'show');
    exit(0);
  }
  app.instance = instance;

  await app.start();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const TrackUrTimeApp(),
    ),
  );
}

/// Owns the pieces that live outside the widget tree — the tray, the window,
/// and the socket commands — and keeps them in step with the timer.
class DesktopShell with WindowListener {
  DesktopShell({
    required this.container,
    required this.controller,
    this.startHidden = false,
  });

  final ProviderContainer container;
  final TimerController controller;
  final bool startHidden;
  final AutostartService _autostart = createAutostartService();

  /// Set once main has won the bind. Closing it on quit removes the socket
  /// file; leaving it behind is survivable -- the next launch probes for a
  /// live listener rather than trusting the file -- but it is litter.
  SingleInstance? instance;
  final TrayService _tray = createTrayService();
  final NotificationService _notifications = createNotificationService();

  StreamSubscription<TimerUiState>? _states;
  StreamSubscription<TimerEffect>? _effects;

  Future<void> start() async {
    await _tray.attach(_onTrayAction);
    await _notifications.initialise();
    await _render(controller.state);
    _states = controller.states.listen(_render);
    _effects = controller.effects.listen(_notify);

    windowManager.addListener(this);
    // Close-to-tray: the window manager must hand us the close event instead
    // of destroying the window, or closing the window would stop tracking.
    await windowManager.setPreventClose(true);

    await windowManager.waitUntilReadyToShow(
      const WindowOptions(size: Size(900, 640), title: 'TrackUrTime'),
      () async {
        if (startHidden) return;
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  Future<void> _render(TimerUiState state) async =>
      _tray.render(await _presentation(state));

  /// Resolves the task name, which the state only carries as an id. Shared by
  /// the tray and the `status` command so they cannot drift apart.
  Future<TrayPresentation> _presentation(TimerUiState state) async {
    String? taskName;
    final taskId = state.taskId;
    if (taskId != null) {
      taskName =
          (await container.read(taskRepositoryProvider).byId(taskId))?.name;
    }

    return TrayPresentation.of(
      state,
      taskName: taskName,
      recentTasks: await _recentTasks(),
    );
  }

  Future<List<TrayTask>> _recentTasks() async {
    final ids =
        await container.read(sessionRepositoryProvider).recentTaskIds(limit: 5);
    final tasks = container.read(taskRepositoryProvider);

    final result = <TrayTask>[];
    for (final id in ids) {
      final task = await tasks.byId(id);
      if (task != null) result.add(TrayTask(id: task.id, name: task.name));
    }
    return result;
  }

  void _onTrayAction(TrayAction action, String? taskId) {
    switch (action) {
      case TrayAction.toggle:
        controller.toggle();
      case TrayAction.stop:
        controller.stop();
      case TrayAction.startTask:
        if (taskId != null) controller.start(taskId);
      case TrayAction.showWindow:
        _showWindow();
      case TrayAction.quit:
        _quit();
      case TrayAction.none:
        break;
    }
  }

  /// One line in, one line out. The reply reaches the stdout of whatever ran
  /// `trackurtime <command>` — usually a desktop keybinding, so it is worth
  /// saying what actually happened rather than just "ok".
  Future<String> handleCommand(String command) async {
    // `track <name>` is how a task gets created and started without a UI. It
    // matches on name so pressing it twice resumes the same task rather than
    // growing a pile of duplicates.
    if (command.startsWith('track ')) {
      final name = command.substring('track '.length).trim();
      if (name.isEmpty) return 'error: track needs a task name';
      return _track(name);
    }

    // `countdown 25m Math` — the same start, with a target. The countdown
    // notifies at zero and keeps running; overtime is reported separately.
    if (command.startsWith('countdown ')) {
      final rest = command.substring('countdown '.length).trim();
      final split = rest.indexOf(' ');
      if (split < 0) return 'error: countdown needs a duration and a task name';

      final target = DurationSyntax.tryParse(rest.substring(0, split));
      if (target == null || target == Duration.zero) {
        return 'error: "${rest.substring(0, split)}" is not a duration '
            '(try 25m, 90s, 1h30m)';
      }

      final name = rest.substring(split + 1).trim();
      if (name.isEmpty) return 'error: countdown needs a task name';
      return _track(name, mode: TimerMode.countdown, target: target);
    }

    switch (command) {
      case 'toggle':
        await controller.toggle();
        final state = controller.state;
        if (state.isIdle) {
          return 'nothing to toggle: no task has been tracked yet';
        }
        return state.isPaused ? 'paused' : 'running';
      case 'stop':
        if (controller.state.isIdle) return 'already stopped';
        await controller.stop();
        return 'stopped';
      case 'status':
        return (await _presentation(controller.state)).title;
      case 'show':
        await _showWindow();
        return 'shown';
      case 'ping':
        return 'pong';
      case 'autostart':
        return await _autostart.isEnabled() ? 'enabled' : 'disabled';
      case 'autostart on':
        await _autostart.enable();
        return 'autostart enabled';
      case 'autostart off':
        await _autostart.disable();
        return 'autostart disabled';
      case 'quit':
        // Reply first, exit after. Calling exit() here would close the socket
        // before the reply was written, and the caller reads that as "no
        // instance is running" -- which makes it launch a fresh copy of the
        // app it just asked to quit.
        unawaited(Future<void>.delayed(
          const Duration(milliseconds: 100),
          _quit,
        ));
        return 'quitting';
      default:
        return 'error: unknown command "$command"';
    }
  }

  Future<String> _track(
    String name, {
    TimerMode mode = TimerMode.stopwatch,
    Duration? target,
  }) async {
    final tasks = container.read(taskRepositoryProvider);
    final existing = (await tasks.allTasks())
        .where((t) => t.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;

    final task = existing ?? await tasks.create(name: name);
    await controller.start(task.id, mode: mode, target: target);

    final what = existing == null ? 'created and tracking' : 'tracking';
    return target == null ? '$what $name' : '$what $name for ${DurationFormat.compact(target)}';
  }

  /// Turns a machine effect into a desktop notification, if it warrants one.
  Future<void> _notify(TimerEffect effect) async {
    final taskId = controller.state.taskId;
    final taskName = taskId == null
        ? null
        : (await container.read(taskRepositoryProvider).byId(taskId))?.name;

    final content = NotificationContent.of(effect, taskName: taskName);
    if (content != null) await _notifications.show(content);
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  /// Closing the window hides it. Tracking continues, and the tray menu's Quit
  /// is the way out — which is why that item is never conditional.
  @override
  void onWindowClose() {
    windowManager.hide();
  }

  Future<void> _quit() async {
    await _states?.cancel();
    await _effects?.cancel();
    await instance?.close();
    await _tray.dispose();
    controller.dispose();
    container.dispose();
    exit(0);
  }
}
