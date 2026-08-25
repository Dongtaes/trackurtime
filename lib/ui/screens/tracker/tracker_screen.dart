import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/timer_controller.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/task.dart';
import '../../../core/entities/task_node.dart';
import '../../../core/entities/session.dart';
import '../../../platform/instance/duration_syntax.dart';
import '../../theme.dart';
import '../tasks/task_dialogs.dart';
import 'idle_prompt.dart';
import 'pomodoro.dart';
import 'recovery_banner.dart';

/// How the next task will be started. Kept out of the timer state because it
/// is a property of the picker, not of the session: it survives a session
/// ending, so starting three pomodoros in a row does not mean choosing the
/// mode three times.
final startModeProvider = StateProvider<TimerMode>((ref) => TimerMode.stopwatch);

/// The main screen: what is running, for how long, and the controls.
class TrackerScreen extends ConsumerWidget {
  const TrackerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timer = ref.watch(timerStateProvider);

    return timer.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Could not start the timer: $e')),
      data: (state) => _Tracker(state: state),
    );
  }
}

class _Tracker extends ConsumerWidget {
  const _Tracker({required this.state});

  final TimerUiState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
    final flat = [for (final root in tasks) ...root.subtree];
    final current = state.taskId == null
        ? null
        : flat.where((n) => n.id == state.taskId).firstOrNull?.task;

    // With no tasks at all there is nothing to start, and a zeroed clock over
    // an empty picker looks like a broken app rather than a new one.
    if (flat.isEmpty && state.isIdle) {
      return const _NoTasksYet();
    }

    return Column(
      children: [
        if (state.recovery.isNotEmpty) RecoveryBanner(sessions: state.recovery),
        if (state.idlePrompt != null)
          IdlePromptBanner(prompt: state.idlePrompt!),
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TaskLabel(task: current, isIdle: state.isIdle),
                const SizedBox(height: 8),
                _Elapsed(state: state),
                const SizedBox(height: 4),
                _Secondary(state: state),
                if (state.isPomodoro) ...[
                  const SizedBox(height: 16),
                  PomodoroPhase(state: state),
                ],
                const SizedBox(height: 32),
                _Controls(state: state),
                const SizedBox(height: 40),
                if (flat.isNotEmpty) ...[
                  const _ModePicker(),
                  const SizedBox(height: 12),
                  _StartPicker(tasks: flat, disabledId: state.taskId),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TaskLabel extends StatelessWidget {
  const _TaskLabel({required this.task, required this.isIdle});

  final Task? task;
  final bool isIdle;

  @override
  Widget build(BuildContext context) {
    if (isIdle) {
      return Text(
        'Nothing running',
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 12, color: taskColor(context, task?.color)),
        const SizedBox(width: 8),
        Text(
          task?.name ?? 'Unknown task',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ],
    );
  }
}

class _Elapsed extends StatelessWidget {
  const _Elapsed({required this.state});

  final TimerUiState state;

  @override
  Widget build(BuildContext context) {
    final target = state.session?.target;

    // A countdown counts down, then counts the overrun up. It never freezes at
    // zero, because the session keeps running and that time is real.
    final shown = target == null ? state.worked : (target - state.worked).abs();

    return Text(
      DurationFormat.hms(shown),
      key: const Key('elapsed'),
      style: Theme.of(context).textTheme.displayLarge?.copyWith(
        fontSize: 72,
        color: state.isPaused
            ? Theme.of(context).colorScheme.onSurfaceVariant
            : null,
      ),
    );
  }
}

/// The line under the clock: what the number means, and what else is true.
class _Secondary extends StatelessWidget {
  const _Secondary({required this.state});

  final TimerUiState state;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

    final parts = <String>[];
    final target = state.session?.target;
    if (target != null) {
      parts.add(
        target - state.worked < Duration.zero
            ? 'over your ${DurationFormat.compact(target)} target'
            : 'left of ${DurationFormat.compact(target)}',
      );
    }
    if (state.isPaused) parts.add('paused');
    if (state.breaks > Duration.zero) {
      parts.add('${DurationFormat.compact(state.breaks)} on breaks');
    }

    return Text(parts.join(' · '), style: style);
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.state});

  final TimerUiState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> run(Future<void> Function(TimerController c) action) async {
      final controller = await ref.read(timerControllerProvider.future);
      await action(controller);
    }

    if (state.isIdle) {
      return const SizedBox.shrink();
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.icon(
          key: const Key('toggle'),
          onPressed: () => run((c) => c.toggle()),
          icon: Icon(state.isPaused ? Icons.play_arrow : Icons.pause),
          label: Text(state.isPaused ? 'Resume' : 'Pause'),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          key: const Key('stop'),
          onPressed: () => run((c) => c.stop()),
          icon: const Icon(Icons.stop),
          label: const Text('Stop'),
        ),
      ],
    );
  }
}

/// Starting a task. Every task is offered, indented by depth, because time is
/// logged against any node in the tree.
class _StartPicker extends ConsumerWidget {
  const _StartPicker({required this.tasks, required this.disabledId});

  final List<TaskNode> tasks;
  final String? disabledId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 240),
      child: Card(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final node in tasks)
              ListTile(
                key: Key('start-${node.id}'),
                dense: true,
                contentPadding: EdgeInsets.only(
                  left: 16.0 + node.depth * 16.0,
                  right: 16,
                ),
                leading: Icon(
                  Icons.circle,
                  size: 10,
                  color: taskColor(context, node.task.color),
                ),
                title: Text(node.task.name),
                enabled: node.id != disabledId,
                onTap: () => startTask(context, ref, node.id),
              ),
          ],
        ),
      ),
    );
  }
}

/// The first-run state. It offers the one action that leads anywhere, rather
/// than pointing at the Tasks section and leaving the user to find it.
/// Stopwatch, countdown or Pomodoro, chosen before picking the task.
class _ModePicker extends ConsumerWidget {
  const _ModePicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(startModeProvider);

    // Labels cost about 130 pixels more than a phone has. The icons carry the
    // same three choices, and a tooltip is not a loss on a touch screen, where
    // the labels were never readable at that size anyway.
    final labelled = MediaQuery.sizeOf(context).width >= 560;

    ButtonSegment<TimerMode> segment(
      TimerMode value,
      IconData icon,
      String label,
    ) =>
        ButtonSegment(
          value: value,
          icon: Icon(icon),
          label: labelled ? Text(label) : null,
          tooltip: labelled ? null : label,
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SegmentedButton<TimerMode>(
          key: const Key('start-mode'),
          segments: [
            segment(TimerMode.stopwatch, Icons.timer_outlined, 'Stopwatch'),
            segment(TimerMode.countdown, Icons.hourglass_bottom, 'Countdown'),
            segment(
              TimerMode.pomodoro,
              Icons.local_fire_department_outlined,
              'Pomodoro',
            ),
          ],
          selected: {mode},
          showSelectedIcon: false,
          onSelectionChanged: (selection) =>
              ref.read(startModeProvider.notifier).state = selection.first,
        ),
        if (mode == TimerMode.pomodoro)
          IconButton(
            key: const Key('pomodoro-settings-button'),
            tooltip: 'Pomodoro lengths',
            icon: const Icon(Icons.tune),
            onPressed: () => showPomodoroSettings(context, ref),
          ),
      ],
    );
  }
}

/// Starts [taskId] in the chosen mode, asking for a target first when the mode
/// needs one. Starting while another task runs auto-stops it, which is what
/// keeps two sessions from ever overlapping.
Future<void> startTask(
  BuildContext context,
  WidgetRef ref,
  String taskId, {
  TimerMode? mode,
}) async {
  final TimerMode chosen = mode ?? ref.read(startModeProvider);

  Duration? target;
  if (chosen == TimerMode.countdown) {
    target = await askForDuration(context);
    // A cancelled duration cancels the start. Falling back to a stopwatch
    // would quietly track something the user did not ask for.
    if (target == null) return;
  }

  final controller = await ref.read(timerControllerProvider.future);
  await controller.start(taskId, mode: chosen, target: target);
}

/// Asks for a countdown target, in the same syntax the CLI accepts.
Future<Duration?> askForDuration(BuildContext context) {
  final controller = TextEditingController(text: '25m');
  final error = ValueNotifier<String?>(null);

  void submit(BuildContext context) {
    final parsed = DurationSyntax.tryParse(controller.text);
    if (parsed == null || parsed <= Duration.zero) {
      error.value = 'Try 25m, 90s or 1h30m.';
      return;
    }
    Navigator.pop(context, parsed);
  }

  return showDialog<Duration>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('countdown-dialog'),
      title: const Text('Countdown for how long?'),
      content: ValueListenableBuilder<String?>(
        valueListenable: error,
        builder: (context, message, _) => TextField(
          key: const Key('countdown-field'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '25m',
            errorText: message,
          ),
          onSubmitted: (_) => submit(context),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('countdown-start'),
          onPressed: () => submit(context),
          child: const Text('Start'),
        ),
      ],
    ),
  );
}

class _NoTasksYet extends ConsumerWidget {
  const _NoTasksYet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    return Center(
      key: const Key('tracker-empty'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 56, color: scheme.outline),
          const SizedBox(height: 16),
          Text(
            'Nothing to track yet',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              'Create a task and the clock starts against it. Nest tasks as '
              'deeply as you like — time rolls up to the parents.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            key: const Key('tracker-empty-new-task'),
            onPressed: () async {
              final id = await addTask(context, ref, parentId: null);
              if (id == null) return;
              if (!context.mounted) return;

              await startTask(context, ref, id, mode: TimerMode.stopwatch);
            },
            icon: const Icon(Icons.add),
            label: const Text('New task'),
          ),
        ],
      ),
    );
  }
}
