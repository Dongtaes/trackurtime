// Entry point. The ui/ layer is still a placeholder screen, but everything
// behind it is real: the timer controller, the tray, and the single-instance
// socket that doubles as the global-hotkey transport under Wayland.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'app/providers.dart';
import 'app/timer_controller.dart';
import 'data/db/database.dart';
import 'platform/instance/single_instance.dart';
import 'platform/tray/tray_presentation.dart';
import 'platform/tray/tray_service.dart';

Future<void> main(List<String> args) async {
  // Note that `trackurtime <command>` never reaches here: linux/runner/main.cc
  // forwards it over the socket and exits before the engine starts, because a
  // keybinding that costs 1.1s of engine boot per press is not a hotkey. This
  // side owns the serving half only.
  final socketPath = SingleInstance.defaultSocketPath();

  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(AppDatabase(openAppDatabase())),
    ],
  );
  final controller = await container.read(timerControllerProvider.future);
  await controller.initialise();

  final app = _AppShell(container: container, controller: controller);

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
class _AppShell with WindowListener {
  _AppShell({required this.container, required this.controller});

  final ProviderContainer container;
  final TimerController controller;
  final TrayService _tray = createTrayService();

  StreamSubscription<TimerUiState>? _states;

  Future<void> start() async {
    await _tray.attach(_onTrayAction);
    await _render(controller.state);
    _states = controller.states.listen(_render);

    windowManager.addListener(this);
    // Close-to-tray: the window manager must hand us the close event instead
    // of destroying the window, or closing the window would stop tracking.
    await windowManager.setPreventClose(true);

    await windowManager.waitUntilReadyToShow(
      const WindowOptions(size: Size(900, 640), title: 'TrackUrTime'),
      () async {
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
      case 'quit':
        await _quit();
        return 'quitting';
      default:
        return 'error: unknown command "$command"';
    }
  }

  Future<String> _track(String name) async {
    final tasks = container.read(taskRepositoryProvider);
    final existing = (await tasks.allTasks())
        .where((t) => t.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;

    final task = existing ?? await tasks.create(name: name);
    await controller.start(task.id);
    return existing == null ? 'created and tracking $name' : 'tracking $name';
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
    await _tray.dispose();
    controller.dispose();
    container.dispose();
    exit(0);
  }
}

class TrackUrTimeApp extends StatelessWidget {
  const TrackUrTimeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TrackUrTime',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF4CAF50),
            brightness: Brightness.dark,
          ),
        ),
        home: const _PlaceholderScreen(),
      );
}

/// Stands in for the tracker screen until the ui/ layer is built. It shows the
/// live timer state so the tray and hotkey paths can be exercised end to end.
class _PlaceholderScreen extends ConsumerWidget {
  const _PlaceholderScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(timerStateProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('TrackUrTime')),
      body: Center(
        child: Text(
          state.when(
            data: (s) => TrayPresentation.of(s).title,
            loading: () => 'Loading…',
            error: (e, _) => 'Error: $e',
          ),
          style: Theme.of(context).textTheme.headlineMedium,
        ),
      ),
    );
  }
}
