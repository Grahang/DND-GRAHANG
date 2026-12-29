-- Tahap 1 item 3: rate limit AI-DM dicek di database sebelum memanggil AI.
-- Satu pengecekan di begin_ai_dm_turn berlaku untuk Gemini dan fallback
-- OpenRouter karena edge function selalu memanggil RPC ini sebelum provider.

create table if not exists public.ai_dm_rate_events (
  id bigint generated always as identity primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  requested_at timestamptz not null default now()
);

create index if not exists ai_dm_rate_events_room_time_idx
  on public.ai_dm_rate_events (room_id, requested_at desc);

create index if not exists ai_dm_rate_events_user_time_idx
  on public.ai_dm_rate_events (user_id, requested_at desc);

alter table public.ai_dm_rate_events enable row level security;
revoke all on public.ai_dm_rate_events from anon, authenticated;

-- Begin a turn. Rejects paused rooms, overlapping turns, and rate limits.
-- Limits: max 5 requests per user per 60 seconds and max 12 requests per room
-- per 60 seconds.
create or replace function public.begin_ai_dm_turn(
  p_room_id uuid,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_state public.ai_dm_room_state%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_request_id is null then raise exception 'AI-DM request id required'; end if;

  select * into v_room from public.rooms r where r.id = p_room_id;
  if not found then raise exception 'Room not found'; end if;
  if not exists (
    select 1 from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = v_user
      and rm.left_at is null
  ) then raise exception 'Not an active room member'; end if;

  insert into public.ai_dm_room_state (room_id)
  values (p_room_id)
  on conflict (room_id) do nothing;

  select * into v_state
  from public.ai_dm_room_state s
  where s.room_id = p_room_id
  for update;

  if v_state.paused then
    raise exception 'AI-DM is paused';
  end if;

  if v_state.turn_status in ('active', 'cancelling')
     and coalesce(v_state.turn_started_at, now() - interval '1 hour') > now() - interval '60 seconds' then
    raise exception 'AI-DM turn already active';
  end if;

  if (
    select count(*)
    from public.ai_dm_rate_events e
    where e.user_id = v_user
      and e.requested_at > now() - interval '60 seconds'
  ) >= 5 then
    raise exception 'AI-DM rate limit reached: try again shortly';
  end if;

  if (
    select count(*)
    from public.ai_dm_rate_events e
    where e.room_id = p_room_id
      and e.requested_at > now() - interval '60 seconds'
  ) >= 12 then
    raise exception 'AI-DM room rate limit reached: try again shortly';
  end if;

  update public.ai_dm_room_state
  set turn_status = 'active',
      active_request_id = p_request_id,
      turn_started_at = now(),
      cancel_requested_at = null,
      updated_at = now()
  where room_id = p_room_id;

  insert into public.ai_dm_rate_events (room_id, user_id)
  values (p_room_id, v_user);

  return jsonb_build_object(
    'paused', false,
    'turn_status', 'active',
    'active_request_id', p_request_id
  );
end;
$$;

revoke execute on function public.begin_ai_dm_turn(uuid, uuid) from public, anon;
grant execute on function public.begin_ai_dm_turn(uuid, uuid) to authenticated;
