-- Tests for migration 202612300007_ai_dm_rate_limit.sql (roadmap item 3).
-- Rate limits are enforced in the database inside begin_ai_dm_turn.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(11);

-- host:     11111111-1111-1111-1111-111111111111
-- player:   22222222-2222-2222-2222-222222222222
-- third:    33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'rate-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'rate-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'rate-third@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Rate limit test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'Rate room', 'RAT001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player'),
  ('88888888-8888-8888-8888-888888888888', '55555555-5555-5555-5555-555555555555', '33333333-3333-3333-3333-333333333333', 'player');

-- Accepted turn records one rate event; failed turns do not.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$,
  'host can begin a turn under the rate limit'
);
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'done')$$,
  'host finishes the turn'
);
reset role;
select is(
  (select count(*)::int from public.ai_dm_rate_events where room_id = '55555555-5555-5555-5555-555555555555'),
  1,
  'accepted turn is recorded once'
);

-- User limit: 5 requests per 60 seconds.
insert into public.ai_dm_rate_events (room_id, user_id)
values
  ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111'),
  ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111'),
  ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111'),
  ('55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111');

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select throws_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb')$$,
  'P0001',
  'AI-DM rate limit reached: try again shortly',
  'user is blocked after 5 requests in 60 seconds'
);
reset role;
select is(
  (select count(*)::int from public.ai_dm_rate_events where room_id = '55555555-5555-5555-5555-555555555555'),
  5,
  'rejected request is not recorded'
);

-- Another user is still allowed (limit is per user).
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'cccccccc-cccc-cccc-cccc-cccccccccccc')$$,
  'another user can still begin a turn'
);
select lives_ok(
  $$select public.finish_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'done')$$,
  'player finishes the turn'
);
reset role;

-- Room limit: 12 requests per 60 seconds.
insert into public.ai_dm_rate_events (room_id, user_id)
select '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222'
from generate_series(1, 6);

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'dddddddd-dddd-dddd-dddd-dddddddddddd')$$,
  'P0001',
  'AI-DM room rate limit reached: try again shortly',
  'room is blocked after 12 requests in 60 seconds'
);
reset role;
select is(
  (select count(*)::int from public.ai_dm_rate_events where room_id = '55555555-5555-5555-5555-555555555555'),
  12,
  'rejected room request is not recorded'
);

-- Old events outside the 60 second window do not count.
update public.ai_dm_rate_events
set requested_at = now() - interval '2 minutes'
where room_id = '55555555-5555-5555-5555-555555555555';

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select lives_ok(
  $$select public.begin_ai_dm_turn('55555555-5555-5555-5555-555555555555', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee')$$,
  'user can begin again after old events leave the 60 second window'
);
reset role;
select is(
  (select count(*)::int from public.ai_dm_rate_events
   where room_id = '55555555-5555-5555-5555-555555555555'
     and requested_at > now() - interval '60 seconds'),
  1,
  'only the new turn is inside the active window'
);

SELECT * FROM finish();
ROLLBACK;
