# What is still unverified, and how to verify it

Everything else in this project was checked against the running thing rather
than inferred — the table at the end of `CLAUDE.md` records how. Three claims
have not been, because none of them can be checked from a single machine with
no live Supabase project and no Cinnamon session. This file is the procedure
for each, written so that the checks produce evidence rather than a feeling.

The rule they all share: a check that cannot fail is not a check. Each step
below says what a pass looks like *and* what the failure it is hunting for
would look like, because a sync cycle that silently does nothing and a sync
cycle that works both end with a green tick.

## 1. A cycle actually pulls and pushes

RLS is proven. What is not proven is that a row created on one device appears
on the other — the engine has only ever run against `FakeRemote`.

You need two installs of a build made *with* the credentials. A build without
them sets `syncIsConfigured` false and the settings screen says so, which is a
supported build and not this test:

```bash
flutter build linux --release \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable key>
```

The APK is built the same way. The published release already carries the
credentials if the repository secrets were set; check before rebuilding.

Confirm the schema is actually applied first — `supabase/schema.sql` is run by
hand, and an unapplied schema fails as a permission error rather than as a
missing table:

```sql
select table_name from information_schema.tables
 where table_schema = 'public'
 order by table_name;              -- goals, segments, sessions, tasks
```

Then, on device A signed in as account 1:

1. Create a task, track it, pause, stop. That writes a task, a session, and
   three segments — `work → breakTime → work`, which is invariant 3.
2. Settings shows pending rows fall to zero and a fresh "last synced". Zero
   pending is necessary and not sufficient: **a push of nothing also ends at
   zero.** Check the server:

```sql
select id, name, updated_at, server_updated_at from tasks order by server_updated_at desc limit 5;
select count(*) from segments;
```

3. On device B signed in as the *same* account, sync and confirm the task, the
   session and all three segments arrive — segments especially, because they
   are the child that the "no foreign keys on the server" note exists for.
4. Rename the task on B, sync B, then sync A. A takes the new name. Then do it
   the other way. This is the leg that a broken cursor still passes in one
   direction, which is why it has to be run both ways.

The cursor itself is the thing most likely to be quietly wrong, and the
symptom is "sync works once and never again". Read it directly:

```bash
sqlite3 ~/.local/share/dev.dongtaes.trackurtime/trackurtime.sqlite \
  "select key, value from settings where key like 'sync_cursor_%';"
```

```bash
adb shell run-as dev.dongtaes.trackurtime \
  sqlite3 files/trackurtime.sqlite \
  "select key, value from settings where key like 'sync_cursor_%';"
```

Four rows, one per table, each a millisecond epoch that advances after a pull
that carried rows and stays put after one that did not. A cursor that never
moves means the pull is reading nothing; a cursor ahead of every row means it
was advanced past a page that failed to apply.

Two failures worth causing on purpose, since both are handled in code that has
never been exercised against a real server:

- **Offline.** Pull the network, make an edit, sync. The rows stay dirty, the
  cursor stays put, the app reports the failure and does not enter an error
  state. Reconnect; the next cycle carries them.
- **Expired credentials.** `SyncAuthException` is the one exception that
  rethrows — the scheduler stops and `onAuthFailure` signs out, so the
  sign-in button comes back. Revoke the session in the Supabase dashboard
  (Authentication → Sessions) and wait for a scheduled tick rather than
  pressing sync, because the scheduled path is the one that must not swallow
  it silently.

And the trigger that makes last-write-wins work, which no client test can
reach:

```sql
update tasks set name = 'x', updated_at = 1 where id = '<id>';
select name from tasks where id = '<id>';   -- unchanged
```

## 2. Two-account read isolation

The other half of the RLS check. Policies existing is not the same as policies
being enforced on the path the app actually takes, and the publishable key
ships in the binary, so this is the only thing standing between two accounts.

Sign in as account 2 in the same project on a second device or a fresh
profile, and confirm account 1's rows are invisible — in the app, and then
directly, because the app showing nothing could equally mean the pull failed:

```sql
-- as account 2, in the SQL editor's impersonation mode or from a client
-- holding account 2's token, never as the service role:
select count(*) from tasks;      -- only account 2's rows
```

The service role bypasses every policy, so a count run as the dashboard's
default role proves nothing at all. This is the single step this check exists
for.

Then the write side: have account 2 attempt to update a task id belonging to
account 1. It must fail or affect zero rows rather than succeed.

Confirm too that `user_id` defaults correctly — the column is
`default auth.uid()` and the client does not send it, so a row arriving with a
null or wrong owner would be invisible to its own author on the next pull:

```sql
select distinct user_id from tasks;
```

## 3. The Cinnamon/X11 half of the M0 spike

Everything in the M0 findings was observed on GNOME 48 / Wayland, Fedora 42.
Three of them could go either way under Cinnamon on X11, and two would flip in
the app's favour:

- **The tray host.** Cinnamon ships an SNI host of its own, so the GNOME
  problem — no host owning `org.kde.StatusNotifierWatcher` until an extension
  is enabled and the shell restarted — should not exist. Check the bus before
  anything else, the same way the spike does:

```bash
busctl --user list | grep StatusNotifierWatcher
busctl --user get-property org.kde.StatusNotifierWatcher \
  /StatusNotifierWatcher org.kde.StatusNotifierWatcher \
  RegisteredStatusNotifierItems
```

  Our PID must appear in that list, and the icon must appear on screen. The
  two are separate claims: registration succeeding while nothing renders is
  exactly the GNOME failure.

- **`setTitle` beside the icon.** Never visually confirmed anywhere. The
  design's tooltip became `setTitle` because `setToolTip` throws
  `MissingPluginException` on Linux; whether Cinnamon renders that label at
  all decides whether the running task is visible without opening the menu.
  If it is not rendered, nothing breaks — the first menu item already carries
  the task and elapsed time — but the note in `CLAUDE.md` should say so.

- **`hotkey_manager`.** This is the one that should work here and does not
  under Wayland. It wraps keybinder-3.0, which grabs keys with X11
  `XGrabKey`; under X11 that grab is real. **Registration reporting success
  means nothing** — that is the whole trap the Wayland finding recorded. The
  only check is pressing the key and watching the timer toggle.

  If it works, the X11 path behind the existing interface is live and the
  desktop keybinding becomes the fallback rather than the primary path. The
  socket stays either way; it is needed for single-instance regardless.

- **Idle.** `createIdleMonitor()` tries X11, then Mutter, then the no-op.
  Under Cinnamon the X11 probe should win, which is the implementation that
  has had the least exercise:

```bash
dart run tool/check_platform.dart
```

  It prints the chosen monitor and live idle times. Leave the machine alone
  and watch the number climb; touch the mouse and watch it reset. A monitor
  that reports support and then returns a frozen value is worse than none,
  which is why `MutterIdleMonitor.create()` probes before returning — confirm
  the X11 one is not doing the frozen thing.

Record whatever comes back in the M0 section of `CLAUDE.md`, including the
findings that turn out not to apply. "Cinnamon has an SNI host so the GNOME
extension problem does not arise" is worth as much as the original finding.
