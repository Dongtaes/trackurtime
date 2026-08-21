import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/session.dart';

/// Offers to close or drop a session that a crash left open.
///
/// The design's third option — trim it to a chosen end time — needs a time
/// picker; keeping it at the session's last known boundary is the safe default
/// and is what "Keep" does here.
class RecoveryBanner extends ConsumerWidget {
  const RecoveryBanner({required this.sessions, super.key});

  final List<Session> sessions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orphan = sessions.first;
    final scheme = Theme.of(context).colorScheme;
    final since = DateTime.now().difference(orphan.startedAt);

    return MaterialBanner(
      key: const Key('recovery-banner'),
      backgroundColor: scheme.tertiaryContainer,
      content: Text(
        'A session left open ${DurationFormat.readable(since)} ago was found. '
        'It was probably a crash or a power loss.',
        style: TextStyle(color: scheme.onTertiaryContainer),
      ),
      actions: [
        TextButton(
          key: const Key('recovery-keep'),
          onPressed: () async {
            final controller = await ref.read(timerControllerProvider.future);
            await controller.recoverSession(orphan);
          },
          child: const Text('Keep it'),
        ),
        TextButton(
          key: const Key('recovery-discard'),
          onPressed: () async {
            final controller = await ref.read(timerControllerProvider.future);
            await controller.discardSession(orphan);
          },
          child: const Text('Discard'),
        ),
      ],
    );
  }
}
