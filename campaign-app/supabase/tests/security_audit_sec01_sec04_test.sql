-- Tests for audit bundle production SEC-01 and SEC-04 (Tahap 2).
-- SEC-01: NPC with discovered=false and revealed=false must not leak name, type,
--   disposition, HP/AC, nor secrets to non-owner.
-- SEC-04: Hidden initiative entry must not leak initiative score to non-owner.
BEGIN;
create extension if not exists pgtap with schema extensions;
select plan(12);

-- host:   11111111-1111-1111-1111-111111111111
-- player: 22222222-2222-2222-2222-222222222222
-- outsider: 33333333-3333-3333-3333-333333333333
-- campaign: 44444444-4444-4444-4444-444444444444
-- room:     55555555-5555-5555-5555-555555555555

insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'sec-host@test.com'),
  ('22222222-2222-2222-2222-222222222222', 'sec-player@test.com'),
  ('33333333-3333-3333-3333-333333333333', 'sec-outsider@test.com');

insert into public.campaigns (id, owner_id, name)
values ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'SEC audit test');

insert into public.rooms (id, campaign_id, owner_id, name, room_code)
values ('55555555-5555-5555-5555-555555555555', '44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111', 'SEC room', 'SEC001');

insert into public.room_members (id, room_id, user_id, role)
values
  ('66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', '11111111-1111-1111-1111-111111111111', 'host'),
  ('77777777-7777-7777-7777-777777777777', '55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'player');

-- Hidden NPC (discovered=false, revealed=false) with secrets.
insert into public.room_npcs (id, room_id, name, npc_type, discovered, revealed, x, y, disposition, floor_enemy)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '55555555-5555-5555-5555-555555555555', 'Hidden Spy', 'humanoid', false, false, 1, 1, 'hostile', false);

insert into public.room_npc_secrets (npc_id, ac, hp, max_hp, notes, dead, conditions)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 12, 18, 22, 'secret notes', false, '{}'::text[]);

-- SEC-01: player cannot read hidden NPC row (name/type/disposition filtered by RLS)
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select ok(
  (select count(*) from public.room_npcs where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'SEC-01: player cannot read hidden NPC row'
);
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'SEC-01: player cannot read hidden NPC secrets'
);
reset role;

-- SEC-01: host can read hidden NPC row and secrets
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select ok(
  (select count(*) from public.room_npcs where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 1,
  'SEC-01: host can read hidden NPC row'
);
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 1,
  'SEC-01: host can read hidden NPC secrets'
);
reset role;

-- SEC-01: outsider cannot read hidden NPC row/secrets
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select ok(
  (select count(*) from public.room_npcs where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'SEC-01: outsider cannot read hidden NPC row'
);
select ok(
  (select count(*) from public.room_npc_secrets where npc_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa') = 0,
  'SEC-01: outsider cannot read hidden NPC secrets'
);
reset role;

-- SEC-04: hidden initiative entry.
insert into public.room_combat_state (room_id, round, active_entry_id)
values ('55555555-5555-5555-5555-555555555555', 1, null);

insert into public.room_combat_initiative (id, room_id, token_kind, display_name, initiative_roll, hidden)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '55555555-5555-5555-5555-555555555555', 'npc', 'Hidden B', 17, true);

-- SEC-04: player cannot read hidden initiative entry (initiative_roll filtered by RLS)
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select ok(
  (select count(*) from public.room_combat_initiative where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') = 0,
  'SEC-04: player cannot read hidden initiative entry'
);
select ok(
  (select count(*) from public.room_combat_initiative where room_id = '55555555-5555-5555-5555-555555555555' and hidden = true) = 0,
  'SEC-04: player cannot read hidden initiative score'
);
reset role;

-- SEC-04: host can read hidden initiative entry and score
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select ok(
  (select count(*) from public.room_combat_initiative where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') = 1,
  'SEC-04: host can read hidden initiative entry'
);
select ok(
  (select initiative_roll from public.room_combat_initiative where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') = 17,
  'SEC-04: host can read hidden initiative score'
);
reset role;

-- SEC-04: outsider cannot read hidden initiative entry
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select ok(
  (select count(*) from public.room_combat_initiative where room_id = '55555555-5555-5555-5555-555555555555') = 0,
  'SEC-04: outsider cannot read initiative entries'
);
reset role;

SELECT * FROM finish();
ROLLBACK;
