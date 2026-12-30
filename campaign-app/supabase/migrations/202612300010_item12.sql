-- Migration 202612300010: Tahap 2 item 12 - NPC secrets and floor enemy spawning.
-- Step 1: Create room_npc_secrets table (host-only access via RLS).

create table if not exists public.room_npc_secrets (
  npc_id uuid primary key references public.room_npcs(id) on delete cascade,
  ac smallint not null default 10 check (ac between 1 and 40),
  hp integer not null default 1 check (hp >= 0),
  max_hp integer not null default 1 check (max_hp between 1 and 999),
  notes text not null default check (char_length(notes) <= 500),
  dead boolean not null default false,
  conditions text[] not null default '{}'::text[],
  updated_at timestamptz not null default now()
);

alter table public.room_npc_secrets enable row level security;

-- Host sees all secrets; members cannot read.
drop policy if exists "room_npc_secrets_host_only" on public.room_npc_secrets;
create policy "room_npc_secrets_host_only"
on public.room_npc_secrets for all
to authenticated
using (
  exists (
    select 1
    from public.room_npcs n
    join public.rooms r on r.id = n.room_id
    where n.id = public.room_npc_secrets.npc_id
      and r.owner_id = auth.uid()
  )
)
with check (
  exists (
    select 1
    from public.room_npcs n
    join public.rooms r on r.id = n.room_id
    where n.id = public.room_npc_secrets.npc_id
      and r.owner_id = auth.uid()
  )
);

-- Step 2: Migrate existing data from room_npcs to secrets.
insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
select id, ac, hp, max_hp, notes, false, '{}'::text[]
from public.room_npcs
on conflict (npc_id) do nothing;

-- Step 3: Add floor_enemy flag to room_npcs (default false).
alter table public.room_npcs add column if not exists floor_enemy boolean not null default false;

-- Step 4: Update apply_ai_npcs to also insert secrets after inserting room_npcs.
-- We'll replace the function body to add secret insertion at the end of the loop.
-- We'll only modify the insert section; keep rest same.
-- Because full function is large, we create a new version with added secret insertion after each npc insert.

-- Drop old policy and function, recreate.
drop function if exists public.apply_ai_npcs(uuid, jsonb, uuid);
create or replace function public.apply_ai_npcs(
  p_room_id uuid,
  p_npcs jsonb,
  p_ai_request_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$\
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
  v_discovered boolean;
  v_notes text;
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

    -- Insert secret after NPC row created
    insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
    values (v_id, v_ac, v_hp, v_max_hp, v_notes, false, '{}'::text[]);

    v_count := v_count + 1;
    v_ids := v_ids || to_jsonb(v_id);
  end loop;

  return jsonb_build_object('created', v_count, 'ids', v_ids);
end;
$$;

revoke execute on function public.apply_ai_npcs(uuid, jsonb, uuid) from public, anon;
grant execute on function public.apply_ai_npcs(uuid, jsonb, uuid) to authenticated;

-- Step 5: Spawn floor enemies when floor is generated.
-- Create trigger function that runs after run_floor_state insert/update.
drop function if exists public.spawn_floor_enemies();
create or replace function public.spawn_floor_enemies()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$\
declare
  v_room_id uuid;
  v_enemy text;
  v_i integer := 0;
  v_def public.enemy_definitions%rowtype;
  v_npc_id uuid;
begin
  -- Get room_id from campaign_runs
  select r.room_id into v_room_id
  from public.campaign_runs r
  where r.id = NEW.run_id;

  -- Delete existing floor enemies for this run
  delete from public.room_npcs
  where run_id = NEW.run_id
    and floor_enemy = true;

  -- Insert new enemies
  foreach v_enemy in array NEW.enemy_ids loop
    select * into v_def
    from public.enemy_definitions e
    where e.id = v_enemy and e.enabled;

    if not found then
      raise exception 'Unknown enemy: %', v_enemy;
    end if;

    v_i := v_i + 1;

    insert into public.room_npcs (
      room_id, run_id, name, npc_type, ac, hp, max_hp,
      discovered, revealed, x, y, disposition, notes, created_by, floor_enemy
    )
    values (
      v_room_id, NEW.run_id, v_def.name, 'enemy', v_def.ac, v_def.hp, v_def.max_hp,
      false, false,
      ((v_i - 1) % 6) * 2,
      floor((v_i - 1) / 6) * 2,
      'hostile',
      '',
      null,
      true
    )
    returning id into v_npc_id;

    insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
    values (v_npc_id, v_def.ac, v_def.hp, v_def.max_hp, '', false, '{}'::text[]);
  end loop;
end;
$$;

-- Attach trigger to run_floor_state after insert/update
drop trigger if exists trigger_spawn_floor_enemies on public.run_floor_state;
create trigger trigger_spawn_floor_enemies
after insert or update of enemy_ids on public.run_floor_state
for each row
execute function public.spawn_floor_enemies();

-- Step 6: Report consumers of old columns before deletion.
-- Consumers found:
-- - apply_ai_npcs (migration 202612290012) inserts ac, hp, max_hp, notes into room_npcs.
-- - complete_ai_dm_turn (migration 202612300003) inserts ac, hp, max_hp, notes into room_npcs during NPC actions.
-- - frontend App.tsx selects ac, hp, max_hp, notes from room_npcs for display.
-- - Edge function ai-dm-turn selects name,npc_type,disposition,revealed,discovered from room_npcs (non-secret columns).
-- - ai_dm_atomic_action and ai_dm_hidden_npc_tests query room_npcs counts.
-- - set_npc_reveal function updates room_npcs discovered/revealed flags.

-- Step 7: Update UI to read secrets for host only (to be done in App.tsx later).

-- End migration.