# Deploy Tahap 1 VTT Grahang (Windows tanpa Docker)

Panduan ini untuk memasang hasil Tahap 1 (item 1–10) ke Supabase online dan
frontend. Semua perintah bisa dijalankan di Windows tanpa Docker. Tidak ada
yang dijalankan otomatis oleh agent; semua langkah di bawah dilakukan manual
oleh user.

Ringkasan urutan:

1. Backup database (termasuk data) dan pastikan isinya benar.
2. Pasang 9 migrasi baru berurutan: `20261229105638`, `20261229233309`, lalu
   `202612300001` sampai `202612300007`.
3. Deploy Edge Function `ai-dm-turn` lewat Dashboard (tanpa Docker).
4. Deploy frontend.
5. Cek hasil.
6. Kalau perlu batal, ikuti bagian rollback.

> Catatan downtime: migrasi `202612300002` menghapus RPC AI versi lama. Setelah
> migrasi dipasang, Edge Function lama tidak bisa dipakai sampai langkah 3
> selesai. Lakukan dalam satu jendela singkat, lalu langsung deploy Edge
> Function.

## Alat yang perlu disiapkan di Windows

Hanya untuk backup/restore manual: pasang PostgreSQL client tools (berisi
`pg_dump`, `pg_restore`, `psql`, `createdb`). Server lokal ikut terpasang dan
boleh dipakai untuk uji restore.

```powershell
winget install -e --id PostgreSQL.PostgreSQL.17
```

Buka PowerShell baru, lalu tambahkan folder `bin` bila belum masuk PATH:

```powershell
$env:Path += ";C:\Program Files\PostgreSQL\17\bin"
pg_dump --version
```

Database online tidak perlu Docker. Supabase CLI juga tidak perlu Docker untuk
`login`, `link`, `migration list`, `migration repair`, dan `db push`.

## 1. Backup

Lakukan backup sebelum menyentuh database. Simpan file backup di luar folder
repo, misalnya `%USERPROFILE%\grahang-backup`. File backup berisi data pemain
dan event; jangan di-commit.

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\grahang-backup" | Out-Null
```

### Opsi A: backup bawaan Supabase Dashboard (paling disarankan)

Backup Dashboard mencakup seluruh database, termasuk data auth (akun pemain).

1. Buka Supabase Dashboard → project online → **Database → Backups**.
2. Pastikan ada backup harian terbaru, atau klik **Create backup** bila
   tersedia di plan kamu. Kalau PITR aktif, catat waktu sebelum migrasi.
3. Catat waktu backup (misalnya `2026-12-30 10:00 UTC`) untuk keperluan
   rollback.
4. Jika tombol **Download backup** tersedia (plan tertentu), unduh file backup
   ke `%USERPROFILE%\grahang-backup`.

### Opsi B: backup manual dengan `pg_dump` (data public)

Cara ini tidak butuh Docker. Ambil kredensial dari Dashboard → **Connect**:

- Pilih **Session pooler** (port 5432) bila koneksi langsung IPv6 bermasalah.
- Host: `aws-0-<REGION>.pooler.supabase.com`
- User: `postgres.<PROJECT_REF>`
- Database: `postgres`
- Password: password database (jangan tempel ke chat atau commit ke git).

Jalankan `pg_dump` tanpa password di perintah; `pg_dump` akan meminta password
secara interaktif.

```powershell
$HostName = "aws-0-<REGION>.pooler.supabase.com"
$User     = "postgres.<PROJECT_REF>"
$OutDir   = "$env:USERPROFILE\grahang-backup"

pg_dump -h $HostName -p 5432 -U $User -d postgres `
  -Fc --no-owner --no-privileges --schema=public `
  --file="$OutDir\sebelum-tahap-1-public.dump"
```

Kalau koneksi langsung dipakai, ganti host menjadi
`db.<PROJECT_REF>.supabase.co` dan user menjadi `postgres`.

Backup data auth (akun pemain) secara terpisah sebagai pelengkap:

```powershell
pg_dump -h $HostName -p 5432 -U $User -d postgres `
  -Fc --no-owner --no-privileges --schema=auth `
  --file="$OutDir\sebelum-tahap-1-auth.dump"
```

Catatan: restore data auth ke project online lebih aman lewat backup Dashboard
atau ke project baru. File `auth.dump` berguna untuk pemeriksaan dan pemulihan
akun bila diperlukan.

Untuk backup format SQL biasa (mudah dibaca):

```powershell
pg_dump -h $HostName -p 5432 -U $User -d postgres `
  --no-owner --no-privileges --schema=public `
  --file="$OutDir\sebelum-tahap-1-public.sql"
```

### Backup kode Edge Function dan frontend

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG"
git log --oneline -10
git archive -o "$env:USERPROFILE\grahang-backup\sebelum-tahap-1.zip" HEAD
```

Simpan juga daftar nama secret Edge Function (tanpa nilainya):
`GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `OPENROUTER_MODEL`.

### 1.1 Cara memastikan file backup benar-benar berisi data

Jangan anggap file backup sukses hanya karena `pg_dump` tidak error. Lakukan
tiga pemeriksaan berikut.

**1. File ada dan ukurannya wajar (bukan 0 byte):**

```powershell
Get-Item "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.dump" |
  Select-Object Name, Length, LastWriteTime
```

**2. Daftar isi archive memuat entri data tabel:**

```powershell
pg_restore --list "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.dump" |
  Select-String "TABLE DATA"
```

Harus muncul baris `TABLE DATA` untuk tabel penting seperti
`public profiles`, `public campaigns`, `public campaign_rooms`,
`public room_members`, `public characters`, `public campaign_events`,
`public room_npcs`, dan tabel roguelite. Jika tidak ada `TABLE DATA`, berarti
archive hanya berisi struktur tanpa data.

**3. Lihat isi data langsung tanpa mengubah database apa pun:**

```powershell
pg_restore -a -t public.campaign_events `
  --file="$env:USERPROFILE\grahang-backup\cek-events.sql" `
  "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.dump"

Select-String -Path "$env:USERPROFILE\grahang-backup\cek-events.sql" `
  -Pattern "COPY public.campaign_events"
(Get-Content "$env:USERPROFILE\grahang-backup\cek-events.sql" | Measure-Object -Line).Lines
```

File `cek-events.sql` harus memuat baris `COPY public.campaign_events ...`
dan baris data pemain di bawahnya. Ulangi untuk tabel lain dengan mengganti
nama tabel. Untuk backup format SQL biasa:

```powershell
Select-String -Path "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.sql" `
  -Pattern "COPY public.campaign_events"
```

**4. Uji restore penuh ke database non-production (bukti paling kuat):**

Buat project Supabase baru (gratis, kosong) atau database lokal PostgreSQL 17,
restore file backup ke sana, lalu hitung baris datanya. Jangan restore ke
database live untuk uji ini.

```powershell
# Uji ke project Supabase baru (host/user/password dari Dashboard project baru)
pg_restore -h <NEW_HOST> -p 5432 -U "postgres.<NEW_PROJECT_REF>" -d postgres `
  --no-owner --no-privileges --schema=public `
  "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.dump"
```

Lalu di SQL Editor project baru:

```sql
select 'profiles' as tabel, count(*) from public.profiles
union all select 'campaign_rooms', count(*) from public.campaign_rooms
union all select 'room_members', count(*) from public.room_members
union all select 'characters', count(*) from public.characters
union all select 'campaign_events', count(*) from public.campaign_events;
```

Bandingkan hasil hitungan dengan database live sebelum backup. Angka harus
sama atau sangat dekat (backup diambil pada waktu tertentu). Jika restore
mengeluarkan error, baca pesan error dan jangan hapus file backup.

## 2. Pasang migrasi database

Jalankan migrasi berurutan. Jangan mengubah file migrasi lama.

### Status migrasi yang sudah ada

- Migrasi `202612290001` sampai `202612290012` sudah dipasang sebelumnya
  (lihat `HANDOFF.md`).
- Ada **9 migrasi baru** yang belum dipasang online. Pasang dengan urutan
  berikut:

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

Semua file ada di `campaign-app/supabase/migrations/`. Urutan lengkap 21 file
di folder itu sama dengan urutan versi di atas (001–012 sebelumnya, lalu 9
file baru).

### Opsi 1: Supabase CLI `db push` (tanpa Docker)

CLI untuk perintah remote tidak butuh Docker. Jalankan di PowerShell:

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
npx supabase login
npx supabase link --project-ref <PROJECT_REF>
npx supabase migration list --remote
```

Periksa output `migration list`: kolom kiri (Local) dan kanan (Remote). Jika
migrasi `202612290001`–`202612290012` sudah tercatat di Remote dan 9 migrasi
baru hanya ada di Local, lanjutkan:

```powershell
npx supabase db push
```

`db push` akan menerapkan semua migrasi yang belum ada di riwayat project.
Periksa daftar yang akan diterapkan sebelum setuju.

Jika `migration list` menunjukkan 001–012 belum tercatat di Remote padahal
objeknya sudah ada di database (karena dulu dipasang lewat SQL Editor), jangan
langsung `db push`; semua migrasi akan dicoba ulang dan gagal. Gunakan Opsi 2.

### Opsi 2: SQL Editor lewat browser (tanpa Docker, tanpa CLI)

1. Buka Supabase Dashboard → **SQL Editor**.
2. Untuk tiap file dari nomor 1 sampai 9 di atas, buka file di editor teks
   Windows (misalnya Notepad atau VS Code), salin seluruh isinya, tempel ke SQL
   Editor, lalu klik **Run**. Jangan lompat urutan.
3. Setelah tiap file sukses, lanjut ke file berikutnya.
4. Setelah semua sukses, catat versinya di riwayat migrasi agar CLI tahu
   migrasi sudah terpasang. Hubungkan CLI ke project yang sama:

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
npx supabase login
npx supabase link --project-ref <PROJECT_REF>
npx supabase migration list --remote
```

Untuk tiap versi yang SQL-nya sudah dijalankan dan diverifikasi (termasuk
`20261229105638` dan `20261229233309`):

```powershell
npx supabase migration repair --status applied <MIGRATION_VERSION> --remote
```

`migration repair` hanya mengubah catatan riwayat; perintah itu tidak menjalankan
SQL. Jangan menandai migrasi sebagai applied sebelum memverifikasi seluruh
perubahannya. Jangan mengedit `supabase_migrations.schema_migrations` langsung
atau menjalankan `supabase db reset` ke project online.

## 3. Deploy Edge Function `ai-dm-turn`

CLI `functions deploy` membutuhkan Docker. Karena kamu tidak punya Docker,
deploy lewat Supabase Dashboard.

1. Buka Dashboard → **Edge Functions**. Pastikan function bernama
   `ai-dm-turn` sudah ada (dibuat sebelumnya). Jika belum ada, klik
   **Create a new function** dan beri nama `ai-dm-turn`.
2. Buka function `ai-dm-turn` → editor kode (**Edit code** / **Via Editor**).
3. Buka file lokal
   `D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app\supabase\functions\ai-dm-turn\index.ts`
   di Notepad/VS Code, salin seluruh isinya, tempel ke editor `index.ts` di
   Dashboard.
4. Klik **Deploy**.
5. Pastikan secret tersedia di Dashboard → **Edge Functions → Manage secrets**
   (atau **Project Settings → Edge Functions → Secrets**):
   - `GEMINI_API_KEY`
   - `OPENROUTER_API_KEY` (opsional, fallback)
   - `OPENROUTER_MODEL` (opsional, default `openrouter/free`)

   Nilai secret tidak perlu ditampilkan di chat. Jangan menaruh service role
   key di frontend.
6. `SUPABASE_URL`, `SUPABASE_ANON_KEY`, dan `SUPABASE_SERVICE_ROLE_KEY` sudah
   disediakan otomatis oleh Supabase untuk Edge Function.

Opsional, cek daftar secret dari CLI (tanpa Docker, nilai tidak ditampilkan):

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
npx supabase secrets list
```

## 4. Deploy frontend

1. Pastikan environment hosting/browser hanya berisi:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_PUBLISHABLE_KEY`
2. Build lokal untuk memastikan lolos:

```powershell
cd "D:\PROJECT THARIQ\PROJECT DND GRAHANG\campaign-app"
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
where version >= '20261229105638'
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

- Query migrasi menampilkan 9 versi, mulai `20261229105638`,
  `20261229233309`, sampai `202612300007` (jika dipasang lewat SQL Editor dan
  di-repair, versi tetap tercatat).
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

## 6. Restore database (termasuk data) di Windows tanpa Docker

Rollback frontend saja jika versi lama tetap kompatibel dengan grant, skema,
dan RPC database yang masih aktif. Migrasi database tidak otomatis aman untuk
dibalik: migrasi `202612300002` menghapus RPC lama, sedangkan
`202612300005` mengganti signature RPC. Jangan deploy Edge Function lama saat
database baru masih aktif.

Restore backup penuh adalah langkah darurat dan dapat menghapus semua perubahan
setelah waktu backup. Backup tepat sebelum deploy saja tidak mencegah hilangnya
data jika pemain atau tes menulis setelah snapshot.

### 6.1 Restore file backup Supabase Dashboard

1. Buka Dashboard → **Database → Backups**.
2. Pilih backup yang dibuat sebelum migrasi.
3. Ikuti prosedur restore yang tersedia di Dashboard (plan tertentu) atau
   minta restore lewat Supabase Support. Restore Dashboard memulihkan skema dan
   data sekaligus, termasuk auth.
4. Setelah restore selesai, buka bagian 5.1 untuk memastikan database kembali
   ke kondisi sebelum Tahap 1.

### 6.2 Restore manual dengan `pg_restore` (data public)

Lakukan hanya jika restore Dashboard tidak tersedia. Urutannya:

1. Aktifkan maintenance dan hentikan penulisan aplikasi, termasuk AI-DM.
   Pastikan tidak ada aktivitas pemain yang masih mengubah data.
2. Buat backup kondisi live saat ini sebelum restore; simpan terpisah
   (misalnya `sebelum-restore.dump`).
3. Uji file backup dengan langkah 1.1 butir 4 ke project baru atau database
   lokal. Jangan restore langsung ke database live sebagai uji coba.
4. Bandingkan data valid yang ditulis setelah backup (misalnya event atau
   karakter baru) dan rekonsiliasi sebelum mengganti database live. Kalau
   belum bisa direkonsiliasi, jangan lanjutkan restore penuh; lakukan perbaikan
   maju.
5. Setelah restore tervalidasi, restore ke database live (hati-hati: `--clean`
   menghapus objek lama di schema `public`):

```powershell
pg_restore -h $HostName -p 5432 -U $User -d postgres `
  --no-owner --no-privileges --clean --if-exists --schema=public `
  "$env:USERPROFILE\grahang-backup\sebelum-tahap-1-public.dump"
```

6. Data auth tidak ikut di file `public.dump`. Jika akun pemain juga perlu
   dipulihkan, gunakan backup Dashboard (6.1) atau restore `auth.dump` hanya
   sesuai prosedur Supabase.
7. Deploy Edge Function dan frontend yang cocok dengan skema hasil restore,
   lalu buka maintenance.

### 6.3 Uji restore lokal (opsional, tanpa Docker)

PostgreSQL 17 dari langkah "Alat yang perlu disiapkan" sudah menyediakan
server lokal. Ini cara aman untuk membuktikan file backup bisa direstore.
Namun karena database lokal tidak punya schema `auth` dan role Supabase,
restore penuh bisa memunculkan error foreign key ke `auth.users`. Cara paling
mendekati production adalah uji restore ke project Supabase baru (langkah 1.1
butir 4).

Secret Edge Function tidak berubah pada deploy ini.
