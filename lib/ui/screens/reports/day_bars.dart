import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/duration_format.dart';
import '../../../core/reporting/hour_axis.dart';
import '../../../core/reporting/time_report.dart';

/// One stacked bar per local day: focused work, then everything else.
///
/// Every day in the window gets a bar, including empty ones. A day off is
/// information, and dropping it would make a week of three tracked days look
/// like three continuous ones.
class DayBars extends StatelessWidget {
  const DayBars({required this.report, super.key});

  final TimeReport report;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxHours = report.days
        .map((d) => d.totals.total.inMinutes / 60)
        .fold<double>(1, (a, b) => a > b ? a : b);

    // Whole-hour ticks, and a ceiling that sits on one of them. Left to pick
    // its own interval, fl_chart halves the step on a short week and the
    // labels below round 0, 0.5, 1, 1.5 into "0h 0h 1h 1h".
    final step = hourAxisStep((maxHours * 1.15).ceilToDouble());
    final maxY = (((maxHours * 1.15) / step).ceilToDouble()) * step;

    return BarChart(
      key: const Key('day-bars'),
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        maxY: maxY,
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, _, rod, __) {
              final day = report.days[group.x];
              return BarTooltipItem(
                '${DurationFormat.hms(day.totals.worked)} focused\n'
                '${DurationFormat.hms(day.totals.away)} away',
                TextStyle(color: scheme.onInverseSurface, fontSize: 12),
              );
            },
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: step.toDouble(),
              reservedSize: 34,
              getTitlesWidget: (value, meta) => Text(
                '${value.toInt()}h',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= report.days.length) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _weekday(report.days[index].date),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                );
              },
            ),
          ),
        ),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step.toDouble(),
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant, strokeWidth: 0.5),
        ),
        borderData: FlBorderData(show: false),
        barGroups: [
          for (final (index, day) in report.days.indexed)
            BarChartGroupData(
              x: index,
              barRods: [
                BarChartRodData(
                  toY: day.totals.total.inMinutes / 60,
                  width: 22,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                  // Stacked rather than side by side: the pair is one day's
                  // wall-clock time split two ways, not two measurements.
                  rodStackItems: [
                    BarChartRodStackItem(
                      0,
                      day.totals.worked.inMinutes / 60,
                      scheme.primary,
                    ),
                    BarChartRodStackItem(
                      day.totals.worked.inMinutes / 60,
                      day.totals.total.inMinutes / 60,
                      scheme.surfaceContainerHighest,
                    ),
                  ],
                  color: scheme.primary,
                ),
              ],
            ),
        ],
      ),
    );
  }

  static String _weekday(DateTime date) =>
      const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][date.weekday - 1];
}
