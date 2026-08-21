import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/task.dart';
import 'package:trackurtime/core/entities/task_node.dart';
import 'package:trackurtime/core/reporting/aggregator.dart';
import 'package:trackurtime/core/reporting/tracked_segment.dart';
import 'package:trackurtime/data/export/time_export.dart';

/// A local day, expressed the way the calendar carries dates.
DateTime _day(int day) => DateTime(2026, 8, day).toUtc();

TrackedSegment _segment({
  required String taskId,
  required DateTime from,
  required DateTime to,
  SegmentKind kind = SegmentKind.work,
}) =>
    TrackedSegment(
      taskId: taskId,
      sessionId: 'session-1',
      kind: kind,
      startedAt: from,
      endedAt: to,
    );

void main() {
  const aggregator = Aggregator();
  final now = DateTime(2026, 8, 22, 12);

  final tree = [
    TaskNode(
      task: const Task(id: 'study', name: 'Study'),
      depth: 0,
      children: [
        TaskNode(
          task: const Task(id: 'math', name: 'Math', parentId: 'study'),
          depth: 1,
        ),
      ],
    ),
  ];
  final paths = taskPathsOf(tree);

  test('task paths read the way the user thinks of them', () {
    expect(paths['study'], 'Study');
    expect(paths['math'], 'Study / Math');
  });

  test('CSV starts with a header row', () {
    final report = aggregator.report(
      const [],
      now: now,
      from: _day(21),
      to: _day(22),
    );

    expect(TimeExport.csv(report, taskPaths: paths).split('\n').first,
        TimeExport.csvHeader);
  });

  test('CSV writes one row per day-slice with its duration', () {
    final report = aggregator.report(
      [
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 21, 9),
          to: DateTime(2026, 8, 21, 10, 30),
        ),
      ],
      now: now,
      from: _day(21),
      to: _day(22),
    );

    final rows = TimeExport.csv(report, taskPaths: paths).trim().split('\n');

    expect(rows.length, 2);
    expect(rows[1], contains('2026-08-21'));
    expect(rows[1], contains('Study / Math'));
    expect(rows[1], endsWith(',5400'));
  });

  test('a session crossing midnight exports as one row per day', () {
    final report = aggregator.report(
      [
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 21, 23, 30),
          to: DateTime(2026, 8, 22, 0, 30),
        ),
      ],
      now: now,
      from: _day(21),
      to: _day(23),
    );

    final rows = TimeExport.csv(report, taskPaths: paths).trim().split('\n');

    expect(rows.length, 3, reason: 'header plus one row per local day');
    expect(rows[1], contains('2026-08-21'));
    expect(rows[2], contains('2026-08-22'));
    expect(
      rows.skip(1).map((r) => int.parse(r.split(',').last)).reduce((a, b) => a + b),
      3600,
      reason: 'splitting a session at midnight must not create or lose time',
    );
  });

  test('a task name containing a comma does not shift the columns', () {
    final awkward = taskPathsOf([
      TaskNode(
        task: const Task(id: 'math', name: 'Math, applied'),
        depth: 0,
      ),
    ]);

    final report = aggregator.report(
      [
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 21, 9),
          to: DateTime(2026, 8, 21, 10),
        ),
      ],
      now: now,
      from: _day(21),
      to: _day(22),
    );

    final row = TimeExport.csv(report, taskPaths: awkward).trim().split('\n')[1];

    expect(row, contains('"Math, applied"'));
    expect(row.split(',').length, TimeExport.csvHeader.split(',').length + 1,
        reason: 'the quoted comma adds one split; every other field is intact');
  });

  test('breaks and idle are exported by kind, not merged into work', () {
    final report = aggregator.report(
      [
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 21, 9),
          to: DateTime(2026, 8, 21, 10),
        ),
        _segment(
          taskId: 'math',
          kind: SegmentKind.breakTime,
          from: DateTime(2026, 8, 21, 10),
          to: DateTime(2026, 8, 21, 10, 15),
        ),
      ],
      now: now,
      from: _day(21),
      to: _day(22),
    );

    final csv = TimeExport.csv(report, taskPaths: paths);

    expect(csv, contains(',work,'));
    expect(csv, contains(',breakTime,'),
        reason: '"studied 1h, broke 15min" is the point of segment kinds; an '
            'export that flattened them would lose it');
  });

  test('JSON round-trips and totals agree with the per-day numbers', () {
    final report = aggregator.report(
      [
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 21, 9),
          to: DateTime(2026, 8, 21, 10),
        ),
        _segment(
          taskId: 'math',
          from: DateTime(2026, 8, 22, 9),
          to: DateTime(2026, 8, 22, 9, 30),
        ),
      ],
      now: now,
      from: _day(21),
      to: _day(23),
    );

    final decoded = jsonDecode(
      TimeExport.json(report, taskPaths: paths),
    ) as Map<String, dynamic>;

    expect(decoded['totals']['worked_seconds'], 5400);

    final days = decoded['days'] as List;
    expect(days.length, 2);
    expect(
      days.fold<int>(0, (sum, d) => sum + (d['worked_seconds'] as int)),
      decoded['totals']['worked_seconds'],
    );
  });

  test('JSON includes empty days so a gap is visible', () {
    final report = aggregator.report(
      const [],
      now: now,
      from: _day(21),
      to: _day(24),
    );

    final decoded =
        jsonDecode(TimeExport.json(report, taskPaths: paths)) as Map<String, dynamic>;

    expect((decoded['days'] as List).length, 3,
        reason: 'a day off is information; dropping it would make a week of '
            'three tracked days look continuous');
  });
}
