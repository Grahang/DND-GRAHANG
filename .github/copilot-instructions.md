# Instruksi untuk Agent — Grahang VTT (branch `perbaikan-vtt`)

Dokumen ini adalah konteks dan aturan kerja untuk agent yang melanjutkan
perbaikan VTT D&D Grahang. Baca ini, `HANDOFF.md`, `campaign-app/PRODUCT.md`,
`campaign-app/DESIGN.md`, dan `docs/roadmap-vtt.md` sebelum mengubah kode.

## Tujuan Produk

VTT D&D 5.5e multiplayer untuk 1 DM (host) dan 1-7 pemain. Satu sesi penuh
bisa dimainkan tanpa alat lain selain voice chat. Unsur roguelite: lantai,
hadiah, relic/curse, wipe, hub permanen. Cerita kaya lewat AI-DM.

Alur inti: join room lewat kode 8 karakter -> pilih/buat karakter -> AI-DM
membuat lantai dari katalog server -> party bergerak, lempar dadu, combat ->
lantai selesai dan party dapat 1 shard -> lantai berikut / toko -> wipe
diusulkan AI dan dikonfirmasi host -> run reset ke Floor 1, memori campaign
dan meta-currency permanen tetap ada.

## Stack dan Lokasi Penting

- Repo root: folder `PROJECT DND GRAHANG` (git root).
- App: `campaign-app` (React 19, Vite, TypeScript, Lucide React, oxlint).
- Backend: Supabase (Auth anonim, Postgres + RLS, Realtime, Edge Functions).
- AI-DM: Edge Function `campaign-app/supabase/functions/ai-dm-turn/index.ts`.
  Gemini dulu, fallback OpenRouter (`OPENROUTER_API_KEY`,
  `OPENROUTER_MODEL` default `openrouter/free`) jika Gemini gagal.
- UI utama: `campaign-app/src/App.tsx` (satu file besar; pecah per fitur
  secara bertahap saat bagian itu dikerjakan; jangan refactor besar sekaligus).
- Migrasi: `campaign-app/supabase/migrations/` (jalankan sesuai urutan nama).
- Tes SQL manual: `campaign-app/supabase/tests/`.
- Roadmap: `docs/roadmap-vtt.md` (checkbox, sumber urutan kerja).

## Keputusan yang Terkunci (jangan diubah tanpa izin user)

- Login anonim (Supabase Anonymous Auth); nama + room code; tanpa email/password.
- Maksimum 7 pemain aktif per room.
- Supabase Realtime dan Postgres adalah sumber kebenaran.
- AI-DM punya wewenang penuh dalam batas validasi server (allowlist ID).
- Model Gemini `gemini-3.5-flash-lite`; output AI harus JSON terstruktur.
- Meta-currency dibagi party; tiap lantai selesai memberi tepat 1 shard.
- Wipe butuh usulan AI + konfirmasi host; reset state sementara ke Floor 1;
  memori campaign dan meta-currency tetap.
- Bahasa UI: Indonesia. Istilah D&D tetap eksplisit (HP, AC, Advantage,
  Disadvantage, initiative, check, save, combat, dice).
- Arah visual: Parchment War Table (gelap, parchment, brass).
- Target sentuh mobile minimal 44px.

## Aturan Kerja (dari user — wajib)

1. Setiap user mengetik **"lanjut"**: kerjakan **SATU** nomor berikutnya yang
   belum dicentang di `docs/roadmap-vtt.md`, tes, centang di roadmap, commit,
   lalu **berhenti**.
2. Laporkan singkat: apa yang berubah dan cara user mengeceknya.
3. Kalau sebuah temuan ternyata tidak benar, katakan terus terang.
4. Pakai stack yang ada. Tanpa dependency baru kecuali memang perlu.
5. Teks UI dalam bahasa Indonesia.
6. Perubahan database hanya lewat file migrasi baru
   (`campaign-app/supabase/migrations/<timestamp>_<nama>.sql`). Jangan pernah
   mengedit migrasi lama.
7. Tanpa izin user: jangan sentuh database produksi, deploy, push, hapus data,
   atau commit secret.
8. `npm run build` dan `npm run lint` harus lolos (di `campaign-app`).
   Kalau sesuatu tidak bisa dites, katakan apa adanya.
9. Jangan mengklaim UI "terlihat benar" tanpa melihatnya di browser.
10. Selesaikan HANYA item yang diminta. Jangan menambah fitur di luar roadmap.

## Di Luar Cakupan

Dynamic lighting, dadu 3D, musik, voice chat, marketplace.

## Secret (jangan cetak / commit)

- `SUPABASE_SERVICE_ROLE_KEY` / secret key Supabase (hanya untuk Edge Function
  atau SQL server-side; tidak boleh masuk browser).
- `GEMINI_API_KEY`, `OPENROUTER_API_KEY` (hanya Edge Function Secrets).
- `.env` browser hanya berisi `VITE_SUPABASE_URL` dan
  `VITE_SUPABASE_PUBLISHABLE_KEY`.

## Pola Keamanan yang Dipakai

- RPC `security definer` dengan `set search_path = public, pg_temp` adalah
  jalur tulis yang sah. Tabel yang dimutasi RPC tidak perlu grant insert/update
  langsung untuk `authenticated`.
- Fungsi internal privat ada di schema `grahang_internal`.
- Guard giliran AI: `grahang_internal.assert_ai_dm_turn_active(room_id, request_id)`
  dan tabel `ai_dm_room_state`.
- Cek host: `v_room.owner_id = auth.uid()` atau `grahang_internal.is_room_owner`.
- Cek member aktif: `room_members.user_id = auth.uid() and left_at is null`.
- Fungsi yang hanya boleh dipanggil Edge Function: `revoke execute ... from
  public, anon, authenticated` lalu `grant execute ... to service_role`, dan
  sesuaikan cek di dalam fungsi (auth.uid() bernilai null di bawah service role).

## Perintah

Di `campaign-app`:

- Build: `npm run build`
- Lint: `npm run lint`
- Dev: `npm run dev -- --host 127.0.0.1` (preview `http://127.0.0.1:5173`)

Migrasi dan deploy dilakukan user (atau dengan izin eksplisit user). Jangan
menganggap migrasi sudah diterapkan di Supabase hanya karena file sudah dibuat.

## Status Branch

- Branch kerja: `perbaikan-vtt`.
- Ada perubahan lama yang belum di-commit dari `main` (fallback OpenRouter di
  `ai-dm-turn/index.ts`, `HANDOFF.md`, `supabase/README.md`, `.gitignore`).
  Itu milik user; jangan dibuang. Saat commit, stage file perubahan kita saja
  bila memungkinkan, atau tanyakan ke user.

## Status Temuan Tahap 1 (diverifikasi 2026-12-30)

Semua 10 temuan Tahap 1 terkonfirmasi benar di kode. Rencana per nomor
(disetujui user 2026-12-30):

1. Cabut grant/policy insert `campaign_events` dan insert/update `characters`.
2. **Item 2, 8, 9 digabung jadi satu desain dan dikerjakan setelah item 1.**
   - Edge function memverifikasi user dari JWT, lalu meneruskan `user_id` ke
     RPC. RPC tetap mengecek keanggotaan room untuk user itu.
   - RPC khusus `service_role`: `revoke execute ... from public, anon,
     authenticated; grant execute ... to service_role`. `anon` dan
     `authenticated` tidak boleh bisa memanggilnya.
   - Satu RPC transaksional (atau setara) menerapkan aksi AI (dadu/NPC/lantai),
     menulis event, dan menutup turn. Cancel tidak boleh meninggalkan NPC,
     dadu, atau lantai setengah jadi. Guard turn tetap berlaku.
   - Pemain non-host boleh memicu narasi, dadu, dan NPC tersembunyi.
   - Pembuatan lantai baru boleh dipicu pemain mana pun, tetapi hanya jika
     lantai saat ini belum dibuat (mis. belum ada `run_floor_state` yang cocok
     dengan floor aktif run). Jika lantai sudah ada, ditolak.
3. Batas panjang action (mis. 500 karakter) dan rate limit per room/user.
   Berlaku sama untuk Gemini dan fallback OpenRouter.
4. Event `ai.dm_turn` hanya memuat NPC yang sudah discovered; nama hidden
   tidak boleh masuk `campaign_events`.
5. `propose_roguelite_wipe` cek member aktif room.
6. Tambah status dikeluarkan (mis. kolom `removed_at`), RPC host untuk
   mengeluarkan pemain, tombol **"Keluarkan"** untuk host di UI, join menolak
   yang sudah dikeluarkan, dan cek kapasitas 7 pemain dihitung benar.
7. `clear_roguelite_floor` pakai lantai yang diharapkan (`p_expected_floor`)
   agar klik ganda tidak lompat dua lantai.
8. (Digabung ke item 2.) Aksi floor dari AI tetap jalan walau pemicunya
   non-host, dengan syarat lantai saat ini belum dibuat.
9. (Digabung ke item 2.) Aksi AI + event + penutupan turn atomik.
10. Simpan room aktif di localStorage dan pulihkan saat refresh; verifikasi
    masih member aktif.

Catatan: `roll_room_dice` (jalur AI), `apply_ai_floor`, `apply_ai_npcs`, dan
`complete_ai_dm_turn` saat ini memakai `auth.uid()`; penyesuaian `service_role`
mencakup semuanya. Fallback OpenRouter wajib mengikuti aturan validasi,
allowlist, batas panjang, dan rate limit yang sama dengan Gemini. Perubahan
ini butuh deploy Edge Function (minta izin user dulu).
