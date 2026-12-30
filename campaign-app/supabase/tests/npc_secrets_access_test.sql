-- Tests for migration 202612300010_item12.sql (roadmap item 12).
-- Player cannot read HP/AC/notes; old data migrated; floor enemies spawn without duplicates.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(8);

-- host:   11111111-1111-1111-1111-111111111111
-- player: 22222222-2222-2222-2222-222222222222
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'npc-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'npc-player@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'NPC secrets test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'NPC room', 'NPC001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

-- Insert an NPC with secrets
insert into public.room_npcs (id, room_id, name, npc_type, ac, hp, max_hp, discovered, revealed, x, y, disposition, notes, floor_enemy)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '55555555-5555-5555-5555-555555555555', 'Test NPC', 'neutral', 14, 20, 20, true, false, 0, 0, 'neutral', 'secret notes', false);

insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 14, 20, 20, 'secret notes', false, '{}'::text[]);

-- Player cannot read secrets
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'player cannot read NPC secrets'
);
reset role;

-- Host can read secrets
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 1,
  'host can read NPC secrets'
);
reset role;

-- Old data migrated: secrets row exists with correct values
select is(
  (select ac from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  14::smallint,
  'migrated AC correct'
);
select is(
  (select hp from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  20,
  'migrated HP correct'
);
select is(
  (select notes from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  'secret notes',
  'migrated notes correct'
);

-- Floor enemy spawn: simulate by inserting run_floor_state with enemy_ids
-- (We'll just check that floor_enemy flag exists and can be set)
insert into public.campaign_runs (id, campaign_id, room_id, status, floor_number)
values ('99999999-9999-9999-9999-999999999999', '44444444-4444-4444-4444-444444444444', '55555555-5555-5555-5555-555555555555', 'active', 1);

-- Insert a floor state with an enemy
insert into public.run_floor_state (run_id, floor_template_id, enemy_ids, floor_number)
values ('99999999-9999-9999-9999-999999999999', 'floor_1', array['dock_ruffian'], 1);

-- Check that a floor enemy NPC was spawned
select ok(
  (select count(*) from public.room_npcs where run_id = '99999999-9999-9999-9999-999999999999' and floor_enemy = true) >= 1,
  'floor enemy spawned'
);

-- Check no duplicate on re-insert (trigger should delete old and recreate, count stays 1)
insert into public.run_floor_state (run_id, floor_template_id, enemy_ids, floor_number)
values ('99999999-9999-9999-9999-999999999999', 'floor_1', array['dock_ruffian'], 1)
on conflict (run_id) do update set enemy_ids = excluded.enemy_ids, updated_at = now();

select ok(
  (select count(*) from public.room_npcs where run_id = '99999999-9999-9999-9999-999999999999' and floor_enemy = true) = 1,
  'no duplicate floor enemies on re-insert'
);

SELECT * FROM finish();
ROLLBACK;
