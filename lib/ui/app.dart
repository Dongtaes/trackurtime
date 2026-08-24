import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'navigation.dart';
import 'screens/reports/reports_screen.dart';
import 'screens/tasks/tasks_screen.dart';
import 'screens/tracker/tracker_screen.dart';
import 'shortcuts.dart';
import 'theme.dart';

class TrackUrTimeApp extends StatelessWidget {
  const TrackUrTimeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TrackUrTime',
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: ThemeMode.dark,
    home: const HomeShell(),
  );
}

/// A rail rather than a bottom bar: this is a desktop window, and the rail
/// keeps the elapsed-time display centred as the window is resized.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  static const _destinations = [
    NavigationRailDestination(
      icon: Icon(Icons.timer_outlined),
      selectedIcon: Icon(Icons.timer),
      label: Text('Tracker'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.account_tree_outlined),
      selectedIcon: Icon(Icons.account_tree),
      label: Text('Tasks'),
    ),
    NavigationRailDestination(
      icon: Icon(Icons.insights_outlined),
      selectedIcon: Icon(Icons.insights),
      label: Text('Reports'),
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = ref.watch(sectionProvider);

    return AppShortcuts(
      child: Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: section.index,
              onDestinationSelected: (i) =>
                  ref.read(sectionProvider.notifier).state =
                      AppSection.values[i],
              labelType: NavigationRailLabelType.all,
              destinations: _destinations,
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: IconButton(
                      key: const Key('shortcuts-help'),
                      tooltip: 'Keyboard shortcuts (?)',
                      icon: const Icon(Icons.keyboard_outlined),
                      onPressed: () => showShortcutsDialog(context),
                    ),
                  ),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: switch (section) {
                AppSection.tracker => const TrackerScreen(),
                AppSection.tasks => const TasksScreen(),
                AppSection.reports => const ReportsScreen(),
              },
            ),
          ],
        ),
      ),
    );
  }
}
