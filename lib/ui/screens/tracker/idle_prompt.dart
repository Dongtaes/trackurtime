import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/timer_controller.dart';
import '../../../core/duration_format.dart';
import '../../../core/timer/timer_machine.dart';

/// Asks what an unattended stretch was.
///
/// A banner rather than a modal dialog: the machine was idle, so the user is
/// coming back to this and may want to look at the timer before deciding. A
/// dialog would also block the tracker screen for a question that is never
/// urgent.
class IdlePromptBanner extends ConsumerWidget {
  const IdlePromptBanner({required this.prompt, super.key});

  final IdlePrompt prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    Future<void> resolve(IdleResolution resolution) async {
      final controller = await ref.read(timerControllerProvider.future);
      await controller.resolveIdle(resolution);
    }

    return MaterialBanner(
      key: const Key('idle-prompt'),
      backgroundColor: scheme.secondaryContainer,
      content: Text(
        'You were away for ${DurationFormat.readable(prompt.idleFor)}. '
        'What should that time count as?',
        style: TextStyle(color: scheme.onSecondaryContainer),
      ),
      actions: [
        TextButton(
          key: const Key('idle-keep'),
          onPressed: () => resolve(IdleResolution.keep),
          child: const Text('Keep as work'),
        ),
        TextButton(
          key: const Key('idle-away'),
          // Recorded as an idle segment, which reporting groups with breaks as
          // non-focused time while keeping it distinguishable from a pause the
          // user took deliberately.
          onPressed: () => resolve(IdleResolution.asIdle),
          child: const Text('Log as away'),
        ),
        TextButton(
          key: const Key('idle-discard'),
          onPressed: () => resolve(IdleResolution.discard),
          child: const Text('Discard'),
        ),
      ],
    );
  }
}
