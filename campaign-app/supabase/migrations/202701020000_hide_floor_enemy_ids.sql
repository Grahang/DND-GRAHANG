-- Migration 202701020000: Tahap 2 - Sembunyikan enemy_ids lantai dari pemain.
-- Pemain bisa melihat enemy_ids lantai melalui policy run_floor_state_member.
-- Untuk menyembunyikan enemy_ids di level database, kita buat view yang menampilkan
-- enemy_ids hanya untuk host, dan array kosong untuk non-host.

-- 1. Revoke direct access to run_floor_state from authenticated users.
--    (Host masih bisa akses via service_role atau view.)
revoke select on public.run_floor_state from authenticated;

-- 2. Create a view that shows floor state with enemy_ids hidden from non-hosts.
create or replace view public.run_floor_state_safe as
select
  rfs.run_id,
  rfs.floor_template_id,
  rfs.gimmick_id,
  case
    when grahang_internal.is_room_owner(cr.room_id) then rfs.enemy_ids
    else '{}'::text[]
  end as enemy_ids,
  rfs.reward_ids,
  rfs.shop_offer_ids,
  rfs.encounter_status,
  rfs.state,
  rfs.floor_number,
  rfs.updated_at,
  rfs.created_at
from public.run_floor_state rfs
join public.campaign_runs cr on cr.id = rfs.run_id;

-- 3. Grant select on the view to authenticated users.
grant select on public.run_floor_state_safe to authenticated;

-- 4. Add RLS-like filtering via security_barrier on the view.
--    The view itself doesn't need RLS since it filters enemy_ids based on host check.
--    But we also need to ensure non-members can't see any rows at all.
--    We do this by adding a where clause that checks campaign membership.
create or replace view public.run_floor_state_safe as
select
  rfs.run_id,
  rfs.floor_template_id,
  rfs.gimmick_id,
  case
    when grahang_internal.is_room_owner(cr.room_id) then rfs.enemy_ids
    else '{}'::text[]
  end as enemy_ids,
  rfs.reward_ids,
  rfs.shop_offer_ids,
  rfs.encounter_status,
  rfs.state,
  rfs.floor_number,
  rfs.updated_at,
  rfs.created_at
from public.run_floor_state rfs
join public.campaign_runs cr on cr.id = rfs.run_id
where grahang_internal.is_campaign_member(cr.campaign_id);

-- 5. Re-grant select on the view.
grant select on public.run_floor_state_safe to authenticated;
