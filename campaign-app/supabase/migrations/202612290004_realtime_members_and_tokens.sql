-- Let active room members discover one another for room presence and synced UI.
drop policy if exists "room_members_select_member" on public.room_members;

create policy "room_members_select_member"
on public.room_members for select
to authenticated
using (
  user_id = (select auth.uid())
  or grahang_internal.is_room_owner(room_id)
  or grahang_internal.is_room_member(room_id)
);

-- Profiles of all active players in a shared room are visible.
drop policy if exists "profiles_select_authenticated" on public.profiles;

create policy "profiles_select_authenticated"
on public.profiles for select
to authenticated
using (
  id = (select auth.uid())
  or exists (
    select 1
    from public.room_members me
    join public.room_members mate
      on mate.room_id = me.room_id
     and mate.left_at is null
    where me.user_id = (select auth.uid())
      and me.left_at is null
      and mate.user_id = profiles.id
  )
);

-- Move only the calling player's token in the existing room state JSON.
create or replace function public.update_room_token(
  p_room_id uuid,
  p_x integer,
  p_y integer
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_tokens jsonb;
  v_state jsonb;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;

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

  if p_x < 0 or p_x > 11 or p_y < 0 or p_y > 7 then
    raise exception 'Token position is outside the board';
  end if;

  v_tokens := coalesce(v_room.state -> 'tokens', '{}'::jsonb);
  v_tokens := jsonb_set(
    v_tokens,
    array[v_user::text],
    jsonb_build_object('x', p_x, 'y', p_y),
    true
  );
  v_state := jsonb_set(
    coalesce(v_room.state, '{}'::jsonb),
    '{tokens}',
    v_tokens,
    true
  );

  update public.rooms
  set state = v_state,
      revision = revision + 1
  where id = p_room_id;
end;
$$;

revoke execute on function public.update_room_token(uuid, integer, integer) from public;
revoke execute on function public.update_room_token(uuid, integer, integer) from anon;
grant execute on function public.update_room_token(uuid, integer, integer) to authenticated;
