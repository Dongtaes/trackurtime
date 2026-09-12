# TrackUrTime

A personal time tracker for Linux desktop and Android. Nested tasks,
stopwatch/countdown/Pomodoro timers, breaks recorded rather than discarded,
weekly reports with goals and CSV/JSON export, and a tray presence so tracking
is controllable without the window.

It is built for one person tracking their own time — study blocks, a workday,
a project — not for teams, invoicing or billing. Everything is stored locally
in SQLite; multi-device sync over Supabase is optional and off unless the build
was given credentials.

## Features

**Tasks.** Unlimited nesting (Study → Math → Chapter 3). Time logged against
any node rolls up into its ancestors' totals. Tasks carry a colour from a fixed
eight-colour palette and can be reordered within their sibling group. Nothing is
hard-deleted — every row carries a tombstone.

**Timers.** One timer at a time; starting a task auto-stops the running one, so
a weekly total cannot be double-counted. Three modes:

- *Stopwatch* — open-ended.
- *Countdown* — a target; it notifies at zero and keeps running, with overtime
  reported separately.
- *Pomodoro* — work and break phases advance and notify automatically, with the
  phase name, phase countdown and a dot per completed work phase on screen.

Elapsed time is always derived from timestamps, never accumulated by counting
ticks, so a suspended laptop or a missed frame costs a late notification and
nothing else.

**Breaks and idle.** A session is a sequence of ordered `work` / `break` /
`idle` segments. Pausing closes the work segment and opens a break, which is
why "studied 1h, took 10min of breaks" falls out of the data and why a Pomodoro
break and a manual pause report identically. On Linux, an idle threshold being
crossed prompts to keep the time as work, log it as away, or discard it — idle
detection reads X11 (`libXss`) or Mutter over D-Bus depending on the session.

**Crash recovery.** A session left open by a crash or a force-stop is offered
on the next launch: keep it, discard it, or trim it to how long it actually ran.

**Reports.** A week view with per-day bars, per-task totals, a daily average
that divides by days actually tracked, a day timeline whose axis fits the week's
tracked hours rather than running midnight to midnight, and weekly goals per
task (measured on subtree totals). Export writes CSV or JSON, one row per
day-slice, so a session crossing midnight appears under both dates and a
spreadsheet grouped by date agrees with the charts. Week boundaries come from
the local calendar, so a DST week is 167 or 169 hours and the totals still line
up.

**Desktop integration.** System tray with a menu that reports the running task
and elapsed time and starts recent tasks, close-to-tray, autostart, desktop
notifications, a single-instance socket, and window-level keyboard shortcuts
(`?` lists them).

**Android.** The same timer machine, database and aggregation. A foreground
service keeps the timer alive when the app is backgrounded or evicted, and its
notification carries pause, resume and stop buttons. Timer alerts get a channel
of their own so a countdown reaching zero can interrupt while the ongoing
tracking notification stays silent. Idle detection and autostart-on-boot are
deliberately absent on Android — see CLAUDE.md for why.

The layout adapts on window width rather than on platform: a navigation rail at
640px and up, a navigation bar below, so a narrow desktop window behaves like a
phone and a landscape tablet like a desktop.

**Sync (optional).** A local-first, per-row sync engine over Supabase: pull
then push, soft deletes, last-write-wins, and a server-stamped cursor so two
devices with different clocks cannot lose rows. Sign-in is an email one-time
code. It is configured at build time (see below); a build made without
credentials never initialises Supabase and says so in Settings.

## Install

Released artifacts are on the
[releases page](https://github.com/Dongtaes/trackurtime/releases). A tagged
release publishes four files:

| File | Install |
|---|---|
| `trackurtime_<version>_amd64.deb` | `sudo apt install ./trackurtime_<version>_amd64.deb` |
| `trackurtime-<version>-1.x86_64.rpm` | `sudo dnf install ./trackurtime-<version>-1.x86_64.rpm` |
| `TrackUrTime-<version>-x86_64.AppImage` | `chmod +x` and run |
| `trackurtime-<version>.apk` | sideload on Android |

The deb and the rpm install the same tree — `/opt/trackurtime` with a symlink
at `/usr/bin/trackurtime` — so the CLI below is on `PATH` after either. The rpm
resolves its dependencies by soname, so it installs on distributions other than
the one it was built on.

The APK is signed with Flutter's debug key unless the release keystore secrets
are set; when that is the case the release notes say so. A debug-signed APK
installs and runs but cannot be upgraded over a properly signed install.

## The CLI

`platform/instance/single_instance.dart` is a Unix socket in
`$XDG_RUNTIME_DIR`: one line of text in, one line out. It does two jobs —
a second launch raises the running instance instead of starting a rival timer,
and it is how a global hotkey works, since `hotkey_manager` grabs keys through
X11 and a Wayland compositor never routes keystrokes to it.

```bash
trackurtime track Chapter 3      # created and tracking Chapter 3
trackurtime status               # Chapter 3 — 00:00:09
trackurtime toggle               # paused
trackurtime countdown 25m Math   # tracking Math for 25m
trackurtime stop                 # stopped
```

| Command | Does |
|---|---|
| `track <name>` | Find-or-create a task by that name and start it |
| `countdown <duration> <name>` | The same, with a countdown target |
| `toggle` | Pause or resume |
| `stop` | Stop the running session |
| `status` | The running task and elapsed time |
| `show` | Raise the window |
| `ping` | `pong` — is an instance alive |
| `quit` | Exit the app |
| `autostart [on\|off]` | Report or set autostart |

Replies say what happened rather than "ok", because they land on the stdout of
whatever ran the command. An unknown command answers
`error: unknown command "..."`, so a typo is distinguishable from a dead socket.

Durations accept `25m`, `90s`, `1h30m`, or a bare number meaning minutes.
Trailing junk is rejected rather than guessed at: `25mx` is an error, not 25
minutes.

The global hotkey is a desktop-level custom keybinding that runs
`trackurtime toggle`. `./tool/install_keybinding.sh` installs it
(`--uninstall` removes it, leaving other custom keybindings alone).

## Building from source

Machine setup — the pinned Flutter SDK, the apt and dnf toolchain package
lists, the Android SDK path, and the mandatory `dart run build_runner build`
step without which nothing compiles — lives in the `dev-setup` skill
(`.claude/skills/dev-setup/SKILL.md`).

Packaging and releases — the deb, rpm, AppImage and APK builds, the signing
keys, and the tagged-release workflow — live in the `packaging` skill
(`.claude/skills/packaging/SKILL.md`).

The short version, once set up:

```bash
flutter pub get
dart run build_runner build          # *.g.dart is gitignored; mandatory
flutter analyze && flutter test
flutter run -d linux
```

To build with sync configured, pass the credentials as build-time defines:

```bash
flutter build linux --release \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=...
```

Without them `syncIsConfigured` is false, Supabase is never initialised, and
the settings screen says sync is not configured — that build is supported, and
is what v1 shipped. The publishable key is public by design; row-level security
is what separates accounts. A service key must never appear in a build.
`supabase/schema.sql` is applied to the project by hand.

## Architecture

Four layers, dependencies pointing downward only:

```
ui/         Flutter widgets and Riverpod providers
app/        Controllers and wiring between the UI and the platform
platform/   Tray, notifications, idle, autostart, single-instance,
            Android foreground service — an interface per concern
            plus a per-OS implementation
data/       drift (SQLite) tables, repositories, export, sync engine
core/       Pure Dart. Entities, the timer state machine, aggregation.
```

**`core/` must never import Flutter.** That rule is what makes the timer
machine and the aggregation testable with a fake clock and no widget harness.

`CLAUDE.md` holds the invariants, the platform findings and the reasoning
behind the decisions that look arbitrary; `docs/design.md` holds the original
design and milestones.

## Platform support

| Platform | Status |
|---|---|
| Linux / GNOME / Wayland | Verified. Tray (needs a StatusNotifierItem host — GNOME has none built in, so an AppIndicator extension is required), notifications, idle via Mutter over D-Bus, socket, autostart |
| Linux / Cinnamon / X11 | Builds; idle detection via `libXss` is implemented, but the tray and hotkey have not been checked on this desktop |
| Android | Verified on an emulator: tracking, backgrounding, notification controls, recovery |
| Windows / macOS | Not built |

Sync is implemented and tested against a fake remote, but has not been verified
end to end against a live Supabase project on two devices.

Unit tests cannot tell you whether an icon appeared, so every platform claim
above was checked by hand — the table in CLAUDE.md ("Verifying platform work")
says exactly how each one.

## License

GPL-3.0. See [LICENSE](LICENSE).
