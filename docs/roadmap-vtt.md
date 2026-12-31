# Roadmap Perbaikan VTT Grahang

Branch: `perbaikan-vtt`.

Cara kerja: setiap kali user mengetik **"lanjut"**, kerjakan SATU nomor
berikutnya yang belum dicentang, tes, centang di sini, commit, lalu berhenti.
Perubahan database lewat migrasi baru. `npm run build` dan `npm run lint`
harus lolos. UI bahasa Indonesia.

## Tahap 1: Keamanan dan Bug

- [x] 1. Cabut insert langsung ke `campaign_events` serta insert/update ke
      `characters` untuk role `authenticated`, jika frontend tidak memakainya.
      (Migrasi `202612300001_revoke_direct_table_writes.sql`; perlu dijalankan
      di Supabase oleh user.)
- [x] 2. `apply_ai_npcs` dan `complete_ai_dm_turn` hanya untuk edge function
      (`service_role`); sesuaikan cek `auth.uid()`.
      (Digabung dengan item 8 dan 9. Migrasi
      `202612300002_ai_dm_atomic_action.sql`: `apply_ai_npcs` dan
      `apply_ai_floor` dihapus; `complete_ai_dm_turn` versi baru atomik,
      khusus `service_role`, menerima `p_actor_id`, cek member aktif room dan
      guard turn. Edge function meneruskan user id dari JWT. Perlu dijalankan
      di Supabase dan Edge Function di-deploy oleh user.)
- [x] 3. Rate limit AI dan batas panjang `action`.
      (Migrasi `202612300007_ai_dm_rate_limit.sql`: rate limit di
      `begin_ai_dm_turn` (5 per user dan 12 per room per 60 detik),
      berlaku untuk Gemini dan OpenRouter. Edge function menolak `action`
      lebih dari 500 karakter dan memetakan error rate limit ke
      `ai_rate_limited`; UI memberi pesan jelas. Perlu dijalankan di
      Supabase dan Edge Function di-deploy oleh user.)
- [x] 4. Nama NPC tersembunyi tidak boleh masuk `campaign_events`.
      (Migrasi `202612300003_hide_hidden_npc_events.sql`: payload event hanya
      memuat NPC discovered, event lama dibersihkan. Perlu dijalankan di
      Supabase oleh user.)
- [x] 5. `propose_roguelite_wipe` harus cek keanggotaan room.
      (Migrasi `202612300004_wipe_propose_membership.sql`: tolak yang bukan
      member aktif room. Perlu dijalankan di Supabase oleh user.)
- [x] 6. Pemain yang dikeluarkan tidak bisa masuk lagi; batas pemain tetap
      berlaku. Termasuk tombol "Keluarkan" untuk host di UI.
      (Migrasi `202612300006_remove_room_member.sql`: kolom `removed_at`, RPC
      `remove_room_member`, join menolak yang dikeluarkan, cek kapasitas 7
      dihitung dari member aktif. UI: tombol "Keluarkan" dengan konfirmasi
      untuk host; pemain yang dikeluarkan kembali ke lobi. Perlu dijalankan
      di Supabase oleh user.)
- [x] 7. Klik ganda Clear floor tidak boleh melompati dua lantai.
      (Migrasi `202612300005_clear_floor_expected_floor.sql`:
      `clear_roguelite_floor(uuid)` lama dihapus, versi baru memakai
      `p_expected_floor`; frontend mengirim `activeRun.floor_number`. Perlu
      dijalankan di Supabase oleh user.)
- [x] 8. AI yang dipicu non-host tetap bisa membuat lantai.
      (Selesai lewat desain item 2; non-host hanya boleh jika lantai aktif run
      belum dibuat.)
- [x] 9. Cancel giliran AI tidak meninggalkan NPC, dadu, atau lantai
      setengah jadi.
      (Selesai lewat desain item 2; aksi + event + tutup turn satu transaksi.)
- [x] 10. Refresh tidak mengeluarkan pemain dari room.
      (Room aktif disimpan di localStorage; saat refresh dicek dulu bahwa
      user masih member aktif (`room_members.left_at is null`). Data tersimpan
      dihapus saat keluar atau dikeluarkan. Perlu deploy frontend.)

## Tahap 2: Combat

- [ ] 11. Initiative tracker, giliran, ronde, condition.
- [ ] 12. Musuh lantai AI otomatis jadi token dengan HP dan AC.
- [ ] 13. DM bisa menggerakkan semua token, mengubah HP, menambah/menghapus
      musuh.

## Tahap 3: Sheet

- [ ] 14. Ability score, skill, saving throw, serangan, spell, resource.
- [ ] 15. Klik serangan/skill/save langsung melempar dadu dengan modifier
      benar.

## Tahap 4: Roguelite

- [ ] 16. Peta lantai bercabang: combat, elite, event, shop, rest, boss.
- [ ] 17. Pilih 1 dari 3 hadiah.
- [ ] 18. Relic, curse, gimmick berefek nyata dan bisa bersinergi, plus
      pilihan risiko vs hadiah.
- [ ] 19. Pisahkan progres sementara (hilang saat wipe) dan permanen (hub).

## Tahap 5: Cerita

- [ ] 20. AI-DM membaca `campaign_memory`: ingatan NPC, faksi, flag cerita,
      run sebelumnya.
- [ ] 21. DM menulis story arc (babak, NPC kunci, rahasia) yang diikuti AI.
- [ ] 22. Journal dan handout.
- [ ] 23. Usulan AI disetujui DM sebelum terlihat pemain.

## Tahap 6: Peta dan Tampilan

- [ ] 24. Upload peta, ukuran grid, ukur jarak, fog of war.
- [ ] 25. Halaman depan: nama campaign, premis, ilustrasi, tombol
      "Buat room (DM)" dan "Gabung room (Player)", `lang="id"`.
- [ ] 26. Nyaman di HP.

Catatan lintas tahap: pecah `App.tsx` per fitur secara bertahap saat bagian
itu dikerjakan.

Di luar cakupan: dynamic lighting, dadu 3D, musik, voice chat, marketplace.

## Catatan Verifikasi

Hasil verifikasi kode per 2026-12-30 untuk Tahap 1: semua 10 temuan
terkonfirmasi benar. Rencana yang disetujui user: item 2, 8, 9 menjadi satu
desain; fallback OpenRouter wajib mengikuti aturan yang sama dengan Gemini.
Detail ada di `.github/copilot-instructions.md` dan laporan chat.

## Pekerjaan Tertunda (Tahap 2)

- `enemy_ids` dan nama musuh di `run_events` masih terbaca oleh pemain. Belum
  disembunyikan di level database.
- Token NPC di peta: penyebab sembunyinya belum terbukti (SEC-01 menambah
  `if (!isHost && !visible) return null`, tetapi penyebab aslinya belum
  dikonfirmasi). Dikembalikan ke perilaku SEC-01 (token disembunyikan
  sepenuhnya untuk non-host).
- Migrasi `202701010000_item13_dm_control_v2.sql` menambahkan
  `dm_delete_enemy` (host saja) dan membuat ulang `dm_spawn_enemy` (tanpa
  menghapus musuh lain). Tes pgTAP: spawn tidak menghapus musuh, hapus hanya
  bisa host.
