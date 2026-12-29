-- Roguelite temporary loot/shop and permanent hub upgrades.

create table if not exists public.hub_upgrade_definitions (
  id text primary key,
  name text not null,
  description text not null,
  cost integer not null check (cost >= 1),
  effect jsonb not null default '{}'::jsonb,
  enabled boolean not null default true
);

create table if not exists public.party_hub_upgrades (
  campaign_id uuid not null references public.campaigns(id) on delete cascade,
  upgrade_id text not null references public.hub_upgrade_definitions(id),
  purchased_by uuid references auth.users(id) on delete set null,
  purchased_at timestamptz not null default now(),
  primary key (campaign_id, upgrade_id)
);

insert into public.hub_upgrade_definitions (id,name,description,cost,effect)
values (
  'ward_of_first_breath',
  'Wahyu Napas Pertama',
  'Unlocks a narrative recovery scene after the first wipe.',
  2,
  jsonb_build_object('effect','first_wipe_recovery')
)
on conflict (id) do update set
  name=excluded.name,
  description=excluded.description,
  cost=excluded.cost,
  effect=excluded.effect,
  enabled=true;

alter table public.hub_upgrade_definitions enable row level security;
alter table public.party_hub_upgrades enable row level security;

revoke all on public.hub_upgrade_definitions from anon, authenticated;
revoke all on public.party_hub_upgrades from anon, authenticated;

grant select on public.hub_upgrade_definitions to authenticated;
grant select on public.party_hub_upgrades to authenticated;

create policy "hub_upgrade_catalog_read"
on public.hub_upgrade_definitions for select
to authenticated
using (enabled);

create policy "party_hub_upgrade_member"
on public.party_hub_upgrades for select
to authenticated
using (
  grahang_internal.is_campaign_member(campaign_id)
);

create or replace function public.collect_run_loot(
  p_run_id uuid,
  p_loot_id text,
  p_source text default 'reward'
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_run public.campaign_runs%rowtype;
  v_room public.rooms%rowtype;
  v_floor public.run_floor_state%rowtype;
  v_loot public.loot_definitions%rowtype;
  v_inventory jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_source not in ('reward','shop') then raise exception 'Invalid loot source'; end if;

  select * into v_run
  from public.campaign_runs r
  where r.id=p_run_id
  for update;
  if not found or v_run.status <> 'active' then raise exception 'Active run not found'; end if;

  select * into v_room
  from public.rooms r
  where r.id=v_run.room_id;
  if not exists (
    select 1
    from public.room_members rm
    where rm.room_id=v_run.room_id
      and rm.user_id=v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  select * into v_floor
  from public.run_floor_state f
  where f.run_id=p_run_id;
  if not found then raise exception 'Floor not generated'; end if;

  select * into v_loot
  from public.loot_definitions l
  where l.id=p_loot_id and l.enabled;
  if not found then raise exception 'Unknown loot'; end if;

  if p_source='reward' then
    if not (p_loot_id = any(v_floor.reward_ids)) then
      raise exception 'Loot is not a reward on this floor';
    end if;
  else
    if not (p_loot_id = any(v_floor.shop_offer_ids)) then
      raise exception 'Loot is not offered by this floor shop';
    end if;
    update public.party_meta_currency
    set balance=balance-1,
        updated_at=now()
    where campaign_id=v_run.campaign_id
      and balance >= 1;
    if not found then raise exception 'Not enough meta-currency'; end if;
  end if;

  v_inventory := coalesce(v_run.temporary_inventory,'[]'::jsonb);
  if v_inventory @> jsonb_build_array(p_loot_id) then
    raise exception 'Loot already collected';
  end if;
  v_inventory := v_inventory || jsonb_build_array(p_loot_id);

  update public.campaign_runs
  set temporary_inventory=v_inventory,
      updated_at=now()
  where id=p_run_id;

  insert into public.run_events (
    run_id,campaign_id,event_type,payload,created_by
  )
  values (
    p_run_id,v_run.campaign_id,'loot.collected',
    jsonb_build_object(
      'label','Loot',
      'detail',format('%s collected from %s',v_loot.name,p_source),
      'loot_id',p_loot_id,
      'source',p_source
    ),
    v_user
  );

  return jsonb_build_object(
    'loot_id',p_loot_id,
    'source',p_source,
    'inventory',v_inventory
  );
end;
$$;

revoke execute on function public.collect_run_loot(uuid,text,text) from public,anon;
grant execute on function public.collect_run_loot(uuid,text,text) to authenticated;

create or replace function public.purchase_hub_upgrade(
  p_campaign_id uuid,
  p_upgrade_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_campaign public.campaigns%rowtype;
  v_upgrade public.hub_upgrade_definitions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select * into v_campaign
  from public.campaigns c
  where c.id=p_campaign_id;
  if not found then raise exception 'Campaign not found'; end if;
  if v_campaign.owner_id <> v_user then raise exception 'Only host can purchase hub upgrades'; end if;

  if exists (
    select 1
    from public.campaign_runs r
    where r.campaign_id=p_campaign_id
      and r.status='active'
  ) then
    raise exception 'End or wipe the active run before hub purchase';
  end if;

  select * into v_upgrade
  from public.hub_upgrade_definitions u
  where u.id=p_upgrade_id and u.enabled;
  if not found then raise exception 'Unknown hub upgrade'; end if;

  if exists (
    select 1
    from public.party_hub_upgrades h
    where h.campaign_id=p_campaign_id
      and h.upgrade_id=p_upgrade_id
  ) then
    raise exception 'Hub upgrade already purchased';
  end if;

  update public.party_meta_currency
  set balance=balance-v_upgrade.cost,
      updated_at=now()
  where campaign_id=p_campaign_id
    and balance >= v_upgrade.cost;
  if not found then raise exception 'Not enough meta-currency'; end if;

  insert into public.party_hub_upgrades (
    campaign_id,upgrade_id,purchased_by
  )
  values (
    p_campaign_id,p_upgrade_id,v_user
  );

  update public.campaign_memory
  set lore_flags=coalesce(lore_flags,'{}'::jsonb)
    || jsonb_build_object('hub_upgrade_' || p_upgrade_id,true),
      updated_at=now()
  where campaign_id=p_campaign_id;

  return jsonb_build_object(
    'upgrade_id',p_upgrade_id,
    'cost',v_upgrade.cost
  );
end;
$$;

revoke execute on function public.collect_run_loot(uuid,text,text) from public,anon;
revoke execute on function public.purchase_hub_upgrade(uuid,text) from public,anon;
grant execute on function public.collect_run_loot(uuid,text,text) to authenticated;
grant execute on function public.purchase_hub_upgrade(uuid,text) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='party_hub_upgrades'
  ) then
    alter publication supabase_realtime add table public.party_hub_upgrades;
  end if;
end;
$$;
