import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/entities/task_node.dart';
import '../../theme.dart';

/// The task tree: add, nest, rename, archive, delete.
class TasksScreen extends ConsumerWidget {
  const TasksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tree = ref.watch(taskTreeProvider);

    return Scaffold(
      body: tree.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not load tasks: $e')),
        data: (roots) => roots.isEmpty
            ? const _EmptyState()
            : ListView(
                padding: const EdgeInsets.only(bottom: 80),
                children: [
                  for (final node in roots)
                    for (final n in node.subtree) _TaskRow(node: n),
                ],
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-root-task'),
        onPressed: () => _addTask(context, ref, parentId: null),
        icon: const Icon(Icons.add),
        label: const Text('New task'),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.account_tree_outlined,
                size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            const Text('No tasks yet.'),
            const SizedBox(height: 4),
            Text(
              'Nest them as deeply as you like: Study → Math → Chapter 3.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
}

class _TaskRow extends ConsumerWidget {
  const _TaskRow({required this.node});

  final TaskNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      key: Key('task-${node.id}'),
      contentPadding: EdgeInsets.only(left: 16.0 + node.depth * 20.0, right: 8),
      leading: Icon(Icons.circle,
          size: 12, color: taskColor(context, node.task.color)),
      title: Text(
        node.task.name,
        style: node.task.archived
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: Theme.of(context).colorScheme.outline,
              )
            : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('track-${node.id}'),
            tooltip: 'Start tracking',
            icon: const Icon(Icons.play_arrow),
            onPressed: () async {
              final controller = await ref.read(timerControllerProvider.future);
              await controller.start(node.id);
            },
          ),
          PopupMenuButton<String>(
            key: Key('menu-${node.id}'),
            onSelected: (choice) => switch (choice) {
              'child' => _addTask(context, ref, parentId: node.id),
              'rename' => _rename(context, ref, node),
              'archive' => ref
                  .read(taskRepositoryProvider)
                  .setArchived(node.id, !node.task.archived),
              'delete' => _confirmDelete(context, ref, node),
              _ => null,
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'child', child: Text('Add subtask')),
              const PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(
                value: 'archive',
                child: Text(node.task.archived ? 'Unarchive' : 'Archive'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _addTask(
  BuildContext context,
  WidgetRef ref, {
  required String? parentId,
}) async {
  final name = await _askForName(
    context,
    title: parentId == null ? 'New task' : 'New subtask',
  );
  if (name == null || name.isEmpty) return;

  await ref.read(taskRepositoryProvider).create(name: name, parentId: parentId);
}

Future<void> _rename(BuildContext context, WidgetRef ref, TaskNode node) async {
  final name = await _askForName(context, title: 'Rename', initial: node.task.name);
  if (name == null || name.isEmpty) return;

  await ref.read(taskRepositoryProvider).rename(node.id, name);
}

/// Deleting tombstones the whole subtree, so it is worth confirming when the
/// task has children — the row on screen does not show what goes with it.
Future<void> _confirmDelete(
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

Future<String?> _askForName(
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
