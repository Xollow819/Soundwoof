# Soundwoof

Mixer audio native untuk Mac dengan Apple silicon. Dari menu bar, atur volume dan mute tiap aplikasi, pilih keluaran macOS, dan ganti preset audio. Buka **Studio** untuk EQ 10 band, Bass, Clarity, Ambience, Stereo Width, Dynamic Boost, Volume Leveling, preamp, dan balance.

## Jalankan

1. Buka `dist/Soundwoof.app`. Ikon waveform akan muncul di menu bar.
2. Putar audio dari dua aplikasi, misalnya Safari dan Spotify.
3. Klik ikon Soundwoof dan aktifkan engine. Izinkan **System Audio Recording** jika diminta macOS. Jika aplikasi terus berstatus **Direct**, buka pengaturan privasi dari Soundwoof lalu matikan dan aktifkan engine lagi.
4. Setelah aplikasi terhubung, ubah slider atau mute satu aplikasi. Gunakan **FX On / FX Off** untuk membandingkan efek sambil mempertahankan mixer. Matikan engine untuk mengembalikan jalur audio langsung.

Volume dan mute tersimpan per aplikasi. Master mengatur volume perangkat ketika tersedia. Untuk output dengan volume tetap, **Managed Mix** mengatur tingkat audio yang diproses Soundwoof. Pengolahan audio berjalan lokal.

## Preset FxSound

Menu **Preset** memuat 13 preset bawaan FxSound, termasuk Flat, di samping preset yang kamu simpan. Untuk menambah preset, pilih **Studio → Manage → Import Preset…**, lalu pilih satu atau beberapa file `.fac` atau folder yang berisi file tersebut.

Soundwoof membaca frekuensi dan gain band EQ, status EQ, dan lima kontrol efek dari file `.fac`. Efek dijalankan oleh DSP Soundwoof, sehingga hasil audionya bisa berbeda dari FxSound. File asli dari installer, lisensi, dan revisi sumber ada di [Resources/FxSound](Resources/FxSound/NOTICE.txt).

## Build

Jalankan pada Mac Apple silicon dengan macOS SDK 26 atau lebih baru, dari Xcode atau Command Line Tools.

```sh
./Scripts/build-app.sh
open dist/Soundwoof.app
```

Build menghasilkan bundle arm64 untuk macOS 14.2 ke atas. Liquid Glass aktif pada macOS 26 ke atas, dan versi sebelumnya memakai material native. Build lokal ditandatangani secara ad hoc. Gunakan variabel `SOUNDWOOF_SIGN_IDENTITY` untuk memilih identitas penandatanganan yang sudah tersedia di Mac.

## Audio

Soundwoof memakai Core Audio process taps. Saat sebuah aplikasi mulai memutar suara, Soundwoof memeriksa apakah stream dapat ditangkap sebelum mengalihkannya ke mixer. Aplikasi yang gagal terhubung tetap memutar audio lewat keluaran aslinya. Mesin membuat jalur stereo dan menerapkan efek pada campuran aplikasi yang terhubung. Audio dari perangkat atau konten tertentu bisa tetap berada di jalur langsung.

Lihat [konsep produk](CONCEPT.md) untuk arah pengembangan.
