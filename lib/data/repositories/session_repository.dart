import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/entities/segment.dart';
import '../../core/entities/session.dart';
import '../../core/reporting/tracked_segment.dart';
import '../db/database.dart';

/// Persists timer sessions and their segments.
///
/// The unit of writing is the whole session aggregate: [save] upserts the
/// session row and reconciles its segments in one transaction. That is what
/// lets the timer machine stay pure — it hands back a complete [Session] and
/// this class makes the database match it, with no diffing in between.
class SessionRepository {
  SessionRepository(this._db, {Clock clock = const SystemClock()})
      : _clock = clock;

  final AppDatabase _db;
  final Clock _clock;

  int get _now => _clock.now().millisecondsSinceEpoch;

  /// Writes [session] and makes its stored segments exactly match.
  ///
  /// Called on every state transition, so a crash loses at most the end
  /// boundary of the one segment that was open.
  Future<void> save(Session session) async {
    await _db.transaction(() async {
      final now = _now;

      await _db.into(_db.sessions).insertOnConflictUpdate(
            SessionRow(
              id: session.id,
              taskId: session.taskId,
              mode: session.mode.name,
              startedAt: session.startedAt.millisecondsSinceEpoch,
              endedAt: session.endedAt?.millisecondsSinceEpoch,
              targetSeconds: session.target?.inSeconds,
              note: session.note,
              createdAt: session.startedAt.millisecondsSinceEpoch,
              updatedAt: now,
              dirty: true,
            ),
          );

      for (final segment in session.segments) {
        await _db.into(_db.segments).insertOnConflictUpdate(
              SegmentRow(
                id: segment.id,
                sessionId: session.id,
                kind: segment.kind.name,
                startedAt: segment.startedAt.millisecondsSinceEpoch,
                endedAt: segment.endedAt?.millisecondsSinceEpoch,
                createdAt: segment.startedAt.millisecondsSinceEpoch,
                updatedAt: now,
                dirty: true,
              ),
            );
      }

      // Segments the machine dropped — an idle stretch the user discarded —
      // are tombstoned rather than removed, so the delete reaches other
      // devices instead of the row coming back on the next pull.
      final keep = session.segments.map((s) => s.id).toList();
      await (_db.update(_db.segments)
            ..where((s) =>
                s.sessionId.equals(session.id) &
                s.deletedAt.isNull() &
                s.id.isNotIn(keep)))
          .write(
        SegmentsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(true),
        ),
      );
    });
  }

  Future<Session?> byId(String id) async {
    final row = await (_db.select(_db.sessions)
          ..where((s) => s.id.equals(id) & s.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _hydrate(row);
  }

  /// Sessions left open by a crash, power loss, or a kill.
  ///
  /// The app resumes at most one timer on launch; anything else here needs the
  /// user to say what to do with it.
  Future<List<Session>> unfinished() async {
    final rows = await (_db.select(_db.sessions)
          ..where((s) => s.endedAt.isNull() & s.deletedAt.isNull())
          ..orderBy([(s) => OrderingTerm.desc(s.startedAt)]))
        .get();
    return Future.wait(rows.map(_hydrate));
  }

  /// Closes an orphaned session at [endAt], trimming any segment that runs
  /// past it. Used by crash recovery when the user picks an end time.
  Future<Session> closeAt(Session session, DateTime endAt) async {
    final clamped = endAt.isBefore(session.startedAt) ? session.startedAt : endAt;

    final segments = [
      for (final segment in session.segments)
        if (segment.startedAt.isBefore(clamped))
          segment.endedAt == null || segment.endedAt!.isAfter(clamped)
              ? segment.closedAt(clamped)
              : segment,
    ];

    final closed = session.copyWith(endedAt: clamped, segments: segments);
    await save(closed);
    return closed;
  }

  /// Discards an orphaned session entirely.
  Future<void> discard(Session session) async {
    final now = _now;
    await _db.transaction(() async {
      await (_db.update(_db.sessions)..where((s) => s.id.equals(session.id)))
          .write(SessionsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ));
      await (_db.update(_db.segments)
            ..where((s) => s.sessionId.equals(session.id)))
          .write(SegmentsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ));
    });
  }

  /// Task ids most recently tracked, newest first — the tray's quick-start list.
  Future<List<String>> recentTaskIds({int limit = 5}) async {
    final rows = await _db
        .customSelect(
          '''
          SELECT task_id, MAX(started_at) AS last_used
            FROM sessions
           WHERE deleted_at IS NULL
        GROUP BY task_id
        ORDER BY last_used DESC
           LIMIT ?1
          ''',
          variables: [Variable<int>(limit)],
          readsFrom: {_db.sessions},
        )
        .get();
    return rows.map((r) => r.read<String>('task_id')).toList();
  }

  /// Every segment overlapping `[from, to)`, with the task it belongs to.
  ///
  /// Overlap rather than containment: an 8-hour session that starts before the
  /// window and ends inside it must still contribute its tail.
  Future<List<TrackedSegment>> segmentsOverlapping(
    DateTime from,
    DateTime to, {
    DateTime? openSegmentEnd,
  }) async {
    final end = (openSegmentEnd ?? _clock.now()).millisecondsSinceEpoch;

    final rows = await _db
        .customSelect(
          '''
          SELECT seg.id, seg.kind, seg.started_at, seg.ended_at,
                 ses.task_id, ses.id AS session_id
            FROM segments seg
            JOIN sessions ses ON ses.id = seg.session_id
           WHERE seg.deleted_at IS NULL
             AND ses.deleted_at IS NULL
             AND seg.started_at < ?2
             AND COALESCE(seg.ended_at, ?3) > ?1
        ORDER BY seg.started_at
          ''',
          variables: [
            Variable<int>(from.millisecondsSinceEpoch),
            Variable<int>(to.millisecondsSinceEpoch),
            Variable<int>(end),
          ],
          readsFrom: {_db.segments, _db.sessions},
        )
        .get();

    return rows
        .map((r) => TrackedSegment(
              taskId: r.read<String>('task_id'),
              sessionId: r.read<String>('session_id'),
              kind: _kindFrom(r.read<String>('kind')),
              startedAt: _utc(r.read<int>('started_at')),
              endedAt: _utcOrNull(r.readNullable<int>('ended_at')),
            ))
        .toList();
  }

  // ---------------------------------------------------------------- internal

  Future<Session> _hydrate(SessionRow row) async {
    final segmentRows = await (_db.select(_db.segments)
          ..where((s) => s.sessionId.equals(row.id) & s.deletedAt.isNull())
          ..orderBy([(s) => OrderingTerm.asc(s.startedAt)]))
        .get();

    return Session(
      id: row.id,
      taskId: row.taskId,
      mode: TimerMode.values.byName(row.mode),
      startedAt: _utc(row.startedAt),
      endedAt: _utcOrNull(row.endedAt),
      target: row.targetSeconds == null
          ? null
          : Duration(seconds: row.targetSeconds!),
      note: row.note,
      segments: segmentRows
          .map((s) => Segment(
                id: s.id,
                sessionId: s.sessionId,
                kind: _kindFrom(s.kind),
                startedAt: _utc(s.startedAt),
                endedAt: _utcOrNull(s.endedAt),
              ))
          .toList(),
    );
  }

  static SegmentKind _kindFrom(String name) =>
      SegmentKind.values.byName(name);

  static DateTime _utc(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  static DateTime? _utcOrNull(int? millis) =>
      millis == null ? null : _utc(millis);
}
