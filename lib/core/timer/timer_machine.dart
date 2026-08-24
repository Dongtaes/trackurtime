import '../clock.dart';
import '../id_generator.dart';
import '../entities/segment.dart';
import '../entities/session.dart';
import 'pomodoro_config.dart';
import 'timer_effect.dart';

/// What to do with time the user was away for.
enum IdleResolution {
  /// It counted. The work segment is left alone.
  keep,

  /// It did not happen. The gap is left unrecorded.
  discard,

  /// It happened, but not as work. Recorded as an [SegmentKind.idle] segment,
  /// which reporting groups with breaks as non-focused time but the day
  /// timeline can render distinctly from a deliberate pause.
  asIdle,
}

/// The outcome of one command.
///
/// [active] is the session now in progress (null when idle) and [ended] is a
/// session this command finished. Both are complete aggregates: the repository
/// upserts whatever is non-null and needs no diffing.
class TimerResult {
  const TimerResult({this.active, this.ended, this.effects = const []});

  final Session? active;
  final Session? ended;
  final List<TimerEffect> effects;
}

/// The timer, as a pure state machine over an injected [Clock].
///
/// Two rules hold everywhere in here:
///
/// 1. **Elapsed time is derived from timestamps, never accumulated.** Nothing
///    counts ticks. [poll] exists to notice that a boundary has been crossed,
///    not to add time, so a missed poll (suspended laptop, busy UI thread)
///    costs accuracy nothing.
/// 2. **At most one session is active.** Starting a task while another runs
///    stops the first, which is what makes double-counted weekly totals
///    structurally impossible.
class TimerMachine {
  TimerMachine({
    required Clock clock,
    required IdGenerator newId,
    PomodoroConfig pomodoro = const PomodoroConfig(),
    Duration idleThreshold = const Duration(minutes: 5),
    Session? restored,
  })  : _clock = clock,
        _newId = newId,
        _pomodoro = pomodoro,
        _idleThreshold = idleThreshold,
        _session = restored;

  final Clock _clock;
  final IdGenerator _newId;
  final PomodoroConfig _pomodoro;
  final Duration _idleThreshold;

  Session? _session;

  /// Set once a countdown target has been announced, so it announces once.
  bool _countdownAnnounced = false;

  /// Work phases finished in the current Pomodoro session.
  int _completedWorkPhases = 0;

  /// A pause the user asked for, as opposed to a Pomodoro break. Auto-advance
  /// leaves manual pauses alone; the user decides when to come back.
  bool _manualPause = false;

  /// True while an idle prompt is outstanding, so one absence prompts once.
  bool _idlePending = false;

  Session? get session => _session;

  bool get isIdle => _session == null;

  bool get isRunning => _session?.isRunning ?? false;

  bool get isPaused => _session?.isPaused ?? false;

  bool get isAwaitingIdleResolution => _idlePending;

  PomodoroConfig get pomodoroConfig => _pomodoro;

  /// Work phases finished so far in the running Pomodoro session.
  int get completedWorkPhases => _completedWorkPhases;

  /// True while the break is one the user asked for rather than one the
  /// Pomodoro cycle opened. The UI has to tell them apart: a Pomodoro break
  /// resumes on its own, a manual pause waits to be told.
  bool get isManualPause => _manualPause;

  /// How long the open phase is meant to last, or null outside Pomodoro.
  ///
  /// Read from the same places `_advancePomodoro` reads, so the countdown on
  /// screen cannot disagree with the boundary the machine will act on.
  Duration? get phaseLength {
    final session = _session;
    final open = session?.openSegment;
    if (session == null || open == null || session.mode != TimerMode.pomodoro) {
      return null;
    }

    return open.kind == SegmentKind.work
        ? (session.target ?? _pomodoro.workLength)
        : _pomodoro.breakAfter(_completedWorkPhases);
  }

  /// Focused time in the active session as of now.
  Duration get worked => _session?.workedAt(_clock.now()) ?? Duration.zero;

  Duration get onBreak => _session?.brokeAt(_clock.now()) ?? Duration.zero;

  // ---------------------------------------------------------------- commands

  /// Begins tracking [taskId], stopping any session already running.
  TimerResult start({
    required String taskId,
    TimerMode mode = TimerMode.stopwatch,
    Duration? target,
    String? note,
  }) {
    final now = _clock.now();
    final effects = <TimerEffect>[];

    Session? ended;
    if (_session != null) {
      ended = _finish(_session!, now);
      effects.add(SessionAutoStopped(ended));
    }

    final effectiveTarget =
        mode == TimerMode.pomodoro ? (target ?? _pomodoro.workLength) : target;

    final sessionId = _newId();
    final session = Session(
      id: sessionId,
      taskId: taskId,
      mode: mode,
      startedAt: now,
      target: mode == TimerMode.stopwatch ? null : effectiveTarget,
      note: note,
      segments: [
        Segment(
          id: _newId(),
          sessionId: sessionId,
          kind: SegmentKind.work,
          startedAt: now,
        ),
      ],
    );

    _session = session;
    _resetSessionFlags();

    return TimerResult(active: session, ended: ended, effects: effects);
  }

  /// Closes the open work segment and opens a break in its place.
  TimerResult pause() {
    final session = _requireActive();
    if (!session.isRunning) {
      throw StateError('pause() called while not running');
    }
    _manualPause = true;
    _idlePending = false;
    return TimerResult(active: _switchPhase(to: SegmentKind.breakTime));
  }

  /// Closes the open break and resumes work.
  TimerResult resume() {
    final session = _requireActive();
    if (session.isRunning) {
      throw StateError('resume() called while already running');
    }
    _manualPause = false;
    return TimerResult(active: _switchPhase(to: SegmentKind.work));
  }

  /// Ends the session, closing whatever segment is open.
  TimerResult stop() {
    final session = _requireActive();
    final ended = _finish(session, _clock.now());
    _session = null;
    _resetSessionFlags();
    return TimerResult(ended: ended);
  }

  /// Start if idle, pause if running, resume if paused. What the tray menu and
  /// the global hotkey call.
  TimerResult toggle({String? taskId, TimerMode mode = TimerMode.stopwatch}) {
    final session = _session;
    if (session == null) {
      if (taskId == null) {
        throw StateError('toggle() from idle needs a taskId');
      }
      return start(taskId: taskId, mode: mode);
    }
    return session.isRunning ? pause() : resume();
  }

  /// Notices boundaries that the passage of time has crossed: a countdown
  /// reaching its target, a Pomodoro phase ending. Safe to call at any
  /// frequency, including not at all — it never adds or removes time, so
  /// calling it late produces the same durations, just a late notification.
  TimerResult poll() {
    final session = _session;
    if (session == null) return const TimerResult();

    final now = _clock.now();
    final effects = <TimerEffect>[];
    var current = session;

    if (current.mode == TimerMode.countdown &&
        !_countdownAnnounced &&
        current.target != null &&
        current.workedAt(now) >= current.target!) {
      _countdownAnnounced = true;
      effects.add(CountdownElapsed(current));
    }

    if (current.mode == TimerMode.pomodoro) {
      final advanced = _advancePomodoro(current, now);
      if (advanced != null) {
        current = advanced.session;
        effects.add(advanced.effect);
      }
    }

    return TimerResult(active: current, effects: effects);
  }

  /// Called by the platform idle monitor. Emits [IdleDetected] the first time
  /// an absence crosses the threshold while work is being tracked.
  TimerResult reportIdle(Duration idleFor) {
    final session = _session;
    if (session == null || !session.isRunning) return const TimerResult();
    if (_idlePending || idleFor < _idleThreshold) {
      return TimerResult(active: session);
    }

    _idlePending = true;
    return TimerResult(
      active: session,
      effects: [
        IdleDetected(
          idleSince: _clock.now().subtract(idleFor),
          idleFor: idleFor,
        ),
      ],
    );
  }

  /// Applies the user's answer to an idle prompt, rewriting the open work
  /// segment so the away time is kept, dropped, or recorded as idle.
  TimerResult resolveIdle(IdleResolution resolution, {required Duration idleFor}) {
    final session = _requireActive();
    _idlePending = false;

    if (resolution == IdleResolution.keep) {
      return TimerResult(active: session);
    }

    final open = session.openSegment;
    if (open == null || open.kind != SegmentKind.work) {
      return TimerResult(active: session);
    }

    final now = _clock.now();
    var idleSince = now.subtract(idleFor);
    if (idleSince.isBefore(open.startedAt)) {
      // The whole open segment was unattended.
      idleSince = open.startedAt;
    }

    final segments = List<Segment>.from(session.segments)..removeLast();

    // Keep the attended part of the work segment, if any.
    if (idleSince.isAfter(open.startedAt)) {
      segments.add(open.closedAt(idleSince));
    }

    if (resolution == IdleResolution.asIdle) {
      segments.add(
        Segment(
          id: _newId(),
          sessionId: session.id,
          kind: SegmentKind.idle,
          startedAt: idleSince,
          endedAt: now,
        ),
      );
    }

    segments.add(
      Segment(
        id: _newId(),
        sessionId: session.id,
        kind: SegmentKind.work,
        startedAt: now,
      ),
    );

    _session = session.copyWith(segments: segments);
    return TimerResult(active: _session);
  }

  // ----------------------------------------------------------------- helpers

  Session _requireActive() {
    final session = _session;
    if (session == null) throw StateError('no active session');
    return session;
  }

  void _resetSessionFlags() {
    _countdownAnnounced = false;
    _completedWorkPhases = 0;
    _manualPause = false;
    _idlePending = false;
  }

  /// Closes the open segment at [at] and opens a new one of [to].
  Session _switchPhase({required SegmentKind to, DateTime? at}) {
    final session = _requireActive();
    final now = at ?? _clock.now();
    final segments = List<Segment>.from(session.segments);

    if (segments.isNotEmpty && segments.last.isOpen) {
      segments[segments.length - 1] = segments.last.closedAt(now);
    }
    segments.add(
      Segment(
        id: _newId(),
        sessionId: session.id,
        kind: to,
        startedAt: now,
      ),
    );

    _session = session.copyWith(segments: segments);
    return _session!;
  }

  Session _finish(Session session, DateTime at) {
    final segments = List<Segment>.from(session.segments);
    if (segments.isNotEmpty && segments.last.isOpen) {
      segments[segments.length - 1] = segments.last.closedAt(at);
    }
    return session.copyWith(endedAt: at, segments: segments);
  }

  ({Session session, TimerEffect effect})? _advancePomodoro(
    Session session,
    DateTime now,
  ) {
    final open = session.openSegment;
    if (open == null) return null;

    if (open.kind == SegmentKind.work) {
      final length = session.target ?? _pomodoro.workLength;
      if (open.durationAt(now) < length) return null;

      final boundary = open.startedAt.add(length);
      _completedWorkPhases += 1;
      final updated = _switchPhase(to: SegmentKind.breakTime, at: boundary);
      return (
        session: updated,
        effect: PomodoroPhaseChanged(
          session: updated,
          enteringBreak: true,
          completedWorkPhases: _completedWorkPhases,
          phaseLength: _pomodoro.breakAfter(_completedWorkPhases),
        ),
      );
    }

    if (open.kind == SegmentKind.breakTime && !_manualPause) {
      final length = _pomodoro.breakAfter(_completedWorkPhases);
      if (open.durationAt(now) < length) return null;

      final boundary = open.startedAt.add(length);
      final updated = _switchPhase(to: SegmentKind.work, at: boundary);
      return (
        session: updated,
        effect: PomodoroPhaseChanged(
          session: updated,
          enteringBreak: false,
          completedWorkPhases: _completedWorkPhases,
          phaseLength: session.target ?? _pomodoro.workLength,
        ),
      );
    }

    return null;
  }
}
