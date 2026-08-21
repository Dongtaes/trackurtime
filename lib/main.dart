// Entry point placeholder. The ui/ layer is not built yet (see CLAUDE.md
// "State of play"); this exists so the Linux scaffold has something real to
// launch. The M0 platform spike lives in lib/spike_m0.dart.
import 'package:flutter/material.dart';

void main() => runApp(const TrackUrTimeApp());

class TrackUrTimeApp extends StatelessWidget {
  const TrackUrTimeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TrackUrTime',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF4CAF50),
            brightness: Brightness.dark,
          ),
        ),
        home: const Scaffold(
          body: Center(child: Text('TrackUrTime — UI not built yet.')),
        ),
      );
}
