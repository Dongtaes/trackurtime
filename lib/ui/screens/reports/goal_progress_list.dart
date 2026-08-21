import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/duration_format.dart';
import '../../../core/entities/goal.dart';
import '../../../core/entities/task_node.dart';
import '../../theme.dart';

/// Weekly goals and how the week is going against them.
class GoalProgressList extends ConsumerWidget {
  const GoalProgressList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(weekGoalsProvider).valueOrNull ?? const <GoalProgress>[];
    final roots = ref.watch(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
    final byId = {
      for (final root in roots)
        for (final node in root.subtree) node.id: node,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Goals', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            TextButton.icon(
              key: const Key('set-goal'),
              onPressed: () => _editGoal(context, ref),
              icon: const Icon(Icons.flag_outlined, size: 18),
              label: const Text('Set a goal'),
            ),
          ],
        ),
        if (goals.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No weekly goals yet.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final progress in goals)
          _GoalRow(
            progress: progress,
            node: byId[progress.goal.taskId],
          ),
      ],
    );
  }
}

class _GoalRow extends ConsumerWidget {
  const _GoalRow({required this.progress, required this.node});

  final GoalProgress progress;
  final TaskNode? node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    // A met goal says by how much it was beaten, not just "done": overtime is
    // the interesting part of a week that went well.
    final trailing = progress.isMet
        ? (progress.overBy > Duration.zero
            ? '+${DurationFormat.compact(progress.overBy)}'
            : 'met')
        : '${DurationFormat.compact(progress.remaining)} to go';

    return Padding(
      key: Key('goal-${progress.goal.taskId}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  node?.task.name ?? progress.goal.taskId,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${DurationFormat.compact(progress.worked)} '
                'of ${DurationFormat.compact(progress.goal.target)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(width: 8),
              Text(
                trailing,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: progress.isMet ? scheme.primary : scheme.outline,
                    ),
              ),
              IconButton(
                key: Key('goal-edit-${progress.goal.taskId}'),
                icon: const Icon(Icons.edit_outlined, size: 16),
                onPressed: () =>
                    _editGoal(context, ref, taskId: progress.goal.taskId),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: progress.fraction,
            color: progress.isMet
                ? scheme.primary
                : taskColor(context, node?.task.color),
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ],
      ),
    );
  }
}

Future<void> _editGoal(
  BuildContext context,
  WidgetRef ref, {
  String? taskId,
}) async {
  final roots = ref.read(taskTreeProvider).valueOrNull ?? const <TaskNode>[];
  final flat = [for (final root in roots) ...root.subtree];
  if (flat.isEmpty) return;

  final existing = taskId == null
      ? null
      : await ref.read(goalRepositoryProvider).forTask(taskId);

  if (!context.mounted) return;

  final result = await showDialog<({String taskId, Duration? target})>(
    context: context,
    builder: (context) => _GoalDialog(
      tasks: flat,
      initialTaskId: taskId ?? flat.first.id,
      initialHours: existing == null ? 10 : existing.target.inMinutes / 60,
    ),
  );
  if (result == null) return;

  final repo = ref.read(goalRepositoryProvider);
  if (result.target == null) {
    await repo.clear(result.taskId);
  } else {
    await repo.setWeekly(result.taskId, result.target!);
  }
  ref.invalidate(weekGoalsProvider);
}

class _GoalDialog extends StatefulWidget {
  const _GoalDialog({
    required this.tasks,
    required this.initialTaskId,
    required this.initialHours,
  });

  final List<TaskNode> tasks;
  final String initialTaskId;
  final double initialHours;

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  late String _taskId = widget.initialTaskId;
  late final TextEditingController _hours =
      TextEditingController(text: _trim(widget.initialHours));

  static String _trim(double hours) =>
      hours == hours.roundToDouble() ? hours.round().toString() : '$hours';

  @override
  void dispose() {
    _hours.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Weekly goal'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('goal-task'),
            initialValue: _taskId,
            decoration: const InputDecoration(labelText: 'Task'),
            items: [
              for (final node in widget.tasks)
                DropdownMenuItem(
                  value: node.id,
                  child: Text('${'  ' * node.depth}${node.task.name}'),
                ),
            ],
            onChanged: (value) => setState(() => _taskId = value ?? _taskId),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('goal-hours'),
            controller: _hours,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Hours per week',
              hintText: '10',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('goal-clear'),
          onPressed: () => Navigator.pop(context, (taskId: _taskId, target: null)),
          child: const Text('Remove goal'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('goal-save'),
          onPressed: () {
            final hours = double.tryParse(_hours.text.trim());
            // A goal of zero is a goal nobody can fail, so it is treated as
            // removing the goal rather than as a target.
            if (hours == null || hours <= 0) {
              Navigator.pop(context, (taskId: _taskId, target: null));
              return;
            }
            Navigator.pop(context, (
              taskId: _taskId,
              target: Duration(minutes: (hours * 60).round()),
            ));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
