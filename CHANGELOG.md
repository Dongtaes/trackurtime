# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2026-09-12

Android, and the packaging that publishes it.

### Added

- Android build, sharing the same timer machine, database and aggregation as
  the desktop: a task tracked on a phone records the same work, break and
  idle segments.
- A foreground service on Android, so the timer survives the app being
  backgrounded or evicted, with pause, resume and stop driven from the
  notification's own buttons.
- Timer alerts on a notification channel of their own, so a countdown
  reaching zero or a Pomodoro phase change can interrupt while the ongoing
  tracking notification stays silent.
- A day timeline on the reports screen, whose axis fits the week's tracked
  hours rather than running midnight to midnight.
- Multi-device sync: a local-first engine over Supabase with per-row
  tombstones, email one-time-code sign-in and a five-minute scheduler.
  Present only in builds supplied with Supabase credentials; a build without
  them says so in settings and is otherwise unchanged.
- Linux packages built and published from a tagged release: a deb, an rpm
  and an AppImage, alongside the Android APK.

### Changed

- The layout adapts on window width rather than on platform: a navigation
  rail at 640px and up, a navigation bar below it. A desktop window dragged
  narrow gets the phone's layout, and a tablet in landscape gets the
  desktop's.
- The reports screen reads at phone width: a two-by-two summary under 520dp,
  and a week range that drops the repeated month.

### Notes

- Idle detection is deliberately absent on Android. On a desktop, no input
  means the user left the machine the work happens on; on a phone the work
  is usually happening away from the device, so the prompt would fire on
  exactly the sessions it should not.

## [0.1.0] - 2026-08-25

First release. Linux desktop.

### Added

- Time tracking against a task tree of unlimited depth, with stopwatch,
  countdown and Pomodoro modes.
- Sessions recorded as ordered work, break and idle segments, so a paused
  session reports the break rather than a shorter stretch of work.
- Idle detection on both X11 and GNOME/Wayland, with a prompt offering to
  keep, discard or reassign the idle time.
- Crash recovery: an interrupted session is offered on the next launch, to
  keep, trim to a stated length, or discard.
- System tray presence with the running task and elapsed time, close-to-tray,
  and a single-instance socket that doubles as the global hotkey transport.
- Desktop notifications for a countdown reaching zero and for Pomodoro phase
  changes.
- Daily and weekly reports with subtree roll-ups, weekly goals that preserve
  their history, and CSV/JSON export split per local day.
- Autostart via an XDG desktop entry, with a `--minimized` launch.
