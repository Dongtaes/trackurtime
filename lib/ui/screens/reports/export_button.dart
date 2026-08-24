import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../app/providers.dart';
import '../../../core/entities/task_node.dart';
import '../../../data/export/time_export.dart';

/// Asks where to save, with the documents directory as the fallback.
///
/// Returns null when the user cancels, and null-with-[cancelled]-false is not
/// a case: a picker that fails to open falls back rather than cancelling, so a
/// missing GTK portal cannot make the export button do nothing at all.
typedef SaveLocationPicker =
    Future<String?> Function({required String suggestedName});

/// Injectable so widget tests can answer the dialog without a platform
/// channel: `getSaveLocation` throws `MissingPluginException` under
/// `flutter test`, where no plugin is registered.
final saveLocationPickerProvider = Provider<SaveLocationPicker>(
  (ref) => ({required String suggestedName}) async {
    final location = await getSaveLocation(suggestedName: suggestedName);
    return location?.path;
  },
);

/// Writes [contents] to [path].
typedef ExportWriter = Future<void> Function(String path, String contents);

/// Injectable for the same reason as the picker, and for one more: a real
/// file write completes on the event loop a widget test does not run, so a
/// test asserting on the exported bytes would be asserting on a race.
final exportWriterProvider = Provider<ExportWriter>(
  (ref) => (path, contents) => File(path).writeAsString(contents),
);

/// Where the export lands when no save dialog is available.
final fallbackExportDirectoryProvider = Provider<Future<String> Function()>(
  (ref) => () async => (await getApplicationDocumentsDirectory()).path,
);

/// Writes the visible week to a file the user chooses and says where it went.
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

      final name =
          'trackurtime-${_stamp(report.from)}.${asJson ? 'json' : 'csv'}';

      final path = await _destination(ref, name);
      // A cancelled dialog writes nothing. Quietly saving somewhere else
      // instead is how a file ends up where nobody looks for it.
      if (path == null) return;

      await ref.read(exportWriterProvider)(path, contents);

      messenger?.showSnackBar(SnackBar(content: Text('Exported to $path')));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  /// The chosen path, or the documents directory when no picker is available.
  ///
  /// The fallback exists because the save dialog is an XDG portal call: on a
  /// desktop without the portal it fails rather than returning a path, and an
  /// export that silently does nothing is worse than one that lands in a
  /// predictable place and says so.
  Future<String?> _destination(WidgetRef ref, String name) async {
    try {
      return await ref.read(saveLocationPickerProvider)(suggestedName: name);
    } catch (_) {
      final dir = await ref.read(fallbackExportDirectoryProvider)();
      return '$dir/$name';
    }
  }

  static String _stamp(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
