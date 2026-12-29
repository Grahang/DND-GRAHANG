-- Server allowlists for AI-DM floor generation.

create table if not exists public.floor_templates (
  id text primary key,
  name text not null,
  boss boolean not null default false,
  description text not null,
  tags text[] not null default '{}'::text[],
  enabled boolean not null default true
);

create table if not exists public.gimmick_definitions (
  id text primary key,
  name text not null,
  description text not null,
  effect jsonb not null default '{}'::jsonb,
  enabled boolean not null default true
);

create table if not exists public.enemy_definitions (
  id text primary key,
  name text not null,
  ac integer not null,
  hp integer not null,
  threat text not null,
  enabled boolean not null default true
);

create table if not exists public.loot_definitions (
  id text primary key,
  name text not null,
  kind text not null,
  rarity text not null,
  effect jsonb not null default '{}'::jsonb,
  enabled boolean not null default true
);

create table if not exists public.run_floor_state (
  run_id uuid primary key references public.campaign_runs(id) on delete cascade,
  floor_template_id text not null references public.floor_templates(id),
  gimmick_id text references public.gimmick_definitions(id),
  enemy_ids text[] not null default '{}'::text[],
  reward_ids text[] not null default '{}'::text[],
  shop_offer_ids text[] not null default '{}'::text[],
  encounter_status text not null default 'ready'
    check (encounter_status in ('ready', 'active', 'cleared')),
  state jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

insert into public.floor_templates (id,name,boss,description,tags)
values
  ('floor_1','Gudang Pelabuhan',false,'Gudang pelabuhan gelap dengan jalur sempit dan patroli.',array['warehouse','naval']),
  ('floor_2','Lorong Guncang',false,'Lorong bergeser dengan jebakan dan musuh sporadis.',array['trap','mob']),
  ('floor_boss','Ruang Ranjau',true,'Arena boss dengan cover dan opsi loot berisiko.',array['boss','arena'])
on conflict (id) do update set
  name=excluded.name,
  boss=excluded.boss,
  description=excluded.description,
  tags=excluded.tags,
  enabled=true;

insert into public.gimmick_definitions (id,name,description,effect)
values
  ('flood_tide','Pasang Kapal','Bagian lantai berubah setiap round.',jsonb_build_object('turn_effect','moving_water')),
  ('alarm_chain','Rantai Alarm','Musuh bertambah jika alarm terpecahkan.',jsonb_build_object('escalation','alarm')),
  ('smuggler_mark','Tanda Penyelundup','Loot bergantung pada pilihan faksi.',jsonb_build_object('faction','smuggler'))
on conflict (id) do update set
  name=excluded.name,
  description=excluded.description,
  effect=excluded.effect,
  enabled=true;

insert into public.enemy_definitions (id,name,ac,hp,threat)
values
  ('dock_ruffian','Perampok Dermaga',12,18,'minion'),
  ('smuggler_archer','Pemanah Penyelundup',13,22,'ranged'),
  ('cargo_construct','Waduk Barang',15,38,'brute'),
  ('boss_iron_keeper','Penjaga Besi Pelabuhan',17,68,'boss')
on conflict (id) do update set
  name=excluded.name,
  ac=excluded.ac,
  hp=excluded.hp,
  threat=excluded.threat,
  enabled=true;

insert into public.loot_definitions (id,name,kind,rarity,effect)
values
  ('smuggler_band','Ikatan Penyelundup','trinket','uncommon',jsonb_build_object('effect','move_bonus')),
  ('salt_ward','Jimat Garam','wondrous','uncommon',jsonb_build_object('effect','cold_resistance')),
  ('iron_key','Kunci Besi','key','rare',jsonb_build_object('effect','unlock_cache')),
  ('reckless_rune','Runa Nekat','curse','rare',jsonb_build_object('effect','advantage_damage_risk'))
on conflict (id) do update set
  name=excluded.name,
  kind=excluded.kind,
  rarity=excluded.rarity,
  effect=excluded.effect,
  enabled=true;

alter table public.floor_templates enable row level security;
alter table public.gimmick_definitions enable row level security;
alter table public.enemy_definitions enable row level security;
alter table public.loot_definitions enable row level security;
alter table public.run_floor_state enable row level security;

revoke all on public.floor_templates from anon, authenticated;
revoke all on public.gimmick_definitions from anon, authenticated;
revoke all on public.enemy_definitions from anon, authenticated;
revoke all on public.loot_definitions from anon, authenticated;
revoke all on public.run_floor_state from anon, authenticated;

grant select on public.floor_templates to authenticated;
grant select on public.gimmick_definitions to authenticated;
grant select on public.enemy_definitions to authenticated;
grant select on public.loot_definitions to authenticated;
grant select on public.run_floor_state to authenticated;

create policy "floor_catalog_read"
on public.floor_templates for select to authenticated using (enabled);
create policy "gimmick_catalog_read"
on public.gimmick_definitions for select to authenticated using (enabled);
create policy "enemy_catalog_read"
on public.enemy_definitions for select to authenticated using (enabled);
create policy "loot_catalog_read"
on public.loot_definitions for select to authenticated using (enabled);

create or replace function public.apply_ai_floor(
  p_run_id uuid,
  p_floor_template_id text,
  p_gimmick_id text,
  p_enemy_ids text[],
  p_reward_ids text[],
  p_shop_offer_ids text[],
  p_narration text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_run public.campaign_runs%rowtype;
  v_room public.rooms%rowtype;
  v_floor public.floor_templates%rowtype;
  v_enemy text;
  v_reward text;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if cardinality(p_enemy_ids) > 7 then raise exception 'Too many enemies'; end if;
  if cardinality(p_reward_ids) > 4 then raise exception 'Too many rewards'; end if;
  if cardinality(p_shop_offer_ids) > 6 then raise exception 'Too many shop offers'; end if;

  select * into v_run from public.campaign_runs r where r.id=p_run_id for update;
  if not found or v_run.status <> 'active' then raise exception 'Active run not found'; end if;
  select * into v_room from public.rooms r where r.id=v_run.room_id;
  if v_room.owner_id <> v_user then raise exception 'Only host can apply AI floor'; end if;

  select * into v_floor
  from public.floor_templates f
  where f.id=p_floor_template_id and f.enabled;
  if not found then raise exception 'Unknown floor template'; end if;

  if p_gimmick_id is not null and not exists (
    select 1 from public.gimmick_definitions g
    where g.id=p_gimmick_id and g.enabled
  ) then raise exception 'Unknown gimmick'; end if;

  foreach v_enemy in array p_enemy_ids loop
    if not exists (
      select 1 from public.enemy_definitions e
      where e.id=v_enemy and e.enabled
    ) then raise exception 'Unknown enemy: %', v_enemy; end if;
  end loop;

  foreach v_reward in array p_reward_ids loop
    if not exists (
      select 1 from public.loot_definitions l
      where l.id=v_reward and l.enabled
    ) then raise exception 'Unknown reward: %', v_reward; end if;
  end loop;

  foreach v_reward in array p_shop_offer_ids loop
    if not exists (
      select 1 from public.loot_definitions l
      where l.id=v_reward and l.enabled
    ) then raise exception 'Unknown shop offer: %', v_reward; end if;
  end loop;

  update public.campaign_runs
  set floor_template_id=p_floor_template_id,
      floor_seed=replace(gen_random_uuid()::text,'-',''),
      temporary_buffs=case
        when p_gimmick_id is null then '[]'::jsonb
        else jsonb_build_array(p_gimmick_id)
      end,
      updated_at=now()
  where id=p_run_id;

  insert into public.run_floor_state (
    run_id,floor_template_id,gimmick_id,enemy_ids,reward_ids,shop_offer_ids,
    encounter_status,state
  )
  values (
    p_run_id,p_floor_template_id,p_gimmick_id,p_enemy_ids,p_reward_ids,p_shop_offer_ids,
    'ready',jsonb_build_object('narration',p_narration,'generated_by','ai_dm')
  )
  on conflict (run_id) do update set
    floor_template_id=excluded.floor_template_id,
    gimmick_id=excluded.gimmick_id,
    enemy_ids=excluded.enemy_ids,
    reward_ids=excluded.reward_ids,
    shop_offer_ids=excluded.shop_offer_ids,
    encounter_status='ready',
    state=excluded.state,
    updated_at=now();

  insert into public.run_events (
    run_id,campaign_id,event_type,payload,created_by
  )
  values (
    p_run_id,v_run.campaign_id,'floor.generated',
    jsonb_build_object(
      'label','AI-DM floor',
      'detail',p_narration,
      'template',p_floor_template_id,
      'gimmick',p_gimmick_id,
      'enemies',p_enemy_ids,
      'rewards',p_reward_ids,
      'shop',p_shop_offer_ids
    ),
    v_user
  );

  return p_run_id;
end;
$$;

revoke execute on function public.apply_ai_floor(uuid,text,text,text[],text[],text[],text) from public,anon;
grant execute on function public.apply_ai_floor(uuid,text,text,text[],text[],text[],text) to authenticated;

create policy "run_floor_state_member"
on public.run_floor_state for select
to authenticated
using (
  exists (
    select 1
    from public.campaign_runs r
    where r.id=run_id
      and grahang_internal.is_campaign_member(r.campaign_id)
  )
);

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='run_floor_state'
  ) then
    alter publication supabase_realtime add table public.run_floor_state;
  end if;
end;
$$;
