# TrackUrTime — working notes

Personal cross-platform time tracker. Linux desktop first, then Android, then
multi-device sync. Full design lives in `docs/design.md`; this file is the
short version plus the state of play.

## Setting up on a new machine

This project has been set up on two machines with different desktops. The
apt/Cinnamon/X11 instructions below are the original Linux Mint box. For the
Fedora 42 / GNOME / Wayland box, see "Fedora 42 + GNOME/Wayland" underneath.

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
flutter analyze && flutter test        # expect: no issues, 101 tests passing
dart run tool/check_platform.dart      # X11IdleMonitor on X11, MutterIdleMonitor
                                       # on GNOME/Wayland; supported: true either way
```

`libayatana-appindicator3-dev` is needed for the tray and `libxss-dev` for idle
detection. Both are build-time requirements, not just runtime.

### Fedora 42 + GNOME/Wayland

Same SDK step. Different package names, and one extra package the original
list missed because `hotkey_manager` had never been compiled:

```bash
sudo dnf install -y clang cmake ninja-build pkgconf-pkg-config gtk3-devel \
  xz-devel libayatana-appindicator-gtk3-devel libXScrnSaver-devel \
  mesa-libGL-devel keybinder3-devel
```

`keybinder3-devel` (`libkeybinder-3.0-dev` on Debian/Ubuntu) is mandatory:
`hotkey_manager` fails at the CMake configure step without it, so the build
cannot even start.

If `flutter build linux` dies with `file INSTALL cannot find
build/native_assets/linux`, `mkdir -p build/native_assets/linux` and rebuild.
It is a Flutter tool bug that only bites after `build/` is deleted.

## Android

Setup on this machine needed no Android Studio, only the SDK that was already
there plus `cmdline-tools` (standalone zip) and `flutter doctor
--android-licenses`. `ANDROID_HOME=$HOME/Android/Sdk`.

```bash
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
$ANDROID_HOME/emulator/emulator -avd Medium_Phone_API_36.1 -no-snapshot-load
```

`core/` and `data/` ported unchanged, which was the whole point of the layering
rule: SQLite, the timer machine, aggregation and crash recovery all worked on
the first Android run. Verified the same way everything else here is — a task
created on the emulator, tracked, force-stopped mid-session, and the recovery
banner offering the orphan on relaunch.

Three things the port actually required:

- **The entry point splits by platform.** `lib/main.dart` dispatches to
  `runDesktopApp` (`lib/app_desktop.dart`: window, tray, single-instance
  socket) or `runMobileApp` (`lib/app_mobile.dart`: neither). Android runs one
  process, shows no tray, and its answer to "keep tracking with the window
  closed" is a foreground service rather than a hidden window.
- **`createIdleMonitor()` is Linux-only now.** The X11 probe is a `dlopen` that
  cannot succeed on Android; the Mutter probe is the dangerous half, a D-Bus
  connection to a bus that does not exist, sitting in front of the `await` the
  first frame waits on.
- **`isCoreLibraryDesugaringEnabled` in `android/app/build.gradle.kts`.**
  `flutter_local_notifications` uses `java.time`, which needs desugaring below
  API 26. Without it the Gradle build fails outright — eight minutes in, on the
  first build.

### Idle detection is deliberately absent on Android

Not "unavailable" — wrong. On a desktop, no keyboard or mouse input means the
user left the machine the work happens on. On a phone, the work being tracked
usually happens *off* the device: the phone sits face-down on the desk while
its owner reads a book. "No input" there would mean "studying hard", and the
prompt would fire on exactly the sessions it should not.

So `createIdleMonitor()` returns `NoIdleMonitor` on Android, and
`TimerController` already declines to poll when the monitor reports
`isSupported == false`. Nothing else was needed, which is the point of that
flag existing.

Autostart on boot is left off for the same kind of reason. A session open
across a reboot is already handled: nothing accumulates ticks, so its time is
derived from its own timestamps, and the recovery banner offers keep, trim or
discard on the next launch. Restarting a foreground service at boot to resume
a timer nobody has looked at since yesterday would guess at the one thing the
banner asks about — and Android 15 restricts what `BOOT_COMPLETED` may start
anyway.

### The foreground service is the phone's tray

Android kills the process with a session still running — the first emulator run
proved it by losing one to a force-stop. `platform/foreground/` is the answer,
and it is shaped like `platform/tray/` on purpose: a pure presentation
(`TrackingNotification`) that the tests can pin down, an interface
(`TrackingService`), an Android implementation, and a no-op everywhere else.
`MobileShell` then does what the tray half of `DesktopShell` does — one
listener on the controller's states, one presentation, one platform object.

Decisions worth keeping:

- **`specialUse`, not `dataSync`.** Android 15 caps a `dataSync` service at six
  hours in any twenty-four, and an eight-hour workday is the case this app
  exists for. Nothing here syncs anything; it keeps a clock.
- **No notification while idle.** An ongoing notification is undismissable, so
  one that reports nothing cannot be got rid of. `TrackingNotification.of`
  returns null and `render(null)` stops the service.
- **The service isolate holds no timer.** It cannot: it is a separate isolate
  with no database. It forwards button ids to the main isolate and nothing
  else, and the notification's contents are pushed the other way by `render`.
- **`eventAction: nothing()`.** Nothing in the service isolate needs waking,
  because elapsed time is derived from timestamps and re-rendered by the main
  isolate's existing ticker. A repeat event would be a second clock, and
  invariant 1 exists to prevent exactly that.
- **Two channels, not one.** The tracking notification is ongoing, silent and
  present for the whole session; the alerts — a countdown reaching zero, a
  Pomodoro phase change — are one-shot and meant to interrupt. On one channel
  the user would have to choose between being buzzed every second and never
  hearing that the time was up.
- **The notification permission is asked for when tracking starts**, not at
  launch, and a refusal never blocks the start: Android still keeps the
  process alive, the notification just does not show. Losing the timer would
  not be survivable; losing the notification is.

Verified on the emulator, not inferred: `dumpsys activity services` showing
`isForeground=true types=0x40000000`, the notification text advancing while the
app sat on the home screen, and Pause/Resume/Stop driven by tapping the
notification's own buttons — after which the on-device database held
`work → breakTime → work`, which is invariant 3 surviving the whole round trip.

The layout adapts on **window width, not platform**: `NavigationRail` at 640px
and up, `NavigationBar` below. A desktop window dragged narrow has the phone's
problem, and a tablet in landscape has the desktop's room. Two real overflows
turned up the first time the screens rendered at 411px — the reports week
header by 80px (the export button now wraps to its own line) and the mode
picker by 132px (icon-only segments with tooltips under 560px).
`test/ui/phone_layout_test.dart` pumps all three screens at phone size; a
`RenderFlex` overflow throws in a widget test, so those pumps are assertions.

Not every phone-sized problem throws, though, which is why the reports screen
needed a second pass after it already "fit": four summary stats across 411dp
wrapped `05:55:00` after the seventh character and left the last zero on a line
of its own, and the week header ellipsised `23 Aug – 29 Aug` down to
`23 Aug – 29 …`, hiding the half of the range that says which week it is. Both
are legal layouts and both are useless. The fixes were a two-by-two summary
under 520dp, the chip moved down beside the export button, and a date range
that drops the repeated month — `23 – 29 Aug`. The tests for those assert on
measured text width rather than on absence of an exception, because there was
never going to be one.

## Architecture

Four layers. Dependencies point downward only.

```
ui/         Flutter widgets + Riverpod providers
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

Done and tested (277 tests, analyzer clean):

| Area | Status |
|---|---|
| `core/timer/` | Stopwatch, countdown, Pomodoro, breaks, idle resolution. 28 tests. |
| `core/reporting/` | Day/week aggregation, subtree roll-ups, DST-safe splitting, timeline window. 34 tests. |
| `data/` | Schema, task tree (recursive CTE), sessions/segments, crash recovery. 29 tests. |
| `app/` | `TimerController` wiring. 17 tests. |
| `platform/idle/` | X11 `libXss` FFI monitor (live Cinnamon/X11) and Mutter D-Bus monitor (live GNOME/Wayland). 8 tests. |
| `platform/instance/` | Unix socket, second-launch handover, hotkey transport. 10 tests. |
| `platform/tray/` | Icon/title/menu presentation and the `tray_manager` binding. 14 tests. |
| `platform/notifications/` | D-Bus notifications on Linux, a channel of their own on Android. Verified on the wire. 8 tests. |
| `platform/foreground/` | Android tracking notification and foreground service. 12 tests. |
| `platform/autostart/` | XDG desktop entry, `--minimized`. 11 tests. |
| `ui/` | Tracker, task tree, idle prompt, recovery banner, reports, goals, empty states, keyboard shortcuts, Pomodoro, reorder, colours, recovery trim, adaptive layout, day timeline. 76 widget tests. |
| `data/export/` | CSV and JSON, split per local day. 8 tests. |
| `data/repositories/goal_repository.dart` | Weekly goals, history-preserving. 10 tests. |
| `linux/` | Scaffolded. The app builds, launches, tracks time and persists it. |

Not started:

- **M0 spike, partly answered.** See "M0 spike results" below. The `linux/`
  scaffold now exists and the app builds and launches; the tray and hotkey
  questions are answered for GNOME/Wayland but not yet for Cinnamon/X11.
- **M3 is done.** Tray, close-to-tray, single-instance socket, autostart and
  notifications all work and were verified against the running app.
- **M5 is done.** Reports, export and weekly goals all work.
- **M6 is done.** Material 3 theming, empty states (first-run tracker, untracked
  week) and window-level keyboard shortcuts all landed, plus the packaging
  below. See "Keyboard shortcuts".
- v1 is feature-complete against the design. The Cinnamon/X11 half of the M0
  spike is still open (tray and hotkey were only verified on GNOME/Wayland).
- **v2 has started.** The app builds, tracks, survives backgrounding and is
  controllable from its notification on Android. Still missing: notifications
  for timer *effects* (a countdown reaching zero, a Pomodoro phase change —
  `NotificationService` is wired into the desktop shell only), an Android idle
  strategy, and autostart on boot. See "Android".

## M0 spike results (GNOME 48 / Wayland, Fedora 42)

Run the spike with `flutter run -d linux -t lib/spike_m0.dart`. It prints
`SPIKE ...` lines for everything it observes. Delete it once M3 lands.

**The tray works.** With an SNI host running, the icon appears in the GNOME
panel and its menu opens — confirmed visually, and the item shows up in
`org.kde.StatusNotifierWatcher`'s `RegisteredStatusNotifierItems` owned by the
app's own PID. `tray_manager` is safe to build M3 on.

**But `tray_manager` 0.5.3 on Linux implements four methods only:** `setIcon`,
`setTitle`, `setContextMenu`, `destroy`. Everything else throws
`MissingPluginException` at runtime — confirmed for `setToolTip`, and
`popUpContextMenu` plus the `onTrayIcon*Click` callbacks are equally absent
from `linux/tray_manager_plugin.cc`. Two consequences for M3:

- The design's tooltip (`"Math — 00:42:13"`) has to become `setTitle`, which
  AppIndicator renders as a text label beside the icon. Not yet visually
  confirmed.
- There is no left-click event on Linux. The context menu is the entire
  interaction surface, so the running task and elapsed time must live in a
  disabled first menu item rather than in a tooltip.

**The tray needs a StatusNotifierItem host, and GNOME has none built in.** The
`appindicatorsupport@rgcjonas.gmail.com` extension was installed but disabled;
`gnome-extensions enable` flips the setting, but the extension stays in state
`INITIALIZED` until GNOME Shell reloads, which on Wayland means a full logout.
Until a host owns `org.kde.StatusNotifierWatcher` on the session bus, the icon
silently does not appear while every `tray_manager` call still succeeds. The
spike probes the bus for that name at startup for exactly this reason — check
it before debugging anything else about the tray.

**`hotkey_manager` does not work on Wayland. Confirmed by pressing the key,
not inferred.** It is a keybinder-3.0 wrapper, and keybinder grabs keys through
X11 `XGrabKey`; a Wayland compositor never routes keystrokes to an XWayland
grab made by another client. Registration still succeeds and reports no error,
which is the trap: the only way to know is to press the key.

So the design's fallback is the primary path here — a desktop-level custom
keybinding running `trackurtime toggle` against the single-instance socket. The
socket has to exist anyway, so this costs no extra machinery, but it does mean
M3 cannot treat the global hotkey as a `hotkey_manager` feature. Keep
`hotkey_manager` for the X11 case only, behind the same interface.

**Idle detection is fixed on Wayland, not merely degraded.**
`MutterIdleMonitor` calls `org.gnome.Mutter.IdleMonitor.GetIdletime` on the
session bus, which Mutter answers correctly under Wayland because Mutter *is*
the compositor. It is a third implementation behind the existing interface, so
no design changed: `createIdleMonitor()` now tries X11, then Mutter, then the
no-op, and is async because the Mutter probe is a bus round trip.

Two constraints that are easy to trip over:

- **Nothing reachable from `platform/idle/` may import `package:flutter`.**
  `tool/check_platform.dart` runs on the plain Dart VM, and any transitive
  Flutter import drags in `dart:ui` and fails the script with `'Image' isn't a
  type`. That is why the annotation there comes from `package:meta`.
- `MutterIdleMonitor.create()` calls `GetIdletime` once before returning a
  monitor. A monitor that claims support and then always returns null is worse
  than none: the UI would offer an idle setting that silently does nothing.

**`linux/CMakeLists.txt` carries a local patch.** `-Wno-deprecated-declarations`
was added to `APPLY_STANDARD_SETTINGS`, because `tray_manager` calls the
deprecated `app_indicator_new()` and plugins inherit that function's `-Werror`.
Without it the build fails in a dependency we do not control. Re-apply if
`flutter create` ever regenerates the file.

## The socket is the hotkey

`platform/instance/single_instance.dart` is a Unix socket in `$XDG_RUNTIME_DIR`
speaking one line of text in, one line out. It does the job the design gave it
(a second launch raises the first instance instead of starting a rival timer)
and the job M0 handed it (global hotkeys, since `hotkey_manager` is dead under
Wayland).

**Command forwarding lives in `linux/runner/main.cc`, not in Dart.** A
keybinding fires the binary on every press; booting the Flutter engine just to
write one line to a socket measured **1.1s**, versus **0.01s** for the POSIX
path before `gtk_init`. `main()` in Dart only serves. If you add a command,
nothing in the C changes — it forwards whatever argument it is given.

Commands: `track <name>` (find-or-create a task by name and start it),
`countdown <duration> <name>`, `toggle`, `stop`, `status`, `show`, `ping`,
`quit`, `autostart [on|off]`. Replies say what happened
rather than "ok", because they land on the stdout of whatever ran the command.
An unknown command answers `error: unknown command "..."`, so a typo is
distinguishable from a dead socket.

`track` exists because there is no UI yet for creating tasks, and it is the
fastest way to exercise the whole stack end to end:

```bash
trackurtime track Chapter 3     # created and tracking Chapter 3
trackurtime status              # Chapter 3 — 00:00:09
trackurtime toggle              # paused
trackurtime countdown 25m Math  # tracking Math for 25m
trackurtime stop                # stopped
```

Durations accept `25m`, `90s`, `1h30m`, or a bare number meaning minutes.
`DurationSyntax` rejects trailing junk rather than guessing, because `25mx`
silently becoming 25 minutes is the kind of typo that only surfaces as wrong
data hours later.

Install the keybinding with `./tool/install_keybinding.sh` (`--uninstall` to
remove; it leaves any other custom keybindings alone). It points at the debug
bundle by default, so re-run it with the real path once packaging exists.

Two things the tests pin down, because both are how this breaks in the field:
a socket file left by `kill -9` must not make the app unlaunchable, so `bind`
probes for a live listener rather than trusting the file's existence; and a
handler that throws must still answer and leave the server running, because
this socket is the only working hotkey path.

## A wiring trap worth remembering

`timerControllerProvider` is a `FutureProvider`, not a `Provider`, and it must
stay that way. It used to be synchronous while watching two asynchronous
providers (settings and the idle monitor). Each of those resolving rebuilt it,
which ran `ref.onDispose(controller.dispose)` on a controller the tray and the
socket were still holding — mid-session. The symptom was a delayed, confusing
`Bad state: Cannot add new events after calling close` on whatever command came
next, several seconds after startup.

Awaiting the dependencies means the controller is built once, with real values.
`test/app/provider_wiring_test.dart` pins this down.

The general rule: anything outside the widget tree that holds a provider's
value — the tray, the socket handler — is holding something Riverpod believes
it may dispose. Either await the dependencies so no rebuild happens, or read it
fresh each time. A long-lived reference to a rebuildable provider is a bug.

## Verifying platform work

Unit tests cannot tell you whether an icon appeared or a popup rendered. Each
platform integration therefore has a way to check it for real, and every claim
in this file was checked that way rather than inferred:

| Concern | How it was verified |
|---|---|
| Idle | `dart run tool/check_platform.dart` prints the chosen monitor and live idle times |
| Tray | `RegisteredStatusNotifierItems` on `org.kde.StatusNotifierWatcher` lists our PID; the icon and menu were confirmed on screen |
| Hotkey | Pressing it. Registration success means nothing under Wayland |
| Socket | `trackurtime ping` → `pong`, and a second launch exiting instead of starting a rival |
| Notifications | `dbus-monitor --session "interface='org.freedesktop.Notifications',member='Notify'"` while a countdown elapses |
| Segments | `sqlite3 ~/.local/share/dev.dongtaes.trackurtime/trackurtime.sqlite` after a track/pause/stop cycle |

The last one is worth repeating after any change to the timer: a pause must
produce a closed `work` segment followed by an open `breakTime` one, not a
shorter `work` segment.

## Testing the UI

Widget tests must override `idleMonitorProvider`:

```dart
idleMonitorProvider.overrideWith((ref) async => const NoIdleMonitor()),
```

Without it the real monitor probes X11 and then D-Bus. That is platform I/O in
a widget test, and while it is outstanding `timerControllerProvider` has not
resolved, so the tracker shows a spinner — and `pumpAndSettle` waits on an
animation that never stops, failing ten minutes later with `pumpAndSettle
timed out` rather than anything that points at the cause.

For the same reason, resolve the controller before pumping the first frame
(`await container.read(timerControllerProvider.future)`), which is what `main`
does before `runApp`.

Do not assert an exact elapsed time in a widget test. Real time passes between
starting a session and pumping, so `00:25:00` is already `00:24:59`. Assert the
shape — that a countdown counts down rather than up.

## Reports

`weekReportProvider` watches `timerStateProvider`, so today's bar grows while a
session runs rather than waiting for it to be stopped.

Two decisions in there that look arbitrary and are not:

- **The week window steps a day at a time** instead of adding
  `Duration(days: 7)`. A week containing a DST change is 167 or 169 hours long,
  and a fixed arithmetic jump drifts the window off the local midnight
  boundary — the same trap invariant 5 exists to prevent.
- **The daily average divides by days actually tracked, not by seven.** A week
  with two days off would otherwise read as a collapse in effort rather than as
  a week with two days off.

The export writes one row per day-slice rather than one per session, so a
session crossing midnight appears under both dates and the file sums to the
same per-day totals the charts show. A spreadsheet grouped by date has to agree
with the app, or the export is worse than useless.

The day timeline's axis fits the week rather than running midnight to midnight.
Somebody who works 08:00–18:00 was spending two thirds of the strip on empty
night, which is exactly the width the fragmented afternoon the chart exists to
show needed. `TimelineWindow.forSlices` takes the earliest start and latest end
across the whole week, rounds out to whole hours and pads an hour each side.

Three things there are deliberate:

- **One window for the week, not one per day.** The same x has to mean the same
  clock time on Monday and on Tuesday, or the rows cannot be read against each
  other.
- **An outlier widens the axis rather than being clipped.** One 03:00 night
  makes the week's axis wider, which is true; a percentile clip would draw a
  session outside the range it claims to cover.
- **Labels are chosen against the measured width**, not fixed at
  `[0, 6, 12, 18, 24]`. `tickHoursAtMost` thins to a multiple of the step that
  still divides the span, so the labels stay on the geometry — the row spaces
  them evenly and would otherwise drift off the bars it names. Seven labels
  overflow at 411dp, which is a `RenderFlex` exception rather than a look.

Positions come from `minuteOfDay(slice.date, instant)`, anchored to the slice's
own local day. The old code measured `to.toLocal()` against *its* midnight, so a
slice running to midnight landed at 00:00 of the next day, `end <= start`, and it
was silently not drawn.

**Goals measure subtree totals**, not direct time, so a goal on Study is met by
time logged against Math — anything else would disagree with the chart directly
above it on the same screen. **Changing a target writes a new row** with a new
`activeFrom` instead of updating the old one, so a report for an earlier week
still shows what that week was actually measured against. Editing a target on
the same instant it was set does update in place, so fixing a typo does not
leave two rows behind.

## Crash recovery, and where the export goes

The recovery banner's third option finally exists. It asks **how long the
session actually ran**, not what time it ended: after a crash the user knows
"about two hours", not "16:41", and a length needs no date picker to
disambiguate a session that crossed midnight. A length longer than the session
has been open is refused — trimming shortens, and anything else invents time
that was never tracked.

The export now opens a save dialog (`file_selector`). Two things there are not
incidental:

- **A cancelled dialog writes nothing.** Quietly saving to the documents
  directory instead is how a file ends up where nobody looks for it.
- **A picker that fails falls back** to the documents directory and says so in
  the snackbar. The dialog is an XDG portal call, and on a desktop without the
  portal an export that silently does nothing is worse than one that lands
  somewhere predictable.

`saveLocationPickerProvider`, `exportWriterProvider` and
`fallbackExportDirectoryProvider` exist so all three paths are testable. The
writer seam earns its keep beyond the plugin: a real `writeAsString` completes
on the event loop a widget test does not run, so a test asserting on the
exported bytes without it is asserting on a race — it was one, and it failed
about half the time before the seam went in.

## Reordering and colours

Both were already in `TaskRepository` (`reorder`, `setColor`); only the UI was
missing. Reordering is **Move up / Move down within a sibling group**, not
drag-and-drop across the tree: `sortOrder` is only meaningful among siblings,
and a drag that can drop a task onto a different parent conflates reordering
with reparenting — which changes what rolls up into which total. The row is
handed its sibling ids rather than deriving them from the flattened list, and
a move at either end of a group is a disabled menu item rather than a no-op.

The colour picker is a fixed eight-colour palette, not a wheel. The colour is
rendered as a 12px dot in the tracker and as a bar in the reports, where an
arbitrary colour is either invisible against one theme or indistinguishable
from its neighbour. "No colour" is a separate action from Cancel: no colour is
the default and means inherit, so it has to stay reachable after a colour has
been set.

## Pomodoro on screen

The cycle always ran and notified; what it could not do was say, mid-break,
whether the break ends itself. `PomodoroPhase` answers that: phase name, the
phase countdown, and a dot per work phase in the run up to the long break.

`TimerUiState` gained `phaseRemaining`, `completedWorkPhases` and `manualPause`,
all read from the machine rather than tracked in the UI. `phaseRemaining` is
derived from the open segment and `TimerMachine.phaseLength` — the same value
`_advancePomodoro` measures against — so the countdown on screen cannot
disagree with the boundary the machine will act on, and a dropped tick costs a
late repaint rather than a phase ending at the wrong time.

`isOnPomodoroBreak` is deliberately not `isPaused`: a cycle break comes back on
its own and a manual pause does not, and that difference is the whole reason
someone does or does not walk away from the desk.

The mode picker (stopwatch / countdown / Pomodoro) sits above the task list, so
the mode is chosen before the task and survives a session ending. Countdown
asks for its target with `DurationSyntax` — the same parser the socket commands
use, rejecting `25mx` rather than reading it as 25 minutes. Cancelling that
dialog starts nothing at all; falling back to a stopwatch would track something
the user did not ask for. Editing the Pomodoro lengths invalidates
`timerSettingsProvider`, because the controller reads the config when it is
built.

## Keyboard shortcuts

`lib/ui/shortcuts.dart` binds them once, from the same `shortcutHelp` table the
`?` dialog renders, so the help and the bindings cannot drift apart.

Space · pause/resume — Ctrl+S · stop — Ctrl+N · new task — Ctrl+1/2/3 · sections
— Ctrl+←/→ · previous/next week — `?` · the list.

Three things there are load-bearing:

- **`AppShortcuts` sits inside the app's `Navigator`, not around it.** A dialog
  route is pushed above it, so typing "s" or a space into a task name reaches
  the text field instead of stopping the timer.
- **Week stepping is Ctrl+arrow, not bare arrows.** Bare arrows are directional
  focus traversal; taking them here would break keyboard navigation everywhere
  else in the window.
- **Space disables itself while a button holds focus**, so Tab-then-Space
  presses the focused control rather than toggling the timer. The check is
  `findAncestorStateOfType<State<ButtonStyleButton>>()` — the *widget* lookup
  needs an exact type, which is `OutlinedButton` or `FilledButton` and never
  `ButtonStyleButton`, so it would silently never match.

Empty states carry the same weight as the populated ones: the tracker with no
tasks offers a button that creates the first task *and starts it*, rather than
a zeroed clock over an empty picker, and an untracked week says so while still
drawing the empty chart — a chart of zeros reads as "no time logged", and no
chart at all reads as "this screen failed to load".

## Packaging

```bash
mkdir -p build/native_assets/linux && flutter build linux --release
./tool/package_deb.sh          # dist/trackurtime_0.1.0_amd64.deb
./tool/package_rpm.sh          # dist/trackurtime-0.1.0-1.x86_64.rpm
./tool/package_appimage.sh     # dist/TrackUrTime-0.1.0-x86_64.AppImage
./tool/verify_packages.sh      # extracts all three and asserts the layout
```

`rpmbuild` is required for the RPM (`sudo dnf install rpm-build`, or
`apt-get install rpm` on Debian/Ubuntu), and `appstreamcli` is required for
all three.

The deb and the rpm install exactly the same tree, and it is built once by
`tool/lib/stage_tree.sh`: `/opt/trackurtime` with a symlink at
`/usr/bin/trackurtime`, because the Flutter bundle requires its `data/` and
`lib/` directories to sit beside the binary and so cannot be split across
`/usr/bin` and `/usr/lib`. Two packagers each laying out their own copy of
that tree is how the two formats silently come to install different files.
The AppImage cannot share it — the format puts the bundle under `usr/bin`
beside an `AppRun`, with the desktop file and icon at the AppDir root — so it
shares only the asset renderers, and `verify_packages.sh` asserts the AppDir
layout rather than the native one.

`package_deb.sh` uses `ar` and `tar` rather than `dpkg-deb`, because a `.deb`
*is* an ar archive of three members in a fixed order, and requiring `dpkg`
would mean the Debian package could only be built on a Debian machine — this
is developed on Fedora, which has no `dpkg`. `package_rpm.sh` does shell out
to `rpmbuild`, because an RPM is a custom binary header plus a cpio payload
rather than three files in an archive.

**The rpm resolves its dependencies by soname, not by distribution package
name.** `libgtk-3.so.0` means the same thing on Fedora and on openSUSE, while
`libgtk-3-0` is a Debian name that resolves nowhere else — and that is the
whole reason an rpm built on the Ubuntu runner installs on Fedora. Four
things in the generated spec are load-bearing, and all four were found by
building and installing the package rather than by reading documentation:

- **`libXss.so.1` and `libX11.so.6` are declared by hand.** The X11 idle
  monitor `dlopen`s them, so they appear in no `NEEDED` entry and the
  automatic dependency generator cannot see them. Without those two lines the
  package installs cleanly and idle detection silently does nothing.
- **`%global __requires_exclude` drops `libjvm.so`**, which `libdartjni.so`
  declares as `NEEDED` and which no desktop Fedora can satisfy. Left in, the
  package refuses to install at all.
- **`%global __provides_exclude_from ^/opt/trackurtime/.*$`** stops the
  bundle advertising its private copy of Flutter to the whole system, where
  another package could come to depend on it.
- **`%global __os_install_post %{nil}`** disables Fedora's `brp-*` scripts.
  The interesting one is `brp-strip`, which would strip the bundled `.so`
  files: the rpm would then no longer ship the same bytes as the deb, which
  is the one thing a shared `stage_tree` exists to guarantee.

`Release:` is a bare `1` with **no `%{?dist}`**. The conventional dist tag
expands to the *build host's* distribution — `.fc42` here, nothing at all on
the Ubuntu runner — so the same source would produce differently-named
packages depending on where it was built, and the name would claim a
distribution the package is not actually specific to.

Both native packages are byte-reproducible: the tar calls pin sort order,
ownership and mtime, and the spec pins the header's build time and the
payload mtimes to `SOURCE_DATE_EPOCH` (taken from the changelog's own date)
with a fixed `_buildhost`. Checked, not assumed — building both twice and
comparing `sha256sum` gives identical digests.

`package_appimage.sh` downloads `appimagetool` to `build/tools` on first run
and falls back to `--appimage-extract` when FUSE is unavailable, which is the
normal case in a container and on CI.

`CHANGELOG.md` is the single source for release notes: the AppStream
`<releases>` block, the rpm `%changelog` and the GitHub Release body all come
from it. Maintaining three copies of the same notes guarantees they disagree,
and a version with no changelog section fails the build rather than shipping
empty notes.

**`appstreamcli` is required, and packaging fails without it.** That is
deliberate. A malformed metainfo file does not break the install — the app
just never appears in a software centre — so it is a failure with no symptom
anywhere near where it is introduced. The validator used to return 0 when it
was absent, and a metainfo of literally `<component><id>unclosed` built a
`.deb` and passed the whole verifier. A validator that cannot validate has
not validated, and the same rule now applies to the verifier.

Structural checks are what `./tool/verify_packages.sh` is for, and it belongs
in the "Verifying platform work" table above: it extracts each artifact and
asserts, on the real bytes, the things that would actually break an install —
the archive's own ownership and modes rather than an extracted copy's, member
order, the declared sonames, the icon sizes, the metainfo. It is a harness,
so it runs every check and reports all the failures rather than aborting at
the first.

It is still not a substitute for launching the thing. Install the packaged
binary and run it before tagging — that is how the `quit` bug was found, and
the AppImage was checked the same way: run it, `trackurtime ping` → `pong`,
`trackurtime quit`.

Pushing a `v*` tag runs `.github/workflows/release.yml`. Nothing runs on an
ordinary push: the job holds a token that can publish a release. It builds on
**ubuntu-22.04**, not `ubuntu-latest` — the runner's glibc is the floor for
every artifact, and 2.35 covers Debian 12 and Fedora 36+, where 24.04's 2.38
would fail to start with an error that reads like a corrupt download. Flutter
is pinned to 3.47.1 for the same reason a floating channel is not
reproducible. `tool/check_release_version.sh` gates the whole thing before
anything is built: the tag must equal `v` plus the `pubspec.yaml` version and
that version must have changelog notes, because a `v0.2.0` tag shipping
`trackurtime_0.1.0_amd64.deb` is not noticed until somebody reports a bug
against the wrong build. Then `flutter analyze`, `flutter test`,
all three packages, `verify_packages.sh` as a gate, and the artifacts
attached to a GitHub Release whose body is that version's changelog section.

```bash
# Bump pubspec.yaml, add the CHANGELOG section, prove it locally, then:
git tag v0.2.0 && git push origin v0.2.0
```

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
