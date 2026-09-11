-- supabase/schema.sql
-- Run once against the project. Every table mirrors the drift schema in
-- lib/data/db/tables.dart, plus user_id and server_updated_at.

create extension if not exists "pgcrypto";

-- The server's own clock. The pull cursor reads this and never the
-- client-written updated_at: a device with a skewed clock would otherwise
-- write rows that sort before another device's cursor and are never read.
create or replace function touch_server_updated_at()
returns trigger language plpgsql as $$
begin
  new.server_updated_at := now();
  return new;
end $$;

-- Last-write-wins, decided by timestamp rather than by arrival order. A
-- push that stalls in flight must not overwrite a newer row that landed
-- while it was away.
create or replace function skip_older_writes()
returns trigger language plpgsql as $$
begin
  if new.updated_at <= old.updated_at then
    return null;
  end if;
  return new;
end $$;

create table if not exists tasks (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  parent_id uuid,
  name text not null,
  color bigint,
  icon text,
  archived boolean not null default false,
  sort_order bigint not null default 0,
  server_updated_at timestamptz not null default now()
);

create table if not exists sessions (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  task_id uuid not null,
  mode text not null,
  started_at bigint not null,
  ended_at bigint,
  target_seconds bigint,
  note text,
  server_updated_at timestamptz not null default now()
);

create table if not exists segments (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  session_id uuid not null,
  kind text not null,
  started_at bigint not null,
  ended_at bigint,
  server_updated_at timestamptz not null default now()
);

create table if not exists goals (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users(id),
  created_at bigint not null,
  updated_at bigint not null,
  deleted_at bigint,
  device_id text,
  task_id uuid not null,
  period text not null default 'week',
  target_seconds bigint not null,
  active_from bigint not null,
  server_updated_at timestamptz not null default now()
);

-- No foreign keys between these tables on the server. A child can arrive
-- in a page before its parent, and rejecting it would wedge the cursor;
-- the client enforces the relationship, where PRAGMA foreign_keys is on.

do $$
declare t text;
begin
  foreach t in array array['tasks', 'sessions', 'segments', 'goals'] loop
    execute format('alter table %I enable row level security', t);
    execute format(
      'create policy %I on %I for all using (user_id = auth.uid()) '
      'with check (user_id = auth.uid())', t || '_own_rows', t);
    execute format(
      'create trigger %I before insert or update on %I '
      'for each row execute function touch_server_updated_at()',
      t || '_touch', t);
    execute format(
      'create trigger %I before update on %I '
      'for each row execute function skip_older_writes()',
      t || '_lww', t);
    execute format(
      'create index %I on %I (user_id, server_updated_at)',
      t || '_cursor_idx', t);
  end loop;
end $$;
