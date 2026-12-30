-- Tests for migration 202612310000_item13_dm_control.sql (roadmap item 13).
-- DM control RPC: host-only access for moving tokens, updating NPC HP, and spawning enemies.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(21);

-- host:   11111111-1111-1111-1111-111111111111
-- player: 22222222-2222-2222-2222-222222222222
-- outsider: 33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'dm-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'dm-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'dm-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'DM control test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'DM room', 'DM001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

-- Insert an NPC with secrets for HP update tests
insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '55555555-5555-5555-5555-555555555555', 'Test NPC', 'neutral', true, false, 0, 0, 'neutral', false);

insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 14, 20, 20, 'secret notes', false, '{}'::text[]);

-- Insert two extra NPCs for enemy-delete tests
insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '55555555-5555-5555-5555-555555555555', 'Delete Test NPC 1', 'enemy', true, false, 1, 1, 'hostile', false);

insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 13, 15, 15, 'delete test notes', false, '{}'::text[]);

insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy)
values ('cccccccc-cccc-cccc-cccc-cccccccccccc', '55555555-5555-5555-5555-555555555555', 'Delete Test NPC 2', 'enemy', true, false, 2, 2, 'hostile', false);

insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
values ('cccccccc-cccc-cccc-cccc-cccccccccccc', 11, 8, 8, 'delete test notes 2', false, '{}'::text[]);

-- Insert a floor enemy for spawn/delete tests
insert into public.campaign_runs (id, campaign_id, room_id, status, floor_number, floor_seed)
values ('99999999-9999-9999-9999-999999999999', '44444444-4444-4444-4444-444444444444', '55555555-5555-5555-5555-555555555555', 'active', 1, 'seed-test');

insert into public.run_floor_state (run_id, floor_template_id, enemy_ids)
values ('99999999-9999-9999-9999-999999999999', 'floor_1', array['dock_ruffian']);

-- Host can move token (player kind)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_move_token('55555555-5555-5555-5555-555555555555', 'player', '22222222-2222-2222-2222-222222222222', 5, 3)$$,
  'host can move player token'
);
reset role;

-- Host can move token (npc kind)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_move_token('55555555-5555-5555-5555-555555555555', 'npc', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 2, 4)$$,
  'host can move npc token'
);
reset role;

-- Player cannot move token (not host)
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.dm_move_token('55555555-5555-5555-5555-555555555555', 'player', '22222222-2222-2222-2222-222222222222', 1, 1)$$,
  'Only the room host can move tokens'
);
reset role;

-- Outsider cannot move token
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.dm_move_token('55555555-5555-5555-5555-555555555555', 'player', '22222222-2222-2222-2222-222222222222', 1, 1)$$,
  'Only the room host can move tokens'
);
reset role;

-- Host can update NPC HP (positive)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_update_npc_hp('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 15)$$,
  'host can update NPC HP'
);
reset role;

-- Verify HP updated
select is(
  (select hp from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  15,
  'NPC HP updated to 15'
);

-- Host can update NPC HP to 0 (marks dead)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_update_npc_hp('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 0)$$,
  'host can mark NPC dead'
);
reset role;

-- Verify dead = true and HP = 0
select is(
  (select dead from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  true,
  'NPC marked dead'
);

-- Player cannot update NPC HP
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.dm_update_npc_hp('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 10)$$,
  'Only the room host can update NPC HP'
);
reset role;

-- Outsider cannot update NPC HP
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.dm_update_npc_hp('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 10)$$,
  'Only the room host can update NPC HP'
);
reset role;

-- Host can spawn enemy (creates NPC + secrets, deletes floor enemies)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_spawn_enemy('55555555-5555-5555-5555-555555555555', 'Kapten Pelabuhan', 13, 22, 'neutral', 'test enemy')$$,
  'host can spawn enemy'
);
reset role;

-- Verify floor enemies are NOT deleted after spawn
select ok(
  (select count(*) from public.room_npcs where room_id = '55555555-5555-5555-5555-555555555555' and floor_enemy = true) = 1,
  'floor enemies remain after spawn'
);

-- Verify new enemy has secret data
select ok(
  (select count(*) from public.room_npc_secrets s join public.room_npcs n on n.id = s.npc_id where n.name = 'Kapten Pelabuhan') = 1,
  'spawned enemy has secret data'
);

-- Player cannot spawn enemy
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.dm_spawn_enemy('55555555-5555-5555-5555-555555555555', 'Evil', 10, 10, 'hostile', 'test')$$,
  'Only the room host can spawn enemies'
);
reset role;

-- Outsider cannot spawn enemy
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.dm_spawn_enemy('55555555-5555-5555-5555-555555555555', 'Evil', 10, 10, 'hostile', 'test')$$,
  'Only the room host can spawn enemies'
);
reset role;

-- Host can delete enemy (using Delete Test NPC 1)
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_delete_enemy('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb')$$,
  'host can delete enemy'
);
reset role;

-- Verify enemy row removed
select ok(
  (select count(*) from public.room_npcs where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') = 0,
  'enemy row removed after delete'
);

-- Verify secret row removed
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') = 0,
  'enemy secret data removed after delete'
);

-- Player cannot delete enemy (using Delete Test NPC 2)
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.dm_delete_enemy('cccccccc-cccc-cccc-cccc-cccccccccccc')$$,
  'Only the room host can delete enemies'
);
reset role;

-- Outsider cannot delete enemy
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.dm_delete_enemy('cccccccc-cccc-cccc-cccc-cccccccccccc')$$,
  'Only the room host can delete enemies'
);
reset role;

-- Host can delete enemy 2
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.dm_delete_enemy('cccccccc-cccc-cccc-cccc-cccccccccccc')$$,
  'host can delete enemy 2'
);
reset role;

SELECT * FROM finish();
ROLLBACK;