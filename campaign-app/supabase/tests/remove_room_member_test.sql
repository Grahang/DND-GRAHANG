-- Tests for migration 202612300006_remove_room_member.sql (roadmap item 6).
-- Host removal, access loss, removed players cannot rejoin, and capacity 7.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(19);

-- host:    11111111-1111-1111-1111-111111111111
-- A:       22222222-2222-2222-2222-222222222222  (removed by host)
-- B:       33333333-3333-3333-3333-333333333333  (active member)
-- C:       44444444-4444-4444-4444-444444444444  (active member)
-- D:       55555555-5555-5555-5555-555555555555  (active member)
-- E:       66666666-6666-6666-6666-666666666666  (active member)
-- F:       77777777-7777-7777-7777-777777777777  (active member)
-- L:       88888888-8888-8888-8888-888888888888  (left normally)
-- outsider:99999999-9999-9999-9999-999999999999
-- campaign: aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
-- room:     bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'remove-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'remove-a@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'remove-b@test.com'),
  ('44444444-4444-4444-4444-444444444444', 'remove-c@test.com'),
  ('55555555-5555-5555-5555-555555555555', 'remove-d@test.com'),
  ('66666666-6666-6666-6666-666666666666', 'remove-e@test.com'),
  ('77777777-7777-7777-7777-777777777777', 'remove-f@test.com'),
  ('88888888-8888-8888-8888-888888888888', 'remove-left@test.com'),
  ('99999999-9999-9999-9999-999999999999', 'remove-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'Remove member test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'Remove room', 'REM001');

-- 7 active members (host + A..F) fill the room; L left normally.
insert into public.room_members (id, room_id, user_id, role, left_at)
values
  ('cccccccc-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '11111111-1111-1111-1111-111111111111', 'host', null),
  ('cccccccc-0000-0000-0000-000000000002', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222', 'player', null),
  ('cccccccc-0000-0000-0000-000000000003', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '33333333-3333-3333-3333-333333333333', 'player', null),
  ('cccccccc-0000-0000-0000-000000000004', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '44444444-4444-4444-4444-444444444444', 'player', null),
  ('cccccccc-0000-0000-0000-000000000005', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '55555555-5555-5555-5555-555555555555', 'player', null),
  ('cccccccc-0000-0000-0000-000000000006', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '66666666-6666-6666-6666-666666666666', 'player', null),
  ('cccccccc-0000-0000-0000-000000000007', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '77777777-7777-7777-7777-777777777777', 'player', null),
  ('cccccccc-0000-0000-0000-000000000008', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '88888888-8888-8888-8888-888888888888', 'player', now());

-- Non-host cannot remove a player.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select throws_ok(
  $$select public.remove_room_member('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '44444444-4444-4444-4444-444444444444')$$,
  'P0001',
  'Only host can remove players',
  'non-host cannot remove a player'
);

-- Host cannot remove themselves.
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select throws_ok(
  $$select public.remove_room_member('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '11111111-1111-1111-1111-111111111111')$$,
  'P0001',
  'Host cannot remove themselves',
  'host cannot remove themselves'
);
select throws_ok(
  $$select public.remove_room_member('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '99999999-9999-9999-9999-999999999999')$$,
  'P0001',
  'Active member not found',
  'host cannot remove a user that is not an active member'
);

-- Room capacity counts active members correctly when room is full (7).
set local request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select throws_ok(
  $$select public.join_room_by_code('REM001')$$,
  'P0001',
  'Room is full',
  'new player cannot join a full room'
);
set local request.jwt.claim.sub = '88888888-8888-8888-8888-888888888888';
select throws_ok(
  $$select public.join_room_by_code('REM001')$$,
  'P0001',
  'Room is full',
  'member that left cannot rejoin a full room'
);
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select lives_ok(
  $$select public.join_room_by_code('REM001')$$,
  'active member can rejoin while room is full'
);

-- Host removes active player A.
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.remove_room_member('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222')$$,
  'host removes active player A'
);
reset role;

select ok(
  (select left_at from public.room_members
   where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
     and user_id = '22222222-2222-2222-2222-222222222222') is not null,
  'removed member gets left_at'
);
select ok(
  (select removed_at from public.room_members
   where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
     and user_id = '22222222-2222-2222-2222-222222222222') is not null,
  'removed member gets removed_at'
);
select is(
  (select count(*)::int from public.room_members
   where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
     and left_at is null),
  6,
  'active member count drops to 6 after removal'
);

-- Removed player loses access immediately.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.join_room_by_code('REM001')$$,
  'P0001',
  'You were removed from this room',
  'removed player cannot rejoin even with a free slot'
);
select is(
  (select count(*)::int from public.rooms where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'),
  0,
  'removed player can no longer read the room'
);
select throws_ok(
  $$select public.update_room_token('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 1, 1)$$,
  'P0001',
  'Not an active room member',
  'removed player can no longer move a token'
);
select ok(
  not has_table_privilege('authenticated', 'public.room_members', 'UPDATE'),
  'authenticated clients cannot update room membership directly'
);
select throws_ok(
  $$update public.room_members
    set left_at = null
    where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
      and user_id = '22222222-2222-2222-2222-222222222222'$$,
  '42501',
  null,
  'removed player cannot reactivate membership with direct update'
);
select ok(
  (select left_at is not null from public.room_members
   where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
     and user_id = '22222222-2222-2222-2222-222222222222'),
  'denied direct update keeps removed member inactive'
);

-- Free slot can be used by a new player; removed player stays blocked.
set local request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select lives_ok(
  $$select public.join_room_by_code('REM001')$$,
  'new player can join after removal frees a slot'
);
reset role;
select is(
  (select count(*)::int from public.room_members
   where room_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
     and left_at is null),
  7,
  'active member count is back to 7'
);

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select throws_ok(
  $$select public.join_room_by_code('REM001')$$,
  'P0001',
  'You were removed from this room',
  'removed player stays blocked after the room is full again'
);

SELECT * FROM finish();
ROLLBACK;
