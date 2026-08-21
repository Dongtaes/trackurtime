import '../entities/segment.dart';
import '../entities/task_node.dart';
import 'local_calendar.dart';
import 'time_report.dart';
import 'tracked_segment.dart';

/// Turns raw segments into per-day and per-task totals.
///
/// Two things here are easy to get wrong and are handled explicitly:
///
/// * A segment that crosses local midnight belongs to *both* days, split at the
///   boundary. Assigning it wholly to its start day silently moves hours
///   between days — an overnight work session would empty out Tuesday.
/// * Local days are not 24 hours long across a DST change. Boundaries come from
///   [LocalCalendar], never from adding `Duration(hours: 24)`.
class Aggregator {
  const Aggregator({this.calendar = const SystemCalendar()});

  final LocalCalendar calendar;

  /// Splits [segment] into per-local-day pieces, clipped to `[from, to)`.
  ///
  /// [now] closes an open segment; nothing is ever counted into the future.
  List<DaySlice> slice(
    TrackedSegment segment, {
    required DateTime now,
    DateTime? from,
    DateTime? to,
  }) {
    var start = segment.startedAt;
    var end = segment.endOr(now);

    if (end.isAfter(now)) end = now;
    if (from != null && start.isBefore(from)) start = from;
    if (to != null && end.isAfter(to)) end = to;
    if (!start.isBefore(end)) return const [];

    final slices = <DaySlice>[];
    var cursor = start;
    var guard = 0;

    while (cursor.isBefore(end) && guard++ < 1000) {
      final boundary = calendar.startOfNextDay(cursor);
      final sliceEnd = boundary.isBefore(end) ? boundary : end;

      slices.add(DaySlice(
        date: calendar.dateOf(cursor),
        taskId: segment.taskId,
        kind: segment.kind,
        from: cursor,
        to: sliceEnd,
      ));

      cursor = sliceEnd;
    }

    return slices;
  }

  /// Builds the full report for `[from, to)`.
  TimeReport report(
    Iterable<TrackedSegment> segments, {
    required DateTime from,
    required DateTime to,
    required DateTime now,
  }) {
    final slices = <DaySlice>[];
    for (final segment in segments) {
      slices.addAll(slice(segment, now: now, from: from, to: to));
    }

    final byDate = <DateTime, Totals>{};
    final byTask = <String, Totals>{};

    for (final s in slices) {
      byDate[s.date] =
          (byDate[s.date] ?? const Totals()).plus(s.kind, s.duration);
      byTask[s.taskId] =
          (byTask[s.taskId] ?? const Totals()).plus(s.kind, s.duration);
    }

    return TimeReport(
      from: from,
      to: to,
      days: [
        for (final date in _datesIn(from, to))
          DayTotals(date: date, totals: byDate[date] ?? const Totals()),
      ],
      directByTask: byTask,
      slices: slices,
    );
  }

  /// Every local date touched by `[from, to)`, in order and with no gaps.
  List<DateTime> _datesIn(DateTime from, DateTime to) {
    final dates = <DateTime>[];
    var cursor = calendar.startOfDay(from);
    var guard = 0;

    while (cursor.isBefore(to) && guard++ < 1000) {
      dates.add(calendar.dateOf(cursor));
      cursor = calendar.startOfNextDay(cursor);
    }

    return dates;
  }

  /// Adds each task's descendants into its total, so Study shows the sum of
  /// Math and Physics without any time having been logged against Study itself.
  ///
  /// Time logged directly on a parent is kept and added to the subtree sum,
  /// which is why an hour on "Work" and an hour on "Work / Admin" reports as
  /// two hours of Work rather than one.
  Map<String, Totals> rollUp(
    Map<String, Totals> direct,
    Iterable<TaskNode> forest,
  ) {
    final rolled = <String, Totals>{};

    Totals visit(TaskNode node) {
      var total = direct[node.id] ?? const Totals();
      for (final child in node.children) {
        total = total.merge(visit(child));
      }
      rolled[node.id] = total;
      return total;
    }

    for (final root in forest) {
      visit(root);
    }

    // Tasks with time but no longer in the tree (deleted, or archived out of
    // the current view) keep their totals rather than vanishing from the week.
    for (final entry in direct.entries) {
      rolled.putIfAbsent(entry.key, () => entry.value);
    }

    return rolled;
  }

  /// The `[from, to)` window for the local week containing [instant].
  ({DateTime from, DateTime to}) weekWindow(
    DateTime instant, {
    int firstWeekday = DateTime.monday,
  }) {
    final start = calendar.startOfWeek(instant, firstWeekday: firstWeekday);
    var cursor = start;
    for (var i = 0; i < 7; i++) {
      cursor = calendar.startOfNextDay(cursor);
    }
    return (from: start, to: cursor);
  }
}

/// Convenience for the common "how much focused time" question.
extension TotalsBySegmentKind on Map<String, Totals> {
  Duration workedOn(String taskId) => this[taskId]?.worked ?? Duration.zero;
}

/// Groups slices by their local date, preserving order within each day — the
/// shape the day-timeline widget draws.
Map<DateTime, List<DaySlice>> groupSlicesByDate(Iterable<DaySlice> slices) {
  final grouped = <DateTime, List<DaySlice>>{};
  for (final slice in slices) {
    grouped.putIfAbsent(slice.date, () => []).add(slice);
  }
  for (final day in grouped.values) {
    day.sort((a, b) => a.from.compareTo(b.from));
  }
  return grouped;
}

/// Kinds that count as time away from the task.
const awayKinds = {SegmentKind.breakTime, SegmentKind.idle};
