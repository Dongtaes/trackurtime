import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/reporting/time_report.dart';
import 'package:trackurtime/core/reporting/timeline_window.dart';

void main() {
  /// A slice given in wall-clock terms of the machine's own zone, which is what
  /// the timeline draws against. Building it from local times rather than a
  /// fixed offset keeps these tests true wherever they run.
  DaySlice slice(
    int day,
    int fromHour,
    int fromMinute,
    int toHour,
    int toMinute, {
    SegmentKind kind = SegmentKind.work,
  }) {
    final date = DateTime(2026, 8, day);
    return DaySlice(
      date: DateTime.utc(2026, 8, day),
      taskId: 'math',
      kind: kind,
      from: date.add(Duration(hours: fromHour, minutes: fromMinute)).toUtc(),
      to: date.add(Duration(hours: toHour, minutes: toMinute)).toUtc(),
    );
  }

  group('the window', () {
    test('a week worked 08:12 to 17:45 gets an axis of 07:00 to 19:00', () {
      final window = TimelineWindow.forSlices([
        slice(17, 8, 12, 12, 0),
        slice(18, 9, 0, 17, 45),
      ]);

      expect(window.startMinutes, 7 * 60);
      expect(window.endMinutes, 19 * 60);
    });

    test('a single late night widens the axis rather than being clipped', () {
      final window = TimelineWindow.forSlices([
        slice(17, 9, 0, 17, 0),
        slice(18, 2, 30, 3, 30),
      ]);

      expect(window.startMinutes, lessThanOrEqualTo(2 * 60 + 30),
          reason: 'the 02:30 start has to be inside the drawn window');
      expect(window.endMinutes, greaterThanOrEqualTo(17 * 60));
    });

    test('a day tracked end to end stays the whole day', () {
      final window = TimelineWindow.forSlices([slice(17, 0, 0, 24, 0)]);

      expect(window.startMinutes, 0);
      expect(window.endMinutes, 24 * 60);
    });

    test('one twenty-minute session still gets four hours of axis', () {
      final window = TimelineWindow.forSlices([slice(17, 13, 10, 13, 30)]);

      expect(window.span, greaterThanOrEqualTo(4 * 60),
          reason: 'a narrower axis would draw one session as a full-width blob');
      expect(window.startMinutes, lessThanOrEqualTo(13 * 60 + 10));
      expect(window.endMinutes, greaterThanOrEqualTo(13 * 60 + 30));
    });

    test('padding never runs past midnight at either end', () {
      final early = TimelineWindow.forSlices([slice(17, 0, 5, 1, 0)]);
      expect(early.startMinutes, 0);

      final late = TimelineWindow.forSlices([slice(17, 23, 0, 23, 55)]);
      expect(late.endMinutes, 24 * 60);
    });

    test('a slice ending at midnight ends that day rather than starting it', () {
      final window = TimelineWindow.forSlices([slice(17, 21, 0, 24, 0)]);

      expect(window.endMinutes, 24 * 60,
          reason: 'measured against the next day it would read as 00:00 and '
              'the slice would vanish');
    });

    test('a zero-length slice does not drag the window to it', () {
      final window = TimelineWindow.forSlices([
        slice(17, 9, 0, 17, 0),
        slice(18, 3, 0, 3, 0),
      ]);

      expect(window.startMinutes, 8 * 60);
    });

    test('no slices at all falls back to the whole day', () {
      final window = TimelineWindow.forSlices(const []);

      expect(window.startMinutes, 0);
      expect(window.endMinutes, 24 * 60);
    });
  });

  group('ticks', () {
    test('divide the window evenly and include both ends', () {
      final window = TimelineWindow.forSlices([
        slice(17, 8, 12, 17, 45),
      ]);
      final ticks = window.tickHours;

      expect(ticks.first * 60, window.startMinutes);
      expect(ticks.last * 60, window.endMinutes);

      final step = ticks[1] - ticks[0];
      for (var i = 1; i < ticks.length; i++) {
        expect(ticks[i] - ticks[i - 1], step,
            reason: 'uneven steps would put the labels off the geometry, '
                'since the row spaces them evenly');
      }
    });

    test('a full day is labelled without crowding', () {
      final ticks = TimelineWindow.forSlices([slice(17, 0, 0, 24, 0)]).tickHours;

      expect(ticks.length, lessThanOrEqualTo(8));
      expect(ticks.first, 0);
      expect(ticks.last, 24);
    });

    test('a narrow window is labelled hour by hour', () {
      final ticks =
          TimelineWindow.forSlices([slice(17, 13, 10, 13, 30)]).tickHours;

      expect(ticks.length, greaterThanOrEqualTo(4),
          reason: 'four hours of axis with two labels would be unreadable');
    });
  });

  group('positioning', () {
    test('a minute at the window start is the left edge, the end the right', () {
      final window = TimelineWindow.forSlices([slice(17, 8, 12, 17, 45)]);

      expect(window.fractionOf(window.startMinutes), 0.0);
      expect(window.fractionOf(window.endMinutes), 1.0);
    });

    test('a minute outside the window is clamped to the edge', () {
      final window = TimelineWindow.forSlices([slice(17, 8, 12, 17, 45)]);

      expect(window.fractionOf(0), 0.0);
      expect(window.fractionOf(24 * 60), 1.0);
    });

    test('midday of an 07:00-19:00 window sits at the middle', () {
      final window = TimelineWindow.forSlices([slice(17, 8, 12, 17, 45)]);

      expect(window.fractionOf(13 * 60), closeTo(0.5, 0.001));
    });
  });

  group('minute of day', () {
    test('is measured against the slice own day, not the instant own day', () {
      final overnight = slice(17, 21, 0, 24, 0);

      expect(minuteOfDay(overnight.date, overnight.from), 21 * 60);
      expect(minuteOfDay(overnight.date, overnight.to), 24 * 60);
    });
  });
}
