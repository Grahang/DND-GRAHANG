-- Tahap 1 item 5: propose_roguelite_wipe wajib cek keanggotaan aktif room.

create or replace function public.propose_roguelite_wipe(p_run_id uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_run public.campaign_runs%rowtype;
  v_proposal_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Wipe reason required'; end if;

  select * into v_run
  from public.campaign_runs r
  where r.id = p_run_id
  for update;

  if not found or v_run.status <> 'active' then raise exception 'Active run not found'; end if;

  if not exists (
    select 1
    from public.room_members rm
    where rm.room_id = v_run.room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then
    raise exception 'Not an active room member';
  end if;

  insert into public.wipe_proposals (
    run_id, campaign_id, reason, proposed_by
  )
  values (p_run_id, v_run.campaign_id, trim(p_reason), v_user)
  returning id into v_proposal_id;

  return v_proposal_id;
end;
$$;

revoke execute on function public.propose_roguelite_wipe(uuid, text) from public, anon;
grant execute on function public.propose_roguelite_wipe(uuid, text) to authenticated;
