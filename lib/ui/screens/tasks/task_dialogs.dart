import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/entities/task_node.dart';

/// Task dialogs live apart from the tasks screen because the tracker's empty
/// state has to create the first task too — with nothing in the tree there is
/// nothing to start, and sending the user to another screen to find that out
/// is a dead end rather than an empty state.
Future<String?> addTask(
  BuildContext context,
  WidgetRef ref, {
  required String? parentId,
}) async {
  final name = await askForTaskName(
    context,
    title: parentId == null ? 'New task' : 'New subtask',
  );
  if (name == null || name.isEmpty) return null;

  final task = await ref
      .read(taskRepositoryProvider)
      .create(name: name, parentId: parentId);
  return task.id;
}

Future<void> renameTask(
  BuildContext context,
  WidgetRef ref,
  TaskNode node,
) async {
  final name = await askForTaskName(
    context,
    title: 'Rename',
    initial: node.task.name,
  );
  if (name == null || name.isEmpty) return;

  await ref.read(taskRepositoryProvider).rename(node.id, name);
}

/// Deleting tombstones the whole subtree, so it is worth confirming when the
/// task has children — the row on screen does not show what goes with it.
Future<void> confirmDeleteTask(
  BuildContext context,
  WidgetRef ref,
  TaskNode node,
) async {
  final descendants = node.subtree.length - 1;

  if (descendants > 0) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${node.task.name}"?'),
        content: Text(
          'This also deletes $descendants nested '
          '${descendants == 1 ? 'task' : 'tasks'}. Time already logged is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
  }

  await ref.read(taskRepositoryProvider).delete(node.id);
}

/// A small fixed palette rather than a full colour wheel: these read against
/// both themes and stay distinguishable in the 12px dot the tracker and the
/// charts draw, which an arbitrary colour does not.
const taskPalette = <int>[
  0xFFE53935, // red
  0xFFFB8C00, // orange
  0xFFFDD835, // yellow
  0xFF43A047, // green
  0xFF00ACC1, // teal
  0xFF1E88E5, // blue
  0xFF8E24AA, // purple
  0xFF6D4C41, // brown
];

/// Sets a task's colour, or clears it back to inheriting.
Future<void> pickTaskColour(
  BuildContext context,
  WidgetRef ref,
  TaskNode node,
) async {
  final chosen = await showDialog<int?>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('colour-dialog'),
      title: const Text('Colour'),
      content: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final argb in taskPalette)
            IconButton(
              key: Key('colour-$argb'),
              tooltip: 'Set colour',
              onPressed: () => Navigator.pop(context, argb),
              icon: Icon(
                node.task.color == argb
                    ? Icons.check_circle
                    : Icons.circle,
                color: Color(argb),
                size: 30,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        // Clearing is not the same as cancelling: a task with no colour of its
        // own inherits, which is the default and has to stay reachable.
        TextButton(
          key: const Key('colour-clear'),
          onPressed: () => Navigator.pop(context, -1),
          child: const Text('No colour'),
        ),
      ],
    ),
  );
  if (chosen == null) return;

  await ref
      .read(taskRepositoryProvider)
      .setColor(node.id, chosen == -1 ? null : chosen);
}

Future<String?> askForTaskName(
  BuildContext context, {
  required String title,
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);

  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('task-name-field'),
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Task name'),
        onSubmitted: (value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('task-name-save'),
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
