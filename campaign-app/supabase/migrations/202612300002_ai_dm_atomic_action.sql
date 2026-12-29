-- Tahap 1 item 2 + 8 + 9 (satu desain).
--
-- Edge Function memverifikasi user dari JWT dan meneruskan user id.
-- Satu RPC transaksional (complete_ai_dm_turn versi baru):
--   * hanya bisa dipanggil service_role (anon/authenticated dicabut);
--   * mengecek p_actor_id adalah member aktif room;
--   * mengecek guard giliran AI (request id + status active);
--   * menerapkan aksi (dadu / NPC / lantai), menulis event, menutup turn;
--   * semua dalam satu transaksi, jadi cancel tidak meninggalkan state
--     setengah jadi.
--
-- Aturan pemicu non-host:
--   * narasi, dadu, dan NPC tersembunyi boleh dipicu pemain mana pun;
--   * lantai baru boleh dipicu pemain mana pun, tetapi non-host hanya jika
--     lantai aktif run belum dibuat (belum ada run_floor_state untuk
--     floor_number aktif). Host tetap boleh membuat ulang lantai.

-- Tandai lantai berapa yang dibuat oleh run_floor_state.
alter table public.run_floor_state
  add column if not exists floor_number integer check (floor_number >= 1);

update public.run_floor_state f
set floor_number = r.floor_number
from public.campaign_runs r
where r.id = f.run_id
  and f.floor_number is null;

-- Fungsi lama diganti oleh satu RPC atomik.
drop function if exists public.apply_ai_npcs(uuid, jsonb, uuid);
drop function if exists public.complete_ai_dm_turn(uuid, uuid, jsonb);
drop function if exists public.apply_ai_floor(uuid, text, text, text[], text[], text[], text, uuid);
drop function if exists public.apply_ai_floor(uuid, text, text, text[], text[], text[], text);

create or replace function public.complete_ai_dm_turn(
  p_room_id uuid,
  p_request_id uuid,
  p_actor_id uuid,
  p_action jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := p_actor_id;
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
  v_action_type text;
  v_narration text;
  v_player_action text;
  v_next_revision bigint;
  v_roll_total integer;
  v_modifier integer := 0;
  v_mode text;
  v_die text;
  v_sides integer;
  v_first integer;
  v_second integer;
  v_roll integer;
  v_total integer;
  v_rolls jsonb := '[]'::jsonb;
  v_detail text := '';
  v_is_nat20 boolean := false;
  v_is_nat1 boolean := false;
  v_dice_count integer;
  v_run public.campaign_runs%rowtype;
  v_run_id uuid;
  v_floor public.floor_templates%rowtype;
  v_floor_template_id text;
  v_gimmick_id text;
  v_enemy_ids text[] := '{}'::text[];
  v_reward_ids text[] := '{}'::text[];
  v_shop_ids text[] := '{}'::text[];
  v_item text;
  v_npc_names jsonb := '[]'::jsonb;
  v_npc_item jsonb;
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
  v_npc_id uuid;
begin
  if v_actor is null then raise exception 'Actor id required'; end if;
  if p_request_id is null then raise exception 'AI-DM request id required'; end if;
  if p_action is null or jsonb_typeof(p_action) <> 'object' then
    raise exception 'AI action must be an object';
  end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;
  if not found then raise exception 'Room not found'; end if;

  -- RPC tetap mengecek keanggotaan room untuk user yang diteruskan edge function.
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_actor
      and rm.left_at is null
  ) then
    raise exception 'Not an active room member';
  end if;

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

  v_action_type := coalesce(p_action ->> 'type', '');
  if v_action_type not in ('narration', 'dice', 'story', 'floor', 'npc') then
    raise exception 'AI action is not allowed';
  end if;

  v_narration := coalesce(
    nullif(p_action ->> 'narration', ''),
    nullif(p_action ->> 'story', ''),
    'AI-DM menunggu keputusan party.'
  );
  v_player_action := coalesce(p_action ->> 'player_action', '');
  v_next_revision := v_room.revision;

  -- Aksi dadu
  if v_action_type = 'dice' then
    if jsonb_typeof(p_action -> 'dice') <> 'array' then
      raise exception 'AI dice action is invalid';
    end if;
    v_dice_count := jsonb_array_length(p_action -> 'dice');
    if v_dice_count < 1 or v_dice_count > 12 then
      raise exception 'AI dice action is invalid';
    end if;

    if jsonb_typeof(p_action -> 'modifier') = 'number'
       and (p_action ->> 'modifier')::numeric = trunc((p_action ->> 'modifier')::numeric) then
      v_modifier := (p_action ->> 'modifier')::numeric::integer;
    end if;

    v_mode := coalesce(nullif(p_action ->> 'mode', ''), 'normal');
    if v_mode not in ('normal', 'advantage', 'disadvantage') then
      raise exception 'Invalid roll mode';
    end if;
    if not (v_dice_count = 1 and (p_action -> 'dice' ->> 0) = 'd20') then
      v_mode := 'normal';
    end if;

    v_total := v_modifier;
    for v_item in select value from jsonb_array_elements_text(p_action -> 'dice') loop
      v_die := v_item;
      if v_die not in ('d4', 'd6', 'd8', 'd10', 'd12', 'd20', 'd100') then
        raise exception 'AI dice action is invalid';
      end if;
      if v_die = 'd100' then v_sides := 100;
      else v_sides := substr(v_die, 2)::integer;
      end if;

      v_first := 1 + floor(random() * v_sides)::integer;
      v_roll := v_first;

      if v_die = 'd20' and v_dice_count = 1 and v_mode in ('advantage', 'disadvantage') then
        v_second := 1 + floor(random() * 20)::integer;
        if v_mode = 'advantage' then v_roll := greatest(v_first, v_second);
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
    end loop;

    if v_is_nat20 then v_detail := v_detail || 'Nat 20';
    elsif v_is_nat1 then v_detail := v_detail || 'Nat 1';
    elsif v_modifier <> 0 then v_detail := v_detail || format('Modifier %s', v_modifier);
    end if;

    v_roll_total := v_total;
    v_next_revision := v_next_revision + 1;
    insert into public.campaign_events (
      room_id, revision, event_type, payload, actor_id, idempotency_key
    )
    values (
      p_room_id,
      v_next_revision,
      'dice.roll',
      jsonb_build_object(
        'label', 'Dice roll',
        'detail', trim(v_detail),
        'mode', v_mode,
        'modifier', v_modifier,
        'rolls', v_rolls,
        'total', v_total,
        'nat20', v_is_nat20,
        'nat1', v_is_nat1
      ),
      v_actor,
      null
    );
  end if;

  -- Aksi lantai
  if v_action_type = 'floor' then
    select * into v_run
    from public.campaign_runs r
    where r.room_id = p_room_id
      and r.status = 'active'
    order by r.started_at desc
    limit 1
    for update;
    if not found then raise exception 'No active roguelite run'; end if;

    v_floor_template_id := coalesce(p_action ->> 'floor_template_id', '');
    select * into v_floor
    from public.floor_templates f
    where f.id = v_floor_template_id and f.enabled;
    if not found then raise exception 'Unknown floor template'; end if;

    v_gimmick_id := nullif(p_action ->> 'gimmick_id', '');
    if v_gimmick_id is not null and not exists (
      select 1 from public.gimmick_definitions g
      where g.id = v_gimmick_id and g.enabled
    ) then
      raise exception 'Unknown gimmick';
    end if;

    if p_action ? 'enemy_ids' and jsonb_typeof(p_action -> 'enemy_ids') not in ('array', 'null') then
      raise exception 'Invalid enemy list';
    end if;
    if p_action ? 'reward_ids' and jsonb_typeof(p_action -> 'reward_ids') not in ('array', 'null') then
      raise exception 'Invalid reward list';
    end if;
    if p_action ? 'shop_offer_ids' and jsonb_typeof(p_action -> 'shop_offer_ids') not in ('array', 'null') then
      raise exception 'Invalid shop list';
    end if;

    select coalesce(array_agg(value), '{}'::text[])
    into v_enemy_ids
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_action -> 'enemy_ids') = 'array' then p_action -> 'enemy_ids' else '[]'::jsonb end
    );
    select coalesce(array_agg(value), '{}'::text[])
    into v_reward_ids
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_action -> 'reward_ids') = 'array' then p_action -> 'reward_ids' else '[]'::jsonb end
    );
    select coalesce(array_agg(value), '{}'::text[])
    into v_shop_ids
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_action -> 'shop_offer_ids') = 'array' then p_action -> 'shop_offer_ids' else '[]'::jsonb end
    );

    if cardinality(v_enemy_ids) > 7 then raise exception 'Too many enemies'; end if;
    if cardinality(v_reward_ids) > 4 then raise exception 'Too many rewards'; end if;
    if cardinality(v_shop_ids) > 6 then raise exception 'Too many shop offers'; end if;

    foreach v_item in array v_enemy_ids loop
      if not exists (
        select 1 from public.enemy_definitions e
        where e.id = v_item and e.enabled
      ) then raise exception 'Unknown enemy: %', v_item; end if;
    end loop;

    foreach v_item in array v_reward_ids loop
      if not exists (
        select 1 from public.loot_definitions l
        where l.id = v_item and l.enabled
      ) then raise exception 'Unknown reward: %', v_item; end if;
    end loop;

    foreach v_item in array v_shop_ids loop
      if not exists (
        select 1 from public.loot_definitions l
        where l.id = v_item and l.enabled
      ) then raise exception 'Unknown shop offer: %', v_item; end if;
    end loop;

    -- Non-host hanya boleh membuat lantai jika lantai aktif run belum dibuat.
    if v_room.owner_id <> v_actor then
      if exists (
        select 1 from public.run_floor_state f
        where f.run_id = v_run.id
          and f.floor_number = v_run.floor_number
      ) then
        raise exception 'Floor for this level is already generated';
      end if;
    end if;

    update public.campaign_runs
    set floor_template_id = v_floor_template_id,
        floor_seed = replace(gen_random_uuid()::text, '-', ''),
        temporary_buffs = case
          when v_gimmick_id is null then '[]'::jsonb
          else jsonb_build_array(v_gimmick_id)
        end,
        updated_at = now()
    where id = v_run.id;

    insert into public.run_floor_state (
      run_id, floor_template_id, gimmick_id, enemy_ids, reward_ids,
      shop_offer_ids, encounter_status, state, floor_number
    )
    values (
      v_run.id, v_floor_template_id, v_gimmick_id, v_enemy_ids, v_reward_ids,
      v_shop_ids, 'ready',
      jsonb_build_object('narration', v_narration, 'generated_by', 'ai_dm'),
      v_run.floor_number
    )
    on conflict (run_id) do update set
      floor_template_id = excluded.floor_template_id,
      gimmick_id = excluded.gimmick_id,
      enemy_ids = excluded.enemy_ids,
      reward_ids = excluded.reward_ids,
      shop_offer_ids = excluded.shop_offer_ids,
      encounter_status = 'ready',
      state = excluded.state,
      floor_number = excluded.floor_number,
      updated_at = now();

    insert into public.run_events (
      run_id, campaign_id, event_type, payload, created_by
    )
    values (
      v_run.id, v_run.campaign_id, 'floor.generated',
      jsonb_build_object(
        'label', 'AI-DM floor',
        'detail', v_narration,
        'template', v_floor_template_id,
        'gimmick', v_gimmick_id,
        'enemies', v_enemy_ids,
        'rewards', v_reward_ids,
        'shop', v_shop_ids
      ),
      v_actor
    );
  end if;

  -- Aksi NPC
  if v_action_type = 'npc' then
    if jsonb_typeof(p_action -> 'npcs') <> 'array' then
      raise exception 'NPC list must be an array';
    end if;
    if jsonb_array_length(p_action -> 'npcs') < 1 or jsonb_array_length(p_action -> 'npcs') > 8 then
      raise exception 'NPC list must contain 1 to 8 entries';
    end if;

    select r.id into v_run_id
    from public.campaign_runs r
    where r.room_id = p_room_id
      and r.status = 'active'
    order by r.started_at desc
    limit 1;

    for v_npc_item in select value from jsonb_array_elements(p_action -> 'npcs') loop
      if jsonb_typeof(v_npc_item) <> 'object' then
        raise exception 'Invalid NPC entry';
      end if;

      v_name := trim(coalesce(v_npc_item ->> 'name', ''));
      if char_length(v_name) < 1 or char_length(v_name) > 80 then
        raise exception 'Invalid NPC name';
      end if;

      v_type := coalesce(
        nullif(v_npc_item ->> 'type', ''),
        nullif(v_npc_item ->> 'npc_type', ''),
        'creature'
      );
      if v_type not in ('creature', 'humanoid', 'ally', 'enemy', 'boss', 'neutral') then
        raise exception 'Unknown NPC type: %', v_type;
      end if;

      if (v_npc_item ->> 'ac') is null or (v_npc_item ->> 'ac') !~ '^-?[0-9]+$' then
        raise exception 'Invalid NPC AC';
      end if;
      v_ac := (v_npc_item ->> 'ac')::integer;
      if v_ac < 1 or v_ac > 40 then raise exception 'Invalid NPC AC'; end if;

      if (v_npc_item ->> 'max_hp') is not null and (v_npc_item ->> 'max_hp') !~ '^-?[0-9]+$' then
        raise exception 'Invalid NPC HP';
      end if;
      if (v_npc_item ->> 'hp') is not null and (v_npc_item ->> 'hp') !~ '^-?[0-9]+$' then
        raise exception 'Invalid NPC HP';
      end if;

      if (v_npc_item ->> 'max_hp') is not null then
        v_max_hp := (v_npc_item ->> 'max_hp')::integer;
      elsif (v_npc_item ->> 'hp') is not null then
        v_max_hp := (v_npc_item ->> 'hp')::integer;
      else
        raise exception 'Invalid NPC HP';
      end if;
      if v_max_hp < 1 or v_max_hp > 999 then raise exception 'Invalid NPC HP'; end if;

      if (v_npc_item ->> 'hp') is not null then
        v_hp := (v_npc_item ->> 'hp')::integer;
      else
        v_hp := v_max_hp;
      end if;
      if v_hp < 0 or v_hp > v_max_hp then raise exception 'Invalid NPC HP'; end if;

      if (v_npc_item ->> 'x') is null or (v_npc_item ->> 'x') !~ '^[0-9]+$'
         or (v_npc_item ->> 'y') is null or (v_npc_item ->> 'y') !~ '^[0-9]+$' then
        raise exception 'Invalid NPC coordinate';
      end if;
      v_x := (v_npc_item ->> 'x')::integer;
      v_y := (v_npc_item ->> 'y')::integer;
      if v_x < 0 or v_x > 11 or v_y < 0 or v_y > 7 then
        raise exception 'Invalid NPC coordinate';
      end if;

      v_disposition := coalesce(nullif(v_npc_item ->> 'disposition', ''), 'neutral');
      if v_disposition not in ('friendly', 'neutral', 'hostile') then
        raise exception 'Unknown NPC disposition: %', v_disposition;
      end if;

      v_discovered := case
        when jsonb_typeof(v_npc_item -> 'discovered') = 'boolean'
          then (v_npc_item ->> 'discovered')::boolean
        else false
      end;

      v_notes := left(trim(coalesce(v_npc_item ->> 'notes', '')), 500);

      insert into public.room_npcs (
        room_id, run_id, name, npc_type, ac, hp, max_hp,
        discovered, revealed, x, y, disposition, notes, created_by
      )
      values (
        p_room_id, v_run_id, v_name, v_type, v_ac, v_hp, v_max_hp,
        v_discovered, false, v_x, v_y, v_disposition, v_notes, v_actor
      )
      returning id into v_npc_id;

      v_npc_names := v_npc_names || to_jsonb(v_name);
    end loop;
  end if;

  -- Event giliran AI + tutup turn dalam transaksi yang sama.
  v_next_revision := v_next_revision + 1;

  insert into public.campaign_events (
    room_id, revision, event_type, payload, actor_id, idempotency_key
  )
  values (
    p_room_id,
    v_next_revision,
    'ai.dm_turn',
    jsonb_build_object(
      'label', 'AI-Dungeon Master',
      'detail', v_narration,
      'action', v_action_type,
      'roll_total', v_roll_total,
      'npcs', v_npc_names,
      'player_action', v_player_action
    ),
    v_actor,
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

  return jsonb_build_object(
    'action', v_action_type,
    'roll_total', v_roll_total,
    'npcs', v_npc_names,
    'revision', v_next_revision
  );
end;
$$;

-- RPC AI hanya untuk Edge Function. anon dan authenticated tidak boleh memanggil.
revoke execute on function public.complete_ai_dm_turn(uuid, uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.complete_ai_dm_turn(uuid, uuid, uuid, jsonb) to service_role;
