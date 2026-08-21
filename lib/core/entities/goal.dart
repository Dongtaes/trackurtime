/// A weekly target for a task.
///
/// Progress counts the task's whole subtree, matching how every other total in
/// the app is reported: a goal on Study is met by time logged against Math.
class Goal {
  const Goal({
    required this.id,
    required this.taskId,
    required this.target,
    required this.activeFrom,
    this.period = GoalPeriod.week,
  });

  final String id;
  final String taskId;
  final Duration target;

  /// When this target started applying. Changing a goal writes a new
  /// `activeFrom` rather than rewriting history, so last month's report still
  /// reflects the target that was in force then.
  final DateTime activeFrom;

  final GoalPeriod period;

  Goal copyWith({Duration? target, DateTime? activeFrom}) => Goal(
        id: id,
        taskId: taskId,
        target: target ?? this.target,
        activeFrom: activeFrom ?? this.activeFrom,
        period: period,
      );
}

/// Only `week` is used today. The column exists so day and month need no
/// migration later.
enum GoalPeriod { week }

/// A goal measured against what was actually tracked.
class GoalProgress {
  const GoalProgress({
    required this.goal,
    required this.worked,
  });

  final Goal goal;
  final Duration worked;

  /// 0.0 to 1.0, clamped: a bar cannot overflow its track, though [isMet] and
  /// [overBy] still report the excess honestly.
  double get fraction => goal.target.inSeconds == 0
      ? 0
      : (worked.inSeconds / goal.target.inSeconds).clamp(0.0, 1.0);

  bool get isMet => worked >= goal.target;

  Duration get remaining {
    final left = goal.target - worked;
    return left.isNegative ? Duration.zero : left;
  }

  Duration get overBy {
    final over = worked - goal.target;
    return over.isNegative ? Duration.zero : over;
  }
}
