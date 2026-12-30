BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(12);

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'room-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'room-player@test.com');

insert into public.campaigns (id, owner_id, name)
values ('33333333-3333-3333-3333-333333333333', '11111111-1111-1111-1111-111111111111', 'RLS test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values
  ('44444444-4444-4444-4444-444444444444', '33333333-3333-3333-3333-333333333333', '11111111-1111-1111-1111-111111111111', 'Source', 'RLS001'),
  ('55555555-5555-5555-5555-555555555555', '33333333-3333-3333-3333-333333333333', '11111111-1111-1111-1111-111111111111', 'Target', 'RLS002');

insert into public.room_members (id, room_id, user_id, left_at)
values (
  '66666666-6666-6666-6666-666666666666',
  '44444444-4444-4444-4444-444444444444',
  '22222222-2222-2222-2222-222222222222',
  now() - interval '1 minute'
);

select ok(
  not has_table_privilege('authenticated', 'public.room_members', 'UPDATE'),
  'authenticated clients cannot update room_members directly'
);

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select throws_ok(
  $$update public.room_members set role = 'spectator'
    where id = '66666666-6666-6666-6666-666666666666'$$,
  '42501',
  null,
  'host cannot update a member directly'
);

set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

select throws_ok(
  $$update public.room_members set left_at = null
    where id = '66666666-6666-6666-6666-666666666666'$$,
  '42501',
  null,
  'member cannot reactivate their membership with a direct update'
);
select ok(
  (select left_at is not null from public.room_members where id = '66666666-6666-6666-6666-666666666666'),
  'denied reactivation leaves membership inactive'
);
select throws_ok(
  $$update public.room_members set room_id = '55555555-5555-5555-5555-555555555555'
    where id = '66666666-6666-6666-6666-666666666666'$$,
  '42501',
  null,
  'member cannot move their membership to another room with a direct update'
);
select is(
  (select room_id from public.room_members where id = '66666666-6666-6666-6666-666666666666'),
  '44444444-4444-4444-4444-444444444444'::uuid,
  'denied move leaves membership in its original room'
);

-- Join through RPC does not need the UPDATE grant.
select lives_ok(
  $$select public.join_room_by_code('RLS001')$$,
  'player can join through RPC without UPDATE grant'
);
reset role;
select ok(
  (select left_at is null from public.room_members where id = '66666666-6666-6666-6666-666666666666'),
  'RPC join reactivates the membership'
);

-- Host removal through RPC does not need the UPDATE grant.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select public.remove_room_member(
    '44444444-4444-4444-4444-444444444444',
    '22222222-2222-2222-2222-222222222222'
  )$$,
  'host can remove a player through RPC without UPDATE grant'
);
reset role;
select ok(
  (select removed_at is not null from public.room_members where id = '66666666-6666-6666-6666-666666666666'),
  'RPC removal marks the membership as removed'
);

-- Create room through RPC does not need the UPDATE grant.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select lives_ok(
  $$select * from public.create_campaign_room('RLS create', 'RLS created room')$$,
  'host can create a room through RPC without UPDATE grant'
);
reset role;
select ok(
  exists (
    select 1
    from public.room_members rm
    join public.rooms r on r.id = rm.room_id
    where r.name = 'RLS created room'
      and rm.user_id = '11111111-1111-1111-1111-111111111111'
      and rm.role = 'host'
  ),
  'RPC create room adds the host as a member'
);

SELECT * FROM finish();
ROLLBACK;
