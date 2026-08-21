import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/platform/idle/mutter_idle_monitor.dart';

/// Stands in for the `org.gnome.Mutter.IdleMonitor` object so the parsing and
/// the failure handling can be tested without a session bus. The real GNOME
/// call is exercised by `tool/check_platform.dart`.
class _FakeIdletimeSource implements IdletimeSource {
  _FakeIdletimeSource(this._answer);

  final Future<int> Function() _answer;
  int calls = 0;
  bool closed = false;

  @override
  Future<int> idleMillis() {
    calls++;
    return _answer();
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  test('reports the idle time Mutter returns', () async {
    final monitor =
        MutterIdleMonitor.forTesting(_FakeIdletimeSource(() async => 5000));

    expect(await monitor.idleTime(), const Duration(seconds: 5));
    expect(monitor.isSupported, isTrue);
  });

  test('a bus error degrades to null rather than taking the timer down',
      () async {
    final monitor = MutterIdleMonitor.forTesting(
      _FakeIdletimeSource(() async => throw Exception('bus went away')),
    );

    expect(
      await monitor.idleTime(),
      isNull,
      reason: 'idle detection is a convenience; a D-Bus failure must never '
          'propagate into the timer, which is the load-bearing feature',
    );
  });

  test('stays unsupported after a failure so the UI can hide the setting',
      () async {
    final monitor = MutterIdleMonitor.forTesting(
      _FakeIdletimeSource(() async => throw Exception('bus went away')),
    );

    await monitor.idleTime();

    expect(monitor.isSupported, isFalse);
  });

  test('a disposed monitor answers null and stops calling the bus', () async {
    final source = _FakeIdletimeSource(() async => 1000);
    final monitor = MutterIdleMonitor.forTesting(source);

    monitor.dispose();

    expect(await monitor.idleTime(), isNull);
    expect(source.calls, 0);
    expect(source.closed, isTrue,
        reason: 'the bus connection must be released, not leaked, when the '
            'monitor is torn down');
  });

  test('an unreachable source yields no monitor at all', () async {
    final monitor = await MutterIdleMonitor.create(
      connect: () async => throw Exception('no session bus'),
    );

    expect(monitor, isNull,
        reason: 'create() failing is how createIdleMonitor() knows to fall '
            'through to the next implementation');
  });

  test('a source that answers is accepted', () async {
    final monitor = await MutterIdleMonitor.create(
      connect: () async => _FakeIdletimeSource(() async => 250),
    );

    expect(monitor, isNotNull);
    expect(await monitor!.idleTime(), const Duration(milliseconds: 250));
  });

  test('a source that connects but cannot answer is rejected', () async {
    final monitor = await MutterIdleMonitor.create(
      connect: () async =>
          _FakeIdletimeSource(() async => throw Exception('no such interface')),
    );

    expect(
      monitor,
      isNull,
      reason: 'a monitor that claims support and then always returns null is '
          'worse than no monitor: the UI would offer a dead idle setting',
    );
  });

  test('NoIdleMonitor remains the honest last resort', () async {
    const monitor = NoIdleMonitor();

    expect(monitor.isSupported, isFalse);
    expect(await monitor.idleTime(), isNull);
  });
}
