import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/providers.dart';
import '../../../data/sync/sync_status.dart';
import 'sign_in_dialog.dart';

/// Sync's own corner of the settings screen.
///
/// This must not `ref.watch` [syncAuthProvider] or [syncEngineProvider]
/// during build: both reach `Supabase.instance`, which throws unless
/// Supabase was initialised, and widget tests (and an unconfigured build)
/// never initialise it. Only [syncSignedInProvider] and [syncStatusProvider]
/// are watched here; the auth client and the engine are read lazily, inside
/// button callbacks, where the caller already knows sync is configured.
class SyncSection extends ConsumerWidget {
  const SyncSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(syncSignedInProvider).valueOrNull ?? false;
    // Watched unconditionally, even while signed out, so this and
    // syncSignedInProvider start listening on the same frame: watching it
    // only once _SignedIn first builds would delay its first value by a
    // whole extra pump, behind the one that resolves signedIn.
    final status =
        ref.watch(syncStatusProvider).valueOrNull ??
        const SyncStatus(state: SyncState.idle);

    return signedIn ? _SignedIn(status: status) : const _SignedOut();
  }
}

class _SignedOut extends StatelessWidget {
  const _SignedOut();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Signed out is the default, not a degraded mode: tracking works the
        // same either way, and this line says so before it asks for anything.
        const Text(
          'Time is kept on this device. Use the button below to sync '
          'across devices.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => showSignInDialog(context),
          child: const Text('Sign in'),
        ),
      ],
    );
  }
}

class _SignedIn extends ConsumerWidget {
  const _SignedIn({required this.status});

  final SyncStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_stateLine(status)),
        const SizedBox(height: 4),
        Text(_lastSyncedLine(status)),
        if (status.pendingRows > 0) ...[
          const SizedBox(height: 4),
          Text('${status.pendingRows} rows waiting to sync'),
        ],
        if (status.state == SyncState.error && status.message != null) ...[
          const SizedBox(height: 4),
          Text(status.message!),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            OutlinedButton(
              onPressed: () async {
                final engine = await ref.read(syncEngineProvider.future);
                await engine.sync();
              },
              child: const Text('Sync now'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () async {
                await ref.read(syncAuthProvider).signOut();
              },
              child: const Text('Sign out'),
            ),
          ],
        ),
      ],
    );
  }

  static String _stateLine(SyncStatus status) => switch (status.state) {
    SyncState.idle => 'Idle',
    SyncState.syncing => 'Syncing…',
    // The message is rendered a second time below, verbatim, but this line
    // needs its own word: a status that just says "Idle" while the state is
    // actually SyncState.error hides that anything is wrong at all.
    SyncState.error => 'Error',
  };

  static String _lastSyncedLine(SyncStatus status) {
    final last = status.lastSuccess;
    if (last == null) return 'Never synced';
    return 'Last synced ${DateFormat.yMMMd().add_jm().format(last)}';
  }
}
