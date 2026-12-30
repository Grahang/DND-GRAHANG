-- Tahap 2 item 11: initiative tracker, round, active turn, condition.

create table if not exists public.room_combat_state (
  room_id uuid primary key references public.rooms(id) on delete cascade,
  round integer not null default 1 check (round >= 1),
  active_entry_id uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.room_combat_initiative (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  token_kind text not null check (token_kind in ('player', 'npc', 'dm')),
  token_id uuid,
  display_name text not null default '',
  initiative_roll integer not null default 0,
  conditions text[] not null default '{}',
  dead boolean not null default false,
  hidden boolean not null default false,
  seq integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists room_combat_initiative_room_idx
  on public.room_combat_initiative (room_id, initiative_roll desc, seq, created_at);

alter table public.room_combat_state enable row level security;
alter table public.room_combat_initiative enable row level security;

-- Host manages; members can read.
drop policy if exists "room_combat_state_select" on public.room_combat_state;
create policy "room_combat_state_select"
on public.room_combat_state for select
to authenticated
using (grahang_internal.is_room_member(room_id) or grahang_internal.is_room_owner(room_id));

drop policy if exists "room_combat_state_write" on public.room_combat_state;
create policy "room_combat_state_write"
on public.room_combat_state for all
to authenticated
using (grahang_internal.is_room_owner(room_id))
with check (grahang_internal.is_room_owner(room_id));

drop policy if exists "room_combat_initiative_select" on public.room_combat_initiative;
create policy "room_combat_initiative_select"
on public.room_combat_initiative for select
to authenticated
using (
  grahang_internal.is_room_owner(room_id)
  or (grahang_internal.is_room_member(room_id) and hidden = false)
);

drop policy if exists "room_combat_initiative_write" on public.room_combat_initiative;
create policy "room_combat_initiative_write"
on public.room_combat_initiative for all
to authenticated
using (grahang_internal.is_room_owner(room_id))
with check (grahang_internal.is_room_owner(room_id));

-- RPC: ensure combat state exists (host only).
create or replace function public.ensure_combat_state(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can manage combat'; end if;
  if not exists (select 1 from public.room_combat_state s where s.room_id = p_room_id) then
    insert into public.room_combat_state (room_id, round) values (p_room_id, 1);
  end if;
  return jsonb_build_object('room_id', p_room_id);
end;
$$;

create or replace function public.add_initiative_entry(
  p_room_id uuid,
  p_token_kind text,
  p_token_id uuid default null,
  p_display_name text default '',
  p_initiative_roll integer default 0,
  p_hidden boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can manage combat'; end if;
  if p_token_kind not in ('player','npc','dm') then raise exception 'Invalid token kind'; end if;
  insert into public.room_combat_initiative (room_id, token_kind, token_id, display_name, initiative_roll, hidden)
  values (p_room_id, p_token_kind, p_token_id, coalesce(p_display_name,''), p_initiative_roll, p_hidden)
  returning id into v_id;
  perform public.ensure_combat_state(p_room_id);
  update public.room_combat_state set updated_at = now() where room_id = p_room_id;
  return v_id;
end;
$$;

create or replace function public.update_initiative_entry(
  p_room_id uuid,
  p_entry_id uuid,
  p_initiative_roll integer default null,
  p_conditions text[] default null,
  p_dead boolean default null,
  p_hidden boolean default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can manage combat'; end if;
  update public.room_combat_initiative
  set initiative_roll = coalesce(p_initiative_roll, initiative_roll),
      conditions = coalesce(p_conditions, conditions),
      dead = coalesce(p_dead, dead),
      hidden = coalesce(p_hidden, hidden),
      updated_at = now()
  where id = p_entry_id and room_id = p_room_id;
  update public.room_combat_state set updated_at = now() where room_id = p_room_id;
end;
$$;

create or replace function public.remove_initiative_entry(p_room_id uuid, p_entry_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.room_combat_state%rowtype;
  v_old_ids uuid[];
  v_idx integer;
  v_next uuid;
  v_wrap boolean := false;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can manage combat'; end if;

  select * into v_state from public.room_combat_state s where s.room_id = p_room_id;

  -- capture old order including removed entry
  select array_agg(id order by initiative_roll desc, seq, created_at)
  into v_old_ids
  from public.room_combat_initiative
  where room_id = p_room_id;

  if v_state.active_entry_id = p_entry_id then
    select i into v_idx
    from unnest(v_old_ids) with ordinality as t(id, i)
    where id = p_entry_id;

    if v_old_ids is null or array_length(v_old_ids, 1) is null then
      v_next := null;
    elsif v_idx >= array_length(v_old_ids, 1) then
      -- removed last: wrap to first remaining and increment round
      select id into v_next
      from public.room_combat_initiative
      where room_id = p_room_id and id <> p_entry_id
      order by initiative_roll desc, seq, created_at
      limit 1;
      v_wrap := true;
    else
      -- next entry in old order (index+1) remains after deletion
      v_next := v_old_ids[v_idx + 1];
    end if;

    if v_wrap then
      update public.room_combat_state
      set active_entry_id = v_next,
          round = round + 1,
          updated_at = now()
      where room_id = p_room_id;
    else
      update public.room_combat_state
      set active_entry_id = v_next,
          updated_at = now()
      where room_id = p_room_id;
    end if;
  end if;

  delete from public.room_combat_initiative where id = p_entry_id and room_id = p_room_id;

  -- touch updated_at for realtime reload
  update public.room_combat_state set updated_at = now() where room_id = p_room_id;
end;
$$;

create or replace function public.next_turn(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.room_combat_state%rowtype;
  v_ids uuid[];
  v_idx integer;
  v_next uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can manage combat'; end if;
  select * into v_state from public.room_combat_state s where s.room_id = p_room_id for update;
  if not found then
    insert into public.room_combat_state (room_id, round) values (p_room_id, 1) returning * into v_state;
  end if;
  select array_agg(id order by initiative_roll desc, seq, created_at)
  into v_ids
  from public.room_combat_initiative where room_id = p_room_id;
  if v_ids is null or array_length(v_ids,1) is null then return; end if;
  if v_state.active_entry_id is null then
    v_next := v_ids[1];
  else
    select i into v_idx from unnest(v_ids) with ordinality as t(id,i) where id = v_state.active_entry_id;
    if v_idx is null then v_next := v_ids[1];
    elsif v_idx >= array_length(v_ids,1) then
      v_next := v_ids[1];
      update public.room_combat_state set round = round + 1 where room_id = p_room_id;
    else
      v_next := v_ids[v_idx+1];
    end if;
  end if;
  update public.room_combat_state set active_entry_id = v_next, updated_at = now() where room_id = p_room_id;
end;
$$;

-- Grants
revoke all on function public.ensure_combat_state(uuid) from public, anon;
revoke all on function public.add_initiative_entry(uuid, text, uuid, text, integer, boolean) from public, anon;
revoke all on function public.update_initiative_entry(uuid, uuid, integer, text[], boolean, boolean) from public, anon;
revoke all on function public.remove_initiative_entry(uuid, uuid) from public, anon;
revoke all on function public.next_turn(uuid) from public, anon;

grant execute on function public.ensure_combat_state(uuid) to authenticated;
grant execute on function public.add_initiative_entry(uuid, text, uuid, text, integer, boolean) to authenticated;
grant execute on function public.update_initiative_entry(uuid, uuid, integer, text[], boolean, boolean) to authenticated;
grant execute on function public.remove_initiative_entry(uuid, uuid) to authenticated;
grant execute on function public.next_turn(uuid) to authenticated;

-- Realtime
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='room_combat_state') then
    alter publication supabase_realtime add table public.room_combat_state;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='room_combat_initiative') then
    alter publication supabase_realtime add table public.room_combat_initiative;
  end if;
end;
$$;
