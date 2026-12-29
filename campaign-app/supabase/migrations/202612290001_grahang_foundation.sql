-- Grahang Campaign Online - Foundation
-- Run in Supabase SQL Editor or by Supabase migration tooling.

create extension if not exists pgcrypto;

create schema if not exists grahang_internal;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.campaigns (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete restrict,
  name text not null,
  status text not null default 'active'
    check (status in ('draft', 'active', 'paused', 'ended')),
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete restrict,
  name text not null,
  room_code text not null,
  status text not null default 'active'
    check (status in ('active', 'paused', 'ended')),
  max_players smallint not null default 7
    check (max_players between 1 and 7),
  revision bigint not null default 0,
  state jsonb not null default '{}'::jsonb,
  map_name text not null default 'Gudang Pelabuhan',
  map_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint rooms_campaign_owner_matches
    check (owner_id is not null)
);

create unique index if not exists rooms_room_code_unique
  on public.rooms (upper(room_code));

create table if not exists public.room_members (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'player'
    check (role in ('host', 'player', 'spectator')),
  character_id uuid,
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  unique (room_id, user_id)
);

create table if not exists public.characters (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete restrict,
  name text not null,
  sheet jsonb not null default '{}'::jsonb,
  position text,
  portrait_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.room_members
  add constraint room_members_character_matches_campaign
  foreign key (character_id)
  references public.characters(id)
  on delete set null;

create table if not exists public.campaign_events (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  revision bigint not null,
  event_type text not null,
  payload jsonb not null default '{}'::jsonb,
  actor_id uuid references auth.users(id) on delete set null,
  idempotency_key text,
  created_at timestamptz not null default now(),
  unique (room_id, idempotency_key)
);

create table if not exists public.campaign_snapshots (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  revision bigint not null,
  kind text not null check (kind in ('manual', 'round', 'encounter')),
  state jsonb not null,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists campaign_events_room_revision_idx
  on public.campaign_events (room_id, revision desc);

create index if not exists campaign_snapshots_room_revision_idx
  on public.campaign_snapshots (room_id, revision desc);

create index if not exists room_members_room_active_idx
  on public.room_members (room_id)
  where left_at is null;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at
before update on public.profiles
for each row execute function public.set_updated_at();

drop trigger if exists campaigns_set_updated_at on public.campaigns;
create trigger campaigns_set_updated_at
before update on public.campaigns
for each row execute function public.set_updated_at();

drop trigger if exists rooms_set_updated_at on public.rooms;
create trigger rooms_set_updated_at
before update on public.rooms
for each row execute function public.set_updated_at();

drop trigger if exists characters_set_updated_at on public.characters;
create trigger characters_set_updated_at
before update on public.characters
for each row execute function public.set_updated_at();

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1), 'Player')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke execute on function public.handle_new_auth_user() from public;
revoke execute on function public.handle_new_auth_user() from anon;
revoke execute on function public.handle_new_auth_user() from authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_auth_user();

-- Private authorization helpers bypass RLS inside policy checks.
create or replace function grahang_internal.is_room_member(p_room_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = auth.uid()
      and rm.left_at is null
  );
$$;

create or replace function grahang_internal.is_room_owner(p_room_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.rooms r
    where r.id = p_room_id
      and r.owner_id = auth.uid()
  );
$$;

create or replace function grahang_internal.is_campaign_member(p_campaign_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.rooms r
    join public.room_members rm on rm.room_id = r.id
    where r.campaign_id = p_campaign_id
      and rm.user_id = auth.uid()
      and rm.left_at is null
  )
  or exists (
    select 1
    from public.campaigns c
    where c.id = p_campaign_id
      and c.owner_id = auth.uid()
  );
$$;

revoke execute on function grahang_internal.is_room_member(uuid) from public;
revoke execute on function grahang_internal.is_room_owner(uuid) from public;
revoke execute on function grahang_internal.is_campaign_member(uuid) from public;
grant execute on function grahang_internal.is_room_member(uuid) to authenticated;
grant execute on function grahang_internal.is_room_owner(uuid) to authenticated;
grant execute on function grahang_internal.is_campaign_member(uuid) to authenticated;

-- Private room-code join and room creation implementation.
create or replace function grahang_internal.join_room_by_code(p_room_code text)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_room public.rooms%rowtype;
  v_member_count integer;
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_room
  from public.rooms r
  where upper(r.room_code) = upper(trim(p_room_code))
  for update;

  if not found then
    raise exception 'Room code not found';
  end if;

  if v_room.status <> 'active' then
    raise exception 'Room is not active';
  end if;

  select count(*)
  into v_member_count
  from public.room_members rm
  where rm.room_id = v_room.id
    and rm.left_at is null;

  if v_member_count >= v_room.max_players
     and not exists (
       select 1
       from public.room_members rm
       where rm.room_id = v_room.id
         and rm.user_id = v_user
     ) then
    raise exception 'Room is full';
  end if;

  insert into public.room_members (room_id, user_id, role)
  values (
    v_room.id,
    v_user,
    case when v_room.owner_id = v_user then 'host' else 'player' end
  )
  on conflict (room_id, user_id)
  do update set left_at = null, role = excluded.role;

  return v_room.id;
end;
$$;

revoke execute on function grahang_internal.join_room_by_code(text) from public;
revoke execute on function grahang_internal.join_room_by_code(text) from anon;
grant execute on function grahang_internal.join_room_by_code(text) to authenticated;

create or replace function public.join_room_by_code(p_room_code text)
returns uuid
language sql
security invoker
set search_path = public, pg_temp
as $$
  select grahang_internal.join_room_by_code(p_room_code);
$$;

revoke execute on function public.join_room_by_code(text) from public;
revoke execute on function public.join_room_by_code(text) from anon;
grant execute on function public.join_room_by_code(text) to authenticated;

create or replace function public.create_campaign_room(
  p_campaign_name text,
  p_room_name text default null
)
returns table(room_id uuid, room_code text)
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_campaign_id uuid;
  v_room_id uuid;
  v_room_code text;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  if nullif(trim(p_campaign_name), '') is null then
    raise exception 'Campaign name is required';
  end if;

  insert into public.campaigns (owner_id, name)
  values (v_user, trim(p_campaign_name))
  returning id into v_campaign_id;

  loop
    v_room_code := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
    exit when not exists (
      select 1 from public.rooms r
      where upper(r.room_code) = v_room_code
    );
  end loop;

  insert into public.rooms (
    campaign_id,
    owner_id,
    name,
    room_code
  )
  values (
    v_campaign_id,
    v_user,
    coalesce(nullif(trim(p_room_name), ''), trim(p_campaign_name)),
    v_room_code
  )
  returning id into v_room_id;

  insert into public.room_members (room_id, user_id, role)
  values (v_room_id, v_user, 'host');

  return query select v_room_id, v_room_code;
end;
$$;

revoke execute on function public.create_campaign_room(text, text) from public;
revoke execute on function public.create_campaign_room(text, text) from anon;
grant execute on function public.create_campaign_room(text, text) to authenticated;

-- Enable RLS.
alter table public.profiles enable row level security;
alter table public.campaigns enable row level security;
alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.characters enable row level security;
alter table public.campaign_events enable row level security;
alter table public.campaign_snapshots enable row level security;

-- Revoke broad public privileges and grant only required operations.
revoke all on public.profiles from anon, authenticated;
revoke all on public.campaigns from anon, authenticated;
revoke all on public.rooms from anon, authenticated;
revoke all on public.room_members from anon, authenticated;
revoke all on public.characters from anon, authenticated;
revoke all on public.campaign_events from anon, authenticated;
revoke all on public.campaign_snapshots from anon, authenticated;

grant select, update on public.profiles to authenticated;
grant select, insert, update on public.campaigns to authenticated;
grant select, insert, update on public.rooms to authenticated;
grant select, insert, update on public.room_members to authenticated;
grant select, insert, update on public.characters to authenticated;
grant select, insert on public.campaign_events to authenticated;
grant select, insert on public.campaign_snapshots to authenticated;

-- Profiles
create policy "profiles_select_authenticated"
on public.profiles for select
to authenticated
using ((select auth.uid()) = id);

create policy "profiles_update_own"
on public.profiles for update
to authenticated
using ((select auth.uid()) = id)
with check ((select auth.uid()) = id);

-- Campaigns
create policy "campaigns_select_member"
on public.campaigns for select
to authenticated
using (
  owner_id = (select auth.uid())
  or grahang_internal.is_campaign_member(id)
);

create policy "campaigns_insert_owner"
on public.campaigns for insert
to authenticated
with check (owner_id = (select auth.uid()));

create policy "campaigns_update_owner"
on public.campaigns for update
to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

-- Rooms
create policy "rooms_select_member"
on public.rooms for select
to authenticated
using (
  owner_id = (select auth.uid())
  or grahang_internal.is_room_member(id)
);

create policy "rooms_insert_owner"
on public.rooms for insert
to authenticated
with check (
  owner_id = (select auth.uid())
  and exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = (select auth.uid())
  )
);

create policy "rooms_update_owner"
on public.rooms for update
to authenticated
using (grahang_internal.is_room_owner(id))
with check (grahang_internal.is_room_owner(id));

-- Room members
create policy "room_members_select_member"
on public.room_members for select
to authenticated
using (
  user_id = (select auth.uid())
  or grahang_internal.is_room_owner(room_id)
);

create policy "room_members_insert_host"
on public.room_members for insert
to authenticated
with check (
  user_id = (select auth.uid())
  and grahang_internal.is_room_owner(room_id)
);

create policy "room_members_update_host_or_self"
on public.room_members for update
to authenticated
using (
  user_id = (select auth.uid())
  or grahang_internal.is_room_owner(room_id)
)
with check (
  user_id = (select auth.uid())
  or grahang_internal.is_room_owner(room_id)
);

-- Characters
create policy "characters_select_member"
on public.characters for select
to authenticated
using (
  owner_id = (select auth.uid())
  or grahang_internal.is_campaign_member(campaign_id)
);

create policy "characters_insert_owner"
on public.characters for insert
to authenticated
with check (
  owner_id = (select auth.uid())
  and exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = (select auth.uid())
  )
);

create policy "characters_update_owner"
on public.characters for update
to authenticated
using (owner_id = (select auth.uid()))
with check (owner_id = (select auth.uid()));

-- Event and snapshot reads: active room members only.
create policy "campaign_events_select_member"
on public.campaign_events for select
to authenticated
using (grahang_internal.is_room_member(room_id));

create policy "campaign_events_insert_member"
on public.campaign_events for insert
to authenticated
with check (grahang_internal.is_room_member(room_id));

create policy "campaign_snapshots_select_member"
on public.campaign_snapshots for select
to authenticated
using (grahang_internal.is_room_member(room_id));

create policy "campaign_snapshots_insert_host"
on public.campaign_snapshots for insert
to authenticated
with check (grahang_internal.is_room_owner(room_id));

-- Realtime postgres changes for room state and campaign log.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'rooms'
  ) then
    alter publication supabase_realtime add table public.rooms;
  end if;

  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'room_members'
  ) then
    alter publication supabase_realtime add table public.room_members;
  end if;

  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'campaign_events'
  ) then
    alter publication supabase_realtime add table public.campaign_events;
  end if;

  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'characters'
  ) then
    alter publication supabase_realtime add table public.characters;
  end if;
end;
$$;
