import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../app/timer_controller.dart';
import 'navigation.dart';
import 'screens/tasks/task_dialogs.dart';

class GoToSectionIntent extends Intent {
  const GoToSectionIntent(this.section);

  final AppSection section;
}

class ToggleTimerIntent extends Intent {
  const ToggleTimerIntent();
}

class StopTimerIntent extends Intent {
  const StopTimerIntent();
}

class NewTaskIntent extends Intent {
  const NewTaskIntent();
}

/// Negative steps back through the weeks, positive forward.
class ShiftWeekIntent extends Intent {
  const ShiftWeekIntent(this.delta);

  final int delta;
}

class ShowShortcutsIntent extends Intent {
  const ShowShortcutsIntent();
}

/// Every binding in one table, so the help dialog and the shortcut map cannot
/// drift apart: the dialog is generated from the same list that binds the keys.
const shortcutHelp = <(String, String)>[
  ('Space', 'Pause or resume'),
  ('Ctrl + S', 'Stop the running session'),
  ('Ctrl + N', 'New task'),
  ('Ctrl + 1 / 2 / 3 / 4', 'Tracker, Tasks, Reports, Settings'),
  ('Ctrl + ← / →', 'Previous or next week (Reports)'),
  ('?', 'This list'),
];

final _bindings = <ShortcutActivator, Intent>{
  const SingleActivator(LogicalKeyboardKey.space): const ToggleTimerIntent(),
  const SingleActivator(LogicalKeyboardKey.keyS, control: true):
      const StopTimerIntent(),
  const SingleActivator(LogicalKeyboardKey.keyN, control: true):
      const NewTaskIntent(),
  const SingleActivator(LogicalKeyboardKey.digit1, control: true):
      const GoToSectionIntent(AppSection.tracker),
  const SingleActivator(LogicalKeyboardKey.digit2, control: true):
      const GoToSectionIntent(AppSection.tasks),
  const SingleActivator(LogicalKeyboardKey.digit3, control: true):
      const GoToSectionIntent(AppSection.reports),
  const SingleActivator(LogicalKeyboardKey.digit4, control: true):
      const GoToSectionIntent(AppSection.settings),
  // Ctrl, not the bare arrows: bare arrows are directional focus traversal,
  // and taking them here would break keyboard navigation everywhere else.
  const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
      const ShiftWeekIntent(-1),
  const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
      const ShiftWeekIntent(1),
  const SingleActivator(LogicalKeyboardKey.slash, shift: true):
      const ShowShortcutsIntent(),
};

/// Binds the window-level keyboard shortcuts around [child].
///
/// It sits inside the app's `Navigator`, not around it, so a dialog's text
/// field keeps the keys it needs: a dialog route is pushed above this widget,
/// and typing "s" into a task name must not stop the timer.
class AppShortcuts extends ConsumerWidget {
  const AppShortcuts({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> run(Future<void> Function(TimerController c) action) async {
      final controller = await ref.read(timerControllerProvider.future);
      await action(controller);
    }

    return Shortcuts(
      shortcuts: _bindings,
      child: Actions(
        actions: <Type, Action<Intent>>{
          GoToSectionIntent: CallbackAction<GoToSectionIntent>(
            onInvoke: (intent) {
              ref.read(sectionProvider.notifier).state = intent.section;
              return null;
            },
          ),
          ToggleTimerIntent: _ToggleTimerAction(ref, run),
          StopTimerIntent: CallbackAction<StopTimerIntent>(
            onInvoke: (_) {
              final state = ref.read(timerStateProvider).valueOrNull;
              if (state == null || state.isIdle) return null;
              run((c) => c.stop());
              return null;
            },
          ),
          NewTaskIntent: CallbackAction<NewTaskIntent>(
            onInvoke: (_) {
              ref.read(sectionProvider.notifier).state = AppSection.tasks;
              addTask(context, ref, parentId: null);
              return null;
            },
          ),
          ShiftWeekIntent: CallbackAction<ShiftWeekIntent>(
            onInvoke: (intent) {
              if (ref.read(sectionProvider) != AppSection.reports) return null;
              final offset = ref.read(weekOffsetProvider);
              // Never past the current week, matching the header's disabled
              // forward button: an empty future week reads as lost data.
              final next = (offset + intent.delta).clamp(-520, 0);
              ref.read(weekOffsetProvider.notifier).state = next;
              return null;
            },
          ),
          ShowShortcutsIntent: CallbackAction<ShowShortcutsIntent>(
            onInvoke: (_) {
              showShortcutsDialog(context);
              return null;
            },
          ),
        },
        child: Focus(autofocus: true, child: child),
      ),
    );
  }
}

/// Space pauses and resumes — except while a button holds focus, where the
/// action disables itself so the key falls through to Flutter's own
/// activate-the-focused-control binding. Tab then Space has to press the
/// button under the cursor ring, or keyboard navigation is a dead end.
class _ToggleTimerAction extends Action<ToggleTimerIntent> {
  _ToggleTimerAction(this.ref, this.run);

  final WidgetRef ref;
  final Future<void> Function(Future<void> Function(TimerController)) run;

  @override
  bool get isActionEnabled {
    // findAncestorStateOfType, not findAncestorWidgetOfExactType: the exact
    // type is OutlinedButton or FilledButton, never ButtonStyleButton itself,
    // so the widget lookup would never match and Space would always be taken.
    final focused = primaryFocus?.context;
    if (focused != null &&
        focused.findAncestorStateOfType<State<ButtonStyleButton>>() != null) {
      return false;
    }

    // Nothing running means nothing to toggle. Starting the last task instead
    // would be a guess, and the guess is wrong on the morning after a week off.
    final state = ref.read(timerStateProvider).valueOrNull;
    return state != null && !state.isIdle;
  }

  @override
  Object? invoke(ToggleTimerIntent intent) {
    run((c) => c.toggle());
    return null;
  }
}

Future<void> showShortcutsDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    key: const Key('shortcuts-dialog'),
    title: const Text('Keyboard shortcuts'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (keys, what) in shortcutHelp)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 150,
                  child: Text(
                    keys,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                Text(what),
              ],
            ),
          ),
      ],
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);
