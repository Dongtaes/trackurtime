import 'dart:async';


import '../core/clock.dart';
import '../core/entities/session.dart';
import '../core/timer/pomodoro_config.dart';
import '../core/timer/timer_effect.dart';
import '../core/timer/timer_machine.dart';
import '../data/repositories/ids.dart';
import '../data/repositories/session_repository.dart';
import '../platform/idle/idle_monitor.dart';

/// An idle stretch waiting for the user to say what it was.
class IdlePrompt {
  const IdlePrompt({required this.idleFor, required this.since});

  final Duration idleFor;
  final DateTime since;
}

/// Everything the tracker screen and the tray need to render.
class TimerUiState {
  const TimerUiState({
    this.session,
    this.worked = Duration.zero,
    this.breaks = Duration.zero,
    this.idlePrompt,
    this.recovery = const [],
    this.completedWorkPhases = 0,
    this.phaseRemaining,
    this.manualPause = false,
  });

  final Session? session;

  /// Recomputed from timestamps every tick — never accumulated.
  final Duration worked;
  final Duration breaks;

  final IdlePrompt? idlePrompt;

  /// Sessions a crash left open, awaiting the user's decision.
  final List<Session> recovery;

  /// Pomodoro work phases finished in this session.
  final int completedWorkPhases;

  /// Time left in the open Pomodoro phase, or null outside Pomodoro.
  final Duration? phaseRemaining;

  /// True while a break was asked for rather than opened by the cycle.
  final bool manualPause;

  bool get isPomodoro => session?.mode == TimerMode.pomodoro;

  /// True while the Pomodoro cycle is resting the user, as opposed to a pause
  /// they asked for. The cycle comes back on its own; the pause does not.
  bool get isOnPomodoroBreak => isPomodoro && isPaused && !manualPause;

  bool get isIdle => session == null;
  bool get isRunning => session?.isRunning ?? false;
  bool get isPaused => session?.isPaused ?? false;
  String? get taskId => session?.taskId;

  Duration get remaining =>
      session?.target == null ? Duration.zero : _remaining;

  Duration get _remaining {
    final left = session!.target! - worked;
    return left.isNegative ? Duration.zero : left;
  }

  TimerUiState copyWith({
    Session? session,
    bool clearSession = false,
    Duration? worked,
    Duration? breaks,
    IdlePrompt? idlePrompt,
    bool clearIdlePrompt = false,
    List<Session>? recovery,
    int? completedWorkPhases,
    Duration? phaseRemaining,
    bool clearPhaseRemaining = false,
    bool? manualPause,
  }) {
    return TimerUiState(
      session: clearSession ? null : (session ?? this.session),
      worked: worked ?? this.worked,
      breaks: breaks ?? this.breaks,
      idlePrompt: clearIdlePrompt ? null : (idlePrompt ?? this.idlePrompt),
      recovery: recovery ?? this.recovery,
      completedWorkPhases: completedWorkPhases ?? this.completedWorkPhases,
      phaseRemaining:
          clearPhaseRemaining ? null : (phaseRemaining ?? this.phaseRemaining),
      manualPause: manualPause ?? this.manualPause,
    );
  }
}

/// Drives the timer: owns the machine, persists every transition, and turns
/// machine effects into notifications.
///
/// The ticker here exists only to refresh the display and to notice crossed
/// boundaries. It never advances time, so a dropped tick — a busy frame, a
/// suspended laptop — costs a late notification and nothing else.
class TimerController {
  TimerController({
    required SessionRepository sessions,
    required IdleMonitor idleMonitor,
    Clock clock = const SystemClock(),
    PomodoroConfig pomodoro = const PomodoroConfig(),
    Duration idleThreshold = const Duration(minutes: 5),
    bool idleDetectionEnabled = true,
    IdGenerator? newId,
  })  : _sessions = sessions,
        _idleMonitor = idleMonitor,
        _clock = clock,
        _idleDetectionEnabled = idleDetectionEnabled,
        _machine = TimerMachine(
          clock: clock,
          newId: newId ?? uuidV7,
          pomodoro: pomodoro,
          idleThreshold: idleThreshold,
        );

  final SessionRepository _sessions;
  final IdleMonitor _idleMonitor;
  final Clock _clock;
  final TimerMachine _machine;
  final bool _idleDetectionEnabled;

  final _stateController = StreamController<TimerUiState>.broadcast();
  final _effectController = StreamController<TimerEffect>.broadcast();

  Timer? _ticker;
  Timer? _idlePoll;
  TimerUiState _state = const TimerUiState();

  /// Refreshed once a second for the display; correctness does not depend on it.
  static const _tickInterval = Duration(seconds: 1);
  static const _idlePollInterval = Duration(seconds: 30);

  TimerUiState get state => _state;

  Stream<TimerUiState> get states => _stateController.stream;

  /// Notifications and prompts the UI should surface.
  Stream<TimerEffect> get effects => _effectController.stream;

  /// Loads anything a crash left behind, then starts the tickers.
  Future<void> initialise() async {
    await loadRecovery();
    startTickers();
  }

  /// Finds sessions a crash left open. Separate from [startTickers] so tests
  /// can drive the controller without real timers running underneath them.
  Future<void> loadRecovery() async {
    _emit(_state.copyWith(recovery: await _sessions.unfinished()));
  }

  Future<void> start(
    String taskId, {
    TimerMode mode = TimerMode.stopwatch,
    Duration? target,
  }) =>
      _apply(_machine.start(taskId: taskId, mode: mode, target: target));

  Future<void> pause() => _apply(_machine.pause());

  Future<void> resume() => _apply(_machine.resume());

  Future<void> stop() => _apply(_machine.stop());

  /// What the tray menu and the global hotkey call.
  Future<void> toggle({String? taskId}) async {
    if (_machine.isIdle) {
      final fallback = taskId ?? (await _sessions.recentTaskIds(limit: 1)).firstOrNull;
      if (fallback == null) return;
      return start(fallback);
    }
    return _apply(_machine.toggle());
  }

  Future<void> resolveIdle(IdleResolution resolution) async {
    final prompt = _state.idlePrompt;
    if (prompt == null) return;

    _state = _state.copyWith(clearIdlePrompt: true);
    await _apply(_machine.resolveIdle(resolution, idleFor: prompt.idleFor));
  }

  /// Closes a crash-orphaned session at the chosen time.
  Future<void> recoverSession(Session orphan, {DateTime? endAt}) async {
    await _sessions.closeAt(orphan, endAt ?? _clock.now());
    _dropRecovered(orphan);
  }

  Future<void> discardSession(Session orphan) async {
    await _sessions.discard(orphan);
    _dropRecovered(orphan);
  }

  void dispose() {
    _ticker?.cancel();
    _idlePoll?.cancel();
    _idleMonitor.dispose();
    _stateController.close();
    _effectController.close();
  }

  // ---------------------------------------------------------------- internal

  void startTickers() {
    _ticker ??= Timer.periodic(_tickInterval, (_) => tick());
    if (_idleDetectionEnabled && _idleMonitor.isSupported) {
      _idlePoll ??= Timer.periodic(_idlePollInterval, (_) => checkIdle());
    }
  }

  /// Refreshes the display and notices boundaries the clock has crossed.
  Future<void> tick() async {
    final result = _machine.poll();
    if (result.effects.isEmpty && result.ended == null) {
      // Nothing changed structurally; just refresh the displayed durations.
      _emit(_snapshot());
      return;
    }
    await _apply(result);
  }

  /// Asks the platform whether the machine has been unattended.
  Future<void> checkIdle() async {
    if (!_machine.isRunning || _state.idlePrompt != null) return;

    final idleFor = await _idleMonitor.idleTime();
    if (idleFor == null) return;

    await _apply(_machine.reportIdle(idleFor));
  }

  Future<void> _apply(TimerResult result) async {
    if (result.ended != null) await _sessions.save(result.ended!);
    if (result.active != null) await _sessions.save(result.active!);

    var next = _snapshot();

    for (final effect in result.effects) {
      if (effect is IdleDetected) {
        next = next.copyWith(
          idlePrompt: IdlePrompt(idleFor: effect.idleFor, since: effect.idleSince),
        );
      }
      _effectController.add(effect);
    }

    _emit(next);
  }

  TimerUiState _snapshot() {
    final session = _machine.session;
    final now = _clock.now();

    // The phase countdown is derived from the open segment and the machine's
    // own phase length, never counted down: a dropped tick then costs a late
    // repaint rather than a phase that ends at the wrong time.
    final phaseLength = _machine.phaseLength;
    final open = session?.openSegment;
    final phaseRemaining = phaseLength == null || open == null
        ? null
        : phaseLength - open.durationAt(now);

    return _state.copyWith(
      session: session,
      clearSession: session == null,
      worked: session?.workedAt(now) ?? Duration.zero,
      breaks: session?.brokeAt(now) ?? Duration.zero,
      completedWorkPhases: _machine.completedWorkPhases,
      phaseRemaining: phaseRemaining,
      clearPhaseRemaining: phaseRemaining == null,
      manualPause: _machine.isManualPause,
    );
  }

  void _dropRecovered(Session orphan) {
    _emit(_state.copyWith(
      recovery: _state.recovery.where((s) => s.id != orphan.id).toList(),
    ));
  }

  void _emit(TimerUiState next) {
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }
}
