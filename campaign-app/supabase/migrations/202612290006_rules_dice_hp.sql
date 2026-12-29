-- Core D&D 5.5e rules slice: dice rolls and player-owned HP changes.

create or replace function public.roll_room_dice(
  p_room_id uuid,
  p_dice text[],
  p_modifier integer default 0,
  p_mode text default 'normal'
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

revoke execute on function public.roll_room_dice(uuid, text[], integer, text) from public;
revoke execute on function public.roll_room_dice(uuid, text[], integer, text) from anon;
grant execute on function public.roll_room_dice(uuid, text[], integer, text) to authenticated;

create or replace function public.change_room_character_hp(
  p_room_id uuid,
  p_hp_change integer,
  p_temporary_change integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_character public.characters%rowtype;
  v_sheet jsonb;
  v_hp integer;
  v_temp integer;
  v_max integer;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select *
  into v_character
  from public.characters c
  where c.room_id = p_room_id
    and c.owner_id = v_user
  for update;

  if not found then raise exception 'Character not found'; end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  v_max := greatest(1, coalesce((v_character.sheet ->> 'maxHp')::integer, 1));
  v_hp := least(v_max, greatest(0, coalesce((v_character.sheet ->> 'hp')::integer, v_max) + p_hp_change));
  v_temp := greatest(0, coalesce((v_character.sheet ->> 'tempHp')::integer, 0) + p_temporary_change);

  v_sheet := v_character.sheet
    || jsonb_build_object('hp', v_hp, 'tempHp', v_temp);

  update public.characters
  set sheet = v_sheet,
      updated_at = now()
  where id = v_character.id;

  insert into public.campaign_events (
    room_id,
    revision,
    event_type,
    payload,
    actor_id,
    idempotency_key
  )
  select
    p_room_id,
    revision + 1,
    'character.hp_changed',
    jsonb_build_object(
      'label', v_character.name,
      'detail', format('HP %s -> %s / %s', coalesce((v_character.sheet ->> 'hp')::integer, v_max), v_hp, v_max),
      'hp', v_hp,
      'maxHp', v_max,
      'tempHp', v_temp
    ),
    v_user,
    null
  from public.rooms
  where id = p_room_id;

  update public.rooms
  set revision = revision + 1
  where id = p_room_id;

  return jsonb_build_object('hp', v_hp, 'tempHp', v_temp, 'maxHp', v_max);
end;
$$;

revoke execute on function public.change_room_character_hp(uuid, integer, integer) from public;
revoke execute on function public.change_room_character_hp(uuid, integer, integer) from anon;
grant execute on function public.change_room_character_hp(uuid, integer, integer) to authenticated;
