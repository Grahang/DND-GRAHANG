-- Tahap 1 item 7: clear_roguelite_floor memakai lantai yang diharapkan
-- (p_expected_floor) agar klik ganda tidak melompati dua lantai.

-- Hapus versi lama (satu parameter) supaya pemanggil lama tidak bisa lewat.
drop function if exists public.clear_roguelite_floor(uuid);

create or replace function public.clear_roguelite_floor(
  p_run_id uuid,
  p_expected_floor integer
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_run public.campaign_runs%rowtype;
  v_next_floor integer;
  v_template text;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_expected_floor is null then raise exception 'Expected floor required'; end if;

  select * into v_run
  from public.campaign_runs r
  where r.id = p_run_id
  for update;

  if not found then raise exception 'Run not found'; end if;
  if v_run.status <> 'active' then raise exception 'Run is not active'; end if;

  if not exists (
    select 1
    from public.rooms room
    where room.id = v_run.room_id
      and room.owner_id = v_user
  ) then raise exception 'Only host can clear floors'; end if;

  -- Klik ganda atau permintaan basi: lantai yang diminta sudah dilewati.
  -- Kembalikan lantai aktif saat ini tanpa menaikkan lantai lagi.
  if v_run.floor_number <> p_expected_floor then
    if exists (
      select 1
      from public.run_events re
      where re.run_id = p_run_id
        and re.event_type = 'floor.cleared'
        and (re.payload ->> 'floor')::integer = p_expected_floor
    ) then
      return v_run.floor_number;
    end if;
    raise exception 'Floor is not the expected floor';
  end if;

  -- Lantai saat ini sudah tercatat selesai: idempoten.
  if exists (
    select 1
    from public.run_events re
    where re.run_id = p_run_id
      and re.event_type = 'floor.cleared'
      and (re.payload ->> 'floor')::integer = v_run.floor_number
  ) then
    return v_run.floor_number;
  end if;

  v_next_floor := v_run.floor_number + 1;
  v_template := case
    when v_next_floor = 2 then 'floor_2'
    when v_next_floor = 3 then 'floor_boss'
    else 'floor_' || v_next_floor
  end;

  update public.party_meta_currency
  set balance = balance + 1,
      lifetime_earned = lifetime_earned + 1,
      updated_at = now()
  where campaign_id = v_run.campaign_id;

  update public.campaign_runs
  set floor_number = v_next_floor,
      floor_template_id = v_template,
      floor_seed = replace(gen_random_uuid()::text, '-', ''),
      meta_payout = meta_payout + 1,
      updated_at = now()
  where id = p_run_id;

  insert into public.run_events (run_id, campaign_id, event_type, payload, created_by)
  values (
    p_run_id,
    v_run.campaign_id,
    'floor.cleared',
    jsonb_build_object(
      'label', 'Floor cleared',
      'detail', format('Floor %s completed; entered %s', v_run.floor_number, v_template),
      'floor', v_run.floor_number,
      'meta_currency_added', 1
    ),
    v_user
  );

  return v_next_floor;
end;
$$;

revoke execute on function public.clear_roguelite_floor(uuid, integer) from public, anon;
grant execute on function public.clear_roguelite_floor(uuid, integer) to authenticated;
