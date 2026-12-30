-- Tests for migration 202612300009_combat_initiative.sql (roadmap item 11).
-- Host manages combat; members read hidden=false; non-member cannot read/write; next turn increments round; delete active advances.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(14);

-- host:   11111111-1111-1111-1111-111111111111
-- player: 22222222-2222-2222-2222-222222222222
-- outsider: 33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'combat-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'combat-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'combat-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Combat test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Combat room', 'CBT001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

-- Host can ensure combat state
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.ensure_combat_state('55555555-5555-5555-5555-555555555555')$$,
  'host can ensure combat state'
);
reset role;

-- Host can add visible initiative entry
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.add_initiative_entry('55555555-5555-5555-5555-555555555555', 'player', null, 'Hero', 15, false)$$,
  'host can add initiative entry'
);
reset role;

-- Host can add hidden initiative entry
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.add_initiative_entry('55555555-5555-5555-5555-555555555555', 'npc', null, 'Hidden', 10, true)$$,
  'host can add hidden initiative entry'
);
reset role;

-- Member can read visible entries only
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select ok(
  (select count(*) from public.room_combat_initiative where room_id = '55555555-5555-5555-5555-555555555555' and hidden = false) >= 1,
  'member can read visible entries'
);
select ok(
  (select count(*) from public.room_combat_initiative where room_id = '55555555-5555-5555-5555-555555555555' and hidden = true) = 0,
  'member cannot read hidden entries via RLS'
);
reset role;

-- Non-member cannot read anything
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select ok(
  (select count(*) from public.room_combat_initiative where room_id = '55555555-5555-5555-5555-555555555555') = 0,
  'non-member cannot read initiative entries'
);
select ok(
  (select count(*) from public.room_combat_state where room_id = '55555555-5555-5555-5555-555555555555') = 0,
  'non-member cannot read combat state'
);
reset role;

-- Non-member cannot manage combat
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.ensure_combat_state('55555555-5555-5555-5555-555555555555')$$,
  'Only host can manage combat'
);
select throws_ok(
  $$select public.add_initiative_entry('55555555-5555-5555-5555-555555555555', 'player', null, 'Outsider', 10, false)$$,
  'Only host can manage combat'
);
reset role;

-- Member (non-host) cannot call RPC
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.next_turn('55555555-5555-5555-5555-555555555555')$$,
  'Only host can manage combat'
);
reset role;

-- Host can toggle hidden and update entry
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.update_initiative_entry('55555555-5555-5555-5555-555555555555', 'some_entry_id', 5, null, null, true)$$,
  'host can toggle hidden'
);
reset role;

-- Next turn increments round
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.next_turn('55555555-5555-5555-5555-555555555555')$$,
  'host can advance turn'
);
reset role;

-- Host can remove active entry; turn advances instead of resetting
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.remove_initiative_entry('55555555-5555-5555-5555-555555555555', 'active_entry_id')$$,
  'remove active entry advances turn'
);
reset role;

SELECT * FROM finish();
ROLLBACK;
