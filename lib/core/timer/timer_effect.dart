import '../entities/session.dart';

/// Something the outside world should react to: a notification to raise, a
/// prompt to show. Persistence is *not* an effect — every command returns the
/// full session aggregate for the repository to upsert.
sealed class TimerEffect {
  const TimerEffect();
}

/// A countdown reached its target. The session keeps running; overtime accrues.
class CountdownElapsed extends TimerEffect {
  const CountdownElapsed(this.session);
  final Session session;
}

/// A Pomodoro cycle advanced on its own.
class PomodoroPhaseChanged extends TimerEffect {
  const PomodoroPhaseChanged({
    required this.session,
    required this.enteringBreak,
    required this.completedWorkPhases,
    required this.phaseLength,
  });

  final Session session;

  /// True when a work phase just ended, false when a break just ended.
  final bool enteringBreak;
  final int completedWorkPhases;
  final Duration phaseLength;
}

/// The machine looks unattended. The UI should ask what to do with the time,
/// then call [TimerMachine.resolveIdle].
class IdleDetected extends TimerEffect {
  const IdleDetected({required this.idleSince, required this.idleFor});

  final DateTime idleSince;
  final Duration idleFor;
}

/// Starting a new task ended the one that was running.
class SessionAutoStopped extends TimerEffect {
  const SessionAutoStopped(this.session);
  final Session session;
}
