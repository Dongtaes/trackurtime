import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/timer_controller.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/task.dart';
import '../../../core/entities/task_node.dart';
import '../../../core/entities/session.dart';
import '../../theme.dart';
import 'idle_prompt.dart';
import 'recovery_banner.dart';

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

    return Column(
      children: [
        if (state.recovery.isNotEmpty) RecoveryBanner(sessions: state.recovery),
        if (state.idlePrompt != null) IdlePromptBanner(prompt: state.idlePrompt!),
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
                const SizedBox(height: 32),
                _Controls(state: state),
                const SizedBox(height: 40),
                if (flat.isNotEmpty)
                  _StartPicker(tasks: flat, disabledId: state.taskId),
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
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 12, color: taskColor(context, task?.color)),
        const SizedBox(width: 8),
        Text(task?.name ?? 'Unknown task',
            style: Theme.of(context).textTheme.titleLarge),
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
    final shown = target == null
        ? state.worked
        : (target - state.worked).abs();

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
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );

    final parts = <String>[];
    final target = state.session?.target;
    if (target != null) {
      parts.add(target - state.worked < Duration.zero
          ? 'over your ${DurationFormat.compact(target)} target'
          : 'left of ${DurationFormat.compact(target)}');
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
                leading: Icon(Icons.circle,
                    size: 10, color: taskColor(context, node.task.color)),
                title: Text(node.task.name),
                enabled: node.id != disabledId,
                onTap: () async {
                  final controller =
                      await ref.read(timerControllerProvider.future);
                  // Starting while another task runs auto-stops it, which is
                  // what keeps two sessions from ever overlapping.
                  await controller.start(node.id, mode: TimerMode.stopwatch);
                },
              ),
          ],
        ),
      ),
    );
  }
}
