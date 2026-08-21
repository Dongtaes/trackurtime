import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/platform/instance/single_instance.dart';

void main() {
  late Directory dir;
  late String socketPath;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('trackurtime_instance');
    socketPath = '${dir.path}/trackurtime.sock';
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('the first instance binds and owns the socket', () async {
    final instance = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (_) async => 'ok',
    );

    expect(instance, isNotNull);
    expect(File(socketPath).existsSync(), isTrue);

    await instance!.close();
  });

  test('a second instance does not bind, it hands its command over', () async {
    final received = <String>[];
    final first = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (command) async {
        received.add(command);
        return 'handled $command';
      },
    );

    final second = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (_) async => 'ok',
    );

    expect(
      second,
      isNull,
      reason: 'two live instances would mean two rival timers, which is the '
          'one thing the whole single-instance mechanism exists to prevent',
    );
    expect(await SingleInstance.send(socketPath, 'show'), 'handled show');
    expect(received, ['show']);

    await first!.close();
  });

  test('a stale socket left by a crash does not block the next launch',
      () async {
    // What `kill -9` leaves behind: the file is there, nothing is listening.
    await File(socketPath).writeAsString('');

    final instance = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (_) async => 'ok',
    );

    expect(instance, isNotNull,
        reason: 'a crash must not make the app permanently unlaunchable');

    await instance!.close();
  });

  test('sending to a socket nobody is listening on reports no instance',
      () async {
    expect(await SingleInstance.send(socketPath, 'toggle'), isNull);
  });

  test('every command gets its own reply', () async {
    final instance = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (command) async => 'reply to $command',
    );

    expect(await SingleInstance.send(socketPath, 'toggle'), 'reply to toggle');
    expect(await SingleInstance.send(socketPath, 'stop'), 'reply to stop');

    await instance!.close();
  });

  test('a handler that throws still answers, and the server keeps serving',
      () async {
    var calls = 0;
    final instance = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (command) async {
        calls++;
        if (command == 'boom') throw StateError('handler blew up');
        return 'ok';
      },
    );

    expect(await SingleInstance.send(socketPath, 'boom'), startsWith('error'));
    expect(
      await SingleInstance.send(socketPath, 'toggle'),
      'ok',
      reason: 'one bad command must not take down the socket that the global '
          'hotkey depends on',
    );
    expect(calls, 2);

    await instance!.close();
  });

  test('closing removes the socket file so the next launch is clean', () async {
    final instance = await SingleInstance.bind(
      socketPath: socketPath,
      onCommand: (_) async => 'ok',
    );

    await instance!.close();

    expect(File(socketPath).existsSync(), isFalse);
  });

  test('the default socket path lives in the runtime dir', () {
    expect(
      SingleInstance.defaultSocketPath({'XDG_RUNTIME_DIR': '/run/user/1000'}),
      '/run/user/1000/trackurtime.sock',
    );
  });

  test('a missing runtime dir falls back to a path that still works', () {
    final path = SingleInstance.defaultSocketPath(const {});

    expect(path, endsWith('trackurtime.sock'));
    expect(path, isNot(startsWith('null')),
        reason: 'XDG_RUNTIME_DIR is unset under some session managers and in '
            'containers; the app must still start there');
  });
}
