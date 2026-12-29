-- Grahang Foundation follow-up
-- Run after 202612290001_grahang_foundation.sql.

drop policy if exists "characters_insert_owner" on public.characters;

create policy "characters_insert_owner_or_campaign_owner"
on public.characters for insert
to authenticated
with check (
  (
    owner_id = (select auth.uid())
    and grahang_internal.is_campaign_member(campaign_id)
  )
  or exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = (select auth.uid())
  )
);

drop policy if exists "characters_update_owner" on public.characters;

create policy "characters_update_owner_or_campaign_owner"
on public.characters for update
to authenticated
using (
  owner_id = (select auth.uid())
  or exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = (select auth.uid())
  )
)
with check (
  owner_id = (select auth.uid())
  or exists (
    select 1
    from public.campaigns c
    where c.id = campaign_id
      and c.owner_id = (select auth.uid())
  )
);
