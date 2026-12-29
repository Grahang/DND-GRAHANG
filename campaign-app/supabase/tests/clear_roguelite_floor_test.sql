-- Tests for migration 202612300005_clear_floor_expected_floor.sql (roadmap item 7).
-- Double-clicking Clear floor must not skip two floors.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(16);

-- host:     11111111-1111-1111-1111-111111111111
-- player:   22222222-2222-2222-2222-222222222222
-- campaign: 55555555-5555-5555-5555-555555555555
-- room:     66666666-6666-6666-6666-666666666666
-- run:      77777777-7777-7777-7777-777777777777

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'floor-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'floor-player@test.com');

insert into public.campaigns (id, owner_id, name)
values ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'Clear floor test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'Floor room', 'FLR001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('88888888-8888-8888-8888-888888888888', '66666666-6666-6666-6666-666666666666', '11111111-1111-1111-1111-111111111111', 'host'),
  ('88888888-8888-8888-8888-888888888889', '66666666-6666-6666-6666-666666666666', '22222222-2222-2222-2222-222222222222', 'player');

insert into public.party_meta_currency (campaign_id, balance, lifetime_earned)
values ('55555555-5555-5555-5555-555555555555', 0, 0);

insert into public.campaign_runs (id, campaign_id, room_id, floor_seed)
values ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '66666666-6666-6666-6666-666666666666', 'seed-floor-test');

-- Old one-argument function must be gone.
select is(
  to_regprocedure('public.clear_roguelite_floor(uuid)'),
  null::regprocedure,
  'old clear_roguelite_floor(uuid) is dropped'
);
select ok(
  has_function_privilege('authenticated', 'public.clear_roguelite_floor(uuid,integer)', 'execute'),
  'authenticated can execute the new clear_roguelite_floor signature'
);
select ok(
  not has_function_privilege('anon', 'public.clear_roguelite_floor(uuid,integer)', 'execute'),
  'anon cannot execute clear_roguelite_floor'
);

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select throws_ok(
  $$select public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777'::uuid)$$,
  '42883',
  'function public.clear_roguelite_floor(uuid) does not exist',
  'old one-argument call fails'
);

-- Double click: two calls with the same expected floor (1).
select is(
  public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777', 1),
  2::bigint,
  'first click moves floor 1 to floor 2'
);
select is(
  public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777', 1),
  2::bigint,
  'second click with stale expected floor returns the current floor'
);
reset role;

select is(
  (select floor_number from public.campaign_runs where id = '77777777-7777-7777-7777-777777777777'),
  2,
  'run stays on floor 2 after double click'
);
select is(
  (select count(*)::int from public.run_events
   where run_id = '77777777-7777-7777-7777-777777777777'
     and event_type = 'floor.cleared'
     and (payload ->> 'floor')::integer = 1),
  1,
  'only one floor 1 cleared event is written'
);
select is(
  (select balance from public.party_meta_currency where campaign_id = '55555555-5555-5555-5555-555555555555'),
  1::bigint,
  'double click gives only one shard'
);
select is(
  (select meta_payout from public.campaign_runs where id = '77777777-7777-7777-7777-777777777777'),
  1,
  'double click gives only one meta payout'
);
select is(
  (select floor_template_id from public.campaign_runs where id = '77777777-7777-7777-7777-777777777777'),
  'floor_2',
  'run moves to floor_2 template'
);

-- Expected floor that was never cleared is rejected.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select throws_ok(
  $$select public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777', 5)$$,
  'P0001',
  'Floor is not the expected floor',
  'stale expected floor without a cleared event is rejected'
);
reset role;

-- Non-host cannot clear floors.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777', 2)$$,
  'P0001',
  'Only host can clear floors',
  'non-host cannot clear floors'
);

-- Host can still progress normally from floor 2 to floor 3.
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select is(
  public.clear_roguelite_floor('77777777-7777-7777-7777-777777777777', 2),
  3::bigint,
  'host clears floor 2 to floor 3'
);
reset role;

select is(
  (select floor_number from public.campaign_runs where id = '77777777-7777-7777-7777-777777777777'),
  3,
  'run moves to floor 3'
);
select is(
  (select floor_template_id from public.campaign_runs where id = '77777777-7777-7777-7777-777777777777'),
  'floor_boss',
  'run moves to floor_boss template'
);

SELECT * FROM finish();
ROLLBACK;
