-- Tests for migration 202612300002_ai_dm_atomic_action.sql (roadmap items 2, 8, 9).
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(47);

-- Fixed IDs for this test transaction.
-- host:     11111111-1111-1111-1111-111111111111
-- player:   22222222-2222-2222-2222-222222222222
-- outsider: 33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555
-- run:      88888888-8888-8888-8888-888888888888

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'ai-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'ai-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'ai-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'AI atomic test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'AI room', 'AIT001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

insert into public.campaign_runs (id, campaign_id, room_id, floor_seed)
values ('88888888-8888-8888-8888-888888888888', '44444444-4444-4444-4444-444444444444', '55555555-5555-5555-5555-555555555555', 'seed-ai-test');

-- 1-4: only service_role can execute complete_ai_dm_turn.
select ok(
  not has_function_privilege('authenticated', 'public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)', 'execute'),
  'authenticated has no execute grant on complete_ai_dm_turn'
);
select ok(
  not has_function_privilege('anon', 'public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)', 'execute'),
  'anon has no execute grant on complete_ai_dm_turn'
);

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', '{"type":"narration","narration":"x"}'::jsonb)$$,
  '42501',
  'permission denied for function complete_ai_dm_turn',
  'authenticated cannot call complete_ai_dm_turn'
);
reset role;

set local role anon;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', '{"type":"narration","narration":"x"}'::jsonb)$$,
  '42501',
  'permission denied for function complete_ai_dm_turn',
  'anon cannot call complete_ai_dm_turn'
);
reset role;

-- 5-8: non-member actor is rejected and leaves no state.
set local role service_role;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '33333333-3333-3333-3333-333333333333', '{"type":"dice","dice":["d20"]}'::jsonb)$$,
  'P0001',
  'Not an active room member',
  'non-member actor is rejected'
);
reset role;
select is(
  (select revision from public.rooms where id = '55555555-5555-5555-5555-555555555555')::int,
  0,
  'rejected non-member leaves room revision unchanged'
);
select is(
  (select count(*)::int from public.campaign_events where room_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'rejected non-member writes no campaign event'
);
select is(
  (select count(*)::int from public.room_npcs where room_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'rejected non-member creates no npc'
);

-- 9-14: cancelled turn leaves no dice, npc, or floor state.
-- Dice.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb')$$,
  'host begins a dice turn'
);
select lives_ok(
  $$select public.cancel_ai_dm_turn('55555555-5555-5555-5555-555555555555')$$,
  'host cancels the dice turn'
);
reset role;
set local role service_role;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '11111111-1111-1111-1111-111111111111', '{"type":"dice","dice":["d20"],"modifier":0,"mode":"normal","narration":"x"}'::jsonb)$$,
  'P0001',
  'AI-DM turn was cancelled',
  'cancelled dice action is rejected'
);
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'cancelled')$$,
  'cancelled dice turn finishes'
);
reset role;
select is(
  (select count(*)::int from public.campaign_events where room_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'cancelled dice action leaves no dice event'
);

-- NPC.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'cccccccc-cccc-cccc-cccc-cccccccccccc')$$,
  'host begins an npc turn'
);
select lives_ok(
  $$select public.cancel_ai_dm_turn('55555555-5555-5555-5555-555555555555')$$,
  'host cancels the npc turn'
);
reset role;
set local role service_role;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'cccccccc-cccc-cccc-cccc-cccccccccccc', '11111111-1111-1111-1111-111111111111', '{"type":"npc","narration":"x","npcs":[{"name":"Kapten Pelabuhan","type":"humanoid","ac":13,"hp":22,"max_hp":22,"x":5,"y":3}]}'::jsonb)$$,
  'P0001',
  'AI-DM turn was cancelled',
  'cancelled npc action is rejected'
);
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'cancelled')$$,
  'cancelled npc turn finishes'
);
reset role;
select is(
  (select count(*)::int from public.room_npcs where room_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'cancelled npc action leaves no npc'
);

-- Floor.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'dddddddd-dddd-dddd-dddd-dddddddddddd')$$,
  'host begins a floor turn'
);
select lives_ok(
  $$select public.cancel_ai_dm_turn('55555555-5555-5555-5555-555555555555')$$,
  'host cancels the floor turn'
);
reset role;
set local role service_role;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'dddddddd-dddd-dddd-dddd-dddddddddddd', '11111111-1111-1111-1111-111111111111', '{"type":"floor","floor_template_id":"floor_1","gimmick_id":"alarm_chain","enemy_ids":["dock_ruffian"],"reward_ids":["smuggler_band"],"shop_offer_ids":["salt_ward"],"narration":"x"}'::jsonb)$$,
  'P0001',
  'AI-DM turn was cancelled',
  'cancelled floor action is rejected'
);
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'dddddddd-dddd-dddd-dddd-dddddddddddd', 'cancelled')$$,
  'cancelled floor turn finishes'
);
reset role;
select is(
  (select count(*)::int from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  0,
  'cancelled floor action leaves no floor state'
);
select is(
  (select count(*)::int from public.run_events where run_id = '88888888-8888-8888-8888-888888888888'),
  0,
  'cancelled floor action leaves no run event'
);
select is(
  (select floor_template_id from public.campaign_runs where id = '88888888-8888-8888-8888-888888888888'),
  'floor_1',
  'cancelled floor action leaves run floor unchanged'
);

-- Non-host can create the active floor once, non-host cannot regenerate it, host can.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee')$$,
  'player begins a floor turn'
);
reset role;
set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', '22222222-2222-2222-2222-222222222222', '{"type":"floor","floor_template_id":"floor_1","gimmick_id":"alarm_chain","enemy_ids":["dock_ruffian"],"reward_ids":["smuggler_band"],"shop_offer_ids":["salt_ward"],"narration":"Lantai satu"}'::jsonb)$$,
  'non-host can create a floor before it exists'
);
reset role;
select is(
  (select count(*)::int from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  1,
  'floor state is created'
);
select is(
  (select floor_template_id from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  'floor_1',
  'created floor uses the requested template'
);
select is(
  (select floor_number from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  1,
  'created floor records the active floor number'
);
select is(
  (select turn_status from public.ai_dm_room_state where room_id = '55555555-5555-5555-5555-555555555555'),
  'idle',
  'turn closes after a successful floor action'
);

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'ffffffff-ffff-ffff-ffff-ffffffffffff')$$,
  'player begins a second floor turn'
);
reset role;
set local role service_role;
select throws_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'ffffffff-ffff-ffff-ffff-ffffffffffff', '22222222-2222-2222-2222-222222222222', '{"type":"floor","floor_template_id":"floor_2","gimmick_id":"flood_tide","enemy_ids":["smuggler_archer"],"reward_ids":["iron_key"],"shop_offer_ids":["salt_ward"],"narration":"x"}'::jsonb)$$,
  'P0001',
  'Floor for this level is already generated',
  'non-host cannot regenerate the active floor'
);
reset role;
select is(
  (select floor_template_id from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  'floor_1',
  'blocked non-host regeneration leaves the floor unchanged'
);
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'ffffffff-ffff-ffff-ffff-ffffffffffff', 'error')$$,
  'blocked floor turn finishes'
);
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', '12121212-1212-1212-1212-121212121212')$$,
  'host begins a regeneration turn'
);
reset role;
set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', '12121212-1212-1212-1212-121212121212', '11111111-1111-1111-1111-111111111111', '{"type":"floor","floor_template_id":"floor_2","gimmick_id":"flood_tide","enemy_ids":["smuggler_archer"],"reward_ids":["iron_key"],"shop_offer_ids":["salt_ward"],"narration":"Lantai ulang"}'::jsonb)$$,
  'host can regenerate the active floor'
);
reset role;
select is(
  (select floor_template_id from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  'floor_2',
  'host regeneration updates the floor'
);
select is(
  (select floor_number from public.run_floor_state where run_id = '88888888-8888-8888-8888-888888888888'),
  1,
  'host regeneration keeps the active floor number'
);

-- Non-host can still commit npc and dice actions.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', '13131313-1313-1313-1313-131313131313')$$,
  'player begins an npc turn'
);
reset role;
set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', '13131313-1313-1313-1313-131313131313', '22222222-2222-2222-2222-222222222222', '{"type":"npc","narration":"NPC muncul","npcs":[{"name":"Kapten Pelabuhan","type":"humanoid","ac":13,"hp":22,"max_hp":22,"x":5,"y":3,"disposition":"neutral","discovered":false,"notes":"test"}]}'::jsonb)$$,
  'non-host can commit an npc action'
);
reset role;
select is(
  (select count(*)::int from public.room_npcs where room_id = '55555555-5555-5555-5555-555555555555' and floor_enemy = false),
  1,
  'npc action creates one room npc'
);
select is(
  (select turn_status from public.ai_dm_room_state where room_id = '55555555-5555-5555-5555-555555555555'),
  'idle',
  'turn closes after an npc action'
);

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', '14141414-1414-1414-1414-141414141414')$$,
  'player begins a dice roll turn'
);
reset role;
set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn('55555555-5555-5555-5555-555555555555', '14141414-1414-1414-1414-141414141414', '22222222-2222-2222-2222-222222222222', '{"type":"dice","dice":["d20"],"modifier":2,"mode":"advantage","narration":"Lempar dadu"}'::jsonb)$$,
  'non-host can commit a dice action'
);
reset role;
select is(
  (select count(*)::int from public.campaign_events where room_id = '55555555-5555-5555-5555-555555555555' and event_type = 'dice.roll'),
  1,
  'dice action writes one dice roll event'
);
select is(
  (select turn_status from public.ai_dm_room_state where room_id = '55555555-5555-5555-5555-555555555555'),
  'idle',
  'turn closes after a dice action'
);

SELECT * FROM finish();
ROLLBACK;
