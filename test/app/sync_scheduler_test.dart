import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackurtime/app/sync_scheduler.dart';
import 'package:trackurtime/data/sync/remote.dart';

void main() {
  test('start runs a sync immediately, before any interval elapses', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(sync: () async {
        calls++;
      });

      scheduler.start();
      async.flushMicrotasks();

      expect(
        calls,
        1,
        reason: 'the point of syncing on an interval is stale data reaching '
            'other devices without waiting a whole interval for the first '
            'cycle',
      );

      scheduler.stop();
    });
  });

  test('it repeats on the interval', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(
        sync: () async => calls++,
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();
      expect(calls, 1);

      async.elapse(const Duration(minutes: 5));
      expect(calls, 2, reason: 'one tick per elapsed interval');

      async.elapse(const Duration(minutes: 5));
      expect(calls, 3);

      scheduler.stop();
    });
  });

  test('a failing sync does not stop the schedule', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(
        sync: () async {
          calls++;
          if (calls == 2) throw Exception('offline');
        },
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();
      expect(calls, 1);

      // The second call throws. Rows stay dirty and the cursor stays put per
      // CLAUDE.md's sync notes -- the schedule itself must survive this, or
      // one flaky network blip would silence sync until the app restarts.
      async.elapse(const Duration(minutes: 5));
      async.flushMicrotasks();
      expect(calls, 2);

      async.elapse(const Duration(minutes: 5));
      expect(
        calls,
        3,
        reason: 'a thrown non-auth error must not cancel the periodic timer',
      );

      scheduler.stop();
    });
  });

  test('overlapping ticks do not stack: a slow cycle skips the next tick '
      'rather than running a second one alongside it', () {
    fakeAsync((async) {
      var running = 0;
      var maxConcurrent = 0;
      var calls = 0;
      final scheduler = SyncScheduler(
        sync: () async {
          calls++;
          running++;
          maxConcurrent = maxConcurrent < running ? running : maxConcurrent;
          // Slower than the interval, so the next tick fires while this one
          // is still in flight.
          await Future<void>.delayed(const Duration(minutes: 8));
          running--;
        },
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();
      expect(calls, 1);

      // The 5-minute tick fires at t=5m, three minutes before the first
      // cycle (started at t=0, finishing at t=8m) completes.
      async.elapse(const Duration(minutes: 5));
      expect(
        calls,
        1,
        reason: 'a tick that overlaps a running cycle must be skipped, not '
            'queued -- queuing it would stack a second future behind the '
            'first',
      );

      // Let the first cycle finish, then let the next scheduled tick (t=10m)
      // fire.
      async.elapse(const Duration(minutes: 5));
      expect(calls, 2);
      expect(
        maxConcurrent,
        1,
        reason: 'two sync calls must never be in flight at once',
      );

      scheduler.stop();
    });
  });

  test('stop() ends the schedule', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(
        sync: () async => calls++,
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();
      expect(calls, 1);

      scheduler.stop();

      async.elapse(const Duration(minutes: 20));
      expect(
        calls,
        1,
        reason: 'stop must cancel the timer outright, not merely skip its '
            'next tick',
      );
    });
  });

  test('dispose() also ends the schedule', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(
        sync: () async => calls++,
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();

      scheduler.dispose();
      async.elapse(const Duration(minutes: 20));

      expect(calls, 1);
    });
  });

  test('syncNow() runs a cycle outside the schedule', () {
    fakeAsync((async) {
      var calls = 0;
      final scheduler = SyncScheduler(sync: () async => calls++);

      scheduler.syncNow();
      async.flushMicrotasks();

      expect(calls, 1);
    });
  });

  test(
    'SyncAuthException surfaces rather than being swallowed like other '
    'failures',
    () {
      fakeAsync((async) {
        final scheduler = SyncScheduler(
          sync: () async => throw const SyncAuthException('expired'),
        );

        expect(
          scheduler.syncNow(),
          throwsA(isA<SyncAuthException>()),
          reason: 'expired credentials are not transient -- CLAUDE.md says '
              'the caller signs out rather than retrying a doomed request, '
              'which it can only do if the exception reaches it',
        );
        async.flushMicrotasks();
      });
    },
  );

  test('expired credentials stop the schedule and sign the user out', () {
    fakeAsync((async) {
      var calls = 0;
      var signedOut = 0;
      final scheduler = SyncScheduler(
        sync: () async {
          calls++;
          throw const SyncAuthException('expired');
        },
        onAuthFailure: () async => signedOut++,
        interval: const Duration(minutes: 5),
      );

      scheduler.start();
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 20));

      expect(
        calls,
        1,
        reason: 'a doomed request repeated every interval is four more '
            'failures an hour and no closer to a working session',
      );
      expect(
        signedOut,
        1,
        reason: 'signing out is what puts the sign-in button back on screen; '
            'without it the app looks like it is syncing and is not',
      );
    });
  });
}
