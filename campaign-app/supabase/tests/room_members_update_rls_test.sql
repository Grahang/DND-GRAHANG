BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(5);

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

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select results_eq(
  $$update public.room_members set role = 'spectator'
    where id = '66666666-6666-6666-6666-666666666666'
    returning role$$,
  array['spectator'],
  'room owner can update a member'
);

set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

select is_empty(
  $$update public.room_members set left_at = null
    where id = '66666666-6666-6666-6666-666666666666'
    returning id$$,
  'member cannot reactivate their membership'
);
select ok(
  (select left_at is not null from public.room_members where id = '66666666-6666-6666-6666-666666666666'),
  'denied reactivation leaves membership inactive'
);
select is_empty(
  $$update public.room_members set room_id = '55555555-5555-5555-5555-555555555555'
    where id = '66666666-6666-6666-6666-666666666666'
    returning id$$,
  'member cannot move their membership to another room'
);
select results_eq(
  $$select room_id from public.room_members where id = '66666666-6666-6666-6666-666666666666'$$,
  array['44444444-4444-4444-4444-444444444444'::uuid],
  'denied move leaves membership in its original room'
);

SELECT * FROM finish();
ROLLBACK;
