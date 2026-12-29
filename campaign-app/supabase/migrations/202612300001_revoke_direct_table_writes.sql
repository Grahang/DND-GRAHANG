-- Tahap 1 item 1: revoke direct table writes that the frontend does not use.
--
-- The frontend only reads campaign_events and characters.
-- All writes go through security definer RPCs:
--   roll_room_dice, change_room_character_hp, upsert_room_character,
--   create_room_checkpoint, restore_room_checkpoint, ai-dm-turn RPCs, etc.
-- Those RPCs run as the function owner, so they are not affected by these revokes.

-- campaign_events: allow read only for authenticated clients.
revoke insert, update, delete on public.campaign_events from authenticated;
drop policy if exists "campaign_events_insert_member" on public.campaign_events;

-- characters: allow read only for authenticated clients.
revoke insert, update, delete on public.characters from authenticated;
drop policy if exists "characters_insert_owner" on public.characters;
drop policy if exists "characters_update_owner" on public.characters;

-- Read-only verification (run manually after applying):
-- select grantee, privilege_type
-- from information_schema.role_table_grants
-- where table_schema = 'public'
--   and table_name in ('campaign_events', 'characters')
--   and grantee = 'authenticated'
-- order by table_name, privilege_type;
-- Expected: only SELECT for both tables.
--
-- select tablename, policyname, cmd
-- from pg_policies
-- where schemaname = 'public'
--   and tablename in ('campaign_events', 'characters')
-- order by tablename, policyname;
-- Expected: no INSERT/UPDATE policies on these tables.
