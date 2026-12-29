-- Tests for migration 202612300004_wipe_propose_membership.sql (roadmap item 5).
-- propose_roguelite_wipe must reject users that are not active room members.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(9);

-- host:          11111111-1111-1111-1111-111111111111
-- active player: 22222222-2222-2222-2222-222222222222
-- left player:   33333333-3333-3333-3333-333333333333
-- outsider:      44444444-4444-4444-4444-444444444444
-- campaign:      55555555-5555-5555-5555-555555555555
-- room:          66666666-6666-6666-6666-666666666666
-- run:           77777777-7777-7777-7777-777777777777

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'wipe-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'wipe-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'wipe-left@test.com'),
  ('44444444-4444-4444-4444-444444444444', 'wipe-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'Wipe membership test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'Wipe room', 'WIP001');

insert into public.room_members (id, room_id, user_id, role, left_at)
values
  ('88888888-8888-8888-8888-888888888888', '66666666-6666-6666-6666-666666666666', '11111111-1111-1111-1111-111111111111', 'host', null),
  ('88888888-8888-8888-8888-888888888889', '66666666-6666-6666-6666-666666666666', '22222222-2222-2222-2222-222222222222', 'player', null),
  ('88888888-8888-8888-8888-888888888890', '66666666-6666-6666-6666-666666666666', '33333333-3333-3333-3333-333333333333', 'player', now());

insert into public.campaign_runs (id, campaign_id, room_id, floor_seed)
values ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '66666666-6666-6666-6666-666666666666', 'seed-wipe-test');

-- Outsider is rejected and creates nothing.
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select throws_ok(
  $$select public.propose_roguelite_wipe('77777777-7777-7777-7777-777777777777', 'outsider wipe')$$,
  'P0001',
  'Not an active room member',
  'outsider cannot propose a wipe'
);
reset role;
select is(
  (select count(*)::int from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'outsider proposal is not stored'
);

-- Member that already left is rejected and creates nothing.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.propose_roguelite_wipe('77777777-7777-7777-7777-777777777777', 'left member wipe')$$,
  'P0001',
  'Not an active room member',
  'member that left cannot propose a wipe'
);
reset role;
select is(
  (select count(*)::int from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  0,
  'left member proposal is not stored'
);

-- Active member can propose a wipe.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.propose_roguelite_wipe('77777777-7777-7777-7777-777777777777', 'party wipe')$$,
  'active room member can propose a wipe'
);
reset role;
select is(
  (select count(*)::int from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  1,
  'active member proposal is stored'
);
select is(
  (select proposed_by from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  '22222222-2222-2222-2222-222222222222'::uuid,
  'proposal records the active member as proposer'
);
select is(
  (select status from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  'pending',
  'new proposal is pending'
);
select is(
  (select reason from public.wipe_proposals where campaign_id = '55555555-5555-5555-5555-555555555555'),
  'party wipe',
  'proposal stores the reason'
);

SELECT * FROM finish();
ROLLBACK;
