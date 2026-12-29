-- Tests for migration 202612300003_hide_hidden_npc_events.sql (roadmap item 4).
-- Hidden NPC names must not appear in campaign_events.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(6);

-- host:     11111111-1111-1111-1111-111111111111
-- player:   22222222-2222-2222-2222-222222222222
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555
-- run:      88888888-8888-8888-8888-888888888888

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'npc-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'npc-player@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Hidden NPC test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Hidden NPC room', 'HID001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

insert into public.campaign_runs (id, campaign_id, room_id, floor_seed)
values ('88888888-8888-8888-8888-888888888888', '44444444-4444-4444-4444-444444444444', '55555555-5555-5555-5555-555555555555', 'seed-hidden-npc');

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$,
  'player begins an npc turn'
);
reset role;

set local role service_role;
select lives_ok(
  $$select public.complete_ai_dm_turn(
    '55555555-5555-5555-5555-555555555555',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
    '22222222-2222-2222-2222-222222222222',
    '{"type":"npc","narration":"Narasi uji","npcs":[
      {"name":"Kapten Terbuka","type":"humanoid","ac":13,"hp":22,"max_hp":22,"x":5,"y":3,"disposition":"neutral","discovered":true},
      {"name":"Mata-mata Tersembunyi","type":"humanoid","ac":12,"hp":18,"max_hp":22,"x":2,"y":2,"disposition":"hostile","discovered":false}
    ]}'::jsonb
  )$$,
  'player commits an npc action with one visible and one hidden npc'
);
reset role;

select is(
  (select payload -> 'npcs' from public.campaign_events
   where room_id = '55555555-5555-5555-5555-555555555555' and event_type = 'ai.dm_turn'),
  '["Kapten Terbuka"]'::jsonb,
  'event npcs list contains only the discovered npc'
);
select ok(
  (
    select position('Mata-mata Tersembunyi' in payload::text) = 0
    from public.campaign_events
    where room_id = '55555555-5555-5555-5555-555555555555' and event_type = 'ai.dm_turn'
  ),
  'hidden npc name does not appear anywhere in the event payload'
);
select is(
  (select count(*)::int from public.room_npcs where room_id = '55555555-5555-5555-5555-555555555555'),
  2,
  'both npcs are still created in room_npcs'
);
select is(
  (select count(*)::int from public.room_npcs
   where room_id = '55555555-5555-5555-5555-555555555555'
     and not discovered and not revealed),
  1,
  'hidden npc stays hidden in room_npcs'
);

SELECT * FROM finish();
ROLLBACK;
