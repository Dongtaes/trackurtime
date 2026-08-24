import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/providers.dart';
import 'package:trackurtime/core/clock.dart';
import 'package:trackurtime/core/entities/segment.dart';
import 'package:trackurtime/core/entities/session.dart';
import 'package:trackurtime/data/db/database.dart';
import 'package:trackurtime/platform/idle/idle_monitor.dart';
import 'package:trackurtime/ui/screens/reports/export_button.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late Directory tmp;

  /// A Wednesday, so the export window has days on both sides of it.
  final now = DateTime(2026, 8, 19, 17);

  String? asked;
  String? answer;
  final written = <String, String>{};

  ProviderContainer buildContainer({required bool pickerWorks}) =>
      ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
          clockProvider.overrideWithValue(FakeClock(now)),
          fallbackExportDirectoryProvider.overrideWithValue(() async => tmp.path),
          exportWriterProvider.overrideWithValue((path, contents) async {
            written[path] = contents;
          }),
          saveLocationPickerProvider.overrideWithValue(({
            required String suggestedName,
          }) async {
            asked = suggestedName;
            if (!pickerWorks) throw MissingPluginException('no portal here');
            return answer;
          }),
        ],
      );

  setUp(() {
    db = AppDatabase.memory();
    tmp = Directory.systemTemp.createTempSync('trackurtime-export');
    asked = null;
    written.clear();
    answer = '${tmp.path}/week.csv';
    container = buildContainer(pickerWorks: true);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  Future<void> logSession() async {
    final task = await container.read(taskRepositoryProvider).create(name: 'Math');
    final from = DateTime(2026, 8, 18, 9);
    final to = DateTime(2026, 8, 18, 11);

    await container.read(sessionRepositoryProvider).save(
          Session(
            id: 'ses',
            taskId: task.id,
            mode: TimerMode.stopwatch,
            startedAt: from.toUtc(),
            endedAt: to.toUtc(),
            segments: [
              Segment(
                id: 'seg',
                sessionId: 'ses',
                kind: SegmentKind.work,
                startedAt: from.toUtc(),
                endedAt: to.toUtc(),
              ),
            ],
          ),
        );
  }

  Future<void> pumpExport(WidgetTester tester) async {
    // The report watches the timer state, so the controller has to exist
    // before the first frame — the same rule main() follows.
    await container.read(timerControllerProvider.future);
    await container.read(weekReportProvider.future);
    // The export names tasks by their path, which comes from the task tree.
    // Without a first value the file would carry raw ids.
    await container.read(taskTreeProvider.future);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: ExportButton())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> exportCsv(WidgetTester tester, {bool Function()? done}) async {
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export-csv')));

    // The export writes a real file, and that write completes on the real
    // event loop while its continuations run in the test's fake one. Pumping
    // in a loop advances both, and polling for the result keeps the test off
    // any assumption about how long the report and the write take here.
    for (var i = 0; i < 200 && !(done?.call() ?? false); i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('the export goes where the save dialog says', (tester) async {
    await logSession();
    await pumpExport(tester);

    await exportCsv(tester, done: () => written.isNotEmpty);

    expect(asked, endsWith('.csv'),
        reason: 'the dialog opens on a name that says what the file is');
    expect(written.keys.single, answer);
    expect(written.values.single, contains('Math'));
  });

  testWidgets('cancelling the save dialog writes nothing', (tester) async {
    await logSession();
    answer = null;
    await pumpExport(tester);

    await exportCsv(tester);

    expect(written, isEmpty,
        reason: 'saving somewhere else instead is how a file ends up where '
            'nobody looks for it');
  });

  testWidgets('a desktop with no save dialog still exports somewhere',
      (tester) async {
    container.dispose();
    container = buildContainer(pickerWorks: false);
    await logSession();
    await pumpExport(tester);

    await exportCsv(
      tester,
      done: () => find.textContaining('Exported to').evaluate().isNotEmpty,
    );

    expect(find.textContaining('Exported to'), findsOneWidget,
        reason: 'an export that silently does nothing is worse than one that '
            'lands in a predictable place and says so');
    expect(written.keys.single, startsWith(tmp.path));
  });
}
