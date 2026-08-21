import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/entities/segment.dart';
import '../../../core/entities/task_node.dart';
import '../../../core/reporting/time_report.dart';
import '../../theme.dart';

/// A strip per day showing when the time actually fell, midnight to midnight.
///
/// The bar chart answers "how much"; this answers "when", which is the part
/// that shows a fragmented afternoon as different from a solid two hours.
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

    return Column(
      children: [
        for (final day in report.days)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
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
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const SizedBox(width: 40),
            for (final hour in [0, 6, 12, 18, 24])
              Text('$hour:00', style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ],
    );
  }

  static String _weekday(DateTime date) =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][date.weekday - 1];
}

class _DayPainter extends CustomPainter {
  _DayPainter({
    required this.slices,
    required this.colors,
    required this.context,
  });

  final List<DaySlice> slices;
  final Map<String, int?> colors;
  final BuildContext context;

  @override
  void paint(Canvas canvas, Size size) {
    final scheme = Theme.of(context).colorScheme;

    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(3)),
      Paint()..color = scheme.surfaceContainerHighest,
    );

    for (final slice in slices) {
      // Position within the local day, so a slice is drawn where the clock on
      // the wall said it happened.
      final start = _fractionOfDay(slice.from.toLocal());
      final end = _fractionOfDay(slice.to.toLocal());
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

  static double _fractionOfDay(DateTime local) {
    final midnight = DateTime(local.year, local.month, local.day);
    final into = local.difference(midnight).inSeconds;
    return (into / Duration.secondsPerDay).clamp(0.0, 1.0);
  }

  @override
  bool shouldRepaint(_DayPainter old) =>
      old.slices.length != slices.length || old.colors != colors;
}
