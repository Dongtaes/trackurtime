import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(tables: [Tasks, Sessions, Segments, Goals, Settings])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// In-memory database for tests. Foreign keys are on, matching production.
  AppDatabase.memory() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _createIndexes();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// Indexes for the two queries that run constantly: "segments in this date
  /// range" (every report) and "children of this task" (every tree render).
  Future<void> _createIndexes() async {
    await customStatement(
      'CREATE INDEX idx_segments_started ON segments (started_at)',
    );
    await customStatement(
      'CREATE INDEX idx_segments_session ON segments (session_id)',
    );
    await customStatement(
      'CREATE INDEX idx_sessions_task ON sessions (task_id)',
    );
    await customStatement(
      'CREATE INDEX idx_sessions_started ON sessions (started_at)',
    );
    await customStatement(
      'CREATE INDEX idx_tasks_parent ON tasks (parent_id)',
    );
  }
}

/// Opens the on-disk database in the platform's application support directory.
QueryExecutor openAppDatabase() {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'trackurtime.sqlite'));

    if (Platform.isAndroid) {
      await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
    }
    sqlite3.tempDirectory = dir.path;

    return NativeDatabase.createInBackground(file);
  });
}
