import 'dart:convert';

import '../../core/entities/task_node.dart';
import '../../core/reporting/time_report.dart';

/// Turns a report into CSV or JSON.
///
/// Rows are one per day-slice rather than one per session, so a session that
/// crosses midnight appears under both dates and the file sums to the same
/// per-day totals the charts show. A spreadsheet grouping by date must agree
/// with the app.
class TimeExport {
  const TimeExport._();

  static const csvHeader =
      'date,task,task_id,kind,started_at,ended_at,seconds';

  static String csv(
    TimeReport report, {
    required Map<String, String> taskPaths,
  }) {
    final buffer = StringBuffer(csvHeader)..writeln();

    for (final slice in report.slices) {
      buffer.writeln([
        _date(slice.date),
        _escape(taskPaths[slice.taskId] ?? slice.taskId),
        slice.taskId,
        slice.kind.name,
        slice.from.toUtc().toIso8601String(),
        slice.to.toUtc().toIso8601String(),
        slice.duration.inSeconds,
      ].join(','));
    }

    return buffer.toString();
  }

  static String json(
    TimeReport report, {
    required Map<String, String> taskPaths,
    Map<String, Totals> byTask = const {},
  }) {
    return const JsonEncoder.withIndent('  ').convert({
      'from': report.from.toUtc().toIso8601String(),
      'to': report.to.toUtc().toIso8601String(),
      'totals': _totals(report.totals),
      'days': [
        for (final day in report.days)
          {'date': _date(day.date), ..._totals(day.totals)},
      ],
      'tasks': [
        for (final entry in byTask.entries)
          {
            'task_id': entry.key,
            'task': taskPaths[entry.key] ?? entry.key,
            ..._totals(entry.value),
          },
      ],
      'segments': [
        for (final slice in report.slices)
          {
            'date': _date(slice.date),
            'task_id': slice.taskId,
            'task': taskPaths[slice.taskId] ?? slice.taskId,
            'kind': slice.kind.name,
            'started_at': slice.from.toUtc().toIso8601String(),
            'ended_at': slice.to.toUtc().toIso8601String(),
            'seconds': slice.duration.inSeconds,
          },
      ],
    });
  }

  static Map<String, Object> _totals(Totals t) => {
        'worked_seconds': t.worked.inSeconds,
        'break_seconds': t.breaks.inSeconds,
        'idle_seconds': t.idle.inSeconds,
      };

  /// `2026-08-21`. The date is already a local calendar date carried as a
  /// UTC-flagged midnight, so it must not be converted again.
  static String _date(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Quotes a field when it contains anything that would break a naive parser.
  static String _escape(String value) {
    if (!value.contains(RegExp(r'[",\n\r]'))) return value;
    return '"${value.replaceAll('"', '""')}"';
  }
}

/// `Study / Math / Chapter 3` for every task, so an export names a task the
/// way the user thinks of it rather than by a bare leaf name that may repeat
/// under several parents.
Map<String, String> taskPathsOf(List<TaskNode> roots) {
  final paths = <String, String>{};

  void walk(TaskNode node, String prefix) {
    final path = prefix.isEmpty ? node.task.name : '$prefix / ${node.task.name}';
    paths[node.id] = path;
    for (final child in node.children) {
      walk(child, path);
    }
  }

  for (final root in roots) {
    walk(root, '');
  }
  return paths;
}
