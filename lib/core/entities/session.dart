import 'segment.dart';

/// How a session measures itself.
enum TimerMode {
  /// Open-ended. Runs until stopped.
  stopwatch,

  /// Counts toward a target and notifies on reaching it, but keeps running.
  countdown,

  /// Alternating work/break phases that advance on their own.
  pomodoro,
}

/// One continuous tracking activity against a single task, composed of ordered
/// [segments]. At most one segment is open at a time.
class Session {
  Session({
    required this.id,
    required this.taskId,
    required this.mode,
    required this.startedAt,
    this.endedAt,
    this.target,
    this.note,
    List<Segment> segments = const [],
  }) : segments = List.unmodifiable(segments);

  final String id;
  final String taskId;
  final TimerMode mode;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Countdown target, or the work-phase length for Pomodoro. Null for a
  /// plain stopwatch.
  final Duration? target;
  final String? note;

  final List<Segment> segments;

  bool get isFinished => endedAt != null;

  Segment? get openSegment {
    for (final s in segments) {
      if (s.isOpen) return s;
    }
    return null;
  }

  /// True when time is currently accruing toward focused work.
  bool get isRunning => openSegment?.kind == SegmentKind.work;

  /// True when the session is alive but not accruing focused work.
  bool get isPaused => !isFinished && openSegment?.kind == SegmentKind.breakTime;

  Duration _sumOf(SegmentKind kind, DateTime now) {
    var total = Duration.zero;
    for (final s in segments) {
      if (s.kind == kind) total += s.durationAt(now);
    }
    return total;
  }

  /// Focused time: the sum of work segments only.
  Duration workedAt(DateTime now) => _sumOf(SegmentKind.work, now);

  Duration brokeAt(DateTime now) => _sumOf(SegmentKind.breakTime, now);

  Duration idledAt(DateTime now) => _sumOf(SegmentKind.idle, now);

  /// Wall-clock span from start to now/end, including breaks.
  Duration spanAt(DateTime now) =>
      (endedAt ?? now).difference(startedAt);

  /// How far past [target] the focused time has run. Zero when under target or
  /// when there is no target.
  Duration overtimeAt(DateTime now) {
    final t = target;
    if (t == null) return Duration.zero;
    final over = workedAt(now) - t;
    return over.isNegative ? Duration.zero : over;
  }

  /// Remaining time against [target]; zero once reached.
  Duration remainingAt(DateTime now) {
    final t = target;
    if (t == null) return Duration.zero;
    final left = t - workedAt(now);
    return left.isNegative ? Duration.zero : left;
  }

  Session copyWith({
    DateTime? endedAt,
    Duration? target,
    String? note,
    List<Segment>? segments,
  }) {
    return Session(
      id: id,
      taskId: taskId,
      mode: mode,
      startedAt: startedAt,
      endedAt: endedAt ?? this.endedAt,
      target: target ?? this.target,
      note: note ?? this.note,
      segments: segments ?? this.segments,
    );
  }

  @override
  String toString() => 'Session($id, task=$taskId, ${mode.name}, '
      '${segments.length} segments)';
}
