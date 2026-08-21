import '../../app/timer_controller.dart';

/// What clicking a tray menu item should do.
enum TrayAction { toggle, stop, startTask, showWindow, quit, none }

/// A task offered in the "start tracking" section of the menu.
class TrayTask {
  const TrayTask({required this.id, required this.name});

  final String id;
  final String name;
}

class TrayMenuItem {
  const TrayMenuItem({
    required this.label,
    required this.action,
    this.enabled = true,
    this.taskId,
    this.isSeparator = false,
  });

  const TrayMenuItem.separator()
      : label = '',
        action = TrayAction.none,
        enabled = false,
        taskId = null,
        isSeparator = true;

  final String label;
  final TrayAction action;
  final bool enabled;
  final String? taskId;
  final bool isSeparator;
}

/// The tray's icon, label and menu for a given timer state.
///
/// Pure, and separate from the tray plugin, because the Linux tray is nearly
/// untestable in place: `tray_manager` implements only setIcon, setTitle and
/// setContextMenu there — no tooltip, and no click events at all. That makes
/// this menu the app's entire out-of-window interaction surface, so its
/// contents are worth pinning down in tests even though the panel itself
/// cannot be.
class TrayPresentation {
  const TrayPresentation._({
    required this.iconPath,
    required this.title,
    required this.items,
  });

  final String iconPath;

  /// Rendered by AppIndicator as a label beside the icon. It is what the
  /// design called a tooltip; Linux has no tray tooltip to put it in.
  final String title;

  final List<TrayMenuItem> items;

  static const _idleIcon = 'assets/icons/tray_idle.png';
  static const _runningIcon = 'assets/icons/tray_running.png';
  static const _pausedIcon = 'assets/icons/tray_paused.png';

  factory TrayPresentation.of(
    TimerUiState state, {
    String? taskName,
    List<TrayTask> recentTasks = const [],
  }) {
    final title = _titleFor(state, taskName);
    return TrayPresentation._(
      iconPath: _iconFor(state),
      title: title,
      items: _menuFor(state, title, recentTasks),
    );
  }

  static String _iconFor(TimerUiState state) {
    if (state.isRunning) return _runningIcon;
    if (state.isPaused) return _pausedIcon;
    return _idleIcon;
  }

  static String _titleFor(TimerUiState state, String? taskName) {
    final session = state.session;
    if (session == null) return 'TrackUrTime';

    final name = taskName ?? session.taskId;
    final target = session.target;

    if (target != null) {
      final left = target - state.worked;
      // Overtime is shown, not hidden: a countdown notifies at zero and keeps
      // accruing, so a tray that froze at 00:00 would misreport the session.
      return left.isNegative
          ? '$name — ${_hms(-left)} over'
          : '$name — ${_hms(left)} left';
    }

    final elapsed = '$name — ${_hms(state.worked)}';
    return state.isPaused ? '$elapsed (paused)' : elapsed;
  }

  /// `HH:MM:SS`, with hours allowed to exceed 24 rather than wrapping — a
  /// timer left running over a weekend must not appear to restart.
  static String _hms(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);
    return '${_two(hours)}:${_two(minutes)}:${_two(seconds)}';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static List<TrayMenuItem> _menuFor(
    TimerUiState state,
    String title,
    List<TrayTask> recentTasks,
  ) {
    final sections = <List<TrayMenuItem>>[];

    sections.add([
      TrayMenuItem(label: title, action: TrayAction.none, enabled: false),
    ]);

    if (!state.isIdle) {
      sections.add([
        TrayMenuItem(
          label: state.isPaused ? 'Resume' : 'Pause',
          action: TrayAction.toggle,
        ),
        const TrayMenuItem(label: 'Stop', action: TrayAction.stop),
      ]);
    }

    if (recentTasks.isNotEmpty) {
      sections.add([
        for (final task in recentTasks)
          TrayMenuItem(
            label: task.name,
            action: TrayAction.startTask,
            taskId: task.id,
          ),
      ]);
    }

    sections.add(const [
      TrayMenuItem(label: 'Show window', action: TrayAction.showWindow),
      TrayMenuItem(label: 'Quit', action: TrayAction.quit),
    ]);

    // Separators are computed between non-empty sections rather than written
    // inline, because which sections exist changes with the timer state and
    // stray or doubled separators look broken.
    return [
      for (final (index, section) in sections.indexed) ...[
        if (index > 0) const TrayMenuItem.separator(),
        ...section,
      ],
    ];
  }
}
