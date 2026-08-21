/// Lengths for the Pomodoro phase cycle. Persisted in settings.
class PomodoroConfig {
  const PomodoroConfig({
    this.workLength = const Duration(minutes: 25),
    this.breakLength = const Duration(minutes: 5),
    this.longBreakLength = const Duration(minutes: 15),
    this.workPhasesPerLongBreak = 4,
  }) : assert(workPhasesPerLongBreak > 0);

  final Duration workLength;
  final Duration breakLength;
  final Duration longBreakLength;

  /// How many work phases complete before the long break is offered.
  final int workPhasesPerLongBreak;

  Duration breakAfter(int completedWorkPhases) =>
      completedWorkPhases % workPhasesPerLongBreak == 0
          ? longBreakLength
          : breakLength;
}
