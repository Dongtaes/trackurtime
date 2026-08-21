import 'package:flutter/material.dart';

/// Material 3, dark-first — this is a tool that sits open all day, often
/// alongside an editor.
class AppTheme {
  const AppTheme._();

  static const seed = Color(0xFF4CAF50);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData light() => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      // The elapsed-time display is read at a glance from across a desk, so it
      // gets tabular figures: proportional digits make the number jitter as it
      // counts, which is distracting in a widget that updates every second.
      textTheme: const TextTheme(
        displayLarge: TextStyle(
          fontFeatures: [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w300,
        ),
      ),
    );
  }
}

/// Colour for a task, falling back to the theme when the task sets none.
Color taskColor(BuildContext context, int? argb) =>
    argb == null ? Theme.of(context).colorScheme.primary : Color(argb);
