/// A node in the task tree. Depth is unbounded: Study -> Math -> Chapter 3.
///
/// Time is logged against any node; a parent's total is the sum over its
/// subtree, computed at query time rather than stored.
class Task {
  const Task({
    required this.id,
    required this.name,
    this.parentId,
    this.color,
    this.icon,
    this.archived = false,
    this.sortOrder = 0,
  });

  final String id;
  final String name;

  /// Null for a root activity such as Study or Work.
  final String? parentId;

  /// ARGB value, inherited from the nearest ancestor that sets one when null.
  final int? color;
  final String? icon;
  final bool archived;
  final int sortOrder;

  bool get isRoot => parentId == null;

  Task copyWith({
    String? name,
    String? parentId,
    bool clearParent = false,
    int? color,
    String? icon,
    bool? archived,
    int? sortOrder,
  }) {
    return Task(
      id: id,
      name: name ?? this.name,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      color: color ?? this.color,
      icon: icon ?? this.icon,
      archived: archived ?? this.archived,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  @override
  String toString() => 'Task($id, $name, parent=$parentId)';
}
