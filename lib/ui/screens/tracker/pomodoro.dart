import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/timer_controller.dart';
import '../../../core/duration_format.dart';
import '../../../core/timer/pomodoro_config.dart';
import '../../../platform/instance/duration_syntax.dart';

/// Where the running Pomodoro cycle is: the phase, its countdown, and how many
/// work phases are done in the run up to the long break.
///
/// The cycle already worked before this existed — it advanced and it notified.
/// What it could not do was tell the user, mid-break, whether the break ends
/// itself, which is the one thing that decides whether they walk away.
class PomodoroPhase extends StatelessWidget {
  const PomodoroPhase({required this.state, super.key});

  final TimerUiState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final remaining = state.phaseRemaining;
    final onBreak = state.isOnPomodoroBreak;

    return Column(
      key: const Key('pomodoro-phase'),
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              onBreak ? Icons.coffee_outlined : Icons.local_fire_department,
              size: 16,
              color: onBreak ? scheme.tertiary : scheme.primary,
            ),
            const SizedBox(width: 6),
            Text(
              onBreak ? 'Break' : 'Focus',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (remaining != null && remaining > Duration.zero) ...[
              const SizedBox(width: 8),
              Text(
                '${DurationFormat.compact(remaining)} left',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        _PhaseDots(completed: state.completedWorkPhases),
      ],
    );
  }
}

/// One dot per work phase in the cycle, filled as the phases complete.
///
/// It counts within the current run to the long break rather than all day: the
/// number that matters is how many phases are left before the long one.
class _PhaseDots extends ConsumerWidget {
  const _PhaseDots({required this.completed});

  final int completed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(timerSettingsProvider).valueOrNull?.pomodoro ??
        const PomodoroConfig();
    final perCycle = config.workPhasesPerLongBreak;
    final done = completed % perCycle;
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < perCycle; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Icon(
              // A completed cycle shows every dot filled rather than none: the
              // long break has been earned, and an empty row at that moment
              // reads as progress lost.
              i < (done == 0 && completed > 0 ? perCycle : done)
                  ? Icons.circle
                  : Icons.circle_outlined,
              size: 10,
              color: scheme.primary,
            ),
          ),
      ],
    );
  }
}

/// Edits the phase lengths and writes them to settings.
///
/// Changing them mid-session is allowed and takes effect on the next phase:
/// the running phase keeps the length it started with, because the machine
/// measures a phase from its own segment.
Future<void> showPomodoroSettings(BuildContext context, WidgetRef ref) async {
  final current = ref.read(timerSettingsProvider).valueOrNull?.pomodoro ??
      const PomodoroConfig();

  final saved = await showDialog<PomodoroConfig>(
    context: context,
    builder: (context) => _PomodoroSettingsDialog(initial: current),
  );
  if (saved == null) return;

  await ref.read(settingsRepositoryProvider).savePomodoroConfig(saved);
  // The controller reads the config when it is built, so the new lengths only
  // reach the machine once it is rebuilt.
  ref.invalidate(timerSettingsProvider);
}

class _PomodoroSettingsDialog extends StatefulWidget {
  const _PomodoroSettingsDialog({required this.initial});

  final PomodoroConfig initial;

  @override
  State<_PomodoroSettingsDialog> createState() =>
      _PomodoroSettingsDialogState();
}

class _PomodoroSettingsDialogState extends State<_PomodoroSettingsDialog> {
  late final _work = TextEditingController(
    text: DurationFormat.compact(widget.initial.workLength),
  );
  late final _shortBreak = TextEditingController(
    text: DurationFormat.compact(widget.initial.breakLength),
  );
  late final _longBreak = TextEditingController(
    text: DurationFormat.compact(widget.initial.longBreakLength),
  );
  late final _perCycle = TextEditingController(
    text: '${widget.initial.workPhasesPerLongBreak}',
  );

  String? _error;

  @override
  void dispose() {
    _work.dispose();
    _shortBreak.dispose();
    _longBreak.dispose();
    _perCycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('pomodoro-settings'),
      title: const Text('Pomodoro'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field('pomodoro-work', 'Focus', _work),
          _field('pomodoro-break', 'Break', _shortBreak),
          _field('pomodoro-long-break', 'Long break', _longBreak),
          _field('pomodoro-per-cycle', 'Focus phases per long break', _perCycle,
              hint: 'e.g. 4'),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('pomodoro-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    String hint = 'e.g. 25m',
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: TextField(
          key: Key(key),
          controller: controller,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  void _save() {
    final work = DurationSyntax.tryParse(_work.text);
    final shortBreak = DurationSyntax.tryParse(_shortBreak.text);
    final longBreak = DurationSyntax.tryParse(_longBreak.text);
    final perCycle = int.tryParse(_perCycle.text.trim());

    // Rejected rather than clamped: a phase length of zero would spin the
    // machine through phases as fast as it ticks, and silently substituting a
    // default would hide the typo that caused it.
    if (work == null ||
        shortBreak == null ||
        longBreak == null ||
        work <= Duration.zero ||
        shortBreak <= Duration.zero ||
        longBreak <= Duration.zero) {
      setState(() => _error = 'Lengths look like 25m, 90s or 1h30m.');
      return;
    }
    if (perCycle == null || perCycle < 1) {
      setState(() => _error = 'Phases per long break has to be 1 or more.');
      return;
    }

    Navigator.pop(
      context,
      PomodoroConfig(
        workLength: work,
        breakLength: shortBreak,
        longBreakLength: longBreak,
        workPhasesPerLongBreak: perCycle,
      ),
    );
  }
}
