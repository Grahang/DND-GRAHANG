# DND Grahang MVP - Design

## Intent

Bangun VTT browser offline-first untuk AI-DM D&D 5.5e dalam satu file HTML.
MVP harus berjalan di desktop dan mobile tanpa build step.

## Goals

- Menampilkan peta taktis Gudang Pelabuhan berukuran 12 x 8 kotak.
- Menyediakan lima kartu player ringkas dengan HP, AC, Initiative, Speed, dan koordinat.
- Menambah, mengungkapkan, menyembunyikan, dan memindahkan token NPC.
- Menyediakan dice tray dengan antrean maksimal 12 dadu.
- Mendukung action bebas, Story Log, dan Live State JSON.
- Menyimpan state aplikasi secara aman di localStorage.
- Menangkap error global lewat `#error-banner`.

## Non-goals MVP

- PDF parser D&D Beyond dan import PDF.
- IndexedDB untuk gambar.
- Raycasting line-of-sight.
- Integrasi server atau AI-DM.
- Modal lengkap semua tab karakter.

## Constraints

- Stack hanya vanilla HTML, CSS, dan JavaScript.
- Seluruh CSS ada dalam satu blok `<style>` di `<head>`.
- Responsive: satu kolom di mobile, tiga kolom pada layar minimum 1024 px.
- State dan gambar tetap aman saat browser menolak localStorage.
- Reset simulasi tidak menghapus potret atau definisi NPC buatan DM.
- Bahasa label utama: Bahasa Indonesia.

## Approaches

1. **Single-file modular app** - dipilih.
   Semua HTML, CSS, dan JavaScript ada di `ai_dm_vtt_v01.html`.
   Lebih mudah dibuka offline dan dipreview di WebView.

2. Multi-file app - tidak dipilih.
   Lebih rapi untuk proyek besar, tetapi memerlukan build/server dan meningkatkan risiko HTML/CSS bocor.

## Architecture

- State tunggal berisi players, NPC, map, dice queue, log, dan active player.
- Fungsi render terpisah untuk map, cards, NPC roster, dice tray, log, dan JSON preview.
- Event delegation digunakan untuk tombol kartu dan aksi grid agar listener tidak hilang saat rerender.
- localStorage dibungkus try/catch dengan fallback in-memory.
- `window.onerror` dan `unhandledrejection` mengirim pesan ke `#error-banner`.

## MVP UI

- Header dengan judul, reset, dan status penyimpanan.
- Grid 12 x 8 sebagai komponen utama.
- Lima kartu player ringkas.
- Dice tray dengan tombol d4 sampai d100, modifier, clear, dan roll.
- Story Log dan input action bebas.
- Panel rahasia DM untuk roster NPC, disposition, serta Live State JSON.

## Data Defaults

- Satu player pertama memakai template Sumbul Alkatiri.
- Empat player tambahan dibuat sebagai placeholder kosong yang bisa diedit.
- Map default `Gudang Pelabuhan`.
- NPC awal kosong agar user dapat menambah token sendiri.
- Grid memiliki koordinat A1 sampai L8.

## Verification

- Buka file langsung lewat browser.
- Uji resize mobile 360 px dan desktop 1440 px.
- Uji penambahan/pemindahan token, HP, dice queue, action, dan reset.
- Uji reload untuk memastikan state tersimpan.
- Uji localStorage diblokir dan pastikan fallback in-memory tidak merusak UI.

## Left to Builder

- Warna token NPC dan ukuran kontrol akhir tetap mengikuti tema yang disepakati.
- Copy NPC/import JSON akan memakai format JSON sederhana yang dapat ditempel manual.
