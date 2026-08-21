// Entry point. The ui/ layer is not built yet (see CLAUDE.md "State of play"),
// so the window itself is a placeholder — but the single-instance socket around
// it is real, because it is also the only global-hotkey path that works under
// Wayland.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'platform/instance/single_instance.dart';

Future<void> main(List<String> args) async {
  // Note that `trackurtime <command>` never reaches here: linux/runner/main.cc
  // forwards it over the socket and exits before the engine starts, because a
  // keybinding that costs 1.1s of engine boot per press is not a hotkey. This
  // side owns the serving half only.
  final socketPath = SingleInstance.defaultSocketPath();

  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  final instance = await SingleInstance.bind(
    socketPath: socketPath,
    onCommand: _handleCommand,
  );

  // Losing the race means another copy is already running: raise its window
  // and quit rather than tracking time twice.
  if (instance == null) {
    await SingleInstance.send(socketPath, 'show');
    exit(0);
  }

  await windowManager.waitUntilReadyToShow(
    const WindowOptions(size: Size(900, 640), title: 'TrackUrTime'),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );

  runApp(const TrackUrTimeApp());
}

/// Commands accepted over the socket.
///
/// `toggle` and `stop` are stubs until the TimerController is wired to a UI in
/// M3; they answer rather than fail so the keybinding can be set up and tested
/// now, and so a wrong command is distinguishable from a dead socket.
Future<String> _handleCommand(String command) async {
  switch (command) {
    case 'show':
      await windowManager.show();
      await windowManager.focus();
      return 'shown';
    case 'ping':
      return 'pong';
    case 'quit':
      exit(0);
    case 'toggle':
    case 'stop':
      return 'not wired yet: $command lands with the M3 tray work';
    default:
      return 'error: unknown command "$command"';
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
        home: const Scaffold(
          body: Center(child: Text('TrackUrTime — UI not built yet.')),
        ),
      );
}
