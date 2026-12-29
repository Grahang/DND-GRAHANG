# Supabase Setup

## 1. Jalankan migration

Buka Supabase Dashboard:

1. Masuk ke project.
2. Buka `SQL Editor`.
3. Jalankan isi file pertama:
   `supabase/migrations/202612290001_grahang_foundation.sql`
4. Jalankan file lanjutan:
   `supabase/migrations/202612290002_auth_room_policies.sql`
5. Jalankan permission join room:
   `supabase/migrations/202612290003_guest_room_join_permission.sql`
6. Jalankan realtime member/token:
   `supabase/migrations/202612290004_realtime_members_and_tokens.sql`
7. Jalankan character room:
   `supabase/migrations/202612290005_room_characters.sql`
8. Jalankan rules dice/HP:
   `supabase/migrations/202612290006_rules_dice_hp.sql`
9. Jalankan checkpoint/rollback:
   `supabase/migrations/202612290007_checkpoints_rollbacks.sql`
10. Jalankan roguelite run state:
    `supabase/migrations/202612290008_roguelite_run_state.sql`
11. Jalankan AI floor catalog:
    `supabase/migrations/202612290009_ai_floor_catalog.sql`
12. Jalankan shop, loot, and hub upgrade:
    `supabase/migrations/202612290010_shop_loot_hub.sql`

Jangan memasukkan `service_role` key ke browser atau `.env` client.

## 2. Konfigurasi project client

Salin:

```powershell
Copy-Item .env.example .env
```

Isi:

```text
VITE_SUPABASE_URL=https://PROJECT-REF.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

Gunakan publishable key. Jangan gunakan legacy anon key baru atau service role key.

## 3. Fungsi tersedia

- `create_campaign_room(p_campaign_name, p_room_name)` - membuat campaign dan room.
- `join_room_by_code(p_room_code)` - bergabung lewat 8 karakter room code.

Contoh dari Supabase JS:

```ts
const { data, error } = await supabase.rpc('create_campaign_room', {
  p_campaign_name: 'Campaign Grahang',
  p_room_name: 'Gudang Pelabuhan',
})

const joined = await supabase.rpc('join_room_by_code', {
  p_room_code: 'ABCDEFGH',
})
```

## 4. Model RLS

- Profil hanya bisa dibaca/diedit pemilik.
- Campaign dan room hanya terlihat anggota atau owner.
- Character dibuat pemilik campaign; room members dapat membacanya.
- Event dan snapshot hanya terlihat room member.
- Snapshot insert hanya oleh host.
- Join room dilakukan oleh private authorization helper agar room code tidak bocor
  lewat Data API.

## 5. Aktifkan Guest Room

Guest room memakai Supabase Anonymous Auth:

1. Buka `Authentication` di Supabase Dashboard.
2. Buka menu `Sign in / Providers` atau langsung:
   `https://supabase.com/dashboard/project/kuhwxfyqmaeytlktenab/auth/providers`
3. Aktifkan `Allow anonymous sign-ins`.
4. Klik `Save`.
5. Refresh website.
6. Masukkan nama tampilan dan klik `Masuk ke Grahang`.

Jika pesan browser tetap `Anonymous sign-ins are disabled`, provider belum aktif
atau perubahan belum tersimpan. Jangan masukkan email/password untuk model ini.

## 6. AI-DM Gemini (dengan fallback OpenRouter)

1. Buat Gemini API key di Google AI Studio.
2. Buka Supabase Dashboard > Project Settings > Edge Functions > Secrets.
3. Tambahkan secret `GEMINI_API_KEY`.
4. Opsional, agar AI-DM tetap jalan saat Gemini sibuk (503) atau kuota habis:
   buat API key gratis di OpenRouter, lalu tambahkan secret `OPENROUTER_API_KEY`.
   Model cadangan bisa diatur lewat secret `OPENROUTER_MODEL` (default
   `openrouter/free`, yaitu router model gratis OpenRouter).
5. Paste API key only as the secret value. Never paste it into browser `.env`,
   source code, Git, or chat.
6. Deploy function `ai-dm-turn`:

```powershell
supabase functions deploy ai-dm-turn --project-ref kuhwxfyqmaeytlktenab
```

The function tries Gemini first. If Gemini fails (busy, quota, bad response),
it tries OpenRouter when `OPENROUTER_API_KEY` is set. If all providers fail,
the client gets HTTP 502 with code `ai_unavailable` and a short message.
