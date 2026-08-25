import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/task_node.dart';
import '../../../core/reporting/time_report.dart';
import '../../theme.dart';
import 'day_bars.dart';
import 'day_timeline.dart';
import 'goal_progress_list.dart';
import 'export_button.dart';

/// Where the week went.
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(weekReportProvider);

    return Scaffold(
      body: report.when(
        // Keep the numbers on screen while the report recomputes. Without
        // this, every recompute replaces the whole screen with a spinner.
        skipLoadingOnReload: true,
        skipLoadingOnRefresh: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not build the report: $e')),
        data: (data) => ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const _WeekHeader(),
            const SizedBox(height: 16),
            // An untracked week gets one clear sentence instead of a flat
            // chart, an all-zero summary and an empty timeline, none of which
            // says anything the sentence does not.
            if (data.totals.total == Duration.zero) ...[
              const _EmptyWeek(),
              // The chart stays, empty. A week of bars at zero says "no time
              // logged"; no chart at all says "this screen failed to load".
              SizedBox(height: 220, child: DayBars(report: data)),
              const SizedBox(height: 32),
              const GoalProgressList(),
            ] else ...[
              _Summary(report: data),
              const SizedBox(height: 24),
              SizedBox(height: 220, child: DayBars(report: data)),
              const SizedBox(height: 32),
              const GoalProgressList(),
              const SizedBox(height: 24),
              Text('By task', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              const _ByTask(),
              const SizedBox(height: 32),
              Text(
                'Day timeline',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              DayTimeline(report: data),
            ],
          ],
        ),
      ),
    );
  }
}

class _WeekHeader extends ConsumerWidget {
  const _WeekHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offset = ref.watch(weekOffsetProvider);
    final window = ref.watch(weekWindowProvider);
    final last = window.to.subtract(const Duration(days: 1));

    final nav = [
      IconButton(
        key: const Key('week-back'),
        icon: const Icon(Icons.chevron_left),
        onPressed: () => ref.read(weekOffsetProvider.notifier).state--,
      ),
      IconButton(
        key: const Key('week-forward'),
        icon: const Icon(Icons.chevron_right),
        // Never past the current week: there is nothing there to show, and
        // an empty chart reads as lost data rather than as the future.
        onPressed: offset >= 0
            ? null
            : () => ref.read(weekOffsetProvider.notifier).state++,
      ),
      const SizedBox(width: 8),
      // Flexible, not a bare Text: the header has to survive a narrow window,
      // and a fixed-width date range plus the chip and the export button
      // overflows the row well before the window gets uncomfortable to use.
      Flexible(
        child: Text(
          _range(window.from, last),
          style: Theme.of(context).textTheme.titleLarge,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
        ),
      ),
    ];

    const chip = Padding(
      padding: EdgeInsets.only(left: 8),
      child: Chip(label: Text('This week')),
    );

    // On a phone the dates, the chip and the export button do not fit on one
    // line — ellipsising the date range to make room would hide the one thing
    // the header is for, so the button wraps to its own line instead.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          // The chip moves down beside the export button rather than staying
          // on the date line: "23 Aug – 29 Aug" ellipsised to "23 Aug – 29 …"
          // hides the half of the range that says which week this is.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: nav),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (offset == 0) const Chip(label: Text('This week')),
                  const Spacer(),
                  const ExportButton(),
                ],
              ),
            ],
          );
        }

        return Row(
          children: [
            ...nav,
            if (offset == 0) chip,
            const SizedBox(width: 8),
            const Spacer(),
            const ExportButton(),
          ],
        );
      },
    );
  }

  /// "23 – 29 Aug", or "30 Aug – 5 Sep" across a month boundary.
  ///
  /// The repeated month costs four characters, and on a phone those four are
  /// what push the second date into an ellipsis — hiding the half of the range
  /// that says which week this is.
  static String _range(DateTime from, DateTime last) => from.month == last.month
      ? '${from.day} – ${last.day} ${_months[last.month - 1]}'
      : '${_short(from)} – ${_short(last)}';

  static String _short(DateTime date) =>
      '${date.day} ${_months[date.month - 1]}';

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
}

/// Shown for a week with no tracked time at all.
class _EmptyWeek extends ConsumerWidget {
  const _EmptyWeek();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final thisWeek = ref.watch(weekOffsetProvider) == 0;

    return Padding(
      key: const Key('empty-week'),
      padding: const EdgeInsets.only(top: 16, bottom: 32),
      child: Column(
        children: [
          Icon(Icons.insights_outlined, size: 48, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            thisWeek
                ? 'Nothing tracked yet this week'
                : 'Nothing tracked this week',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            thisWeek
                ? 'Start a task on the Tracker and this fills in as you go.'
                : 'Use the arrows above to look at another week.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.report});

  final TimeReport report;

  @override
  Widget build(BuildContext context) {
    final totals = report.totals;
    final trackedDays =
        report.days.where((d) => d.totals.worked > Duration.zero).length;

    final stats = [
      _Stat(
        key: const Key('total-worked'),
        label: 'Focused',
        value: DurationFormat.hms(totals.worked),
      ),
      _Stat(label: 'Breaks', value: DurationFormat.hms(totals.away)),
      _Stat(label: 'Days tracked', value: '$trackedDays'),
      _Stat(
        label: 'Daily average',
        // Averaged over days actually tracked, not over seven: a week with
        // two days off would otherwise look like a collapse in effort.
        value: trackedDays == 0
            ? '—'
            : DurationFormat.hms(totals.worked ~/ trackedDays),
      ),
    ];

    // Four stats across a phone gives each about a hundred pixels, which wraps
    // "05:55:00" after the seventh character and puts the last zero on a line
    // of its own. Two by two instead: the numbers are the point of the row.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            key: const Key('summary-grid'),
            children: [
              Row(children: stats.sublist(0, 2)),
              const SizedBox(height: 16),
              Row(children: stats.sublist(2)),
            ],
          );
        }

        return Row(key: const Key('summary-row'), children: stats);
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.headlineSmall),
      ],
    ),
  );
}

class _ByTask extends ConsumerWidget {
  const _ByTask();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totals = ref.watch(weekTotalsByTaskProvider).valueOrNull ?? const {};
    final roots = ref.watch(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
    final flat = [for (final root in roots) ...root.subtree];

    // A parent's row includes its children's time, so showing tasks with no
    // time of their own but time underneath is the point, not noise.
    final rows = flat
        .where((n) => (totals[n.id] ?? const Totals()).worked > Duration.zero)
        .toList();

    if (rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Text('Nothing tracked this week.'),
      );
    }

    final biggest = rows
        .map((n) => totals[n.id]!.worked)
        .reduce((a, b) => a > b ? a : b);

    return Column(
      children: [
        for (final node in rows)
          Padding(
            key: Key('task-total-${node.id}'),
            padding: EdgeInsets.only(left: node.depth * 16.0, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(node.task.name, overflow: TextOverflow.ellipsis),
                ),
                Expanded(
                  flex: 5,
                  child: LinearProgressIndicator(
                    value:
                        totals[node.id]!.worked.inSeconds /
                        biggest.inSeconds.clamp(1, double.maxFinite).toInt(),
                    color: taskColor(context, node.task.color),
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                  ),
                ),
                const SizedBox(width: 12),
                Text(DurationFormat.hms(totals[node.id]!.worked)),
              ],
            ),
          ),
      ],
    );
  }
}
