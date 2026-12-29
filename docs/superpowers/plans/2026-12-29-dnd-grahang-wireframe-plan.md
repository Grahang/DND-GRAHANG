# DND Grahang - Wireframe Implementation Plan

> Status: disetujui; wireframe telah dibuat.

## Objective

Buat wireframe desktop dan mobile untuk AI-DM D&D 5.5e VTT berdasarkan konsep
yang disetujui. Wireframe hanya membuktikan hierarchy, kontrol, dan alur utama.

## Scope

- Wireframe desktop 1440 px.
- Wireframe mobile 360 px.
- Peta taktis 12 x 8.
- Strip player aktif.
- Bottom tab strip untuk Dadu, Aksi, dan Log.
- Drawer Panel DM.
- Annotation alur active player, active NPC, move, roll, action, dan reset.

## Out of Scope

- Implementasi fitur baru.
- Redesign visual final.
- PDF parser.
- IndexedDB.
- Line-of-sight.

## Steps

1. Buat dokumentasi wireframe desktop di satu file terpisah.
2. Buat dokumentasi wireframe mobile di satu file terpisah.
3. Tambahkan annotation interaksi untuk combat loop.
4. Tetapkan ukuran sentuh minimum 44 px untuk kontrol utama.
5. Verifikasi tidak ada scroll horizontal pada 360 px.
6. Verifikasi hierarchy desktop tetap menempatkan peta sebagai area utama.
7. Mintakan koreksi satu kali sebelum implementasi file HTML.

## Validation

- Wireframe desktop harus menunjukkan peta, player aktif, combat tools, dan DM
  tools dalam hierarchy yang jelas.
- Wireframe mobile harus menampilkan peta, player strip, dan bottom tab strip
  tanpa scroll horizontal.
- Anotasi harus mencakup pemilihan player, pemindahan token, lempar dadu,
  aksi bebas, reveal/hide NPC, dan reset.

## Existing-state Constraints

- Tetap satu file `ai_dm_vtt_v01.html` untuk fase produk.
- Tetap vanilla HTML/CSS/JavaScript.
- Pertahankan localStorage try/catch dan error banner.
- Potret dibatasi 160 x 160 px.
- Peta dibatasi 1600 x 1600 px.
