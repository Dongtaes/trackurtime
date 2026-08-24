import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/entities/task_node.dart';
import '../../theme.dart';
import 'task_dialogs.dart';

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
                children: _rows(roots).toList(),
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-root-task'),
        onPressed: () => addTask(context, ref, parentId: null),
        icon: const Icon(Icons.add),
        label: const Text('New task'),
      ),
    );
  }
}

/// Rows in tree order, each told who its siblings are.
///
/// Reordering is per sibling group — a task moves among the children of its
/// own parent — so the row cannot work out what "up" means from the flattened
/// list alone. Moving between parents is a different operation with different
/// consequences for roll-ups, and conflating the two is how a drag-and-drop
/// tree quietly reparents things.
Iterable<Widget> _rows(List<TaskNode> siblings) sync* {
  final ids = [for (final node in siblings) node.id];

  for (final node in siblings) {
    yield _TaskRow(node: node, siblingIds: ids);
    yield* _rows(node.children);
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.account_tree_outlined,
          size: 48,
          color: Theme.of(context).colorScheme.outline,
        ),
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
  const _TaskRow({required this.node, required this.siblingIds});

  final TaskNode node;
  final List<String> siblingIds;

  /// Swaps the task with the sibling [delta] places away and writes the whole
  /// group's order back, because sortOrder is only meaningful within a group.
  Future<void> _moveBy(WidgetRef ref, int delta) async {
    final order = [...siblingIds];
    final at = order.indexOf(node.id);
    final to = at + delta;
    if (at < 0 || to < 0 || to >= order.length) return;

    order[at] = order[to];
    order[to] = node.id;

    await ref.read(taskRepositoryProvider).reorder(order);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      key: Key('task-${node.id}'),
      contentPadding: EdgeInsets.only(left: 16.0 + node.depth * 20.0, right: 8),
      leading: Icon(
        Icons.circle,
        size: 12,
        color: taskColor(context, node.task.color),
      ),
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
              'child' => addTask(context, ref, parentId: node.id),
              'rename' => renameTask(context, ref, node),
              'colour' => pickTaskColour(context, ref, node),
              'up' => _moveBy(ref, -1),
              'down' => _moveBy(ref, 1),
              'archive' =>
                ref
                    .read(taskRepositoryProvider)
                    .setArchived(node.id, !node.task.archived),
              'delete' => confirmDeleteTask(context, ref, node),
              _ => null,
            },
            itemBuilder: (_) {
              final at = siblingIds.indexOf(node.id);

              return [
                const PopupMenuItem(value: 'child', child: Text('Add subtask')),
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                const PopupMenuItem(value: 'colour', child: Text('Colour')),
                PopupMenuItem(
                  value: 'up',
                  enabled: at > 0,
                  child: const Text('Move up'),
                ),
                PopupMenuItem(
                  value: 'down',
                  enabled: at >= 0 && at < siblingIds.length - 1,
                  child: const Text('Move down'),
                ),
                PopupMenuItem(
                  value: 'archive',
                  child: Text(node.task.archived ? 'Unarchive' : 'Archive'),
                ),
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ];
            },
          ),
        ],
      ),
    );
  }
}
