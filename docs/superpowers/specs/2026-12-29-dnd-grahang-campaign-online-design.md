# Grahang Campaign Online - Design

## Intent

Membangun website VTT kampanye D&D 5.5e untuk satu hingga tujuh player.
Satu AI-DM memimpin story, encounter, NPC, dan round resolution.
Player bergabung lewat perangkat sendiri ke room campaign.

## Goals

- Login dan profil player.
- Membuat, bergabung, dan membuka campaign room.
- Menyediakan peta taktikal realtime untuk 12 x 8 kotak atau ukuran lain.
- Menyediakan lima hingga tujuh kartu/character sheet player ringkas.
- Menyediakan token PC dan NPC.
- Menyediakan turn order, dice tray, HP, AC, resource, dan action input.
- Membuat AI-DM mengubah world state secara terstruktur.
- Menyimpan campaign dan replay event.
- Menyediakan Story Log, round log, checkpoint, rollback, pause, dan emergency stop.
- Menyediakan DM override dan reveal/hide state rahasia.

## Non-goals Fase 1

- Menyediakan AI image generation.
- Menyediakan voice generation untuk semua session.
- Menyediakan raycasting atau line-of-sight lengkap.
- Menyediakan PDF parser character import.
- Menyediakan marketplace atau sistem monetisasi.
- Menyediakan server-side 3D rendering.

## Anti-goals

- AI mengubah state tanpa menyimpan event atau audit trail.
- Chat AI menjadi satu-satunya sumber kebenaran.
- Satu player bisa diam-diam mengubah state milik player lain.
- Campaign kehilangan state saat provider AI atau jaringan gagal.
- UI menampilkan semua panel sekaligus pada mobile.

## Constraints

- Produk target adalah website login dengan session multiplayer.
- Frontend dan UX boleh menggunakan Owlbear-style board interaction.
- State kampanye harus realtime dan memiliki source of truth tunggal.
- Data player, character, campaign, room, dan event harus tersimpan database.
- AI-DM hanya boleh mengubah state melalui action schema terstruktur.
- Semua perubahan state harus menghasilkan event append-only.
- State harus dapat di-rollback ke checkpoint.
- UI utama berbahasa Indonesia.
- Istilah D&D 5.5e dipertahankan, termasuk HP, AC, Advantage, Disadvantage,
  Nick, Vex, Short Rest, dan Long Rest.

## Approaches

1. **Supabase plus Realtime** - dipilih untuk memulai dengan biaya rendah.
   Server mengelola room, presence, AI turn, event, dan state.
   Frontend menerima update realtime dan menampilkan campaign board.
   Cocok untuk satu hingga tujuh player dan mencegah state fork.
   Database, Auth, Storage, Edge Functions, dan Realtime memakai satu platform
   Supabase. Batas quota dan egress tier gratis diverifikasi saat setup karena
   dapat berubah.

2. **Host-as-server** - tidak dipilih.
   Perangkat host menjadi server.
   Lebih murah tetapi bergantung pada host selalu hidup dan jaringan stabil.

3. **Manual JSON sync** - tidak dipilih.
   Tidak memerlukan server tetapi tidak realtime.
   Konflik dan kehilangan update sangat mudah terjadi.

## Core Architecture

Komponen utama:

- Web app untuk login, campaign, room, board, dan player controls.
- Realtime service untuk presence dan state subscriptions.
- Database untuk profile, campaign, room, characters, state snapshot, dan events.
- AI-DM service untuk generating narration, NPC intent, checks, damage, and actions.
- Rules/action validator untuk memastikan AI menghasilkan perubahan yang sah.
- Audit log untuk setiap prompt, tool call, state change, dan rollback.

AI utama memakai Gemini. Kegagalan provider harus dibatasi timeout dan
ditangani sebagai degraded mode. Fallback provider tidak dipilih untuk MVP agar
biaya dan konfigurasi tetap sederhana.

AI-DM tidak menulis JSON database secara langsung. AI mengirim action yang
divalidasi oleh server. Valid action hanya boleh mengubah subset state yang
diizinkan.

## Campaign Room

Satu room memiliki:

- campaign ID;
- room code dan join list;
- host/owner;
- player-to-character mapping;
- active turn;
- round number;
- world state;
- map state;
- NPC state;
- log;
- checkpoint list.

Player bergabung lewat invite atau room code. Character dapat dikelola oleh
pemain atau tetap dipetakan oleh host.

## AI-DM Loop

1. Menerima state campaign dan player action.
2. Memvalidasi state schema dan game context.
3. Memilih narasi, encounter, NPC, roll, atau movement.
4. Menjalankan checks dan rules menggunakan tool/action schema.
5. Mempublikasikan proposed state changes sebagai transaction.
6. Menjalankan aturan validator dan authorization.
7. Menyimpan event dan memperbarui state.
8. Mengirim narration dan visual state update ke seluruh player.

AI mendapat emergency stop, turn limit, action budget, dan timeout.
Jika AI gagal atau provider unavailable, server mempertahankan state lama
dan menampilkan recovery status.

## Authority Model

AI-DM memiliki otoritas penuh untuk menjalankan campaign tanpa persetujuan
setiap perubahan.

Host memiliki emergency controls:

- pause AI;
- cancel active AI turn;
- restore checkpoint;
- reveal/hide NPC;
- edit selected state;
- end session.

Player dapat mengirim aksi dan melakukan roll. Player tidak boleh mengubah
state milik character lain atau rahasia DM.

Role dan ownership diverifikasi server. Supabase RLS, room membership,
character ownership, dan protected fields harus diuji independen.
Jangan memakai user_metadata untuk authorization.

## State and Events

State mutable disimpan sebagai snapshot.
Setiap perubahan disimpan sebagai event append-only:

- player joined;
- player action submitted;
- dice rolled;
- HP changed;
- NPC revealed;
- token moved;
- turn advanced;
- AI action applied;
- checkpoint created;
- state rolled back.

Event memungkinkan replay, debugging, rollback, dan audit AI.

Checkpoint dibuat sebelum dan sesudah setiap encounter serta sesudah setiap
round. Restore checkpoint dibuat sebagai transaksi atomik:
cancel AI turn aktif, stop write baru, buat rollback event, restore snapshot,
naikkan revision, lalu rehydrate seluruh client.

## Board

Desktop:

- peta sebagai area utama;
- player strip atau tray;
- turn order;
- dice tray;
- Story Log;
- AI-DM status;
- drawer NPC dan JSON rahasia untuk host.

Mobile:

- peta tetap menjadi area utama;
- player aktif tampil sebagai strip ringkas;
- bottom tab strip untuk Dadu, Aksi, Log, dan Room;
- drawer untuk roster dan DM controls;
- control sentuh minimum 44 px.

## Data Storage

- Structured campaign data disimpan database.
- Potret dibatasi 160 x 160 px.
- Peta dibatasi 1600 x 1600 px.
- Gambar dapat memakai object storage, bukan base64 database.
- Session reconnect memakai local cache dan server rehydrate.

## MVP Phase

Fase 1:

- account login;
- campaign create/join;
- one room;
- up to seven players;
- 12 x 8 map;
- PC/NPC token;
- player cards;
- dice tray;
- Story Log;
- AI turn loop;
- event persistence;
- checkpoint and rollback;
- pause/cancel AI.

Rules MVP dibatasi pada checks, saves, combat, Advantage/Disadvantage,
HP, initiative, dan dice pool. Short/Long Rest, conditions, dan resource
management ditunda agar rules engine Fase 1 tetap kecil.

Fase 2:

- voice/video;
- richer character sheet;
- fog of war and cover;
- NPC/import JSON;
- PDF character import;
- IndexedDB/image optimization.

Fase 3:

- line-of-sight;
- AI tactical planning;
- generated map/reference image;
- campaigns and seasons;
- replay/share.

## Verification

- Tujuh player dapat bergabung dan menerima state yang sama.
- Player disconnect/reconnect tidak menghapus room state.
- AI action lolos validator sebelum ditulis.
- Invalid AI action ditolak dan dicatat.
- AI provider failure tidak merusak snapshot sebelumnya.
- Rollback mengembalikan state checkpoint secara konsisten.
- Mobile 360 px tidak memiliki horizontal overflow.
- Event log dapat replay dari awal.

## Left to Builder

- Pilihan stack frontend final.
- Pilihan model Gemini dan limit budget/token.
- Nama room/campaign UI final.
- Batas lengkap rules engine D&D 5.5e setelah core MVP stabil.
- Mekanisme voice/video final.
