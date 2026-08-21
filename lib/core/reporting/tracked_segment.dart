import '../entities/segment.dart';

/// A segment together with the task its session was tracking.
///
/// The reporting layer's input. Flattening away the session means aggregation
/// never has to walk sessions, and an open segment is represented the same way
/// as a closed one.
class TrackedSegment {
  const TrackedSegment({
    required this.taskId,
    required this.kind,
    required this.startedAt,
    this.endedAt,
    this.sessionId,
  });

  factory TrackedSegment.of(String taskId, Segment segment) => TrackedSegment(
        taskId: taskId,
        kind: segment.kind,
        startedAt: segment.startedAt,
        endedAt: segment.endedAt,
        sessionId: segment.sessionId,
      );

  final String taskId;
  final SegmentKind kind;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String? sessionId;

  bool get isOpen => endedAt == null;

  /// The instant this segment stops accruing: its end, or [now] if still open.
  DateTime endOr(DateTime now) => endedAt ?? now;
}
