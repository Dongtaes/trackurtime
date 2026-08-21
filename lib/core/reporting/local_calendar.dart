/// Maps instants to local calendar days.
///
/// Every instant in this app is stored in UTC, but every report is read in
/// local time: "how much did I study on Tuesday" is a question about the user's
/// wall clock, not about UTC. Days are also not uniformly 24 hours long — a
/// DST transition makes one 23 and another 25 — so day boundaries have to come
/// from a calendar rather than from arithmetic on hours.
///
/// This is an interface rather than a direct call to [DateTime.toLocal] so that
/// tests can pin a timezone, including one with a DST transition, instead of
/// depending on whatever zone the machine running them happens to be in.
abstract class LocalCalendar {
  /// The instant at which the local day containing [instant] begins.
  DateTime startOfDay(DateTime instant);

  /// The instant at which the local day after [instant]'s day begins.
  DateTime startOfNextDay(DateTime instant);

  /// The local calendar date of [instant], as a UTC-flagged midnight so it can
  /// be used as a stable map key and compared without timezone confusion.
  DateTime dateOf(DateTime instant);

  /// The instant at which the local week containing [instant] begins.
  DateTime startOfWeek(DateTime instant, {int firstWeekday = DateTime.monday});
}

/// The machine's own timezone.
class SystemCalendar implements LocalCalendar {
  const SystemCalendar();

  @override
  DateTime startOfDay(DateTime instant) {
    final l = instant.toLocal();
    return DateTime(l.year, l.month, l.day).toUtc();
  }

  @override
  DateTime startOfNextDay(DateTime instant) {
    final l = instant.toLocal();
    return DateTime(l.year, l.month, l.day + 1).toUtc();
  }

  @override
  DateTime dateOf(DateTime instant) {
    final l = instant.toLocal();
    return DateTime.utc(l.year, l.month, l.day);
  }

  @override
  DateTime startOfWeek(DateTime instant, {int firstWeekday = DateTime.monday}) {
    final l = instant.toLocal();
    final back = (l.weekday - firstWeekday + 7) % 7;
    return DateTime(l.year, l.month, l.day - back).toUtc();
  }
}

/// A calendar whose UTC offset is a pure function of the instant, so a test can
/// describe a fixed zone or a DST transition and get identical results on any
/// machine.
class FixedZoneCalendar implements LocalCalendar {
  const FixedZoneCalendar(this.offsetAt);

  /// Constant offset, no DST.
  FixedZoneCalendar.fixed(Duration offset) : offsetAt = _constant(offset);

  static Duration Function(DateTime) _constant(Duration offset) =>
      (_) => offset;

  final Duration Function(DateTime utcInstant) offsetAt;

  DateTime _toLocal(DateTime utc) => utc.toUtc().add(offsetAt(utc.toUtc()));

  /// Local wall-clock time back to an instant. The offset depends on the
  /// instant we are solving for, so guess once and correct once — enough for
  /// any real zone, whose offset changes by at most an hour or two.
  DateTime _toInstant(DateTime localWallClock) {
    final naive = DateTime.utc(
      localWallClock.year,
      localWallClock.month,
      localWallClock.day,
      localWallClock.hour,
      localWallClock.minute,
      localWallClock.second,
      localWallClock.millisecond,
    );
    var guess = naive.subtract(offsetAt(naive));
    guess = naive.subtract(offsetAt(guess));
    return guess;
  }

  @override
  DateTime startOfDay(DateTime instant) {
    final l = _toLocal(instant);
    return _toInstant(DateTime.utc(l.year, l.month, l.day));
  }

  @override
  DateTime startOfNextDay(DateTime instant) {
    final l = _toLocal(instant);
    return _toInstant(DateTime.utc(l.year, l.month, l.day + 1));
  }

  @override
  DateTime dateOf(DateTime instant) {
    final l = _toLocal(instant);
    return DateTime.utc(l.year, l.month, l.day);
  }

  @override
  DateTime startOfWeek(DateTime instant, {int firstWeekday = DateTime.monday}) {
    final l = _toLocal(instant);
    final back = (l.weekday - firstWeekday + 7) % 7;
    return _toInstant(DateTime.utc(l.year, l.month, l.day - back));
  }
}
