-- Membership changes go through authorization-checked RPCs, not client UPDATEs.
revoke update on table public.room_members from public, anon, authenticated;

drop policy if exists "room_members_update_host_or_self" on public.room_members;
