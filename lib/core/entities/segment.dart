/// What a stretch of wall-clock time inside a session was spent doing.
enum SegmentKind {
  /// Actively tracking. Sums to the session's focused time.
  work,

  /// A manual pause, a Pomodoro break, or time reclassified after an idle
  /// prompt. Recorded rather than discarded, so "studied 1h, broke 10min"
  /// falls out of the data.
  breakTime,

  /// Time the machine was unattended and the user chose to keep as such.
  idle,
}

/// The atomic unit of tracked time: a half-open interval `[startedAt, endedAt)`.
///
/// A segment with a null [endedAt] is still open; its duration is measured
/// against the current instant rather than stored, which is why suspending the
/// machine mid-session cannot lose time.
class Segment {
  const Segment({
    required this.id,
    required this.sessionId,
    required this.kind,
    required this.startedAt,
    this.endedAt,
  });

  final String id;
  final String sessionId;
  final SegmentKind kind;
  final DateTime startedAt;
  final DateTime? endedAt;

  bool get isOpen => endedAt == null;

  /// Elapsed time as of [now]. Never negative, even if the system clock jumps
  /// backwards while a segment is open.
  Duration durationAt(DateTime now) {
    final end = endedAt ?? now;
    final d = end.difference(startedAt);
    return d.isNegative ? Duration.zero : d;
  }

  Segment closedAt(DateTime end) => copyWith(
        endedAt: end.isBefore(startedAt) ? startedAt : end,
      );

  Segment copyWith({
    SegmentKind? kind,
    DateTime? startedAt,
    DateTime? endedAt,
  }) {
    return Segment(
      id: id,
      sessionId: sessionId,
      kind: kind ?? this.kind,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
    );
  }

  @override
  String toString() =>
      'Segment(${kind.name}, $startedAt -> ${endedAt ?? 'open'})';
}
