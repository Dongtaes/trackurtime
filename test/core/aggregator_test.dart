import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/task.dart';
import 'package:trackurtime/core/entities/task_node.dart';
import 'package:trackurtime/core/reporting/aggregator.dart';
import 'package:trackurtime/core/reporting/local_calendar.dart';
import 'package:trackurtime/core/reporting/time_report.dart';
import 'package:trackurtime/core/reporting/tracked_segment.dart';

void main() {
  /// UTC+2, no DST. Local midnight is 22:00 UTC the day before.
  final utcPlus2 = FixedZoneCalendar.fixed(const Duration(hours: 2));
  final agg = Aggregator(calendar: utcPlus2);

  DateTime local(int y, int m, int d, [int h = 0, int min = 0]) =>
      DateTime.utc(y, m, d, h, min).subtract(const Duration(hours: 2));

  TrackedSegment seg(
    DateTime start,
    DateTime? end, {
    String taskId = 'math',
    SegmentKind kind = SegmentKind.work,
  }) =>
      TrackedSegment(
          taskId: taskId, kind: kind, startedAt: start, endedAt: end);

  group('day slicing', () {
    test('a segment inside one day is a single slice', () {
      final slices = agg.slice(
        seg(local(2026, 8, 21, 9), local(2026, 8, 21, 17)),
        now: local(2026, 8, 22),
      );

      expect(slices, hasLength(1));
      expect(slices.single.date, DateTime.utc(2026, 8, 21));
      expect(slices.single.duration, const Duration(hours: 8));
    });

    test('a segment crossing local midnight is split across both days', () {
      final slices = agg.slice(
        seg(local(2026, 8, 21, 22), local(2026, 8, 22, 2)),
        now: local(2026, 8, 23),
      );

      expect(slices.map((s) => s.date),
          [DateTime.utc(2026, 8, 21), DateTime.utc(2026, 8, 22)]);
      expect(slices[0].duration, const Duration(hours: 2));
      expect(slices[1].duration, const Duration(hours: 2));
    });

    test('a multi-day segment yields one slice per day, boundaries intact', () {
      final slices = agg.slice(
        seg(local(2026, 8, 21, 23), local(2026, 8, 24, 1)),
        now: local(2026, 8, 25),
      );

      expect(slices, hasLength(4));
      expect(slices.first.duration, const Duration(hours: 1));
      expect(slices[1].duration, const Duration(hours: 24));
      expect(slices.last.duration, const Duration(hours: 1));
      expect(
        slices.fold(Duration.zero, (a, s) => a + s.duration),
        const Duration(hours: 50),
      );
    });

    test('an open segment is measured to now and never into the future', () {
      final slices = agg.slice(
        seg(local(2026, 8, 21, 9), null),
        now: local(2026, 8, 21, 11),
      );

      expect(slices.single.duration, const Duration(hours: 2));
      expect(slices.single.to, local(2026, 8, 21, 11));
    });

    test('slices are clipped to the report window', () {
      final slices = agg.slice(
        seg(local(2026, 8, 21, 6), local(2026, 8, 21, 20)),
        now: local(2026, 8, 22),
        from: local(2026, 8, 21, 9),
        to: local(2026, 8, 21, 17),
      );

      expect(slices.single.duration, const Duration(hours: 8));
    });

    test('a segment entirely outside the window yields nothing', () {
      final slices = agg.slice(
        seg(local(2026, 8, 20, 9), local(2026, 8, 20, 17)),
        now: local(2026, 8, 25),
        from: local(2026, 8, 21),
        to: local(2026, 8, 22),
      );

      expect(slices, isEmpty);
    });
  });

  group('daylight saving', () {
    /// Central European time: +1, jumping to +2 at 01:00 UTC on 2026-03-29 and
    /// back at 01:00 UTC on 2026-10-25.
    final cet = FixedZoneCalendar((utc) {
      final springForward = DateTime.utc(2026, 3, 29, 1);
      final fallBack = DateTime.utc(2026, 10, 25, 1);
      final isSummer =
          !utc.isBefore(springForward) && utc.isBefore(fallBack);
      return Duration(hours: isSummer ? 2 : 1);
    });
    final dstAgg = Aggregator(calendar: cet);

    test('the spring-forward day is 23 hours long, not 24', () {
      // 2026-03-29 00:00 local (+1) == 2026-03-28 23:00 UTC.
      final dayStart = DateTime.utc(2026, 3, 28, 23);
      final nextDay = cet.startOfNextDay(dayStart);

      expect(nextDay.difference(dayStart), const Duration(hours: 23));
    });

    test('a session running through the spring-forward split lands correctly',
        () {
      // 22:00 local on the 28th through 04:00 local on the 29th. The wall
      // clock says six hours; only five actually elapsed.
      final start = DateTime.utc(2026, 3, 28, 21);
      final end = DateTime.utc(2026, 3, 29, 2);

      final slices = dstAgg.slice(seg(start, end), now: end);

      expect(slices.map((s) => s.date),
          [DateTime.utc(2026, 3, 28), DateTime.utc(2026, 3, 29)]);
      expect(slices[0].duration, const Duration(hours: 2),
          reason: '22:00 to 00:00 local');
      expect(slices[1].duration, const Duration(hours: 3),
          reason: '00:00 to 04:00 local is three real hours after the jump');
      expect(
        slices.fold(Duration.zero, (a, s) => a + s.duration),
        end.difference(start),
        reason: 'splitting must never invent or lose time',
      );
    });

    test('the fall-back day is 25 hours long', () {
      final dayStart = DateTime.utc(2026, 10, 24, 22);
      expect(cet.startOfNextDay(dayStart).difference(dayStart),
          const Duration(hours: 25));
    });

    test('a week spanning the transition still has exactly seven days', () {
      final window = dstAgg.weekWindow(DateTime.utc(2026, 3, 30));
      final report = dstAgg.report(const [],
          from: window.from, to: window.to, now: window.to);

      expect(report.days, hasLength(7));
    });
  });

  group('reports', () {
    test('every day in the window appears, including empty ones', () {
      final report = agg.report(
        [seg(local(2026, 8, 19, 9), local(2026, 8, 19, 10))],
        from: local(2026, 8, 17),
        to: local(2026, 8, 24),
        now: local(2026, 8, 24),
      );

      expect(report.days, hasLength(7));
      expect(report.days[2].totals.worked, const Duration(hours: 1));
      expect(report.days[0].totals.isEmpty, isTrue);
    });

    test('work, breaks, and idle are counted separately', () {
      final report = agg.report(
        [
          seg(local(2026, 8, 21, 9), local(2026, 8, 21, 10)),
          seg(local(2026, 8, 21, 10), local(2026, 8, 21, 10, 15),
              kind: SegmentKind.breakTime),
          seg(local(2026, 8, 21, 10, 15), local(2026, 8, 21, 10, 20),
              kind: SegmentKind.idle),
        ],
        from: local(2026, 8, 21),
        to: local(2026, 8, 22),
        now: local(2026, 8, 22),
      );

      final totals = report.totals;
      expect(totals.worked, const Duration(hours: 1));
      expect(totals.breaks, const Duration(minutes: 15));
      expect(totals.idle, const Duration(minutes: 5));
      expect(totals.away, const Duration(minutes: 20));
    });

    test('totals are grouped per task', () {
      final report = agg.report(
        [
          seg(local(2026, 8, 21, 9), local(2026, 8, 21, 11), taskId: 'math'),
          seg(local(2026, 8, 21, 11), local(2026, 8, 21, 12), taskId: 'physics'),
        ],
        from: local(2026, 8, 21),
        to: local(2026, 8, 22),
        now: local(2026, 8, 22),
      );

      expect(report.directByTask.workedOn('math'), const Duration(hours: 2));
      expect(report.directByTask.workedOn('physics'), const Duration(hours: 1));
    });

    test('the weekly total matches the sum of its days', () {
      final segments = [
        for (var day = 17; day < 22; day++)
          seg(local(2026, 8, day, 9), local(2026, 8, day, 17)),
      ];

      final window = agg.weekWindow(local(2026, 8, 19));
      final report = agg.report(segments,
          from: window.from, to: window.to, now: local(2026, 8, 24));

      expect(report.worked, const Duration(hours: 40));
      expect(
        report.days.fold(Duration.zero, (a, d) => a + d.totals.worked),
        const Duration(hours: 40),
      );
    });

    test('the week starts on Monday by default', () {
      // 2026-08-21 is a Friday.
      final window = agg.weekWindow(local(2026, 8, 21, 12));

      expect(window.from, local(2026, 8, 17));
      expect(window.to, local(2026, 8, 24));
    });
  });

  group('subtree roll-up', () {
    List<TaskNode> tree() => TaskNode.forest(const [
          Task(id: 'study', name: 'Study'),
          Task(id: 'math', name: 'Math', parentId: 'study'),
          Task(id: 'ch3', name: 'Chapter 3', parentId: 'math'),
          Task(id: 'work', name: 'Work'),
        ]);

    test('a parent totals its whole subtree', () {
      final rolled = agg.rollUp(
        const {
          'math': Totals(worked: Duration(hours: 2)),
          'ch3': Totals(worked: Duration(hours: 3)),
        },
        tree(),
      );

      expect(rolled['study']!.worked, const Duration(hours: 5));
      expect(rolled['math']!.worked, const Duration(hours: 5));
      expect(rolled['ch3']!.worked, const Duration(hours: 3));
      expect(rolled['work']!.worked, Duration.zero);
    });

    test('time on a parent adds to its children rather than replacing them',
        () {
      final rolled = agg.rollUp(
        const {
          'study': Totals(worked: Duration(hours: 1)),
          'math': Totals(worked: Duration(hours: 2)),
        },
        tree(),
      );

      expect(rolled['study']!.worked, const Duration(hours: 3));
    });

    test('a task missing from the tree keeps its time instead of vanishing',
        () {
      final rolled = agg.rollUp(
        const {'deleted-task': Totals(worked: Duration(hours: 4))},
        tree(),
      );

      expect(rolled['deleted-task']!.worked, const Duration(hours: 4));
    });
  });

  test('timeline slices group by day in chronological order', () {
    final report = agg.report(
      [
        seg(local(2026, 8, 21, 14), local(2026, 8, 21, 15), taskId: 'b'),
        seg(local(2026, 8, 21, 9), local(2026, 8, 21, 10), taskId: 'a'),
      ],
      from: local(2026, 8, 21),
      to: local(2026, 8, 22),
      now: local(2026, 8, 22),
    );

    final grouped = groupSlicesByDate(report.slices);
    expect(grouped[DateTime.utc(2026, 8, 21)]!.map((s) => s.taskId),
        ['a', 'b']);
  });
}
