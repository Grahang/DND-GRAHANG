-- Bind character records to one campaign room and allow one character per player per room.

alter table public.characters
  add column if not exists room_id uuid references public.rooms(id) on delete cascade;

create index if not exists characters_room_owner_idx
  on public.characters (room_id, owner_id);

create unique index if not exists characters_one_per_player_per_room
  on public.characters (room_id, owner_id)
  where room_id is not null;

drop policy if exists "characters_select_member" on public.characters;
create policy "characters_select_member"
on public.characters for select
to authenticated
using (
  (
    room_id is not null
    and grahang_internal.is_room_member(room_id)
  )
  or (
    room_id is null
    and grahang_internal.is_campaign_member(campaign_id)
  )
);

drop policy if exists "characters_insert_owner" on public.characters;
drop policy if exists "characters_insert_owner_or_campaign_owner" on public.characters;

create policy "characters_insert_owner"
on public.characters for insert
to authenticated
with check (
  owner_id = (select auth.uid())
);

drop policy if exists "characters_update_owner" on public.characters;
drop policy if exists "characters_update_owner_or_campaign_owner" on public.characters;

create policy "characters_update_owner"
on public.characters for update
to authenticated
using (
  owner_id = (select auth.uid())
)
with check (
  owner_id = (select auth.uid())
);

create or replace function public.upsert_room_character(
  p_room_id uuid,
  p_name text,
  p_class_name text,
  p_level integer,
  p_species text,
  p_hp integer,
  p_max_hp integer,
  p_temp_hp integer,
  p_ac integer,
  p_initiative integer,
  p_speed integer,
  p_passive_perception integer
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_character_id uuid;
  v_sheet jsonb;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  if nullif(trim(p_name), '') is null then
    raise exception 'Character name is required';
  end if;

  if p_level < 1 or p_level > 20 then
    raise exception 'Level must be between 1 and 20';
  end if;

  if p_max_hp < 1 or p_hp < 0 or p_temp_hp < 0 or p_ac < 0 or p_speed < 0 then
    raise exception 'Character combat values are invalid';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = p_room_id;

  if not found then
    raise exception 'Room not found';
  end if;

  if not exists (
    select 1
    from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then
    raise exception 'Not an active room member';
  end if;

  v_sheet := jsonb_build_object(
    'name', trim(p_name),
    'className', trim(p_class_name),
    'level', p_level,
    'species', trim(p_species),
    'hp', p_hp,
    'maxHp', p_max_hp,
    'tempHp', p_temp_hp,
    'ac', p_ac,
    'initiative', p_initiative,
    'speed', p_speed,
    'passivePerception', p_passive_perception
  );

  insert into public.characters (
    campaign_id,
    room_id,
    owner_id,
    name,
    sheet
  )
  values (
    v_room.campaign_id,
    p_room_id,
    v_user,
    trim(p_name),
    v_sheet
  )
  on conflict (room_id, owner_id)
  where room_id is not null
  do update set
    name = excluded.name,
    sheet = excluded.sheet,
    updated_at = now()
  returning id into v_character_id;

  return v_character_id;
end;
$$;

revoke execute on function public.upsert_room_character(
  uuid, text, text, integer, text, integer, integer,
  integer, integer, integer, integer, integer
) from public;
revoke execute on function public.upsert_room_character(
  uuid, text, text, integer, text, integer, integer,
  integer, integer, integer, integer, integer
) from anon;
grant execute on function public.upsert_room_character(
  uuid, text, text, integer, text, integer, integer,
  integer, integer, integer, integer, integer
) to authenticated;

do $$
begin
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
