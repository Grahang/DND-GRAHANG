-- Ensure wipe_proposals changes reach subscribed clients (was missing from publication).
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'wipe_proposals'
  ) then
    alter publication supabase_realtime add table public.wipe_proposals;
  end if;
end;
$$;
