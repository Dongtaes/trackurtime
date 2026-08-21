/// Parses the durations people type at a command line: `25m`, `90s`, `1h30m`.
///
/// Its own file with its own tests because it takes user input from outside
/// the app — a desktop keybinding or a shell — where a silent misparse would
/// start a 25-second timer for a 25-minute pomodoro and only show up as
/// wrong data later.
class DurationSyntax {
  const DurationSyntax._();

  static final _pattern = RegExp(r'(\d+)\s*([hms])', caseSensitive: false);

  /// Returns null when [input] is not a duration at all, so the caller can
  /// tell "not a duration" from "zero".
  static Duration? tryParse(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;

    // A bare number is minutes: `countdown 25` is the common case, and
    // seconds would be a surprising default for a study timer.
    final bare = int.tryParse(text);
    if (bare != null) return Duration(minutes: bare);

    final matches = _pattern.allMatches(text);
    if (matches.isEmpty) return null;

    // Reject trailing junk rather than silently ignoring it: `25mx` is a typo,
    // and treating it as 25 minutes hides the mistake.
    final consumed = matches.map((m) => m.group(0)!.length).reduce((a, b) => a + b);
    if (consumed != text.replaceAll(' ', '').length) return null;

    var total = Duration.zero;
    for (final match in matches) {
      final value = int.parse(match.group(1)!);
      total += switch (match.group(2)!.toLowerCase()) {
        'h' => Duration(hours: value),
        'm' => Duration(minutes: value),
        _ => Duration(seconds: value),
      };
    }
    return total;
  }
}
