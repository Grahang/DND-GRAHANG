-- AI-DM pause/cancel state and turn guards.

create table if not exists public.ai_dm_room_state (
  room_id uuid primary key references public.rooms(id) on delete cascade,
  paused boolean not null default false,
  turn_status text not null default 'idle'
    check (turn_status in ('idle', 'active', 'cancelling', 'cancelled')),
  active_request_id uuid,
  turn_started_at timestamptz,
  cancel_requested_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.ai_dm_room_state enable row level security;

revoke all on public.ai_dm_room_state from anon, authenticated;
grant select on public.ai_dm_room_state to authenticated;

drop policy if exists "ai_dm_room_state_member" on public.ai_dm_room_state;
create policy "ai_dm_room_state_member"
on public.ai_dm_room_state for select
to authenticated
using (grahang_internal.is_room_member(room_id));

-- Private helper used inside server mutations to reject late or stale turns.
create or replace function grahang_internal.assert_ai_dm_turn_active(
  p_room_id uuid,
  p_request_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_state public.ai_dm_room_state%rowtype;
begin
  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if not found
     or v_state.active_request_id is distinct from p_request_id
     or v_state.turn_status <> 'active' then
    raise exception 'AI-DM turn was cancelled';
  end if;
end;
$$;

revoke execute on function grahang_internal.assert_ai_dm_turn_active(uuid, uuid) from public;
revoke execute on function grahang_internal.assert_ai_dm_turn_active(uuid, uuid) from anon;
revoke execute on function grahang_internal.assert_ai_dm_turn_active(uuid, uuid) from authenticated;

-- Begin a turn. Rejects paused rooms and overlapping turns.
create or replace function public.begin_ai_dm_turn(
  p_room_id uuid,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null then raise exception 'AI-DM request id required'; end if;

  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  insert into public.ai_dm_room_state (room_id)
  values (p_room_id)
  on conflict (room_id) do nothing;

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if v_state.paused then
    raise exception 'AI-DM is paused';
  end if;

  if v_state.turn_status in ('active', 'cancelling')
     and coalesce(v_state.turn_started_at, now() - interval '1 hour') > now() - interval '60 seconds' then
    raise exception 'AI-DM turn already active';
  end if;

  update public.ai_dm_room_state
  set turn_status = 'active',
      active_request_id = p_request_id,
      turn_started_at = now(),
      cancel_requested_at = null,
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object(
    'paused', false,
    'turn_status', 'active',
    'active_request_id', p_request_id
  );
end;
$$;

revoke execute on function public.begin_ai_dm_turn(uuid, uuid) from public, anon;
grant execute on function public.begin_ai_dm_turn(uuid, uuid) to authenticated;

-- Release a turn after completion, timeout, error, or cancellation.
create or replace function public.finish_ai_dm_turn(
  p_room_id uuid,
  p_request_id uuid,
  p_outcome text default 'done'
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_state public.ai_dm_room_state%rowtype;
  v_new_status text;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null then raise exception 'AI-DM request id required'; end if;
  if p_outcome not in ('done', 'cancelled', 'timeout', 'error') then
    raise exception 'Invalid AI-DM turn outcome';
  end if;

  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  insert into public.ai_dm_room_state (room_id)
  values (p_room_id)
  on conflict (room_id) do nothing;

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if v_state.active_request_id is distinct from p_request_id then
    return jsonb_build_object(
      'paused', v_state.paused,
      'turn_status', v_state.turn_status,
      'active_request_id', v_state.active_request_id
    );
  end if;

  v_new_status := case
    when p_outcome = 'cancelled' or v_state.turn_status = 'cancelling' then 'cancelled'
    else 'idle'
  end;

  update public.ai_dm_room_state
  set turn_status = v_new_status,
      active_request_id = null,
      turn_started_at = null,
      cancel_requested_at = case when v_new_status = 'cancelled' then coalesce(cancel_requested_at, now()) else null end,
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object(
    'paused', v_state.paused,
    'turn_status', v_new_status,
    'active_request_id', null
  );
end;
$$;

revoke execute on function public.finish_ai_dm_turn(uuid, uuid, text) from public, anon;
grant execute on function public.finish_ai_dm_turn(uuid, uuid, text) to authenticated;

-- Commit the AI-DM narration event and release the turn atomically.
create or replace function public.complete_ai_dm_turn(
  p_room_id uuid,
  p_request_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
  v_next_revision bigint;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null then raise exception 'AI-DM request id required'; end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;

  if not found then raise exception 'Room not found'; end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if not found
     or v_state.active_request_id is distinct from p_request_id
     or v_state.turn_status <> 'active' then
    if v_state.turn_status in ('cancelling', 'cancelled') then
      raise exception 'AI-DM turn was cancelled';
    end if;
    raise exception 'AI-DM turn is not active';
  end if;

  v_next_revision := v_room.revision + 1;

  insert into public.campaign_events (
    room_id, revision, event_type, payload, actor_id, idempotency_key
  )
  values (
    p_room_id,
    v_next_revision,
    'ai.dm_turn',
    coalesce(p_payload, '{}'::jsonb),
    v_user,
    null
  );

  update public.rooms
  set revision = v_next_revision
  where id = p_room_id;

  update public.ai_dm_room_state
  set turn_status = 'idle',
      active_request_id = null,
      turn_started_at = null,
      cancel_requested_at = null,
      updated_at = now()
  where room_id = p_room_id;

  return jsonb_build_object('revision', v_next_revision);
end;
$$;

revoke execute on function public.complete_ai_dm_turn(uuid, uuid, jsonb) from public, anon;
grant execute on function public.complete_ai_dm_turn(uuid, uuid, jsonb) to authenticated;

-- Host-only pause toggle.
create or replace function public.set_ai_dm_paused(
  p_room_id uuid,
  p_paused boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_paused is null then raise exception 'Paused flag is required'; end if;

  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can pause AI-DM';
  end if;

  insert into public.ai_dm_room_state (room_id, paused, updated_at)
  values (p_room_id, p_paused, now())
  on conflict (room_id) do update set
    paused = excluded.paused,
    updated_at = now();

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id;

  return jsonb_build_object(
    'paused', v_state.paused,
    'turn_status', v_state.turn_status,
    'active_request_id', v_state.active_request_id
  );
end;
$$;

revoke execute on function public.set_ai_dm_paused(uuid, boolean) from public, anon;
grant execute on function public.set_ai_dm_paused(uuid, boolean) to authenticated;

-- Host-only cancel request for an active turn.
create or replace function public.cancel_ai_dm_turn(
  p_room_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can cancel AI-DM turns';
  end if;

  insert into public.ai_dm_room_state (room_id)
  values (p_room_id)
  on conflict (room_id) do nothing;

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if v_state.turn_status not in ('active', 'cancelling') then
    raise exception 'No active AI-DM turn';
  end if;

  if v_state.turn_status = 'active' then
    update public.ai_dm_room_state
    set turn_status = 'cancelling',
        cancel_requested_at = now(),
        updated_at = now()
    where room_id = p_room_id
    returning * into v_state;
  end if;

  return jsonb_build_object(
    'paused', v_state.paused,
    'turn_status', v_state.turn_status,
    'active_request_id', v_state.active_request_id
  );
end;
$$;

revoke execute on function public.cancel_ai_dm_turn(uuid) from public, anon;
grant execute on function public.cancel_ai_dm_turn(uuid) to authenticated;

-- Rebuild roll_room_dice with optional AI-DM turn guard.
drop function if exists public.roll_room_dice(uuid, text[], integer, text);

create or replace function public.roll_room_dice(
  p_room_id uuid,
  p_dice text[],
  p_modifier integer default 0,
  p_mode text default 'normal',
  p_ai_request_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_die text;
  v_sides integer;
  v_first integer;
  v_second integer;
  v_roll integer;
  v_total integer := p_modifier;
  v_rolls jsonb := '[]'::jsonb;
  v_detail text := '';
  v_is_nat20 boolean := false;
  v_is_nat1 boolean := false;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if array_length(p_dice, 1) is null or array_length(p_dice, 1) > 12 then
    raise exception 'Dice queue must contain 1 to 12 dice';
  end if;
  if p_mode not in ('normal', 'advantage', 'disadvantage') then
    raise exception 'Invalid roll mode';
  end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;

  if not found then raise exception 'Room not found'; end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  if p_ai_request_id is not null then
    perform grahang_internal.assert_ai_dm_turn_active(p_room_id, p_ai_request_id);
  end if;

  foreach v_die in array p_dice
  loop
    if v_die in ('d4','d6','d8','d10','d12','d20','d100') then
      if v_die = 'd100' then v_sides := 100;
      else v_sides := substr(v_die, 2)::integer;
      end if;

      v_first := 1 + floor(random() * v_sides)::integer;
      v_roll := v_first;

      if v_die = 'd20'
         and array_length(p_dice, 1) = 1
         and p_mode in ('advantage', 'disadvantage') then
        v_second := 1 + floor(random() * 20)::integer;
        if p_mode = 'advantage' then v_roll := greatest(v_first, v_second);
        else v_roll := least(v_first, v_second);
        end if;
        v_detail := v_detail || format('%s [%s/%s] ', v_die, v_first, v_second);
      else
        v_detail := v_detail || format('%s=%s ', v_die, v_roll);
      end if;

      v_rolls := v_rolls || jsonb_build_object('die', v_die, 'value', v_roll);
      v_total := v_total + v_roll;

      if v_die = 'd20' and v_roll = 20 then v_is_nat20 := true; end if;
      if v_die = 'd20' and v_roll = 1 then v_is_nat1 := true; end if;
    else
      raise exception 'Invalid dice type: %', v_die;
    end if;
  end loop;

  if v_is_nat20 then v_detail := v_detail || 'Nat 20';
  elsif v_is_nat1 then v_detail := v_detail || 'Nat 1';
  elsif p_modifier <> 0 then v_detail := v_detail || format('Modifier %s', p_modifier);
  end if;

  insert into public.campaign_events (
    room_id,
    revision,
    event_type,
    payload,
    actor_id,
    idempotency_key
  )
  values (
    p_room_id,
    v_room.revision + 1,
    'dice.roll',
    jsonb_build_object(
      'label', 'Dice roll',
      'detail', trim(v_detail),
      'mode', p_mode,
      'modifier', p_modifier,
      'rolls', v_rolls,
      'total', v_total,
      'nat20', v_is_nat20,
      'nat1', v_is_nat1
    ),
    v_user,
    null
  );

  update public.rooms
  set revision = revision + 1
  where id = p_room_id;

  return v_total;
end;
$$;

revoke execute on function public.roll_room_dice(uuid, text[], integer, text, uuid) from public, anon;
grant execute on function public.roll_room_dice(uuid, text[], integer, text, uuid) to authenticated;

-- Rebuild apply_ai_floor with optional AI-DM turn guard.
drop function if exists public.apply_ai_floor(uuid,text,text,text[],text[],text[],text);

create or replace function public.apply_ai_floor(
  p_run_id uuid,
  p_floor_template_id text,
  p_gimmick_id text,
  p_enemy_ids text[],
  p_reward_ids text[],
  p_shop_offer_ids text[],
  p_narration text,
  p_ai_request_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_run public.campaign_runs%rowtype;
  v_room public.rooms%rowtype;
  v_floor public.floor_templates%rowtype;
  v_enemy text;
  v_reward text;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if cardinality(p_enemy_ids) > 7 then raise exception 'Too many enemies'; end if;
  if cardinality(p_reward_ids) > 4 then raise exception 'Too many rewards'; end if;
  if cardinality(p_shop_offer_ids) > 6 then raise exception 'Too many shop offers'; end if;

  select * into v_run from public.campaign_runs r where r.id=p_run_id for update;
  if not found or v_run.status <> 'active' then raise exception 'Active run not found'; end if;
  select * into v_room from public.rooms r where r.id=v_run.room_id;
  if v_room.owner_id <> v_user then raise exception 'Only host can apply AI floor'; end if;

  if p_ai_request_id is not null then
    perform grahang_internal.assert_ai_dm_turn_active(v_room.id, p_ai_request_id);
  end if;

  select * into v_floor
  from public.floor_templates f
  where f.id=p_floor_template_id and f.enabled;
  if not found then raise exception 'Unknown floor template'; end if;

  if p_gimmick_id is not null and not exists (
    select 1 from public.gimmick_definitions g
    where g.id=p_gimmick_id and g.enabled
  ) then raise exception 'Unknown gimmick'; end if;

  foreach v_enemy in array p_enemy_ids loop
    if not exists (
      select 1 from public.enemy_definitions e
      where e.id=v_enemy and e.enabled
    ) then raise exception 'Unknown enemy: %', v_enemy; end if;
  end loop;

  foreach v_reward in array p_reward_ids loop
    if not exists (
      select 1 from public.loot_definitions l
      where l.id=v_reward and l.enabled
    ) then raise exception 'Unknown reward: %', v_reward; end if;
  end loop;

  foreach v_reward in array p_shop_offer_ids loop
    if not exists (
      select 1 from public.loot_definitions l
      where l.id=v_reward and l.enabled
    ) then raise exception 'Unknown shop offer: %', v_reward; end if;
  end loop;

  update public.campaign_runs
  set floor_template_id=p_floor_template_id,
      floor_seed=replace(gen_random_uuid()::text,'-',''),
      temporary_buffs=case
        when p_gimmick_id is null then '[]'::jsonb
        else jsonb_build_array(p_gimmick_id)
      end,
      updated_at=now()
  where id=p_run_id;

  insert into public.run_floor_state (
    run_id,floor_template_id,gimmick_id,enemy_ids,reward_ids,shop_offer_ids,
    encounter_status,state
  )
  values (
    p_run_id,p_floor_template_id,p_gimmick_id,p_enemy_ids,p_reward_ids,p_shop_offer_ids,
    'ready',jsonb_build_object('narration',p_narration,'generated_by','ai_dm')
  )
  on conflict (run_id) do update set
    floor_template_id=excluded.floor_template_id,
    gimmick_id=excluded.gimmick_id,
    enemy_ids=excluded.enemy_ids,
    reward_ids=excluded.reward_ids,
    shop_offer_ids=excluded.shop_offer_ids,
    encounter_status='ready',
    state=excluded.state,
    updated_at=now();

  insert into public.run_events (
    run_id,campaign_id,event_type,payload,created_by
  )
  values (
    p_run_id,v_run.campaign_id,'floor.generated',
    jsonb_build_object(
      'label','AI-DM floor',
      'detail',p_narration,
      'template',p_floor_template_id,
      'gimmick',p_gimmick_id,
      'enemies',p_enemy_ids,
      'rewards',p_reward_ids,
      'shop',p_shop_offer_ids
    ),
    v_user
  );

  return p_run_id;
end;
$$;

revoke execute on function public.apply_ai_floor(uuid,text,text,text[],text[],text[],text,uuid) from public,anon;
grant execute on function public.apply_ai_floor(uuid,text,text,text[],text[],text[],text,uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='ai_dm_room_state'
  ) then
    alter publication supabase_realtime add table public.ai_dm_room_state;
  end if;
end;
$$;
