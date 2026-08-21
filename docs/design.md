# TrackUrTime — Cross-Platform Time Tracker

## Context

`/home/dong/Code/trackurtime` is an empty git repo. The goal is a personal time-tracking
app that runs on Linux (primary), Android, and later Windows/macOS, with:

- A timer supporting both open-ended stopwatch sessions (an 8-hour workday) and countdown
  targets (a 1-hour study block), where pauses are recorded rather than discarded.
- A task tree of arbitrary depth (Study → Math → Chapter 3), with time logged against any
  node and parent totals rolled up from descendants.
- Weekly aggregates: per-task totals, per-day charts, goal progress, a day timeline, and
  CSV/JSON export.
- A system tray presence on each OS, so tracking is controllable without the window.
- Eventual multi-device sync that is safe and does not lose data.

**Decisions made during brainstorming:**

| Decision | Choice |
|---|---|
| Stack | Flutter (one Dart codebase: Linux, Android, Windows, macOS) |
| Sync backend | Supabase (Postgres + Auth + RLS), local-first |
| Task hierarchy | Unlimited nesting |
| Concurrency | Exactly one timer running at a time |
| Timer features | Stopwatch + countdown + Pomodoro + breaks + idle detection |
| Reporting | Week summary/charts, weekly goals, day timeline, CSV/JSON export |
| Desktop behaviour | Close-to-tray, autostart, global hotkey, notifications |
| v1 scope | **Linux desktop only.** Android in v2, sync in v3. |

The schema and data layer are built sync-ready from day one (UUID ids, `updated_at`,
soft-delete tombstones) so v3 adds a sync engine rather than a migration.

Environment notes: Cinnamon/X11 (Linux Mint) — native StatusNotifierItem tray support, and
X11 means `libXss` idle detection is available. Node 24 and Java 21 present; **the Flutter
SDK is not installed and must be set up first.**

---

## Architecture

Four layers, each independently testable. The dependency arrow points down only.

```
ui/         Flutter widgets + Riverpod providers      (screens, tray menu wiring)
platform/   Tray, notifications, hotkeys, idle, autostart, single-instance
            → abstract interface per concern + per-OS implementation
data/       drift (SQLite) tables, DAOs, repositories, export, [v3: sync client]
core/       Pure Dart. Entities, timer state machine, aggregation. No Flutter imports.
```

`core/` importing nothing from Flutter is the load-bearing rule: it makes the timer state
machine and the aggregation math unit-testable with a fake clock and no widget harness.

### Key packages

| Concern | Package | Notes |
|---|---|---|
| DB | `drift` + `sqlite3_flutter_libs` | Type-safe queries, streams, migrations |
| State | `flutter_riverpod` | |
| Tray | `tray_manager` | Linux needs `libayatana-appindicator3-dev` at build time |
| Window | `window_manager` | Close-to-tray, show/hide/focus |
| Notifications | `flutter_local_notifications` | Linux backend is D-Bus |
| Hotkey | `hotkey_manager` | Linux support must be verified early — see Risks |
| Autostart | `launch_at_startup` | Writes `~/.config/autostart/*.desktop` |
| Charts | `fl_chart` | |
| Ids | `uuid` (v7) | Time-sortable, client-generated, sync-safe |
| Idle | `dart:ffi` → `libXss` | Custom; no maintained package does this well |

---

## Data model

SQLite via drift. Every table carries `id TEXT PRIMARY KEY` (UUIDv7), `updated_at INTEGER`
(UTC millis), and `deleted_at INTEGER NULL` (tombstone — nothing is ever hard-deleted).
All instants are stored as UTC millis.

**`tasks`** — adjacency list: `parent_id TEXT NULL REFERENCES tasks(id)`, plus `name`,
`color`, `icon`, `archived`, `sort_order`. Subtree rollups use a `WITH RECURSIVE` CTE;
no closure table needed at personal-data scale.

**`sessions`** — one continuous tracking activity: `task_id`, `started_at`, `ended_at NULL`,
`mode` (`stopwatch` | `countdown` | `pomodoro`), `target_seconds NULL`, `note`.

**`segments`** — the atomic unit of time, the reason breaks are first-class:
`session_id`, `kind` (`work` | `break` | `idle`), `started_at`, `ended_at NULL`.
A session's focused time is the sum of its `work` segments. Pausing closes the open `work`
segment and opens a `break`; resuming does the inverse. Pomodoro breaks and manual pauses
therefore land in the same place and report identically.

**`goals`** — `task_id`, `period` (`week`), `target_seconds`, `active_from`.

**`settings`** — key/value (pomodoro lengths, idle threshold, hotkey binding, theme).

### Why timestamps, not tick counting

Elapsed time is **always** computed as `now - segment.started_at + sum(closed segments)`,
never accumulated by incrementing a counter on each UI tick. Tick counting drifts, and it
silently loses hours across suspend/resume — fatal for an 8-hour workday timer on a laptop
that gets closed. Every state transition writes its timestamp to SQLite immediately, so a
crash or power loss loses at most the open segment's end boundary.

**Crash recovery:** on startup, any segment with `ended_at IS NULL` whose session is not
the active one prompts: keep it, discard it, or trim it to a chosen end time.

---

## The timer state machine (`core/timer/`)

A pure Dart machine over an injected `Clock`, which is what makes it testable.

- **States:** `idle`, `running(session, segment)`, `paused(session)`.
- **Events:** `start(task, mode, target?)`, `pause`, `resume`, `stop`, `tick`,
  `idleDetected(idleSince)`, `idleResolved(keep|discard|asBreak)`, `pomodoroPhaseElapsed`.
- **Invariant:** at most one non-idle session exists. `start` while running auto-stops the
  current session first, emitting a normal stop — this is what keeps weekly totals
  impossible to double-count.
- **Countdown:** fires a notification at zero but does **not** auto-stop; overtime keeps
  accruing and is reported separately from the target.
- **Pomodoro:** alternates work/break segments per configured lengths, auto-advancing and
  notifying at each boundary.
- **Idle:** while a `work` segment is open, poll idle time every 30s. Past the threshold
  (default 5 min), on return prompt to keep / discard / convert to break — trimming the
  work segment back to `now - idleTime`.

---

## Aggregation (`core/reporting/`)

Rollups sum segment durations grouped by task subtree and by **local** calendar day. UTC
storage plus local-day bucketing means DST transitions and midnight-spanning sessions are
the two cases that will break naively, so both get explicit tests. Sessions crossing
midnight are split at the local day boundary for per-day charts, never for session totals.

---

## Platform integration (`platform/`)

Each concern is an interface with a Linux implementation now and Android/Windows/macOS
implementations later; `core/` and `ui/` never touch an OS API directly.

- **Tray** — three icon states (idle / running / paused); tooltip `"Math — 00:42:13"`;
  menu with Pause/Resume, Stop, recent tasks to start, Show window, Quit.
- **Window** — close button hides to tray instead of quitting; `--minimized` launch flag
  for autostart.
- **Single instance** — a Unix domain socket lock in `$XDG_RUNTIME_DIR`. A second launch
  raises the existing window instead of starting a rival timer. This socket doubles as the
  IPC endpoint for the hotkey fallback below.
- **Idle** — `dart:ffi` binding to `XScreenSaverQueryInfo` in `libXss`, with a no-op
  fallback (Wayland, headless) so the feature degrades instead of crashing.

---

## Milestones (v1 — Linux desktop)

Each milestone ends in something runnable. TDD applies throughout `core/`; the timer state
machine and aggregation are written test-first.

| # | Deliverable |
|---|---|
| **M0** | Install Flutter SDK, enable Linux desktop, scaffold project, CI-less `flutter test` green. **Spike first:** verify `tray_manager` and `hotkey_manager` actually work on Cinnamon/X11 before building on them. |
| **M1** | drift schema + migrations + task tree CRUD (repository + tests), tree UI with nesting, reorder, archive. |
| **M2** | Timer state machine test-first with a fake clock; session/segment persistence; start/pause/resume/stop UI; crash recovery on startup. |
| **M3** | Tray icon/tooltip/menu, close-to-tray, single-instance socket, autostart entry, global hotkey, desktop notifications. |
| **M4** | Countdown targets, Pomodoro cycles, idle detection + the keep/discard/break prompt. |
| **M5** | Reports: week summary, per-day stacked bar chart, day timeline strip, goal progress, CSV/JSON export. |
| **M6** | Polish (Material 3 dark-first theme, empty states, keyboard nav) and packaging as `.deb` + AppImage. |

### Beyond v1

- **v2 — Android:** reuse `core/` and `data/` unchanged. New work is the mobile UI and an
  Android **foreground service** so timers survive backgrounding, plus a notification-based
  timer control in place of the tray.
- **v3 — Sync:** Supabase Postgres mirroring the SQLite schema, RLS scoping every row to
  `auth.uid()`, email + Google OAuth. Pull `WHERE updated_at > cursor`, push dirty rows,
  last-write-wins per row by `updated_at`. The one row needing more than LWW is the active
  timer: an `active_timer` lease row per user, so two devices cannot both hold a running
  session. Anon key only in the client; no service key ever ships.

---

## Files to create (v1 skeleton)

```
pubspec.yaml
lib/main.dart
lib/core/           entities/, timer/machine.dart, timer/clock.dart, reporting/
lib/data/           db/database.dart, db/tables.dart, repositories/, export/
lib/platform/       tray/, window/, notifications/, hotkey/, idle/, autostart/, instance/
lib/ui/             app.dart, theme.dart, screens/{tracker,tasks,reports,settings}/, widgets/
test/core/          timer_machine_test.dart, reporting_test.dart   ← written first
test/data/          repository tests against an in-memory drift DB
linux/packaging/    .desktop entry, icons, deb/AppImage scripts
```

---

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| `tray_manager` needs `libayatana-appindicator3-dev`; behaviour varies by desktop | Spike in M0 before committing. Cinnamon supports SNI natively, so this should be the good case. |
| `hotkey_manager` Linux support is the weakest link | If it fails on X11: register a Cinnamon custom keybinding that runs `trackurtime toggle`, which talks to the single-instance socket. The socket exists anyway. |
| Idle detection via FFI is fragile | Interface with a no-op fallback; the feature degrades, the app does not crash. |
| Suspend/resume losing time | Timestamp-based elapsed calculation (above) makes this structurally impossible. |
| DST / midnight-spanning sessions | Explicit unit tests in `core/reporting/` for both. |

---

## Verification

- `flutter test` — `core/` unit tests (timer machine under a fake clock, aggregation across
  DST and midnight) and `data/` repository tests on an in-memory drift DB.
- `flutter run -d linux` — manual pass per milestone.
- **M2 acceptance:** start a stopwatch, pause 10 min, resume, stop; confirm the session
  shows correct focused time and a 10-minute break segment. Suspend the laptop mid-session
  and confirm elapsed time is correct on wake. `kill -9` mid-session and confirm the
  recovery prompt appears on restart.
- **M3 acceptance:** close the window, confirm the tray icon still ticks and its menu
  controls the timer; log out and back in and confirm autostart puts it in the tray.
- **M5 acceptance:** log known durations across several days and tasks, then confirm the
  week total matches hand-computed values and the CSV export round-trips them.
