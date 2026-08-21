/// Time source for everything in `core/`.
///
/// Nothing in the domain layer calls [DateTime.now] directly. Injecting the
/// clock is what makes the timer state machine testable without waiting in
/// real time, and it keeps every stored instant in UTC by construction.
abstract class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();
}

/// Test double. Time only moves when a test moves it.
class FakeClock implements Clock {
  FakeClock(DateTime start) : _now = start.toUtc();

  DateTime _now;

  @override
  DateTime now() => _now;

  void advance(Duration by) => _now = _now.add(by);

  void setTo(DateTime instant) => _now = instant.toUtc();
}
