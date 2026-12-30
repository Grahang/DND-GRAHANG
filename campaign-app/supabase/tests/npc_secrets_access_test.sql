-- Tests for migration 202612300010_item12.sql (roadmap item 12).
-- Player cannot read HP/AC/notes from any table; secrets live only in room_npc_secrets.
-- Host can read; non-member cannot. Floor enemies spawn without duplicates.
-- AI NPCs carry secret data.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(10);

-- host:   11111111-1111-1111-1111-111111111111
-- player: 22222222-2222-2222-2222-222222222222
-- outsider: 33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'npc-host2@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'npc-player2@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'npc-outsider2@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'NPC secrets test 2');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'NPC room 2', 'NPC002');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

-- Insert an NPC without secret columns (secrets go to room_npc_secrets)
insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '55555555-5555-5555-5555-555555555555', 'Test NPC', 'neutral', true, false, 0, 0, 'neutral', false);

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

-- Outsider cannot read secrets
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'outsider cannot read NPC secrets'
);
reset role;

-- Player cannot create NPC (no INSERT grant on room_npcs)
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy) values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '55555555-5555-5555-5555-555555555555', 'Evil', 'enemy', true, false, 0, 0, 'hostile', false)$$,
  '42501',
  'permission denied for table room_npcs'
);
reset role;

-- Floor enemy spawn
insert into public.campaign_runs (id, campaign_id, room_id, status, floor_number, floor_seed)
values ('99999999-9999-9999-9999-999999999999', '44444444-4444-4444-4444-444444444444', '55555555-5555-5555-5555-555555555555', 'active', 1, 'seed-test');

insert into public.run_floor_state (run_id, floor_template_id, enemy_ids)
values ('99999999-9999-9999-9999-999999999999', 'floor_1', array['dock_ruffian']);

select ok(
  (select count(*) from public.room_npcs where run_id = '99999999-9999-9999-9999-999999999999' and floor_enemy = true) >= 1,
  'floor enemy spawned'
);

-- Spawned enemy is hidden (discovered=false, revealed=false)
select ok(
  (select bool_and(not discovered and not revealed) from public.room_npcs where run_id = '99999999-9999-9999-9999-999999999999' and floor_enemy = true),
  'spawned enemy is hidden'
);

-- Spawned enemy has secret data
select ok(
  (select count(*) from public.room_npc_secrets s join public.room_npcs n on n.id = s.npc_id where n.run_id = '99999999-9999-9999-9999-999999999999' and n.floor_enemy = true) >= 1,
  'spawned enemy has secret data'
);

-- No duplicate on re-insert
insert into public.run_floor_state (run_id, floor_template_id, enemy_ids)
values ('99999999-9999-9999-9999-999999999999', 'floor_1', array['dock_ruffian'])
on conflict (run_id) do update set enemy_ids = excluded.enemy_ids, updated_at = now();

select ok(
  (select count(*) from public.room_npcs where run_id = '99999999-9999-9999-9999-999999999999' and floor_enemy = true) = 1,
  'no duplicate floor enemies on re-insert'
);

-- Set up ai_dm_room_state for AI turn
insert into public.ai_dm_room_state (room_id, turn_status, active_request_id)
values ('55555555-5555-5555-5555-555555555555', 'active', 'dddddddd-dddd-dddd-dddd-dddddddddddd');

-- AI NPC via complete_ai_dm_turn (service_role)
set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'dddddddd-dddd-dddd-dddd-dddddddddddd', '11111111-1111-1111-1111-111111111111', '{"type":"npc","narration":"test","npcs":[{"name":"AI Goblin","npc_type":"enemy","ac":13,"hp":10,"max_hp":10,"discovered":true,"x":1,"y":1}]}'::jsonb)$$,
  'AI NPC creation succeeds'
);
reset role;

-- AI NPC has secret data
select ok(
  (select count(*) from public.room_npc_secrets s join public.room_npcs n on n.id = s.npc_id where n.name = 'AI Goblin') = 1,
  'AI NPC has secret data'
);

SELECT * FROM finish();
ROLLBACK;
