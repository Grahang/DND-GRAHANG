drop policy if exists "room_members_update_host_or_self" on public.room_members;

create policy "room_members_update_host"
on public.room_members for update
to authenticated
using (grahang_internal.is_room_owner(room_id))
with check (grahang_internal.is_room_owner(room_id));