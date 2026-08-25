import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/task_node.dart';
import 'package:trackurtime/core/reporting/time_report.dart';
import 'package:trackurtime/ui/screens/reports/day_timeline.dart';

void main() {
  /// Wall-clock times of the machine's own zone, which is what the strip draws
  /// against, so these assertions hold wherever the suite runs.
  DaySlice slice(int day, int fromHour, int fromMinute, int toHour,
      int toMinute) {
    final date = DateTime(2026, 8, day);
    return DaySlice(
      date: DateTime.utc(2026, 8, day),
      taskId: 'math',
      kind: SegmentKind.work,
      from: date.add(Duration(hours: fromHour, minutes: fromMinute)).toUtc(),
      to: date.add(Duration(hours: toHour, minutes: toMinute)).toUtc(),
    );
  }

  TimeReport reportOf(List<DaySlice> slices) => TimeReport(
        from: DateTime.utc(2026, 8, 17),
        to: DateTime.utc(2026, 8, 24),
        days: [
          for (var day = 17; day < 24; day++)
            DayTotals(date: DateTime.utc(2026, 8, day), totals: const Totals()),
        ],
        directByTask: const {},
        slices: slices,
      );

  Future<void> pump(WidgetTester tester, TimeReport report) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          taskTreeProvider.overrideWith((ref) => Stream.value(<TaskNode>[])),
        ],
        child: MaterialApp(
          home: Scaffold(body: DayTimeline(report: report)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the axis starts near the tracked hours, not at midnight',
      (tester) async {
    await pump(tester, reportOf([slice(17, 8, 12, 17, 45)]));

    expect(find.text('07:00'), findsOneWidget);
    expect(find.text('19:00'), findsOneWidget);
    expect(find.text('00:00'), findsNothing,
        reason: 'a week worked office hours should spend no width on the night');
  });

  testWidgets('a week tracked around the clock is labelled midnight to midnight',
      (tester) async {
    await pump(tester, reportOf([slice(17, 0, 0, 24, 0)]));

    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('24:00'), findsOneWidget);
  });

  testWidgets('every day of the week gets a strip', (tester) async {
    await pump(tester, reportOf([slice(17, 8, 12, 17, 45)]));

    for (var day = 17; day < 24; day++) {
      expect(
        find.byKey(Key('timeline-${DateTime.utc(2026, 8, day).toIso8601String()}')),
        findsOneWidget,
      );
    }
  });

  testWidgets('the labels do not collide at phone width', (tester) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pump(tester, reportOf([slice(17, 8, 12, 17, 45)]));

    // A RenderFlex overflow throws in a widget test, so the pump above is the
    // assertion; this pins down that the labels are still all there.
    expect(find.textContaining(':00'), findsWidgets);
  });
}
