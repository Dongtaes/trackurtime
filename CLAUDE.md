# TrackUrTime — working notes

Personal cross-platform time tracker. Linux desktop first, then Android, then
multi-device sync. Full design lives in `docs/design.md`; this file is the
short version plus the state of play.

## Setting up on a new machine

```bash
# 1. Flutter SDK 3.47.1 stable (Dart 3.13.1). Not from apt/snap.
mkdir -p ~/development && cd ~/development
curl -fL -O https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz
tar -xf flutter_linux_3.47.1-stable.tar.xz && rm flutter_linux_3.47.1-stable.tar.xz
export PATH="$HOME/development/flutter/bin:$PATH"   # add to ~/.zshrc

# 2. Linux desktop toolchain + the two platform-integration libraries.
sudo apt-get install -y clang cmake ninja-build libgtk-3-dev liblzma-dev \
  libayatana-appindicator3-dev libxss-dev

# 3. Dependencies and generated code. *.g.dart is gitignored, so this step is
#    mandatory before anything compiles.
cd <repo> && flutter pub get && dart run build_runner build

# 4. Verify.
flutter analyze && flutter test        # expect: no issues, 93 tests passing
dart run tool/check_platform.dart      # expect: X11IdleMonitor, supported: true
```

`libayatana-appindicator3-dev` is needed for the tray and `libxss-dev` for idle
detection. Both are build-time requirements, not just runtime.

## Architecture

Four layers. Dependencies point downward only.

```
ui/         Flutter widgets + Riverpod providers      [not built yet]
app/        TimerController: machine -> persistence -> notifications
platform/   Tray, notifications, hotkeys, idle, autostart, single-instance
            (one interface per concern, per-OS implementation behind it)
data/       drift/SQLite tables, repositories, export
core/       Pure Dart. Entities, timer state machine, aggregation.
```

**`core/` must never import Flutter.** That rule is what makes the timer
machine and the aggregation testable with a fake clock and no widget harness.
If something in `core/` seems to need `package:flutter`, it belongs in `app/`.

## Invariants — do not break these

1. **Elapsed time is derived from timestamps, never accumulated.** Nothing
   counts ticks. `poll()` exists to notice a boundary was crossed, not to add
   time. A missed poll (suspended laptop, busy frame) costs a late
   notification and nothing else. Tested by advancing a fake clock 8 hours
   while the app executes no code at all.
2. **At most one session is active.** Starting a task auto-stops the running
   one, which is what makes double-counted weekly totals impossible.
3. **Segments, not just sessions.** A session holds ordered
   `work`/`breakTime`/`idle` segments. Pausing closes a work segment and opens
   a break. This is why "studied 1h, broke 10min" falls out of the data, and
   why Pomodoro breaks and manual pauses report identically.
4. **Nothing is hard-deleted.** Every synced row carries `updatedAt` and a
   `deletedAt` tombstone, and writes set `dirty`. That is the whole reason the
   sync engine can be added later without a migration.
5. **Day boundaries come from `LocalCalendar`, never from `Duration(hours: 24)`.**
   A DST day is 23 or 25 hours long. Times are stored UTC and reported local.

## State of play

Done and tested (93 tests, analyzer clean):

| Area | Status |
|---|---|
| `core/timer/` | Stopwatch, countdown, Pomodoro, breaks, idle resolution. 28 tests. |
| `core/reporting/` | Day/week aggregation, subtree roll-ups, DST-safe splitting. 19 tests. |
| `data/` | Schema, task tree (recursive CTE), sessions/segments, crash recovery. 29 tests. |
| `app/` | `TimerController` wiring. 17 tests. |
| `platform/idle/` | X11 `libXss` FFI monitor. Verified on a live Cinnamon/X11 session. |

Not started:

- **Platform scaffolding.** `flutter create --platforms=linux .` has never been
  run, so there is no `linux/` directory and the app cannot be launched yet.
- **M0 spike, still outstanding:** verify `tray_manager` and `hotkey_manager`
  actually work on Cinnamon/X11 *before* building on them. `hotkey_manager` is
  the weakest dependency in the list. Fallback if it fails: register a Cinnamon
  custom keybinding invoking `trackurtime toggle`, talking to the
  single-instance socket the app needs anyway.
- **M3–M6:** tray, window/close-to-tray, single-instance socket, autostart,
  notifications, then reports UI, then packaging.
- **The entire `ui/` layer.**

## Conventions

- Tests are behavioural and named as sentences (`'a late poll still puts the
  boundary at the true phase end'`), not `testMethodName`.
- Non-obvious `expect`s carry a `reason:` saying what would break.
- Comments explain *why*, especially where a simpler implementation would be
  subtly wrong. Don't narrate what the code already says.
- Drift row classes are suffixed `Row` (`TaskRow`, `SessionRow`) to avoid
  colliding with the `core/` entities of the same name.
- Run `dart run build_runner build` after touching anything in `data/db/`.

## Decisions already settled

Flutter (not Tauri/Compose) · Supabase for sync, local-first · unlimited task
nesting · exactly one timer at a time · v1 is Linux desktop only. Rationale for
each is in `docs/design.md`; reopen them only with a reason.
