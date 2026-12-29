-- Atomic checkpoint and rollback for room state and room character sheets.

create or replace function public.create_room_checkpoint(
  p_room_id uuid,
  p_kind text default 'manual'
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_character_rows jsonb;
  v_snapshot_id uuid;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;
  if p_kind not in ('manual', 'round', 'encounter') then
    raise exception 'Invalid checkpoint kind';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;

  if not found then
    raise exception 'Room not found';
  end if;
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can create checkpoints';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', c.id,
      'owner_id', c.owner_id,
      'name', c.name,
      'sheet', c.sheet
    )
  ), '[]'::jsonb)
  into v_character_rows
  from public.characters c
  where c.room_id = p_room_id;

  insert into public.campaign_snapshots (
    room_id,
    revision,
    kind,
    state,
    created_by
  )
  values (
    p_room_id,
    v_room.revision,
    p_kind,
    jsonb_build_object(
      'room_state', coalesce(v_room.state, '{}'::jsonb),
      'characters', v_character_rows
    ),
    v_user
  )
  returning id into v_snapshot_id;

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
    v_room.revision,
    'checkpoint.created',
    jsonb_build_object(
      'label', 'Checkpoint',
      'detail', format('%s checkpoint dibuat pada revision %s', p_kind, v_room.revision),
      'snapshot_id', v_snapshot_id,
      'kind', p_kind
    ),
    v_user,
    null
  );

  return v_snapshot_id;
end;
$$;

revoke execute on function public.create_room_checkpoint(uuid, text) from public;
revoke execute on function public.create_room_checkpoint(uuid, text) from anon;
grant execute on function public.create_room_checkpoint(uuid, text) to authenticated;

create or replace function public.restore_room_checkpoint(
  p_snapshot_id uuid
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_snapshot public.campaign_snapshots%rowtype;
  v_room public.rooms%rowtype;
  v_character jsonb;
  v_character_id uuid;
  v_character_name text;
  v_character_sheet jsonb;
  v_new_revision bigint;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_snapshot
  from public.campaign_snapshots s
  where s.id = p_snapshot_id
  for update;

  if not found then
    raise exception 'Checkpoint not found';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = v_snapshot.room_id
  for update;

  if not found then
    raise exception 'Room not found';
  end if;
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can restore checkpoints';
  end if;

  v_new_revision := v_room.revision + 1;

  update public.rooms r
  set state = coalesce(v_snapshot.state -> 'room_state', '{}'::jsonb),
      revision = v_new_revision
  where r.id = v_room.id;

  for v_character in
    select * from jsonb_array_elements(coalesce(v_snapshot.state -> 'characters', '[]'::jsonb))
  loop
    v_character_id := (v_character ->> 'id')::uuid;
    v_character_name := v_character ->> 'name';
    v_character_sheet := coalesce(v_character -> 'sheet', '{}'::jsonb);

    update public.characters c
    set name = v_character_name,
        sheet = v_character_sheet,
        updated_at = now()
    where c.id = v_character_id
      and c.room_id = v_room.id;
  end loop;

  insert into public.campaign_events (
    room_id,
    revision,
    event_type,
    payload,
    actor_id,
    idempotency_key
  )
  values (
    v_room.id,
    v_new_revision,
    'checkpoint.restored',
    jsonb_build_object(
      'label', 'Checkpoint',
      'detail', format('%s checkpoint restored from revision %s', v_snapshot.kind, v_snapshot.revision),
      'snapshot_id', v_snapshot.id,
      'kind', v_snapshot.kind
    ),
    v_user,
    null
  );

  return v_new_revision;
end;
$$;

revoke execute on function public.restore_room_checkpoint(uuid) from public;
revoke execute on function public.restore_room_checkpoint(uuid) from anon;
grant execute on function public.restore_room_checkpoint(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'campaign_snapshots'
  ) then
    alter publication supabase_realtime add table public.campaign_snapshots;
  end if;
end;
$$;
