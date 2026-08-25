import 'time_report.dart';

const int _minutesPerDay = 24 * 60;

/// Where a slice's edge falls within the local day it belongs to, in minutes.
///
/// Measured against [date]'s own midnight rather than the instant's, because a
/// slice that runs to midnight ends its day at 24:00. Against the instant's own
/// day it would read as 00:00, put the end before the start, and the slice would
/// be dropped instead of drawn.
int minuteOfDay(DateTime date, DateTime instant) {
  final midnight = DateTime(date.year, date.month, date.day);
  final into = instant.toLocal().difference(midnight).inMinutes;
  return into.clamp(0, _minutesPerDay);
}

/// The clock range the day timeline draws, derived from the week's own data.
///
/// A week worked 08:00–18:00 spends two thirds of a midnight-to-midnight strip
/// on empty track, which is exactly the space the fragmented afternoon this
/// chart exists to show needs. So the axis fits the tracked hours instead, with
/// an hour of air at each end so a session never runs into the edge.
///
/// One window covers the whole week, never a day at a time: a bar at the same x
/// on Monday and on Tuesday has to mean the same time of day.
class TimelineWindow {
  const TimelineWindow({
    required this.startMinutes,
    required this.endMinutes,
    required this.stepMinutes,
  });

  /// Minutes from local midnight, both whole hours in `0..1440`.
  final int startMinutes;
  final int endMinutes;

  /// The spacing between axis labels. A divisor of [span], so the labels land
  /// on the geometry rather than near it.
  final int stepMinutes;

  int get span => endMinutes - startMinutes;

  factory TimelineWindow.forSlices(Iterable<DaySlice> slices) {
    var earliest = _minutesPerDay;
    var latest = 0;
    var any = false;

    for (final slice in slices) {
      final from = minuteOfDay(slice.date, slice.from);
      final to = minuteOfDay(slice.date, slice.to);
      // A zero-length slice marks no time and must not drag the axis out to it.
      if (to <= from) continue;
      any = true;
      if (from < earliest) earliest = from;
      if (to > latest) latest = to;
    }

    // Defensive: the reports screen does not draw the timeline for a week with
    // nothing in it, but a full day is the honest answer if it ever does.
    if (!any) return _fitTicks(0, _minutesPerDay);

    var start = _floorHour(earliest);
    var end = _ceilHour(latest);

    // An hour of air each side, so a session ending at 17:45 is visibly short of
    // the edge rather than pinned against it.
    start = (start - 60).clamp(0, _minutesPerDay);
    end = (end + 60).clamp(0, _minutesPerDay);

    // A twenty-minute week would otherwise be one blob filling the full width,
    // which says nothing about when the time fell.
    (start, end) = _widenTo(4 * 60, start, end);

    return _fitTicks(start, end);
  }

  /// The hours the axis is labelled at, both ends included.
  List<int> get tickHours => tickHoursAtMost(8);

  /// The same labels thinned to fit [maxLabels], by taking a multiple of the
  /// step that still divides the span. A narrow window has room for fewer
  /// labels, and a row of them colliding says less than half as many would.
  List<int> tickHoursAtMost(int maxLabels) {
    final hours = span ~/ 60;
    final baseStep = stepMinutes ~/ 60;

    for (var step = baseStep; step <= hours; step += baseStep) {
      if (hours % step != 0) continue;
      if (hours ~/ step + 1 > maxLabels) continue;
      return [
        for (var h = startMinutes ~/ 60; h <= endMinutes ~/ 60; h += step) h,
      ];
    }
    // No multiple divides it into few enough labels: name the two ends, which
    // is still what the axis means.
    return [startMinutes ~/ 60, endMinutes ~/ 60];
  }

  /// Where [minuteOfDay] sits across the window, 0 at the left edge, 1 at the
  /// right.
  double fractionOf(int minuteOfDay) =>
      ((minuteOfDay - startMinutes) / span).clamp(0.0, 1.0);

  static int _floorHour(int minutes) => minutes - minutes % 60;

  static int _ceilHour(int minutes) =>
      minutes % 60 == 0 ? minutes : minutes + (60 - minutes % 60);

  /// Grows the window to at least [wanted] minutes, an hour at a time and from
  /// whichever end still has room, so the bounds stay on whole hours.
  static (int, int) _widenTo(int wanted, int start, int end) {
    var from = start;
    var to = end;
    while (to - from < wanted && (from > 0 || to < _minutesPerDay)) {
      if (to < _minutesPerDay) {
        to += 60;
      } else {
        from -= 60;
      }
      if (to - from >= wanted) break;
      if (from > 0) from -= 60;
    }
    return (from.clamp(0, _minutesPerDay), to.clamp(0, _minutesPerDay));
  }

  /// Picks a label step that divides the span into at most eight labels, growing
  /// the window by an hour where no step fits — thirteen hours has no divisor
  /// between "fourteen labels" and "two", and fourteen hours has one.
  static TimelineWindow _fitTicks(int start, int end) {
    var from = start;
    var to = end;

    while (true) {
      final hours = (to - from) ~/ 60;
      for (final step in const [1, 2, 3, 4, 6]) {
        if (hours % step == 0 && hours ~/ step + 1 <= 8) {
          return TimelineWindow(
            startMinutes: from,
            endMinutes: to,
            stepMinutes: step * 60,
          );
        }
      }
      if (to < _minutesPerDay) {
        to += 60;
      } else if (from > 0) {
        from -= 60;
      } else {
        // Unreachable: a full day is 24 hours, which four-hour steps divide.
        return TimelineWindow(
          startMinutes: 0,
          endMinutes: _minutesPerDay,
          stepMinutes: 4 * 60,
        );
      }
    }
  }
}
