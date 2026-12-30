# Deploy Tahap 1 VTT Grahang

Panduan ini untuk memasang hasil Tahap 1 (item 1–10) ke Supabase online dan
frontend. Tidak ada yang dijalankan otomatis oleh agent; semua langkah di
bawah dilakukan manual oleh user.

Ringkasan urutan:

1. Backup database.
2. Pasang migrasi berurutan: `20261229105638`, `20261229233309`, lalu
   `202612300001` sampai `202612300007`.
3. Deploy Edge Function `ai-dm-turn`.
4. Deploy frontend.
5. Cek hasil.
6. Kalau perlu batal, ikuti bagian rollback.

> Catatan downtime: migrasi `002` menghapus RPC AI versi lama. Setelah migrasi
> dipasang, Edge Function lama tidak bisa dipakai sampai langkah 3 selesai.
> Lakukan dalam satu jendela singkat, lalu langsung deploy Edge Function.

## 1. Backup

Lakukan backup sebelum menyentuh database.

### Opsi A: backup bawaan Supabase (paling disarankan)

1. Buka Supabase Dashboard → project online → **Database → Backups**.
2. Pastikan ada backup harian terbaru, atau klik **Create backup** bila
   tersedia di plan kamu. Kalau PITR aktif, catat waktu sebelum migrasi.
3. Catat waktu backup (misalnya `2026-12-30 10:00 UTC`) untuk keperluan
   rollback.

### Opsi B: backup manual dengan `pg_dump`

Ambil connection string dari Dashboard → **Connect** (pakai password database
yang disimpan aman; jangan tempel password ke chat atau commit ke git).

```bash
pg_dump "postgresql://postgres:<PASSWORD>@<HOST>:5432/postgres" \
  -Fc -f backup-sebelum-tahap-1.dump
```

Atau format SQL biasa:

```bash
pg_dump "postgresql://postgres:<PASSWORD>@<HOST>:5432/postgres" \
  -f backup-sebelum-tahap-1.sql
```

Simpan file backup di luar folder repo. File backup berisi data pemain dan
event; jangan di-commit.

### Backup kode Edge Function dan frontend

```bash
git log --oneline -10
git archive -o ../sebelum-tahap-1.zip HEAD
```

Simpan juga daftar nama secret Edge Function (tanpa nilainya):
`GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `OPENROUTER_MODEL`.

## 2. Pasang migrasi database

Jalankan migrasi berurutan. Jangan mengubah file migrasi lama.

Daftar file di `campaign-app/supabase/migrations/`, sesuai urutan versi:

1. `20261229105638_restrict_room_member_updates.sql`
   Batasi perubahan membership lewat RLS hanya untuk pemilik room.
2. `20261229233309_restrict_room_members_client_updates.sql`
   Cabut hak `UPDATE` langsung `room_members` dari client; perubahan membership
   harus lewat RPC yang memeriksa otorisasi.
3. `202612300001_revoke_direct_table_writes.sql`
   Cabut insert langsung `campaign_events` dan insert/update `characters` untuk
   `authenticated`.
4. `202612300002_ai_dm_atomic_action.sql`
   Hapus `apply_ai_npcs`, `apply_ai_floor`, dan `complete_ai_dm_turn` lama.
   Buat `complete_ai_dm_turn` baru yang atomik dan khusus `service_role`.
   Tambah `run_floor_state.floor_number`.
5. `202612300003_hide_hidden_npc_events.sql`
   Nama NPC tersembunyi tidak lagi masuk `campaign_events`; event lama
   dibersihkan dari nama NPC tersembunyi.
6. `202612300004_wipe_propose_membership.sql`
   `propose_roguelite_wipe` wajib member aktif room.
7. `202612300005_clear_floor_expected_floor.sql`
   Hapus `clear_roguelite_floor(uuid)` lama; versi baru memakai
   `p_expected_floor`.
8. `202612300006_remove_room_member.sql`
   Tambah `room_members.removed_at`, RPC `remove_room_member`, tolak pemain
   yang dikeluarkan saat join, perbaiki hitungan kapasitas 7.
9. `202612300007_ai_dm_rate_limit.sql`
   Tabel `ai_dm_rate_events` dan rate limit di `begin_ai_dm_turn`
   (5 per user dan 12 per room per 60 detik).

### Cara memasang (pilih salah satu)

Opsi 1 — Supabase CLI (disarankan karena tercatat di riwayat migrasi):

```bash
cd campaign-app
npx supabase login
npx supabase link --project-ref <PROJECT_REF>
npx supabase db push
```

`db push` akan menerapkan semua migrasi yang belum ada di riwayat project.
Periksa daftar yang akan diterapkan sebelum setuju.

Opsi 2 — SQL Editor satu per satu, hanya bila CLI tidak bisa dipakai.
Hubungkan CLI ke project yang sama. Setelah tiap file sukses, cek
`npx supabase migration list --remote`. Jika SQL sudah diterapkan tetapi
versinya belum tercatat, tandai hanya versi itu:

```bash
npx supabase link --project-ref <PROJECT_REF>
npx supabase migration list --remote
npx supabase migration repair --status applied <MIGRATION_VERSION> --remote
```

`migration repair` hanya mengubah catatan riwayat; perintah itu tidak menjalankan
SQL. Jangan menandai migrasi sebagai applied sebelum memverifikasi seluruh
perubahannya. Jangan mengedit `supabase_migrations.schema_migrations` langsung
atau menjalankan `supabase db reset` ke project online.

## 3. Deploy Edge Function `ai-dm-turn`

1. Pastikan secret tersedia (nilai tidak perlu ditampilkan di chat):

```bash
cd campaign-app
npx supabase secrets list
```

Kalau ada yang belum ada:

```bash
npx supabase secrets set GEMINI_API_KEY=<nilai> OPENROUTER_API_KEY=<nilai> OPENROUTER_MODEL=openrouter/free
```

`SUPABASE_URL`, `SUPABASE_ANON_KEY`, dan `SUPABASE_SERVICE_ROLE_KEY` sudah
disediakan otomatis oleh Supabase untuk Edge Function. Jangan menaruh service
role key di frontend.

2. Deploy:

```bash
cd campaign-app
npx supabase functions deploy ai-dm-turn
```

3. Lihat log setelah deploy untuk memastikan tidak ada error:

```bash
npx supabase functions logs ai-dm-turn
```

Atau buka Dashboard → **Edge Functions → ai-dm-turn → Logs**.

## 4. Deploy frontend

1. Pastikan environment hosting/browser hanya berisi:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_PUBLISHABLE_KEY`
2. Build lokal untuk memastikan lolos:

```bash
cd campaign-app
npm ci
npm run lint
npm run build
```

3. Deploy folder `dist` sesuai hosting yang dipakai (misalnya Vercel:
   deploy ulang project yang terhubung ke repo, atau `vercel --prod`).
4. Buka ulang aplikasi di browser dan lakukan hard refresh
   (`Ctrl+Shift+R`) agar bundle baru terpakai.

## 5. Cek setelah deploy

### 5.1 Cek database

Jalankan di SQL Editor:

```sql
-- Migrasi tercatat?
select version, name
from supabase_migrations.schema_migrations
where version >= '202612300001'
order by version;

-- Objek baru ada dan fungsi lama hilang?
select to_regprocedure('public.clear_roguelite_floor(uuid)') as old_clear_floor,
       to_regprocedure('public.clear_roguelite_floor(uuid,integer)') as new_clear_floor,
       to_regprocedure('public.remove_room_member(uuid,uuid)') as remove_member,
       to_regprocedure('public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)') as atomic_ai;

select column_name
from information_schema.columns
where table_schema = 'public'
  and table_name = 'room_members'
  and column_name = 'removed_at';

select to_regclass('public.ai_dm_rate_events') as rate_events_table;

-- Hak akses: anon/authenticated tidak boleh, service_role boleh.
select
  has_function_privilege('authenticated', 'public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)', 'execute') as auth_can_complete,
  has_function_privilege('anon', 'public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)', 'execute') as anon_can_complete,
  has_function_privilege('service_role', 'public.complete_ai_dm_turn(uuid,uuid,uuid,jsonb)', 'execute') as service_can_complete;

select has_table_privilege('authenticated', 'public.room_members', 'UPDATE')
  as authenticated_can_update_members;
```

Hasil yang diharapkan:

- `old_clear_floor` = null (sudah dihapus).
- `new_clear_floor`, `remove_member`, `atomic_ai` tidak null.
- Kolom `removed_at` ada.
- `rate_events_table` = `ai_dm_rate_events`.
- `auth_can_complete` = false, `anon_can_complete` = false,
  `service_can_complete` = true.
- `authenticated_can_update_members` = false.

### 5.2 Cek UI dengan dua browser/window (host dan player)

- **Join dan refresh (item 10)**: host buat room, player gabung. Refresh
  halaman player → player tetap di room. DevTools → Application → Local
  Storage akan menunjukkan `grahang.activeRoom`.
- **Keluar (item 10)**: player klik "Keluar" (logout) → kembali ke layar
  masuk, dan `grahang.activeRoom` terhapus. Refresh tetap di layar masuk.
- **Keluarkan pemain (item 5/6)**: host buka panel "Room aktif", tombol
  "Keluarkan" muncul hanya untuk host dan tidak ada untuk host sendiri.
  Klik "Keluarkan" → dialog konfirmasi → OK. Player langsung kembali ke lobi
  dengan pesan "Kamu dikeluarkan dari room oleh host.", dan
  `grahang.activeRoom` di browser player terhapus. Player coba gabung lagi
  dengan room code → ditolak dengan pesan
  `You were removed from this room`.
- **Batas pemain 7**: isi room sampai 7 member aktif (termasuk host). Pemain
  ke-8 ditolak dengan `Room is full`. Pemain yang sudah keluar biasa juga
  ditolak selama room penuh.
- **AI-DM (item 2/8/9 + 3)**: kirim aksi normal → narasi muncul dan event
  `dice.roll`/`ai.dm_turn` tersimpan. Kolom aksi dibatasi 500 karakter; kirim
  lewat API dengan lebih dari 500 karakter → error `action_too_long`.
  Kirim 6 permintaan cepat dari user yang sama → pesan UI "Terlalu banyak
  permintaan AI-DM. Tunggu sebentar lalu coba lagi." dan status 429 di log
  Edge Function. Setelah 60 detik bisa lagi. Cek
  `select * from public.ai_dm_rate_events order by requested_at desc limit 10;`
  menunjukkan percobaan yang berhasil diterima.
- **NPC tersembunyi (item 4)**: minta AI membuat NPC dengan
  `discovered = false`. Cek `room_npcs` → NPC ada. Cek
  `campaign_events` tipe `ai.dm_turn` → nama NPC itu tidak ada di payload.
- **Clear floor klik ganda (item 7)**: host klik "Clear floor" dua kali cepat
  → Floor 1 naik ke Floor 2 saja, shard bertambah 1, dan hanya ada satu event
  `floor.cleared` untuk floor 1.
- **Wipe proposal (item 5)**: hanya member aktif room yang bisa memanggil
  `propose_roguelite_wipe`; user di luar room ditolak dengan
  `Not an active room member`.

### 5.3 Cek log

- Dashboard → Edge Functions → `ai-dm-turn` → Logs: pastikan tidak ada error
  `permission denied`, `function ... does not exist`, atau
  `SUPABASE_SERVICE_ROLE_KEY`.
- Browser Console: pastikan tidak ada error Realtime atau 401/403 baru.

## 6. Cara membatalkan (rollback)

Rollback frontend saja jika versi lama tetap kompatibel dengan grant, skema,
dan RPC database yang masih aktif. Migrasi database tidak otomatis aman untuk
dibalik: migrasi `002` menghapus RPC lama, sedangkan `005` mengganti signature RPC.
Jangan deploy Edge Function lama saat database baru masih aktif.

Restore backup penuh adalah langkah darurat dan dapat menghapus semua perubahan
setelah waktu backup. Jangan restore langsung ke database live sebagai langkah
pertama, dan jangan jalankan `pg_restore` ke database yang sudah bermigrasi.

Jika restore database memang diperlukan:

1. Aktifkan maintenance dan hentikan penulisan aplikasi, termasuk AI-DM.
   Pastikan tidak ada aktivitas pemain yang masih mengubah data.
2. Buat backup kondisi live saat ini sebelum restore; simpan terpisah.
3. Pulihkan backup pra-deploy ke project/database non-production terlebih
   dahulu dan verifikasi skema, data, serta fungsi RPC.
4. Bandingkan perubahan valid sejak backup pra-deploy. Ekspor dan rekonsiliasi
   perubahan itu sebelum mengganti database live. Jika perubahan belum bisa
   direkonsiliasi, jangan lanjutkan restore penuh; pertahankan database dan
   lakukan perbaikan maju.
5. Setelah hasil restore tervalidasi dan data terselamatkan, pulihkan database
   live lewat prosedur restore Supabase yang sesuai. Deploy Edge Function dan
   frontend yang cocok dengan skema hasil restore, lalu buka maintenance.

Restore backup tidak mempertahankan penulisan setelah snapshot. Backup tepat
sebelum deploy saja tidak mencegah hilangnya data jika pemain atau tes menulis
setelah snapshot. Secret Edge Function tidak berubah pada deploy ini.
