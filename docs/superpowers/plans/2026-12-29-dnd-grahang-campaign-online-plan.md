# Grahang Campaign Online - Implementation Plan

> Status: disetujui; Phase 0 foundation telah dibuat.

## Phase 0 - Foundation

1. Pilih framework web frontend yang mendukung SSR dan realtime.
2. Buat project workspace dan environment variables.
3. Tambahkan Supabase Auth, database, Realtime, Storage, dan Edge Functions.
4. Tambahkan lockfile dan pinned dependencies.
5. Tentukan format event, snapshot, revision, dan room member.

## Phase 1 - Authentication and Rooms

1. Buat login, register, logout, dan session handling.
2. Buat campaign create, campaign open, invite, dan join room.
3. Terapkan room membership server-side.
4. Tambahkan presence up to seven players.
5. Uji reconnect dan disconnected player behavior.

## Phase 2 - Campaign Database

1. Tambahkan tables untuk profiles, campaigns, rooms, characters, snapshots,
   events, checkpoints, and room members.
2. Enable RLS pada setiap table public.
3. Tambahkan room membership and character ownership policies.
4. Tambahkan monotonically increasing revision.
5. Tambahkan idempotency key untuk mutation AI/player.
6. Jalankan Supabase advisors dan test query.

## Phase 3 - Board and Character State

1. Bangun desktop layout dengan peta sebagai area utama.
2. Bangun mobile layout dengan bottom tab strip.
3. Bangun 12 x 8 grid dan token PC/NPC.
4. Bangun player strip, HP, AC, initiative, coordinate, and resources.
5. Bangun Story Log and round log.
6. Pastikan touch targets minimum 44 px.

## Phase 4 - Rules MVP

1. Implement checks, saves, combat, and dice pool.
2. Implement Advantage and Disadvantage.
3. Implement HP and initiative.
4. Tambahkan server-side action validator.
5. Tolak action dengan target atau value tidak valid.

## Phase 5 - AI-DM Gemini

1. Tambahkan AI-DM Edge Function dengan Gemini API.
2. Kirim read-only campaign context dan action allowlist.
3. Minta AI mengembalikan action JSON terstruktur.
4. Validasi setiap action sebelum apply.
5. Catat prompt hash, model, action, result, and error.
6. Tambahkan timeout, cancel, pause, token limit, and action budget.

## Phase 6 - Realtime and Transactions

1. Terapkan append-only event storage.
2. Apply event and snapshot secara atomik.
3. Broadcast state revision through Realtime.
4. Reject stale revisions.
5. Implement reconnect rehydrate.
6. Implement AI turn queue per room.

## Phase 7 - Checkpoints

1. Buat checkpoint sebelum encounter.
2. Buat checkpoint sesudah encounter.
3. Buat checkpoint sesudah round.
4. Buat atomic restore transaction.
5. Cancel active AI turn during restore.
6. Create rollback event and rehydrate all clients.

## Phase 8 - Verification

1. Uji satu hingga tujuh player dalam satu room.
2. Uji player owner cannot mutate another character.
3. Uji host-only protected state controls.
4. Uji stale write, reconnect, and duplicate event.
5. Uji Gemini failure and timeout.
6. Uji rollback setelah encounter and round.
7. Uji 360 px, 375 px, 768 px, 1024 px, and 1440 px layouts.
8. Uji no horizontal overflow and 44 px touch targets.
9. Jalankan Supabase db advisors.

## Validation Gates

- Authentication and room join must pass before board work.
- RLS and server authorization must pass before AI mutation.
- Rules/action validator must pass before Gemini can apply state.
- Atomic event/snapshot transaction must pass before Realtime broadcast.
- Reconnect and rollback must pass before public MVP.

## Deliberate Simplifications

- No line-of-sight in MVP.
- No PDF character import in MVP.
- No voice/video in MVP.
- No image generation in MVP.
- One AI provider: Gemini.
- Supabase free tier is the starting platform.
