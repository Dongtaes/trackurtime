import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/providers.dart';
import 'data/db/database.dart';
import 'ui/app.dart';

/// The Android half of startup.
///
/// Deliberately short. Everything the desktop shell wires up outside the
/// widget tree — tray, window, socket — has no counterpart here: Android runs
/// one process, shows no tray, and its equivalent of "keep tracking with the
/// window closed" is a foreground service rather than a hidden window.
///
/// The controller is still resolved before the first frame, for the same
/// reason `runDesktopApp` does it: `timerControllerProvider` is a
/// `FutureProvider`, and anything holding its value before it settles is
/// holding something Riverpod believes it may dispose.
Future<void> runMobileApp() async {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(AppDatabase(openAppDatabase())),
    ],
  );

  final controller = await container.read(timerControllerProvider.future);
  await controller.initialise();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const TrackUrTimeApp(),
    ),
  );
}
