-- Migration 202701010000: Tahap 2 Item 13 - Re-create DM control functions.
-- dm_delete_enemy tidak ada di database online, dan dm_spawn_enemy masih versi lama
-- yang menghapus room_npcs. Migrasi 202612310000 diedit setelah terpasang, jadi
-- kami membuat ulang kedua fungsi ini di migrasi baru (tanpa mengubah migrasi lama).
-- Fungsi: dm_spawn_enemy (tanpa menghapus musuh) dan dm_delete_enemy (host saja).

-- 1. Host-only RPC: tambah musuh baru (dengan baris room_npc_secrets), TIDAK menghapus musuh lain.
drop function if exists public.dm_spawn_enemy(uuid, text, integer, integer, text, text);
create or replace function public.dm_spawn_enemy(
  p_room_id uuid,
  p_name text,
  p_ac integer,
  p_max_hp integer,
  p_disposition text default 'hostile',
  p_notes text default ''
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_run public.campaign_runs%rowtype;
  v_def public.enemy_definitions%rowtype;
  v_npc_id uuid;
  v_x integer;
  v_y integer;
  v_i integer := 0;
  v_ac integer := p_ac;
  v_max_hp integer := p_max_hp;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = p_room_id;

  if not found then
    raise exception 'Room not found';
  end if;

  -- Host-only check.
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can spawn enemies';
  end if;

  -- Look up enemy definition by name.
  select *
  into v_def
  from public.enemy_definitions e
  where e.name = p_name and e.enabled;

  if found then
    if v_ac is null then v_ac := v_def.ac; end if;
    if v_max_hp is null then v_max_hp := v_def.hp; end if;
  end if;

  if v_ac is null or v_ac < 1 or v_ac > 40 then
    raise exception 'Invalid AC';
  end if;
  if v_max_hp is null or v_max_hp < 1 or v_max_hp > 999 then
    raise exception 'Invalid max HP';
  end if;

  -- Determine active run.
  select *
  into v_run
  from public.campaign_runs r
  where r.room_id = p_room_id
    and r.status = 'active'
  order by r.started_at desc
  limit 1;

  -- dm_spawn_enemy TIDAK menghapus musuh apa pun; musuh baru ditambahkan ke peta.
  -- (Tidak ada DELETE dari room_npcs.)

  -- Calculate position: spread out, avoid overlap.
  v_i := v_i + 1;
  v_x := ((v_i - 1) % 6) * 2;
  v_y := floor((v_i - 1) / 6) * 2;

  while exists (
    select 1 from public.room_npcs
    where room_id = p_room_id and x = v_x and y = v_y
  ) loop
    v_x := v_x + 1;
    if v_x > 11 then
      v_x := 0;
      v_y := v_y + 1;
      if v_y > 7 then v_y := 0; end if;
    end if;
  end loop;

  -- Insert new NPC (not floor_enemy).
  insert into public.room_npcs (
    room_id, run_id, name, npc_type,
    discovered, revealed, x, y, disposition, created_by,
    floor_enemy
  )
  values (
    p_room_id, v_run.id, p_name, 'enemy',
    false, false, v_x, v_y, p_disposition, v_user, false
  )
  returning id into v_npc_id;

  -- Insert secret data.
  insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
  values (v_npc_id, v_ac, v_max_hp, v_max_hp, p_notes, false, '{}'::text[]);

  return v_npc_id;
end;
$$;

-- 2. Host-only RPC: hapus satu musuh yang dipilih (host saja).
drop function if exists public.dm_delete_enemy(uuid);
create or replace function public.dm_delete_enemy(
  p_npc_id uuid
) returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_npc public.room_npcs%rowtype;
  v_room public.rooms%rowtype;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_npc
  from public.room_npcs
  where id = p_npc_id;

  if not found then
    raise exception 'NPC not found';
  end if;

  select *
  into v_room
  from public.rooms r
  where r.id = v_npc.room_id;

  -- Host-only check.
  if v_room.owner_id <> v_user then
    raise exception 'Only the room host can delete enemies';
  end if;

  -- Delete NPC (room_npc_secrets cascade).
  delete from public.room_npcs
  where id = p_npc_id;
end;
$$;

-- 3. Revoke and grant execute permissions.
revoke execute on function public.dm_spawn_enemy(uuid, text, integer, integer, text, text) from public;
revoke execute on function public.dm_spawn_enemy(uuid, text, integer, integer, text, text) from anon;
revoke execute on function public.dm_delete_enemy(uuid) from public;
revoke execute on function public.dm_delete_enemy(uuid) from anon;

grant execute on function public.dm_spawn_enemy(uuid, text, integer, integer, text, text) to authenticated;
grant execute on function public.dm_delete_enemy(uuid) to authenticated;
