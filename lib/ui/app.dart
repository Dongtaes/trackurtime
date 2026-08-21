import 'package:flutter/material.dart';

import 'screens/reports/reports_screen.dart';
import 'screens/tasks/tasks_screen.dart';
import 'screens/tracker/tracker_screen.dart';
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
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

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
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            destinations: _destinations,
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: switch (_index) {
              0 => const TrackerScreen(),
              1 => const TasksScreen(),
              _ => const ReportsScreen(),
            },
          ),
        ],
      ),
    );
  }
}
