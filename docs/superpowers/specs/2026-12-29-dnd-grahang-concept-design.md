# DND Grahang - Concept Design

## Intent

Ubah MVP menjadi tabletop browser yang terasa seperti alat DM aktif: cepat dibaca,
tenang di layar, dan jelas membedakan peta, komposisi player, lempar dadu, dan
kontrol rahasia.

## Goals

- Membangun konsep visual sebelum fitur baru.
- Menentukan satu hierarchy layar desktop dan mobile.
- Menjadikan state combat, player aktif, dan NPC aktif mudah dikenali.
- Menjaga CSS dan JavaScript tetap single-file.
- Mempertahankan state localStorage dan fallback in-memory.
- Menyediakan mobile layout yang tidak membutuhkan scroll horizontal.

## Non-goals

- Menambah PDF import pada fase konsep ini.
- Menambah IndexedDB atau line-of-sight.
- Memindahkan fitur ke framework atau build step.
- Mengubah data D&D atau model state tanpa kebutuhan wireframe.

## Anti-goals

- Tidak memakai dashboard generik dengan kartu terlalu banyak.
- Tidak menumpuk semua kontrol pada satu sidebar.
- Tidak menyamarkan combat controls dengan panel DM.
- Tidak mempertahankan layout yang memaksa mobile mengandalkan sidebar lebar.

## Approach

Pilihan: **wireframe dulu, baru UI**.

Wireframe menetapkan hierarchy dan alur utama sebelum visual polish. Ini memberi
titik koreksi paling murah saat MVP masih jauh dari tujuan.

Alternatif redesign langsung di atas MVP lebih cepat tetapi berisiko menyembunyikan
masalah struktur. Alternatif prototype interaktif lebih ekspresif tetapi dapat
menimbulkan UI baru yang tidak terhubung dengan state. Kedua alternatif ditunda
karena wireframe membangun fondasi keduanya.

## Existing Structure

MVP ada dalam satu `ai_dm_vtt_v01.html` 1014 baris. `#tactical-map` memakai grid
CSS 12 x 8 dan token absolute. Lima player memakai `.player-card` yang dirender
di `.players`. Dice tray, action, Story Log, roster NPC, dan JSON ada di
`.side-panel`.

Fondasi ini dapat dipertahankan. Risiko utama adalah hierarchy desktop yang dibuat
oleh satu layout grid dan mobile yang menempatkan semua panel dalam urutan tunggal.

## Desktop Wireframe

Prioritas pembacaan:

1. Header ringkas untuk session name, reset, dan save.
2. Peta taktis sebagai kanvas utama.
3. Bar player aktif di bawah atau melintang di dekat peta.
4. Drawer/rail task untuk Dice, Aksi, dan Log.
5. Panel rahasia DM dalam drawer tersembunyi, bukan kolom permanen.

Ruang peta lebih penting daripada panel samping. Player cards tetap ringkas:
nama dan player, HP, AC, Inisiative, kecepatan, koordinat, jarak, resource chips,
dan satu tombol buka sheet/edit.

## Mobile Wireframe

Prioritas satu layar pada satu waktu:

1. Peta tampil paling atas dan dapat dipendekkan.
2. Player aktif tampil sebagai strip ringkas dengan HP dan quick controls.
3. Dice, Aksi, dan Story Log memakai bottom tab strip tetap di bawah layar.
4. Kontrol DM dan Live State JSON berada dalam drawer tersembunyi.
5. Roster NPC dan Live State JSON hanya berada di drawer DM.

Tidak ada scroll horizontal. Tombol target sentuh minimum 44 px pada kontrol utama.

Bottom tab strip dipilih karena mudah dijangkau satu tangan dan tidak menutupi peta
seperti bottom sheet.

## Interaction Priority

Urutan combat:

1. Pilih/klik player aktif.
2. Pilih player atau NPC sebagai token target.
3. Pindahkan token melalui grid.
4. Lempar dadu atau ubah HP/resource.
5. Masukkan aksi bebas.
6. Resolve/action masuk Story Log dan round buffer.

Reset, save, reveal/hide, dan live JSON tidak boleh berada di jalur utama combat.

## Visual Direction

Pertahankan palet slate-blue dan mint. Kurangi floating card effect. Gunakan:

- Surface datar dengan border tipis.
- Accent mint untuk state aktif.
- Amber untuk NPC.
- Merah untuk damage dan hidden danger.
- Typografi system untuk keterbacaan mobile.
- Border, ikon, dan warna sebagai sinyal sekunder; label tetap eksplisit.

## State and Safety

Tetap memakai state tunggal. localStorage dibungkus try/catch. `memoryFallback`,
`#error-banner`, `window.onerror`, dan `unhandledrejection` dipertahankan.

Potret dan gambar tidak boleh ikut localStorage mentah setelah redesign storage
diputuskan. Potret dibatasi maksimum 160 x 160 px. Peta dibatasi maksimum
1600 x 1600 px untuk mengurangi risiko kuota penuh.

Reset simulasi tetap memakai perilaku MVP saat ini. Aturan final dapat diperluas
setelah alur checkpoint dikonfirmasi melalui uji penggunaan.

## Deliverable Sequence

1. Wireframe desktop 1440 px.
2. Wireframe mobile 360 px.
3. State/interaction annotation.
4. Prototype visual yang meniru hierarchy.
5. Redesign satu file HTML.
6. Smoke test desktop/mobile dan state persistence.

## Left to Builder

- Ukuran header dan tinggi peta final setelah dimensi mobile ditetapkan.
- Nama label DM rail yang paling singkat dan jelas.
