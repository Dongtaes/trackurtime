import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/app_mobile.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/foreground/tracking_notification.dart';
import 'package:trackurtime/platform/foreground/tracking_service.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Records what the shell asked the platform to show.
class FakeTrackingService implements TrackingService {
  final renders = <TrackingNotification?>[];
  void Function(TrackingAction)? onAction;
  var disposed = false;

  @override
  Future<void> attach(void Function(TrackingAction action) handler) async =>
      onAction = handler;

  @override
  Future<void> render(TrackingNotification? notification) async =>
      renders.add(notification);

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeTrackingService service;
  late MobileShell shell;

  setUp(() async {
    db = AppDatabase.memory();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
      ],
    );
    service = FakeTrackingService();
    shell = MobileShell(
      container: container,
      controller: await container.read(timerControllerProvider.future),
      service: service,
    );
    await shell.start();
  });

  tearDown(() async {
    await shell.stop();
    container.dispose();
    await db.close();
  });

  Future<String> aTask() async =>
      (await container.read(taskRepositoryProvider).create(name: 'Math')).id;

  test('an idle app asks for no notification at all', () {
    expect(service.renders, [isNull],
        reason: 'the service exists to keep a running timer alive, and an '
            'ongoing notification with nothing in it cannot be dismissed');
  });

  test('starting a task puts the task name in the notification', () async {
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(await aTask());
    await pumpEventQueue();

    expect(service.renders.last?.title, 'Math');
  });

  test('stopping takes the notification away again', () async {
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(await aTask());
    await pumpEventQueue();
    await controller.stop();
    await pumpEventQueue();

    expect(service.renders.last, isNull);
  });

  test('the notification buttons drive the timer', () async {
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(await aTask());
    await pumpEventQueue();

    service.onAction!(TrackingAction.toggle);
    await pumpEventQueue();
    expect(controller.state.isPaused, isTrue);

    service.onAction!(TrackingAction.toggle);
    await pumpEventQueue();
    expect(controller.state.isPaused, isFalse);

    service.onAction!(TrackingAction.stop);
    await pumpEventQueue();
    expect(controller.state.isIdle, isTrue);
  });

  test('an unknown button does nothing rather than guessing', () async {
    final controller = await container.read(timerControllerProvider.future);
    await controller.start(await aTask());
    await pumpEventQueue();

    service.onAction!(TrackingAction.none);
    await pumpEventQueue();

    expect(controller.state.isRunning, isTrue);
  });
}
