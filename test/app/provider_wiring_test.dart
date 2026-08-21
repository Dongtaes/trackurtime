import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/data/db/database.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.memory();
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('the controller survives its async dependencies resolving', () async {
    // Regression: the controller used to be built by a synchronous provider
    // that watched two asynchronous ones (settings and the idle monitor). Each
    // of those resolving rebuilt the provider, which disposed the controller
    // and closed its stream controllers -- while a session was running and the
    // tray still held a reference. It surfaced as "Bad state: Cannot add new
    // events after calling close" on the next command.
    final controller = await container.read(timerControllerProvider.future);
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');

    await controller.start(task.id);

    // Give every pending async provider a chance to settle and rebuild.
    await Future<void>.delayed(Duration.zero);
    await container.read(timerSettingsProvider.future);
    await container.read(idleMonitorProvider.future);
    await Future<void>.delayed(Duration.zero);

    expect(
      identical(await container.read(timerControllerProvider.future), controller),
      isTrue,
      reason: 'a rebuilt controller would silently abandon the running session',
    );

    // The real symptom: this threw once the streams had been closed.
    await controller.start(task.id);

    expect(controller.state.isRunning, isTrue);
  });

  test('starting a second task does not leave two sessions running', () async {
    final controller = await container.read(timerControllerProvider.future);
    final tasks = container.read(taskRepositoryProvider);
    final math = await tasks.create(name: 'Math');
    final client = await tasks.create(name: 'Client A');

    await controller.start(math.id);
    await controller.start(client.id);

    expect(controller.state.taskId, client.id);
    expect(
      (await container.read(sessionRepositoryProvider).unfinished()).length,
      1,
      reason: 'two open sessions would double-count the weekly total, which is '
          'the invariant the whole one-timer rule exists to protect',
    );
  });
}
