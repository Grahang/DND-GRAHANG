# Rancangan AI-DM

## Prinsip

- AI bercerita dan mengusulkan, database memegang fakta, DM memutuskan.
- Narasi dan dadu langsung tampil. Lantai, NPC, dan perubahan cerita menunggu host: setujui, edit, ulangi, atau tolak.

## Akses dan keamanan

- Tabel `ai_dm_proposals` hanya bisa dibaca host.
- Edge function hanya menyimpan usulan.
- RPC `approve`/`reject` cek owner.

## Konsistensi

- Satu usulan pending per room.
- Aman dari klik ganda dan lantai basi.

## Daftar tes

- RLS: hanya host yang bisa membaca `ai_dm_proposals`.
- Edge function: hanya menyimpan usulan, tidak menulis fakta ke tabel game.
- RPC `approve_ai_dm_proposal`: host only, cek owner, idempotent.
- RPC `reject_ai_dm_proposal`: host only, cek owner.
- Constraint: satu usulan pending per room.
- Stale floor: proposal ditolak jika floor berubah.
- Double click: approve/reject idempotent, tidak duplikat.

## Urutan deploy

1. Migration tabel `ai_dm_proposals` + RLS.
2. Migration RPC approve/reject.
3. Update edge function `ai-dm-turn`.
4. Deploy edge function.
5. Update client UI.
6. Jalankan tes.