-- Tahap 1 item 6: host dapat mengeluarkan pemain dari room.
--
-- - Kolom removed_at menandai pemain yang dikeluarkan (status "dikeluarkan").
-- - Pemain yang dikeluarkan langsung kehilangan akses karena left_at terisi.
-- - join_room_by_code menolak pemain yang sudah dikeluarkan.
-- - Cek kapasitas 7 pemain hanya menghitung member aktif, dan member aktif
--   yang join ulang tidak terblokir saat room penuh.

alter table public.room_members
  add column if not exists removed_at timestamptz;

create or replace function public.remove_room_member(
  p_room_id uuid,
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_member public.room_members%rowtype;
  v_removed_at timestamptz := now();
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_user_id is null then raise exception 'Member id required'; end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;
  if not found then raise exception 'Room not found'; end if;

  if v_room.owner_id <> v_user then
    raise exception 'Only host can remove players';
  end if;

  if p_user_id = v_user then
    raise exception 'Host cannot remove themselves';
  end if;

  select * into v_member
  from public.room_members rm
  where rm.room_id = p_room_id
    and rm.user_id = p_user_id
  for update;
  if not found or v_member.left_at is not null then
    raise exception 'Active member not found';
  end if;

  update public.room_members
  set left_at = v_removed_at,
      removed_at = v_removed_at
  where id = v_member.id;

  return jsonb_build_object('user_id', p_user_id, 'removed_at', v_removed_at);
end;
$$;

revoke execute on function public.remove_room_member(uuid, uuid) from public, anon;
grant execute on function public.remove_room_member(uuid, uuid) to authenticated;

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

  if exists (
    select 1
    from public.room_members rm
    where rm.room_id = v_room.id
      and rm.user_id = v_user
      and rm.removed_at is not null
  ) then
    raise exception 'You were removed from this room';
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
         and rm.left_at is null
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
