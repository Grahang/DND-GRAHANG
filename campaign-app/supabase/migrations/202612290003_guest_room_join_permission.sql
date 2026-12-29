-- Allow authenticated anonymous guests to execute the private join helper
-- through the public join_room_by_code RPC.

grant usage on schema grahang_internal to authenticated;

grant execute on function grahang_internal.join_room_by_code(text) to authenticated;
