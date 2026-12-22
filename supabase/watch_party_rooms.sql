-- AnimeDesktop · watch party rooms, live state and host rules
-- Run this in Supabase → SQL Editor after accounts.sql and watch_party.sql.
-- Safe to run again: every table change, function and policy is idempotent.
--
-- A room is a row in party_rooms: which anime season and episode, who hosts,
-- whether it is live / scheduled / ended, and where playback is. The host
-- publishes playback through party_set_playback(); each joined client sends a
-- heartbeat through party_heartbeat(); guests poll the room and follow.
--
-- Identity comes from Supabase Auth: every function reads auth.uid() and no
-- caller-supplied profile id is trusted. Reads are limited to public rooms and
-- rooms the caller belongs to; every write goes through the RPCs below, with
-- direct table writes revoked.

-- Rooms ----------------------------------------------------------------------
-- The shared room row. Everything else (members, chat, reactions) hangs off
-- its short code.
create table if not exists public.party_rooms (
  code           text        primary key
                               check (char_length(code) between 3 and 32),
  name           text        not null
                               check (char_length(name) between 1 and 80),
  visibility     text        not null default 'public'
                               check (visibility in ('public', 'code')),
  host_profile_id text       not null
                               check (char_length(host_profile_id) between 1 and 64),
  host_name      text        not null
                               check (char_length(host_name) between 1 and 40),
  anime_id       integer     not null,
  anime_title    text        not null default '',
  cover_url      text        not null default '',
  episode        integer     not null default 1 check (episode >= 1),
  position_ms    bigint      not null default 0,
  playing        boolean     not null default false,
  state_at       timestamptz not null default now(),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

-- Columns added to the original tables -------------------------------------
alter table public.party_rooms
  add column if not exists created_at    timestamptz not null default now();
alter table public.party_rooms
  add column if not exists status        text        not null default 'live';
alter table public.party_rooms
  add column if not exists start_at      timestamptz;
alter table public.party_rooms
  add column if not exists ended_at      timestamptz;
alter table public.party_rooms
  add column if not exists episode_total integer;

-- started_at is when the host actually started the shared stream. Until it is
-- set, everyone (host included) sees the blurred waiting stage. The column is
-- added once; rooms that were already live before this rule count as started.
do $$
begin
  if not exists (
    select 1
      from information_schema.columns
     where table_schema = 'public'
       and table_name = 'party_rooms'
       and column_name = 'started_at'
  ) then
    alter table public.party_rooms
      add column started_at timestamptz;
    update public.party_rooms
       set started_at = coalesce(state_at, created_at, now())
     where status = 'live';
  end if;
end
$$;

alter table public.party_members
  add column if not exists role      text        not null default 'guest';
alter table public.party_members
  add column if not exists joined_at timestamptz not null default now();
alter table public.party_members
  add column if not exists typing_at timestamptz;

alter table public.party_messages
  add column if not exists system boolean not null default false;

do $$
begin
  if not exists (
    select 1 from pg_constraint
     where conname = 'party_rooms_status_check'
       and conrelid = 'public.party_rooms'::regclass
  ) then
    alter table public.party_rooms
      add constraint party_rooms_status_check
      check (status in ('live', 'scheduled', 'ended'));
  end if;
end
$$;

create index if not exists party_rooms_public_status_idx
  on public.party_rooms (visibility, status, updated_at desc);

-- One active room per person -------------------------------------------------
-- A host can hold only one live or scheduled room at a time. Older rows may
-- already have duplicates, so keep the most recently updated room and retire
-- the rest before adding the unique index that enforces the rule.
do $$
declare
  v_code text;
begin
  for v_code in
    select code
      from (
        select code,
               row_number() over (
                 partition by host_profile_id
                 order by updated_at desc, created_at desc
               ) as rn
          from public.party_rooms
         where status <> 'ended'
      ) ranked
     where rn > 1
  loop
    delete from public.party_messages  where room = v_code;
    delete from public.party_reactions where room = v_code;
    update public.party_rooms
       set status     = 'ended',
           ended_at   = coalesce(ended_at, now()),
           playing    = false,
           updated_at = now()
     where code = v_code;
  end loop;
end
$$;

create unique index if not exists party_rooms_one_active_per_host_idx
  on public.party_rooms (host_profile_id)
  where status <> 'ended';

-- Rows written before auth-based ownership used caller-supplied ids such as
-- 'u:name', which no verified auth.uid() can own. Remove them once so the
-- policies below never expose orphaned data.
delete from public.party_reactions
 where profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
delete from public.party_messages
 where profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   and profile_id <> 'system';
delete from public.party_members
 where profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
delete from public.party_reactions
 where room in (
   select code from public.party_rooms
    where host_profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 );
delete from public.party_messages
 where room in (
   select code from public.party_rooms
    where host_profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 );
delete from public.party_members
 where room in (
   select code from public.party_rooms
    where host_profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 );
delete from public.party_rooms
 where host_profile_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';

-- One emoji reaction is a small append-only row; every client polls new ids.
create table if not exists public.party_reactions (
  id           bigint generated by default as identity primary key,
  room         text        not null check (char_length(room) between 3 and 32),
  profile_id   text        not null check (char_length(profile_id) between 1 and 64),
  display_name text        not null default '' check (char_length(display_name) <= 40),
  emoji        text        not null check (char_length(emoji) between 1 and 8),
  created_at   timestamptz not null default now()
);

create index if not exists party_reactions_room_id_idx
  on public.party_reactions (room, id);

-- Row-level security ---------------------------------------------------------
-- Membership is checked through a security-definer helper so a policy on
-- party_members does not recurse into itself.

create or replace function public.party_is_member(p_room text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
      from public.party_members m
     where m.room = p_room
       and m.profile_id = auth.uid()::text
  );
$$;

revoke all on function public.party_is_member(text) from public;
grant execute on function public.party_is_member(text) to authenticated;

alter table public.party_rooms     enable row level security;
alter table public.party_members   enable row level security;
alter table public.party_messages  enable row level security;
alter table public.party_reactions enable row level security;

-- Remove every old policy name, including the pre-auth open ones.
drop policy if exists party_rooms_read     on public.party_rooms;
drop policy if exists party_rooms_insert   on public.party_rooms;
drop policy if exists party_rooms_update   on public.party_rooms;
drop policy if exists party_rooms_delete   on public.party_rooms;
drop policy if exists party_members_read   on public.party_members;
drop policy if exists party_members_write  on public.party_members;
drop policy if exists party_members_update on public.party_members;
drop policy if exists party_members_delete on public.party_members;
drop policy if exists party_messages_read  on public.party_messages;
drop policy if exists party_messages_insert on public.party_messages;
drop policy if exists party_reactions_read on public.party_reactions;

-- Public rooms are listed for everyone; private (''code'') rooms are visible
-- only to their members. Joining a private room goes through party_join().
create policy party_rooms_read on public.party_rooms
  for select to authenticated using (
    visibility = 'public' or public.party_is_member(code)
  );

-- Members of a room can see who is in it.
create policy party_members_read on public.party_members
  for select to authenticated using (public.party_is_member(room));

-- Members read the last 24 hours of chat; nobody reads a room they are not in.
create policy party_messages_read on public.party_messages
  for select to authenticated using (
    created_at > now() - interval '24 hours'
    and public.party_is_member(room)
  );

create policy party_reactions_read on public.party_reactions
  for select to authenticated using (public.party_is_member(room));

-- Table privileges: the public key gets nothing, signed-in users read only,
-- and every write goes through the RPCs below.
revoke all on public.party_rooms, public.party_members,
              public.party_messages, public.party_reactions
  from anon, authenticated;
grant select on public.party_rooms, public.party_members,
                public.party_messages, public.party_reactions
  to authenticated;

-- Drop the old caller-supplied-id signatures so they cannot be called. ------
drop function if exists public.party_join(text, text, text, text, boolean);
drop function if exists public.party_leave(text, text);
drop function if exists public.party_heartbeat(text, text, boolean, boolean, text);
drop function if exists public.party_set_playback(text, text, bigint, boolean, integer);
drop function if exists public.party_go_live(text, text);
drop function if exists public.party_set_episode(text, text, integer);
drop function if exists public.party_set_visibility(text, text, text);
drop function if exists public.party_set_start(text, text, timestamptz);
drop function if exists public.party_end_room(text, text);
drop function if exists public.party_transfer_host(text, text, text);
drop function if exists public.party_remove_member(text, text, text);
drop function if exists public.party_send_reaction(text, text, text);

drop function if exists public.party_create_room(
  text, text, text, integer, text, text, integer, integer, timestamptz, text
);
drop function if exists public.party_join(text, text, text);
drop function if exists public.party_leave(text);
drop function if exists public.party_heartbeat(text, boolean, boolean, text);
drop function if exists public.party_set_playback(text, bigint, boolean, integer);
drop function if exists public.party_go_live(text);
drop function if exists public.party_set_episode(text, integer);
drop function if exists public.party_set_visibility(text, text);
drop function if exists public.party_set_start(text, timestamptz);
drop function if exists public.party_end_room(text);
drop function if exists public.party_transfer_host(text, text);
drop function if exists public.party_remove_member(text, text);
drop function if exists public.party_send_message(text, text);
drop function if exists public.party_send_reaction(text, text);
drop function if exists public.party_member_counts(text[], boolean);

-- Internal helper: server-written system line in the chat log. -------------
create or replace function public.party_add_system(p_room text, p_text text)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.party_messages
    (room, profile_id, display_name, avatar_url, body, system)
  values
    (p_room, 'system', 'Watch party', '',
     left(coalesce(p_text, 'Room update'), 1000), true);
$$;

revoke all on function public.party_add_system(text, text)
  from public, anon, authenticated;

-- Create a room as the signed-in caller. Returns 'taken' when the random code
-- is already used so the app can pick another one. ---------------------------
create or replace function public.party_create_room(
  p_code          text,
  p_name          text,
  p_visibility    text,
  p_anime_id      integer,
  p_anime_title   text,
  p_cover_url     text,
  p_episode       integer,
  p_episode_total integer,
  p_start_at      timestamptz,
  p_display_name  text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_name text := btrim(coalesce(p_display_name, ''));
  v_code text := lower(btrim(coalesce(p_code, '')));
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;
  -- Serialize creates from separate devices/sessions for the same account.
  -- The partial unique index below remains the final invariant guard.
  perform pg_advisory_xact_lock(hashtextextended(v_uid, 0));
  if v_code !~ '^[a-z0-9-]{6,32}$' then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  if coalesce(p_visibility, '') not in ('public', 'code') then
    return jsonb_build_object('ok', false, 'error', 'bad_visibility');
  end if;
  if p_anime_id is null then
    return jsonb_build_object('ok', false, 'error', 'bad_anime');
  end if;
  if p_start_at is not null and p_start_at <= now() then
    return jsonb_build_object('ok', false, 'error', 'past');
  end if;
  if v_name = '' then v_name := 'Host'; end if;
  v_name := left(v_name, 40);

  begin
    -- One active room per person: creating a new room ends every room this
    -- account still hosts (live or scheduled, on this or another device) and
    -- clears that room's chat and reactions, matching party_end_room(). This
    -- sits inside the insert's exception block so a taken code rolls the
    -- previous room back to active before the client retries.
    delete from public.party_messages
     where room in (
       select code from public.party_rooms
        where host_profile_id = v_uid
          and status <> 'ended'
          and code <> v_code
     );
    delete from public.party_reactions
     where room in (
       select code from public.party_rooms
        where host_profile_id = v_uid
          and status <> 'ended'
          and code <> v_code
     );
    update public.party_members m
       set typing_at = null
      from public.party_rooms r
     where m.room = r.code
       and r.host_profile_id = v_uid
       and r.status <> 'ended'
       and r.code <> v_code;
    update public.party_rooms
       set status     = 'ended',
           ended_at   = now(),
           playing    = false,
           updated_at = now()
     where host_profile_id = v_uid
       and status <> 'ended'
       and code <> v_code;

    insert into public.party_rooms
      (code, name, visibility, host_profile_id, host_name, anime_id,
       anime_title, cover_url, episode, episode_total, position_ms, playing,
       state_at, created_at, updated_at, status, start_at, started_at)
    values
      (v_code,
       left(coalesce(nullif(btrim(p_name), ''), 'Watch party'), 80),
       p_visibility, v_uid, v_name, p_anime_id,
       left(coalesce(p_anime_title, ''), 200),
       left(coalesce(p_cover_url, ''), 500),
       greatest(1, coalesce(p_episode, 1)),
       p_episode_total,
       0, false, now(), now(), now(),
       case when p_start_at is null then 'live' else 'scheduled' end,
       p_start_at, null);
  exception
    when unique_violation then
      return jsonb_build_object('ok', false, 'error', 'taken');
  end;

  insert into public.party_members
    (room, profile_id, display_name, avatar_url, last_seen, role, joined_at)
  values
    (v_code, v_uid, v_name, '', now(), 'host', now());

  perform public.party_add_system(v_code, v_name || ' created the room');
  return jsonb_build_object('ok', true, 'code', v_code);
end;
$$;

-- Join or reconnect as a member. A new presence row also writes "X joined". -
create or replace function public.party_join(
  p_room         text,
  p_display_name text,
  p_avatar_url   text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid      text := auth.uid()::text;
  v_room     public.party_rooms%rowtype;
  v_existing public.party_members%rowtype;
  v_online   boolean := false;
  v_name     text := btrim(coalesce(p_display_name, ''));
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;
  if v_name = '' then v_name := 'Guest'; end if;
  v_name := left(v_name, 40);

  select * into v_room
    from public.party_rooms
   where code = p_room
     for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;

  select * into v_existing
    from public.party_members
   where room = p_room and profile_id = v_uid;

  if found then
    v_online := v_existing.last_seen > now() - interval '15 seconds';
  end if;

  insert into public.party_members
    (room, profile_id, display_name, avatar_url, last_seen, role, joined_at, typing_at)
  values
    (p_room, v_uid, v_name, left(coalesce(p_avatar_url, ''), 500), now(),
     case when v_room.host_profile_id = v_uid then 'host' else 'guest' end,
     now(), null)
  on conflict (room, profile_id) do update set
    display_name = excluded.display_name,
    avatar_url   = coalesce(nullif(excluded.avatar_url, ''), public.party_members.avatar_url),
    last_seen    = now(),
    typing_at    = null,
    role         = case
                     when v_room.host_profile_id = public.party_members.profile_id
                       then 'host' else 'guest'
                   end,
    joined_at    = case
                     when public.party_members.last_seen > now() - interval '15 seconds'
                       then public.party_members.joined_at
                       else now()
                   end;

  if not v_online then
    perform public.party_add_system(p_room, v_name || ' joined');
  end if;

  return jsonb_build_object('ok', true);
end;
$$;

-- Guest leaves explicitly. A host leaves by ending the room instead. --------
create or replace function public.party_leave(p_room text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
  v_name text;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room
    from public.party_rooms
   where code = p_room
     for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    delete from public.party_members
     where room = p_room and profile_id = v_uid;
    return jsonb_build_object('ok', true);
  end if;
  if v_room.host_profile_id = v_uid then
    return jsonb_build_object('ok', false, 'error', 'host_must_end');
  end if;

  delete from public.party_members
   where room = p_room and profile_id = v_uid
  returning display_name into v_name;

  if found then
    perform public.party_add_system(p_room, coalesce(v_name, 'A viewer') || ' left');
  end if;

  return jsonb_build_object('ok', true);
end;
$$;

-- Heartbeat: presence, typing flag and host failover in one locked write. ---
-- If the host has not been seen for 15 seconds, the online member who has
-- been in the room longest becomes host (members.joined_at order).
create or replace function public.party_heartbeat(
  p_room         text,
  p_typing       boolean default false,
  p_clear_typing boolean default false,
  p_avatar_url   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid       text := auth.uid()::text;
  v_room      public.party_rooms%rowtype;
  v_member    public.party_members%rowtype;
  v_host_seen timestamptz;
  v_next      public.party_members%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room
    from public.party_rooms
   where code = p_room
     for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;

  select * into v_member
    from public.party_members
   where room = p_room and profile_id = v_uid;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'removed');
  end if;

  update public.party_members
     set last_seen = now(),
         avatar_url = coalesce(nullif(left(coalesce(p_avatar_url, ''), 500), ''), avatar_url),
         typing_at = case
                       when coalesce(p_clear_typing, false) then null
                       when coalesce(p_typing, false) then now()
                       else typing_at
                     end
   where room = p_room and profile_id = v_uid;

  select last_seen into v_host_seen
    from public.party_members
   where room = p_room and profile_id = v_room.host_profile_id;

  if v_host_seen is null
     or v_host_seen < now() - interval '15 seconds' then
    select * into v_next
      from public.party_members
     where room = p_room
       and profile_id <> v_room.host_profile_id
       and last_seen > now() - interval '15 seconds'
     order by joined_at asc, profile_id asc
     limit 1;

    if found then
      update public.party_members
         set role = 'guest'
       where room = p_room and profile_id = v_room.host_profile_id;
      update public.party_members
         set role = 'host'
       where room = p_room and profile_id = v_next.profile_id;
      update public.party_rooms
         set host_profile_id = v_next.profile_id,
             host_name       = v_next.display_name,
             updated_at      = now()
       where code = p_room;
      perform public.party_add_system(
        p_room, v_next.display_name || ' is now the host'
      );
      return jsonb_build_object(
        'ok', true,
        'host_changed', true,
        'host_profile_id', v_next.profile_id
      );
    end if;
  end if;

  return jsonb_build_object('ok', true, 'host_changed', false);
end;
$$;

-- Host publishes playback state. --------------------------------------------
create or replace function public.party_set_playback(
  p_room        text,
  p_position_ms bigint,
  p_playing     boolean,
  p_episode     integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room
    from public.party_rooms
   where code = p_room
     for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if v_room.status <> 'live' or v_room.started_at is null then
    return jsonb_build_object('ok', false, 'error', 'scheduled');
  end if;
  if p_episode is null or p_episode < 1
     or (v_room.episode_total is not null and p_episode > v_room.episode_total) then
    return jsonb_build_object('ok', false, 'error', 'bad_episode');
  end if;

  update public.party_rooms
     set position_ms = greatest(0, coalesce(p_position_ms, 0)),
         playing     = coalesce(p_playing, false),
         episode     = p_episode,
         state_at    = now(),
         updated_at  = now()
   where code = p_room;

  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_go_live(p_room text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if v_room.status = 'live' and v_room.started_at is not null then
    return jsonb_build_object('ok', true);
  end if;

  update public.party_rooms
     set status     = 'live',
         start_at   = null,
         started_at = now(),
         playing    = false,
         position_ms = 0,
         state_at   = now(),
         updated_at = now()
   where code = p_room;
  perform public.party_add_system(p_room, 'The room is live');
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_set_episode(
  p_room    text,
  p_episode integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if p_episode is null or p_episode < 1
     or (v_room.episode_total is not null and p_episode > v_room.episode_total) then
    return jsonb_build_object('ok', false, 'error', 'bad_episode');
  end if;
  if v_room.episode = p_episode then
    return jsonb_build_object('ok', true);
  end if;

  update public.party_rooms
     set episode     = p_episode,
         position_ms = 0,
         playing     = false,
         state_at    = now(),
         updated_at  = now()
   where code = p_room;
  perform public.party_add_system(p_room, 'Episode ' || p_episode);
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_set_visibility(
  p_room       text,
  p_visibility text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;
  if p_visibility not in ('public', 'code') then
    return jsonb_build_object('ok', false, 'error', 'bad_visibility');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if v_room.visibility = p_visibility then
    return jsonb_build_object('ok', true);
  end if;

  update public.party_rooms
     set visibility = p_visibility,
         updated_at = now()
   where code = p_room;
  perform public.party_add_system(
    p_room,
    case when p_visibility = 'public' then 'Room is now public' else 'Room is now private' end
  );
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_set_start(
  p_room     text,
  p_start_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if p_start_at is not null and p_start_at <= now() then
    return jsonb_build_object('ok', false, 'error', 'past');
  end if;

  if p_start_at is null then
    update public.party_rooms
       set status = 'live',
           start_at = null,
           started_at = null,
           playing = false,
           position_ms = 0,
           state_at = now(),
           updated_at = now()
     where code = p_room;
    perform public.party_add_system(
      p_room, 'Waiting for the host to start the stream'
    );
  else
    update public.party_rooms
       set status = 'scheduled',
           start_at = p_start_at,
           started_at = null,
           playing = false,
           updated_at = now()
     where code = p_room;
    perform public.party_add_system(p_room, 'Start time updated');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_end_room(p_room text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', true);
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;

  update public.party_rooms
     set status     = 'ended',
         ended_at   = now(),
         playing    = false,
         updated_at = now()
   where code = p_room;
  update public.party_members
     set typing_at = null
   where room = p_room;
  -- Chat and reactions are deleted as soon as the party ends.
  delete from public.party_messages
   where room = p_room;
  delete from public.party_reactions
   where room = p_room;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_transfer_host(
  p_room        text,
  p_new_host_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    text := auth.uid()::text;
  v_room   public.party_rooms%rowtype;
  v_target public.party_members%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;

  select * into v_target
    from public.party_members
   where room = p_room and profile_id = p_new_host_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'no_member');
  end if;
  if p_new_host_id = v_uid then
    return jsonb_build_object('ok', true);
  end if;
  if exists (
    select 1
      from public.party_rooms
     where host_profile_id = p_new_host_id
       and status <> 'ended'
       and code <> p_room
  ) then
    return jsonb_build_object('ok', false, 'error', 'hosting_other');
  end if;

  update public.party_members
     set role = 'guest'
   where room = p_room and profile_id = v_uid;
  update public.party_members
     set role = 'host'
   where room = p_room and profile_id = p_new_host_id;
  update public.party_rooms
     set host_profile_id = p_new_host_id,
         host_name       = v_target.display_name,
         updated_at      = now()
   where code = p_room;
  perform public.party_add_system(
    p_room, v_target.display_name || ' is now the host'
  );
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.party_remove_member(
  p_room   text,
  p_target text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  text := auth.uid()::text;
  v_room public.party_rooms%rowtype;
  v_name text;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;

  select * into v_room from public.party_rooms where code = p_room for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;
  if v_room.host_profile_id <> v_uid then
    return jsonb_build_object('ok', false, 'error', 'not_host');
  end if;
  if p_target = v_uid then
    return jsonb_build_object('ok', false, 'error', 'self');
  end if;

  delete from public.party_members
   where room = p_room and profile_id = p_target
  returning display_name into v_name;

  if found then
    perform public.party_add_system(p_room, v_name || ' was removed');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- Chat: members-only append, stamped with the caller's verified identity. ---
create or replace function public.party_send_message(
  p_room text,
  p_body text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    text := auth.uid()::text;
  v_room   public.party_rooms%rowtype;
  v_member public.party_members%rowtype;
  v_body   text := btrim(coalesce(p_body, ''));
  v_id     bigint;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;
  if char_length(v_body) not between 1 and 1000 then
    return jsonb_build_object('ok', false, 'error', 'bad_body');
  end if;

  select * into v_room from public.party_rooms where code = p_room;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;

  select * into v_member
    from public.party_members
   where room = p_room and profile_id = v_uid;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_member');
  end if;

  insert into public.party_messages
    (room, profile_id, display_name, avatar_url, body, system)
  values
    (p_room, v_uid, v_member.display_name, v_member.avatar_url, v_body, false)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

create or replace function public.party_send_reaction(
  p_room  text,
  p_emoji text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    text := auth.uid()::text;
  v_id     bigint;
  v_name   text;
  v_room   public.party_rooms%rowtype;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'not_authenticated');
  end if;
  if char_length(btrim(coalesce(p_emoji, ''))) not between 1 and 8 then
    return jsonb_build_object('ok', false, 'error', 'bad_emoji');
  end if;

  select * into v_room from public.party_rooms where code = p_room;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if v_room.status = 'ended' then
    return jsonb_build_object('ok', false, 'error', 'ended');
  end if;

  select display_name into v_name
    from public.party_members
   where room = p_room and profile_id = v_uid;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_member');
  end if;

  insert into public.party_reactions (room, profile_id, display_name, emoji)
  values (p_room, v_uid, v_name, btrim(p_emoji))
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- Viewer counts for the lobby. Only public rooms and the caller's own rooms
-- are counted, so the function reveals nothing about private rooms. --------
create or replace function public.party_member_counts(
  p_codes       text[],
  p_online_only boolean default false
)
returns table (room text, viewers integer)
language sql
stable
security definer
set search_path = public
as $$
  select m.room,
         count(*)::integer as viewers
    from public.party_members m
    join public.party_rooms r on r.code = m.room
   where m.room = any(coalesce(p_codes, array[]::text[]))
     and (not coalesce(p_online_only, false)
          or m.last_seen > now() - interval '15 seconds')
     and (r.visibility = 'public' or public.party_is_member(r.code))
   group by m.room;
$$;

-- Grants: only signed-in Supabase users may call the watch party RPCs. ------
revoke all on function public.party_create_room(
  text, text, text, integer, text, text, integer, integer, timestamptz, text
) from public, anon, authenticated;
revoke all on function public.party_join(text, text, text) from public, anon, authenticated;
revoke all on function public.party_leave(text) from public, anon, authenticated;
revoke all on function public.party_heartbeat(text, boolean, boolean, text) from public, anon, authenticated;
revoke all on function public.party_set_playback(text, bigint, boolean, integer) from public, anon, authenticated;
revoke all on function public.party_go_live(text) from public, anon, authenticated;
revoke all on function public.party_set_episode(text, integer) from public, anon, authenticated;
revoke all on function public.party_set_visibility(text, text) from public, anon, authenticated;
revoke all on function public.party_set_start(text, timestamptz) from public, anon, authenticated;
revoke all on function public.party_end_room(text) from public, anon, authenticated;
revoke all on function public.party_transfer_host(text, text) from public, anon, authenticated;
revoke all on function public.party_remove_member(text, text) from public, anon, authenticated;
revoke all on function public.party_send_message(text, text) from public, anon, authenticated;
revoke all on function public.party_send_reaction(text, text) from public, anon, authenticated;
revoke all on function public.party_member_counts(text[], boolean) from public, anon, authenticated;

grant execute on function public.party_create_room(
  text, text, text, integer, text, text, integer, integer, timestamptz, text
) to authenticated;
grant execute on function public.party_join(text, text, text) to authenticated;
grant execute on function public.party_leave(text) to authenticated;
grant execute on function public.party_heartbeat(text, boolean, boolean, text) to authenticated;
grant execute on function public.party_set_playback(text, bigint, boolean, integer) to authenticated;
grant execute on function public.party_go_live(text) to authenticated;
grant execute on function public.party_set_episode(text, integer) to authenticated;
grant execute on function public.party_set_visibility(text, text) to authenticated;
grant execute on function public.party_set_start(text, timestamptz) to authenticated;
grant execute on function public.party_end_room(text) to authenticated;
grant execute on function public.party_transfer_host(text, text) to authenticated;
grant execute on function public.party_remove_member(text, text) to authenticated;
grant execute on function public.party_send_message(text, text) to authenticated;
grant execute on function public.party_send_reaction(text, text) to authenticated;
grant execute on function public.party_member_counts(text[], boolean) to authenticated;

-- Clean up chat data for rooms that ended before the delete-on-end rule. -----
delete from public.party_reactions
 where room in (select code from public.party_rooms where status = 'ended');
delete from public.party_messages
 where room in (select code from public.party_rooms where status = 'ended');
delete from public.party_members
 where room in (select code from public.party_rooms where status = 'ended');

-- Retention: chat/reactions 24 hours, ended rooms 7 days. --------------------
create or replace function public.purge_old_party_data()
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.party_messages
   where created_at < now() - interval '24 hours';

  delete from public.party_reactions
   where created_at < now() - interval '24 hours';

  delete from public.party_members
   where last_seen < now() - interval '7 days';

  delete from public.party_rooms
   where (status = 'ended' and coalesce(ended_at, updated_at) < now() - interval '7 days')
      or (status = 'live' and updated_at < now() - interval '7 days')
      or (status = 'scheduled' and coalesce(start_at, updated_at) < now() - interval '7 days');
$$;

revoke all on function public.purge_old_party_data()
  from public, anon, authenticated;

-- Existing installs may already have the pg_cron job; update its target and
-- (re)schedule it when pg_cron is available.
do $$
begin
  create extension if not exists pg_cron;
exception
  when others then
    raise notice 'pg_cron unavailable: call purge_old_party_data() from another scheduler.';
end
$$;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'purge-party-data') then
    perform cron.unschedule('purge-party-data');
  end if;
  perform cron.schedule(
    'purge-party-data',
    '7 * * * *',
    'select public.purge_old_party_data();'
  );
exception
  when others then
    raise notice 'Could not schedule purge-party-data. Call purge_old_party_data() from a scheduler.';
end
$$;

notify pgrst, 'reload schema';
