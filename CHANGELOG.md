# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
