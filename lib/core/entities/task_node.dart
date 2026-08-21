import 'task.dart';

/// A task together with its subtree, as the UI renders it.
class TaskNode {
  const TaskNode({
    required this.task,
    required this.depth,
    this.children = const [],
  });

  final Task task;
  final int depth;
  final List<TaskNode> children;

  String get id => task.id;

  bool get isLeaf => children.isEmpty;

  /// This node and every descendant, parents before children.
  Iterable<TaskNode> get subtree sync* {
    yield this;
    for (final child in children) {
      yield* child.subtree;
    }
  }

  /// Builds the forest from a flat list, ordered by sortOrder then name.
  ///
  /// Rows whose parent is missing (archived away, or a sync arriving out of
  /// order) are treated as roots rather than dropped, so no task can become
  /// invisible and untrackable.
  static List<TaskNode> forest(Iterable<Task> tasks) {
    final byParent = <String?, List<Task>>{};
    final ids = tasks.map((t) => t.id).toSet();

    for (final task in tasks) {
      final parent =
          task.parentId != null && ids.contains(task.parentId) ? task.parentId : null;
      byParent.putIfAbsent(parent, () => []).add(task);
    }

    for (final siblings in byParent.values) {
      siblings.sort((a, b) {
        final order = a.sortOrder.compareTo(b.sortOrder);
        return order != 0 ? order : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }

    List<TaskNode> build(String? parentId, int depth) {
      return [
        for (final task in byParent[parentId] ?? const <Task>[])
          TaskNode(
            task: task,
            depth: depth,
            children: build(task.id, depth + 1),
          ),
      ];
    }

    return build(null, 0);
  }
}
