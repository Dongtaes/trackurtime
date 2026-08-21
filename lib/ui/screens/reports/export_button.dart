import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../app/providers.dart';
import '../../../core/entities/task_node.dart';
import '../../../data/export/time_export.dart';

/// Writes the visible week to a file and says where it went.
///
/// No file picker: `file_selector` would pull in another platform plugin for
/// a dialog, and writing to the documents directory with the path shown is
/// enough for an export the user runs occasionally.
class ExportButton extends ConsumerWidget {
  const ExportButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuAnchor(
      key: const Key('export-menu'),
      builder: (context, controller, child) => OutlinedButton.icon(
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.download),
        label: const Text('Export'),
      ),
      menuChildren: [
        MenuItemButton(
          key: const Key('export-csv'),
          onPressed: () => _export(context, ref, asJson: false),
          child: const Text('CSV'),
        ),
        MenuItemButton(
          key: const Key('export-json'),
          onPressed: () => _export(context, ref, asJson: true),
          child: const Text('JSON'),
        ),
      ],
    );
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref, {
    required bool asJson,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);

    try {
      final report = await ref.read(weekReportProvider.future);
      final roots = ref.read(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
      final paths = taskPathsOf(roots);

      final contents = asJson
          ? TimeExport.json(
              report,
              taskPaths: paths,
              byTask: await ref.read(weekTotalsByTaskProvider.future),
            )
          : TimeExport.csv(report, taskPaths: paths);

      final dir = await getApplicationDocumentsDirectory();
      final name = 'trackurtime-${_stamp(report.from)}.${asJson ? 'json' : 'csv'}';
      final file = File('${dir.path}/$name');
      await file.writeAsString(contents);

      messenger?.showSnackBar(
        SnackBar(content: Text('Exported to ${file.path}')),
      );
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  static String _stamp(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
