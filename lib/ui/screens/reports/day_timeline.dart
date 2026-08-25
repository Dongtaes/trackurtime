import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/entities/segment.dart';
import '../../../core/entities/task_node.dart';
import '../../../core/reporting/time_report.dart';
import '../../../core/reporting/timeline_window.dart';
import '../../theme.dart';

/// A strip per day showing when the time actually fell.
///
/// The bar chart answers "how much"; this answers "when", which is the part
/// that shows a fragmented afternoon as different from a solid two hours. The
/// axis fits the week's own hours rather than running midnight to midnight —
/// see [TimelineWindow] for why.
class DayTimeline extends ConsumerWidget {
  const DayTimeline({required this.report, super.key});

  final TimeReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roots = ref.watch(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
    final colors = {
      for (final root in roots)
        for (final node in root.subtree) node.id: node.task.color,
    };

    // One window for the whole week: the same x has to mean the same time of
    // day on every row, or the strips cannot be read against each other.
    final window = TimelineWindow.forSlices(report.slices);

    return Column(
      children: [
        for (final day in report.days)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: _labelGutter,
                  child: Text(
                    _weekday(day.date),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                Expanded(
                  child: SizedBox(
                    height: 18,
                    child: CustomPaint(
                      key: Key('timeline-${day.date.toIso8601String()}'),
                      painter: _DayPainter(
                        slices: report.slices
                            .where((s) => s.date == day.date)
                            .toList(),
                        colors: colors,
                        window: window,
                        context: context,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            // The window is measured in hours, the row in pixels: how many
            // labels fit is a question only the layout can answer.
            final room = ((constraints.maxWidth - _labelGutter) / _labelWidth)
                .floor()
                .clamp(2, 8);

            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const SizedBox(width: _labelGutter),
                for (final hour in window.tickHoursAtMost(room))
                  Text(
                    '${hour.toString().padLeft(2, '0')}:00',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// The weekday column the strips are inset by, and a generous width for an
  /// `07:00` label, so the count is decided before the row overflows.
  static const double _labelGutter = 40;
  static const double _labelWidth = 56;

  static String _weekday(DateTime date) =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][date.weekday - 1];
}

class _DayPainter extends CustomPainter {
  _DayPainter({
    required this.slices,
    required this.colors,
    required this.window,
    required this.context,
  });

  final List<DaySlice> slices;
  final Map<String, int?> colors;
  final TimelineWindow window;
  final BuildContext context;

  @override
  void paint(Canvas canvas, Size size) {
    final scheme = Theme.of(context).colorScheme;

    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(3)),
      Paint()..color = scheme.surfaceContainerHighest,
    );

    for (final slice in slices) {
      // Position by the clock on the wall, so a slice is drawn where it
      // happened rather than merely at the right length.
      final start = window.fractionOf(minuteOfDay(slice.date, slice.from));
      final end = window.fractionOf(minuteOfDay(slice.date, slice.to));
      if (end <= start) continue;

      final paint = Paint()
        ..color = switch (slice.kind) {
          SegmentKind.work => taskColor(context, colors[slice.taskId]),
          // Breaks and idle are drawn, faintly: a gap and a recorded break are
          // different facts, and the strip should not make them look alike.
          SegmentKind.breakTime => scheme.outlineVariant,
          SegmentKind.idle => scheme.outline.withValues(alpha: 0.4),
        };

      canvas.drawRect(
        Rect.fromLTRB(start * size.width, 0, end * size.width, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DayPainter old) =>
      !identical(old.slices, slices) ||
      old.colors != colors ||
      old.window.startMinutes != window.startMinutes ||
      old.window.endMinutes != window.endMinutes;
}
