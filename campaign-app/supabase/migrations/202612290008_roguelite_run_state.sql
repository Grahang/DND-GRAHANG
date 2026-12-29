-- Roguelite run state for campaign-floor progression.

create table if not exists public.campaign_memory (
  campaign_id uuid primary key references public.campaigns(id) on delete cascade,
  lore_flags jsonb not null default '{}'::jsonb,
  npc_memories jsonb not null default '{}'::jsonb,
  faction_shifts jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.party_meta_currency (
  campaign_id uuid primary key references public.campaigns(id) on delete cascade,
  balance bigint not null default 0 check (balance >= 0),
  lifetime_earned bigint not null default 0 check (lifetime_earned >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.campaign_runs (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  room_id uuid references public.rooms(id) on delete set null,
  status text not null default 'active'
    check (status in ('active', 'ended', 'wiped')),
  floor_number integer not null default 1 check (floor_number >= 1),
  floor_seed text not null,
  floor_template_id text not null default 'floor_1',
  temporary_inventory jsonb not null default '[]'::jsonb,
  temporary_buffs jsonb not null default '[]'::jsonb,
  meta_payout integer not null default 0 check (meta_payout >= 0),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  updated_at timestamptz not null default now()
);

create unique index if not exists campaign_runs_one_active_idx
  on public.campaign_runs (campaign_id)
  where status = 'active';

create table if not exists public.run_events (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.campaign_runs(id) on delete cascade,
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  event_type text not null,
  payload jsonb not null default '{}'::jsonb,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.wipe_proposals (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.campaign_runs(id) on delete cascade,
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  reason text not null,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'cancelled')),
  proposed_by uuid not null references auth.users(id) on delete restrict,
  resolved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.campaign_memory enable row level security;
alter table public.party_meta_currency enable row level security;
alter table public.campaign_runs enable row level security;
alter table public.run_events enable row level security;
alter table public.wipe_proposals enable row level security;

revoke all on public.campaign_memory from anon, authenticated;
revoke all on public.party_meta_currency from anon, authenticated;
revoke all on public.campaign_runs from anon, authenticated;
revoke all on public.run_events from anon, authenticated;
revoke all on public.wipe_proposals from anon, authenticated;

grant select on public.campaign_memory to authenticated;
grant select on public.party_meta_currency to authenticated;
grant select, insert, update on public.campaign_runs to authenticated;
grant select, insert on public.run_events to authenticated;
grant select, insert, update on public.wipe_proposals to authenticated;

create policy "campaign_memory_member"
on public.campaign_memory for select
to authenticated
using (grahang_internal.is_campaign_member(campaign_id));

create policy "party_currency_member"
on public.party_meta_currency for select
to authenticated
using (grahang_internal.is_campaign_member(campaign_id));

create policy "campaign_runs_member"
on public.campaign_runs for select
to authenticated
using (grahang_internal.is_campaign_member(campaign_id));

create policy "campaign_runs_host_update"
on public.campaign_runs for update
to authenticated
using (
  exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = auth.uid()
  )
)
with check (
  exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = auth.uid()
  )
);

create policy "run_events_member"
on public.run_events for select
to authenticated
using (grahang_internal.is_campaign_member(campaign_id));

create policy "wipe_proposals_member"
on public.wipe_proposals for select
to authenticated
using (grahang_internal.is_campaign_member(campaign_id));

create or replace function public.start_roguelite_run(p_room_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_run_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select * into v_room
  from public.rooms r
  where r.id = p_room_id
  for update;

  if not found then raise exception 'Room not found'; end if;
  if v_room.owner_id <> v_user then raise exception 'Only host can start run'; end if;

  update public.campaign_runs
  set status = 'ended',
      ended_at = now(),
      updated_at = now()
  where campaign_id = v_room.campaign_id
    and status = 'active';

  insert into public.campaign_memory (campaign_id)
  values (v_room.campaign_id)
  on conflict (campaign_id) do nothing;

  insert into public.party_meta_currency (campaign_id)
  values (v_room.campaign_id)
  on conflict (campaign_id) do nothing;

  insert into public.campaign_runs (
    campaign_id,
    room_id,
    floor_seed,
    floor_template_id,
    temporary_inventory,
    temporary_buffs
  )
  values (
    v_room.campaign_id,
    p_room_id,
    replace(gen_random_uuid()::text, '-', ''),
    'floor_1',
    '[]'::jsonb,
    '[]'::jsonb
  )
  returning id into v_run_id;

  insert into public.run_events (run_id, campaign_id, event_type, payload, created_by)
  values (
    v_run_id,
    v_room.campaign_id,
    'run.started',
    jsonb_build_object('label', 'Roguelite run', 'detail', 'Floor 1 started'),
    v_user
  );

  return v_run_id;
end;
$$;

revoke execute on function public.start_roguelite_run(uuid) from public, anon;
grant execute on function public.start_roguelite_run(uuid) to authenticated;

create or replace function public.clear_roguelite_floor(p_run_id uuid)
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

  select * into v_run
  from public.campaign_runs r
  where r.id = p_run_id
  for update;

  if not found then raise exception 'Run not found'; end if;
  if v_run.status <> 'active' then raise exception 'Run is not active'; end if;

  if exists (
    select 1
    from public.run_events re
    where re.run_id = p_run_id
      and re.event_type = 'floor.cleared'
      and (re.payload ->> 'floor')::integer = v_run.floor_number
  ) then
    return v_run.floor_number;
  end if;

  if not exists (
    select 1
    from public.rooms room
    where room.id = v_run.room_id
      and room.owner_id = v_user
  ) then raise exception 'Only host can clear floors'; end if;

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

revoke execute on function public.clear_roguelite_floor(uuid) from public, anon;
grant execute on function public.clear_roguelite_floor(uuid) to authenticated;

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

create or replace function public.confirm_roguelite_wipe(p_proposal_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_proposal public.wipe_proposals%rowtype;
  v_run public.campaign_runs%rowtype;
  v_room public.rooms%rowtype;
  v_new_run_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select * into v_proposal
  from public.wipe_proposals w
  where w.id = p_proposal_id
  for update;

  if not found or v_proposal.status <> 'pending' then raise exception 'Pending wipe proposal not found'; end if;

  select * into v_run
  from public.campaign_runs r
  where r.id = v_proposal.run_id
  for update;

  select * into v_room
  from public.rooms r
  where r.id = v_run.room_id;

  if v_room.owner_id <> v_user then raise exception 'Only host can confirm wipe'; end if;

  update public.wipe_proposals
  set status = 'confirmed',
      resolved_by = v_user,
      resolved_at = now()
  where id = p_proposal_id;

  update public.campaign_runs
  set status = 'wiped',
      ended_at = now(),
      temporary_inventory = '[]'::jsonb,
      temporary_buffs = '[]'::jsonb,
      updated_at = now()
  where id = v_run.id;

  insert into public.campaign_runs (
    campaign_id, room_id, floor_seed, floor_template_id,
    temporary_inventory, temporary_buffs
  )
  values (
    v_run.campaign_id, v_run.room_id, replace(gen_random_uuid()::text, '-', ''),
    'floor_1', '[]'::jsonb, '[]'::jsonb
  )
  returning id into v_new_run_id;

  insert into public.run_events (run_id, campaign_id, event_type, payload, created_by)
  values (
    v_new_run_id,
    v_run.campaign_id,
    'run.wiped_rewind',
    jsonb_build_object(
      'label', 'Wipe rewind',
      'detail', v_proposal.reason,
      'meta_currency_retained', v_run.meta_payout
    ),
    v_user
  );

  return v_new_run_id;
end;
$$;

revoke execute on function public.confirm_roguelite_wipe(uuid) from public, anon;
grant execute on function public.confirm_roguelite_wipe(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'campaign_runs'
  ) then
    alter publication supabase_realtime add table public.campaign_runs;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'party_meta_currency'
  ) then
    alter publication supabase_realtime add table public.party_meta_currency;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'run_events'
  ) then
    alter publication supabase_realtime add table public.run_events;
  end if;
end;
$$;
