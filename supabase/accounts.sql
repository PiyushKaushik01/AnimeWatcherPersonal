-- AnimeDesktop · accounts schema
-- Run this once in Supabase → SQL Editor (the app already ships the public
-- publishable key, so no user setup is needed beyond creating these tables).
--
-- A local account is keyed by its username, which is why the same name entered
-- on another install restores the display name and picture. AniList accounts
-- additionally store their numeric AniList id.

create table if not exists public.app_profiles (
  username     text primary key
                 check (username ~ '^[a-z0-9_]{2,24}$'),
  display_name text not null
                 check (char_length(display_name) between 1 and 40),
  avatar_url   text not null default '',
  anilist_id   bigint,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create index if not exists app_profiles_anilist_idx
  on public.app_profiles (anilist_id);

alter table public.app_profiles enable row level security;

-- The publishable key is shipped inside the desktop app. There is no password
-- in this product: logging in with a username adopts that account, so policies
-- are intentionally simple. Keep this project dedicated to the app.
drop policy if exists app_profiles_read on public.app_profiles;
create policy app_profiles_read on public.app_profiles
  for select to anon using (true);

drop policy if exists app_profiles_insert on public.app_profiles;
create policy app_profiles_insert on public.app_profiles
  for insert to anon with check (true);

drop policy if exists app_profiles_update on public.app_profiles;
create policy app_profiles_update on public.app_profiles
  for update to anon using (true) with check (true);

-- No delete policy: removing a profile on one PC must not erase the account.
