-- Room NPC roster, AI-DM NPC proposals, and host reveal/hide.

create table if not exists public.room_npcs (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  run_id uuid references public.campaign_runs(id) on delete set null,
  name text not null check (char_length(trim(name)) between 1 and 80),
  npc_type text not null default 'creature'
    check (npc_type in ('creature', 'humanoid', 'ally', 'enemy', 'boss', 'neutral')),
  ac smallint not null default 10 check (ac between 1 and 40),
  hp integer not null default 1 check (hp >= 0),
  max_hp integer not null default 1 check (max_hp between 1 and 999),
  discovered boolean not null default false,
  revealed boolean not null default false,
  x smallint not null default 0 check (x between 0 and 11),
  y smallint not null default 0 check (y between 0 and 7),
  disposition text not null default 'neutral'
    check (disposition in ('friendly', 'neutral', 'hostile')),
  notes text not null default '' check (char_length(notes) <= 500),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint room_npcs_hp_within_max check (hp <= max_hp)
);

create index if not exists room_npcs_room_id_idx
  on public.room_npcs (room_id, created_at);

drop trigger if exists room_npcs_set_updated_at on public.room_npcs;
create trigger room_npcs_set_updated_at
before update on public.room_npcs
for each row execute function public.set_updated_at();

alter table public.room_npcs enable row level security;

revoke all on public.room_npcs from anon, authenticated;
grant select on public.room_npcs to authenticated;

-- Host sees every NPC. Members see discovered or host-revealed NPCs only.
drop policy if exists "room_npcs_select_visible" on public.room_npcs;
create policy "room_npcs_select_visible"
on public.room_npcs for select
to authenticated
using (
  grahang_internal.is_room_owner(room_id)
  or (
    grahang_internal.is_room_member(room_id)
    and (discovered or revealed)
  )
);

-- AI-DM may propose NPCs only through the allowlisted npc action.
create or replace function public.apply_ai_npcs(
  p_room_id uuid,
  p_npcs jsonb,
  p_ai_request_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_run_id uuid;
  v_item jsonb;
  v_id uuid;
  v_ids jsonb := '[]'::jsonb;
  v_count integer := 0;
  v_name text;
  v_type text;
  v_ac integer;
  v_hp integer;
  v_max_hp integer;
  v_x integer;
  v_y integer;
  v_disposition text;
  v_notes text;
  v_discovered boolean;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_npcs is null or jsonb_typeof(p_npcs) <> 'array' then
    raise exception 'NPC list must be an array';
  end if;
  if jsonb_array_length(p_npcs) < 1 or jsonb_array_length(p_npcs) > 8 then
    raise exception 'NPC list must contain 1 to 8 entries';
  end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;
  if not found then raise exception 'Room not found'; end if;

  if not exists (
    select 1
    from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  if p_ai_request_id is not null then
    perform grahang_internal.assert_ai_dm_turn_active(p_room_id, p_ai_request_id);
  end if;

  select r.id into v_run_id
  from public.campaign_runs r
  where r.room_id = p_room_id
    and r.status = 'active'
  order by r.started_at desc
  limit 1;

  for v_item in select value from jsonb_array_elements(p_npcs) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'Invalid NPC entry';
    end if;

    v_name := trim(coalesce(v_item ->> 'name', ''));
    if char_length(v_name) < 1 or char_length(v_name) > 80 then
      raise exception 'Invalid NPC name';
    end if;

    v_type := coalesce(
      nullif(v_item ->> 'type', ''),
      nullif(v_item ->> 'npc_type', ''),
      'creature'
    );
    if v_type not in ('creature', 'humanoid', 'ally', 'enemy', 'boss', 'neutral') then
      raise exception 'Unknown NPC type: %', v_type;
    end if;

    if (v_item ->> 'ac') is null or (v_item ->> 'ac') !~ '^-?[0-9]+$' then
      raise exception 'Invalid NPC AC';
    end if;
    v_ac := (v_item ->> 'ac')::integer;
    if v_ac < 1 or v_ac > 40 then raise exception 'Invalid NPC AC'; end if;

    if (v_item ->> 'max_hp') is not null and (v_item ->> 'max_hp') !~ '^-?[0-9]+$' then
      raise exception 'Invalid NPC HP';
    end if;
    if (v_item ->> 'hp') is not null and (v_item ->> 'hp') !~ '^-?[0-9]+$' then
      raise exception 'Invalid NPC HP';
    end if;

    if (v_item ->> 'max_hp') is not null then
      v_max_hp := (v_item ->> 'max_hp')::integer;
    elsif (v_item ->> 'hp') is not null then
      v_max_hp := (v_item ->> 'hp')::integer;
    else
      raise exception 'Invalid NPC HP';
    end if;
    if v_max_hp < 1 or v_max_hp > 999 then raise exception 'Invalid NPC HP'; end if;

    if (v_item ->> 'hp') is not null then
      v_hp := (v_item ->> 'hp')::integer;
    else
      v_hp := v_max_hp;
    end if;
    if v_hp < 0 or v_hp > v_max_hp then raise exception 'Invalid NPC HP'; end if;

    if (v_item ->> 'x') is null or (v_item ->> 'x') !~ '^[0-9]+$'
       or (v_item ->> 'y') is null or (v_item ->> 'y') !~ '^[0-9]+$' then
      raise exception 'Invalid NPC coordinate';
    end if;
    v_x := (v_item ->> 'x')::integer;
    v_y := (v_item ->> 'y')::integer;
    if v_x < 0 or v_x > 11 or v_y < 0 or v_y > 7 then
      raise exception 'Invalid NPC coordinate';
    end if;

    v_disposition := coalesce(nullif(v_item ->> 'disposition', ''), 'neutral');
    if v_disposition not in ('friendly', 'neutral', 'hostile') then
      raise exception 'Unknown NPC disposition: %', v_disposition;
    end if;

    v_discovered := case
      when jsonb_typeof(v_item -> 'discovered') = 'boolean'
        then (v_item ->> 'discovered')::boolean
      else false
    end;

    v_notes := left(trim(coalesce(v_item ->> 'notes', '')), 500);

    insert into public.room_npcs (
      room_id, run_id, name, npc_type, ac, hp, max_hp,
      discovered, revealed, x, y, disposition, notes, created_by
    )
    values (
      p_room_id, v_run_id, v_name, v_type, v_ac, v_hp, v_max_hp,
      v_discovered, false, v_x, v_y, v_disposition, v_notes, v_user
    )
    returning id into v_id;

    v_count := v_count + 1;
    v_ids := v_ids || to_jsonb(v_id);
  end loop;

  return jsonb_build_object('created', v_count, 'ids', v_ids);
end;
$$;

revoke execute on function public.apply_ai_npcs(uuid, jsonb, uuid) from public, anon;
grant execute on function public.apply_ai_npcs(uuid, jsonb, uuid) to authenticated;

-- Host-only reveal/hide. Hiding clears both flags so players cannot read the NPC.
create or replace function public.set_npc_reveal(
  p_npc_id uuid,
  p_revealed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_npc public.room_npcs%rowtype;
  v_room public.rooms%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_revealed is null then raise exception 'Reveal flag is required'; end if;

  select * into v_npc
  from public.room_npcs n
  where n.id = p_npc_id
  for update;
  if not found then raise exception 'NPC not found'; end if;

  select * into v_room
  from public.rooms r
  where r.id = v_npc.room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can reveal NPCs';
  end if;

  update public.room_npcs
  set revealed = p_revealed,
      discovered = p_revealed,
      updated_at = now()
  where id = p_npc_id
  returning * into v_npc;

  return jsonb_build_object(
    'id', v_npc.id,
    'discovered', v_npc.discovered,
    'revealed', v_npc.revealed
  );
end;
$$;

revoke execute on function public.set_npc_reveal(uuid, boolean) from public, anon;
grant execute on function public.set_npc_reveal(uuid, boolean) to authenticated;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'room_npcs'
  ) then
    alter publication supabase_realtime add table public.room_npcs;
  end if;
end;
$$;
