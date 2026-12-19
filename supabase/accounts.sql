-- AnimeDesktop · accounts schema
-- Run this in Supabase → SQL Editor (before watch_party.sql).
--
-- Every row is owned by a verified Supabase Auth user (`auth.uid()`). The app
-- signs each profile in anonymously, so no password or email is needed, but
-- the database no longer has to trust a username sent by the client. Rows are
-- readable only by their owner; the public directory view exposes just the
-- display name and picture another install uses to restore a username.

-- The pre-auth table was keyed by a username and writable by anyone holding
-- the public key, so its rows have no verified owner and cannot be carried
-- over. Local profiles re-publish themselves the next time they sign in.
drop table if exists public.app_profiles cascade;

create table public.app_profiles (
  id           uuid        primary key references auth.users (id) on delete cascade,
  username     text        not null check (username ~ '^[a-z0-9_]{2,24}$'),
  display_name text        not null
                           check (char_length(display_name) between 1 and 40),
  avatar_url   text        not null default '',
  anilist_id   bigint,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index if not exists app_profiles_username_idx
  on public.app_profiles (username);

alter table public.app_profiles enable row level security;

-- The public directory: one row per username, newest first, and only the
-- cosmetic fields. It never exposes account ids, AniList ids or timestamps.
create or replace view public.public_profiles
with (security_invoker = false) as
select distinct on (username)
       username,
       display_name,
       avatar_url
  from public.app_profiles
 order by username, updated_at desc;

-- Lock the table itself down to the owner's own row.
revoke all on public.app_profiles from anon;
revoke all on public.app_profiles from authenticated;
grant select, insert, update on public.app_profiles to authenticated;
grant select on public.public_profiles to anon, authenticated;

drop policy if exists app_profiles_read on public.app_profiles;
create policy app_profiles_read on public.app_profiles
  for select to authenticated using (id = auth.uid());

drop policy if exists app_profiles_insert on public.app_profiles;
create policy app_profiles_insert on public.app_profiles
  for insert to authenticated with check (id = auth.uid());

drop policy if exists app_profiles_update on public.app_profiles;
create policy app_profiles_update on public.app_profiles
  for update to authenticated using (id = auth.uid())
  with check (id = auth.uid());

-- No delete policy: removing a profile on one PC must not erase the account.

notify pgrst, 'reload schema';
