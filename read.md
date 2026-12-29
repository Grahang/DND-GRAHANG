# DND Grahang AI-DM VTT

Virtual Tabletop browser untuk D&D 5.5e. Offline-first, mobile-friendly, dan tanpa build step.

## Status

MVP fungsional.

## Cara Buka

1. Buka `ai_dm_vtt_v01.html` langsung di browser.
2. Gunakan layar desktop atau mobile modern.
3. Jangan memindahkan atau mengubah nama file jika data state harus tetap terisolasi per folder.

## MVP

- Peta taktikal 12 x 8 untuk Gudang Pelabuhan.
- Lima kartu player ringkas.
- Token PC dan NPC.
- Reveal/hide NPC oleh DM.
- Dice tray dan antrean dadu.
- Action bebas dan Story Log.
- Live State JSON.
- Penyimpanan localStorage dengan fallback in-memory.

## Wireframe Konsep

Wireframe responsif tersedia di [wireframe/index.html](wireframe/index.html).
Dokumentasi singkat tersedia di [wireframe/README.md](wireframe/README.md).

Pratinjau lokal: `http://127.0.0.1:4174/wireframe/index.html`

## Penyimpanan

State disimpan otomatis ke localStorage. Jika browser memblokir atau kuota penuh, aplikasi tetap berjalan menggunakan mememory.

Reset simulasi mengembalikan posisi, HP sementara, status discovered, dan disposition ke checkpoint awal. Potret dan definisi NPC buatan user tidak dihapus.

## Batas MVP

Belum ada PDF parser, IndexedDB gambar, line-of-sight, atau server AI-DM.
