import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/session.dart';
import '../../../platform/instance/duration_syntax.dart';

/// Offers to close, trim or drop a session that a crash left open.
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
          key: const Key('recovery-trim'),
          onPressed: () => trimRecoveredSession(context, ref, orphan),
          child: const Text('Trim'),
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

/// Closes an orphaned session at a length the user gives, rather than at now.
///
/// Asked as a length rather than as a clock time because that is what the user
/// actually knows after a crash — "it ran about two hours", not "it ended at
/// 16:41" — and because a length needs no date picker to disambiguate a
/// session that crossed midnight.
Future<void> trimRecoveredSession(
  BuildContext context,
  WidgetRef ref,
  Session orphan,
) async {
  final maximum = DateTime.now().difference(orphan.startedAt);

  final length = await showDialog<Duration>(
    context: context,
    builder: (context) => _TrimDialog(orphan: orphan, maximum: maximum),
  );
  if (length == null) return;

  final controller = await ref.read(timerControllerProvider.future);
  await controller.recoverSession(
    orphan,
    endAt: orphan.startedAt.add(length),
  );
}

class _TrimDialog extends StatefulWidget {
  const _TrimDialog({required this.orphan, required this.maximum});

  final Session orphan;
  final Duration maximum;

  @override
  State<_TrimDialog> createState() => _TrimDialogState();
}

class _TrimDialogState extends State<_TrimDialog> {
  late final _field = TextEditingController(
    text: DurationFormat.compact(widget.maximum),
  );
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('trim-dialog'),
      title: const Text('How long did it actually run?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'It has been open for ${DurationFormat.readable(widget.maximum)}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('trim-field'),
            controller: _field,
            autofocus: true,
            decoration: InputDecoration(hintText: '2h30m', errorText: _error),
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('trim-save'),
          onPressed: _save,
          child: const Text('Trim'),
        ),
      ],
    );
  }

  void _save() {
    final parsed = DurationSyntax.tryParse(_field.text);
    if (parsed == null || parsed <= Duration.zero) {
      setState(() => _error = 'Try 2h30m, 45m or 90s.');
      return;
    }
    // A session cannot have ended after now, and trimming is meant to shorten
    // it: lengthening one invents time that was never tracked.
    if (parsed > widget.maximum) {
      setState(() => _error =
          'Longer than the session has been open. Trimming only shortens.');
      return;
    }

    Navigator.pop(context, parsed);
  }
}
