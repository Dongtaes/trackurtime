# Multi-device sync: Supabase, local-first, one timer per account

Status: approved, not yet implemented
Date: 2026-09-02

## What exists today

The schema has been sync-ready since M1 and has never been exercised.
`SyncColumns` puts `id` (UUIDv7), `createdAt`, `updatedAt`, a `deletedAt`
tombstone, a `dirty` flag defaulting to true, and a `deviceId` on Tasks,
Sessions, Segments and Goals. Every repository write already stamps
`updatedAt` and sets `dirty`; every delete is a tombstone. `deviceId` is
declared and never written. `Settings` deliberately carries no sync
columns.

So the push side needs no retrofit and no migration. What is missing is
the engine, the remote schema, auth, and an answer for the one row that
last-write-wins cannot resolve: the running timer.

## Decisions taken before the design

Each of these closed a real fork; they are recorded because the design
below only makes sense against them.

| Question | Decision | Rejected |
|---|---|---|
| Backend | Supabase as the design doc specifies | Anonymous device pairing; a backend-free LAN/file sync |
| Two devices tracking | One timer per account, enforced by a lease | One timer per device; a prompt on takeover |
| Cadence | Push on change, poll periodically, Realtime on the lease row only | Poll-only; Realtime on every table |
| First sign-in | Upload and merge everything; accept duplicate task trees | Name-based de-duplication; one device seeds, the other adopts |
| Settings | Stay device-local | Splitting preferences out; syncing all settings |
| Auth | Email OTP only | Email + Google OAuth; email + password |

Google OAuth is deliberately deferred rather than dropped. It is additive
to `sync/auth.dart` and touches nothing else, but on Linux it needs a
loopback listener or a custom URI scheme registered in the `.desktop`
file plus PKCE — real work in a place that is awkward to test, for a
convenience.

## Approach: row-state, not an oplog

The engine pushes rows where `dirty = 1` and pulls rows changed since a
cursor, resolving per row by last-write-wins on `updatedAt`. It uses the
columns that already exist and leaves every repository untouched.

The alternative — an outbox where each write appends an op, giving
field-level merge — buys precision this app cannot spend. Sessions and
segments are append-mostly and immutable once closed, so the whole
conflict surface is tasks and goals: a rename racing a recolour on the
same row within the same sync window. Row-level LWW loses one of those
two edits. An oplog would change every write path and add a migration to
prevent it.

Off-the-shelf offline kits (PowerSync and similar) were rejected for
owning the database lifecycle the drift schema already defines, and for
not solving the lease anyway.

## Architecture

```
lib/data/sync/
  sync_engine.dart      the push/pull/cursor cycle; names no table
  sync_adapter.dart     per-table: remote name, toJson, fromJson
  remote.dart           interface: selectSince, upsert, lease operations
  supabase_remote.dart  the only file that imports supabase_flutter
  lease.dart            active-timer lease client and takeover handling
  auth.dart             OTP sign-in, session restore, sign-out
```

`remote.dart` being an interface is the point: a `FakeRemote` gives real
push, pull and conflict tests with no network, the same seam that
`exportWriterProvider` earns its keep with. `core/` is untouched, as it
must be — nothing here belongs above the data layer.

The engine is driven from `app/` by a provider. Per the wiring trap in
CLAUDE.md, that provider awaits its dependencies rather than resolving
them synchronously: the tray, the socket handler and the mobile shell
will hold a long-lived reference to the engine, and a rebuild would
dispose one mid-cycle.

## The remote schema

Four tables mirroring the drift ones, plus `user_id uuid not null default
auth.uid()` and RLS `using (user_id = auth.uid())` on every one. The anon
key ships in the client; the service key never does.

Two columns that do not exist locally:

### `server_updated_at`, and why the pull cursor uses it

A `timestamptz default now()`, maintained by a trigger, and the pull
cursor reads this column — never the client-written `updated_at`.

A phone whose clock is forty seconds fast writes rows stamped in the
desktop's future. Cursored on client time, the desktop advances past them
on its next pull and never reads them again: silent, permanent, one-way
data loss that no error surfaces. Client `updated_at` stays, but only as
the input to last-write-wins.

### Last-write-wins enforced in Postgres

A `before update` trigger skips the write when `new.updated_at <=
old.updated_at`. Without it, a push that stalls in flight can land after
a newer row and overwrite it. Last-write-wins means newest-timestamp
wins, not last-to-arrive wins, and only the server can tell the
difference.

Tombstoned rows sync like any other. Nothing is hard-deleted server-side
either, so invariant 4 holds end to end.

## The sync cycle

One cycle, always in this order.

**Pull first, then push.** Reversed, the push uploads rows the pull is
about to conflict with, doubling round trips and making the local
resolution decision on stale input.

- **Pull.** Per table, `select * where server_updated_at > cursor order by
  server_updated_at`, paged. Insert if absent; overwrite if
  `remote.updatedAt > local.updatedAt`; drop otherwise. An applied row is
  written with `dirty = false` — it came from the server and is not owed
  back. A local row that is dirty and newer survives untouched and goes
  out in the push.
- **Cursor.** The largest `server_updated_at` actually applied, per
  table, in the local `Settings` table — device-local, which is exactly
  right, since it is this device's read position. Advanced only after the
  page commits, so a crash mid-pull re-reads a page rather than skipping
  one. Apply must therefore be idempotent, which row-state LWW is for
  free.
- **Push.** `where dirty = 1` per table, batched upsert. `dirty` is
  cleared `where id = ? and updated_at = ?` — the exact value pushed. The
  naive `dirty = false` swallows an edit made while the push was in
  flight, forever. A row that cannot be cleared stays dirty and ships
  next cycle.
- **Table order** is tasks → sessions → segments → goals on both legs, so
  a foreign key never arrives before its parent. Locally this matters:
  `PRAGMA foreign_keys = ON`. A child whose parent is still missing is
  retried next cycle rather than dropped.

**Triggers.** Push debounced ~2s after a local write. Pull on app start,
on foreground or window-show, and every five minutes while running. Both
legs on an explicit "Sync now".

**Cycles never overlap.** One in-flight future; a second request coalesces
into it. Two concurrent cycles race on the cursor.

## The active-timer lease

`active_timer(user_id pk, device_id, session_id, task_id, started_at,
updated_at)` — one row per user, under the same LWW trigger as everything
else. Both devices subscribe to Supabase Realtime on that row alone. It
is the only thing here that needs low latency; a minute of staleness
costs nothing on any other table, and a websocket carrying every row
costs a phone battery.

- **Starting a session claims the lease unconditionally**, writing this
  device's id, the session id and the start instant. The decision was
  auto-stop, so there is no negotiation and no "held" error path.
- **Stopping clears the holder** — `device_id` and `session_id` go null.
  The row persists; nothing is hard-deleted here either.
- **No heartbeat and no TTL.** A device that dies holding the lease
  strands nothing, because a takeover is always permitted. A lease
  reclaimable only after a timeout would add a clock, a wait and a
  failure mode to defend against a case that cannot arise.

What the losing device does splits by whether it was online.

**Online takeover.** Realtime delivers the row within seconds. The local
session closes with `endedAt = lease.startedAt` and its open segment
closes at the same instant — exactly abutting the winner, so the day's
total is unchanged and no overlap exists. A snackbar says tracking moved
to the other device. Silent is wrong: an elapsed clock dropping to zero
with no explanation reads as a crash.

**Reconnect after offline.** The desktop tracked three hours while the
phone also tracked. Trimming silently would delete real work, so this
does not auto-resolve. It raises the same kind of banner crash recovery
already uses — keep both, trim this one, or discard this one — with both
ranges named. Both sessions are already real rows; the user decides which
is true. Reusing the recovery banner's shape means its third option, "how
long did it actually run", comes for free.

The rule that makes both cases safe: **a device only ever edits its own
session.** It never reaches across to close the winner's row.

## Auth and lifecycle

Email OTP only. `sync/auth.dart` wraps three operations: `signIn(email)`
sends the code, `verify(email, code)` returns a session, `signOut()` ends
it. The Supabase session persists across launches.

- **Signed out is the default and fully functional.** Tracking, tray,
  notifications and reports behave exactly as they do today; sync is a
  sign-in form on the settings screen. This is not a degraded mode.
- **Sign-out does not delete local data.** It stops the engine and drops
  the cursors, and leaves every row as it stands. Wiping on sign-out
  makes a mistyped tap destructive.
- **A stable `device_id`**, UUIDv7, minted at first run into local
  `Settings`, alongside a human-readable device name for the takeover
  message. `SyncColumns.deviceId` finally gets written.
- **First sign-in uploads everything.** Rows default to `dirty = true`,
  so the first push is the whole database and the first pull is the other
  device's. Two devices that both have a task named "Math" end up with
  two tasks named "Math", because their ids differ. That is the accepted
  cost of not building a one-shot id-rewriting merge that would be hard
  to keep tested.

## Errors

- **Offline is not an error state.** A failed cycle logs, keeps the
  cursor, leaves rows dirty and retries on the next trigger with backoff.
  A local write is never blocked, under any condition.
- **Auth expiry** surfaces as "signed out, sign in again", not as a sync
  failure. The engine stops rather than retrying a doomed request.
- **A row that repeatedly fails to apply** — a foreign key that never
  arrives — is logged and skipped after several cycles rather than
  wedging the cursor forever.
- **Sync status is visible** in settings: last successful sync, pending
  row count, current error. A sync engine that cannot be seen cannot be
  trusted.

## Testing

All engine tests run against `FakeRemote` with a fake clock. No network
in the suite.

| What | Pinned by |
|---|---|
| LWW | Two writes to one row; the older loses regardless of arrival order |
| Cursor | A crash mid-pull re-reads the page; applying twice changes nothing |
| Dirty race | An edit during an in-flight push stays dirty and ships next cycle |
| FK order | A segment arriving before its session is retried, not dropped |
| Tombstones | A delete propagates and is not resurrected by the next pull |
| Lease, online | Takeover closes the local session at the winner's start; day totals unchanged |
| Lease, offline | An overlap raises the banner and edits nothing on its own |
| Clock skew | A device forty seconds fast is still pulled by the other |

Two things unit tests cannot answer, so they get the same treatment as
every other platform integration in this project — checked, not inferred:

| Concern | How to verify |
|---|---|
| RLS | A second account's rows are invisible to the first, checked against the live project with two sessions |
| Realtime lease | Start on the emulator with the desktop tracking; the desktop stops within seconds, and `sqlite3` on both shows abutting sessions with no overlap |

## Out of scope

Google OAuth, per-field merge, syncing settings, sharing data between
users, and any web client. Each is additive to this design rather than a
change to it.
