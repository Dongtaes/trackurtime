import '../entities/segment.dart';

/// Focused time and its two non-focused counterparts, for one subject.
class Totals {
  const Totals({
    this.worked = Duration.zero,
    this.breaks = Duration.zero,
    this.idle = Duration.zero,
  });

  final Duration worked;
  final Duration breaks;
  final Duration idle;

  /// Everything that is not focused work: deliberate pauses plus time away.
  Duration get away => breaks + idle;

  Duration get total => worked + breaks + idle;

  bool get isEmpty => total == Duration.zero;

  Totals plus(SegmentKind kind, Duration amount) {
    switch (kind) {
      case SegmentKind.work:
        return Totals(worked: worked + amount, breaks: breaks, idle: idle);
      case SegmentKind.breakTime:
        return Totals(worked: worked, breaks: breaks + amount, idle: idle);
      case SegmentKind.idle:
        return Totals(worked: worked, breaks: breaks, idle: idle + amount);
    }
  }

  Totals merge(Totals other) => Totals(
        worked: worked + other.worked,
        breaks: breaks + other.breaks,
        idle: idle + other.idle,
      );

  @override
  String toString() => 'Totals(worked: $worked, breaks: $breaks, idle: $idle)';
}

/// One local calendar day's totals.
class DayTotals {
  const DayTotals({required this.date, required this.totals});

  /// UTC-flagged midnight standing for the local calendar date.
  final DateTime date;
  final Totals totals;
}

/// A slice of one segment confined to a single local day — what the timeline
/// draws and what the per-day bars sum.
class DaySlice {
  const DaySlice({
    required this.date,
    required this.taskId,
    required this.kind,
    required this.from,
    required this.to,
  });

  final DateTime date;
  final String taskId;
  final SegmentKind kind;

  /// Instants, clipped to both the report window and the local day.
  final DateTime from;
  final DateTime to;

  Duration get duration => to.difference(from);
}

/// The answer to "where did the week go".
class TimeReport {
  const TimeReport({
    required this.from,
    required this.to,
    required this.days,
    required this.directByTask,
    required this.slices,
  });

  final DateTime from;
  final DateTime to;

  /// Every local day in the window, including days with nothing on them, so a
  /// chart shows the gaps rather than silently compressing them.
  final List<DayTotals> days;

  /// Totals per task, counting only time logged against that task itself.
  /// Parent totals come from [rollUp].
  final Map<String, Totals> directByTask;

  final List<DaySlice> slices;

  Totals get totals =>
      days.fold(const Totals(), (acc, day) => acc.merge(day.totals));

  Duration get worked => totals.worked;
}
