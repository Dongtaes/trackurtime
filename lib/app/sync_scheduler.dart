import 'dart:async';

import '../data/sync/remote.dart';

/// Runs a sync cycle immediately, then again every [interval], for as long
/// as it is running.
///
/// Takes the sync callback itself rather than a `SyncEngine`, so it can be
/// tested with a fake clock and no database.
class SyncScheduler {
  SyncScheduler({
    required Future<void> Function() sync,
    Future<void> Function()? onAuthFailure,
    this.interval = const Duration(minutes: 5),
  }) : _sync = sync,
       _onAuthFailure = onAuthFailure;

  final Future<void> Function() _sync;

  /// Called when a cycle fails on expired credentials. A scheduled tick is
  /// un-awaited, so without this the exception would surface as an uncaught
  /// async error and nothing would act on it -- and the one thing that must
  /// happen, signing out rather than retrying a doomed request every five
  /// minutes, would not.
  final Future<void> Function()? _onAuthFailure;
  final Duration interval;

  Timer? _timer;

  // Guards against a slow cycle still being in flight when the next tick
  // fires. `SyncEngine.sync()` already coalesces concurrent calls onto one
  // future, but that only protects the engine -- without this flag the
  // scheduler would still call `_sync` a second time and hold a second,
  // pointless reference to whatever `SyncEngine.sync()` handed back.
  bool _running = false;

  /// Runs one cycle now, then schedules the rest on [interval]. Calling this
  /// again cancels and restarts the timer, so it stays idempotent.
  void start() {
    _timer?.cancel();
    unawaited(_run(rethrowAuthFailure: false));
    _timer = Timer.periodic(
      interval,
      (_) => unawaited(_run(rethrowAuthFailure: false)),
    );
  }

  /// Cancels the schedule. Does not affect a cycle already in flight.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => stop();

  /// Runs a cycle outside the schedule -- for a manual "sync now", and what
  /// [start] and every tick use internally.
  ///
  /// Skipped, not queued, if a cycle is already running: overlap must be
  /// impossible, and queuing a second future behind the first is still
  /// overlap from the caller's point of view.
  ///
  /// A failure is not an error state for the app -- rows stay dirty, the
  /// cursor stays put, and the next tick retries, per CLAUDE.md's sync notes
  /// -- so it is swallowed here rather than left to cancel the timer.
  /// [SyncAuthException] is the one exception: expired credentials are not
  /// transient, so the schedule stops and [_onAuthFailure] runs. It still
  /// rethrows for a direct caller -- a manual "sync now" should say that the
  /// session expired rather than appear to do nothing.
  Future<void> syncNow() => _run(rethrowAuthFailure: true);

  /// A scheduled tick is un-awaited, so it must not rethrow: an uncaught
  /// async error is not a way of telling anybody anything. [_onAuthFailure]
  /// is what acts on it there; a direct caller gets the exception instead,
  /// so a manual "sync now" can say the session expired.
  Future<void> _run({required bool rethrowAuthFailure}) async {
    if (_running) return;
    _running = true;
    try {
      await _sync();
    } on SyncAuthException {
      // Retrying this every interval would only repeat the failure.
      stop();
      if (_onAuthFailure != null) unawaited(_onAuthFailure());
      if (rethrowAuthFailure) rethrow;
    } catch (_) {
      // Swallowed on purpose -- see the doc comment above.
    } finally {
      _running = false;
    }
  }
}
