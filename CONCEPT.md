# Soundwoof — konsep aplikasi audio macOS

## Ringkasan

**Soundwoof** adalah pengendali audio native untuk Mac yang tinggal di menu bar. Pengguna bisa mengatur volume tiap aplikasi, memilih output, dan menyempurnakan suara dengan EQ, efek, serta preset—tanpa harus membuka mixer besar.

**Janji produk:** *Atur suara setiap app. Bentuk suara seluruh Mac.*

Sasaran awal: Mac dengan Apple silicon (M-series), macOS 14.2 atau lebih baru. Antarmuka dan audio engine dibuat native untuk Apple silicon; tidak bergantung pada emulasi Intel.

## Masalah yang diselesaikan

- macOS tidak menyediakan mixer volume per aplikasi yang mudah dijangkau dari menu bar.
- Volume percakapan, browser, musik, dan game sering perlu diatur terpisah.
- EQ dan peningkatan suara biasanya tersebar di aplikasi, perangkat, atau utilitas berbeda.

## Pengalaman utama

Klik ikon Soundwoof di menu bar untuk membuka panel ringkas. Panel menampilkan output aktif dan aplikasi yang sedang mengeluarkan suara. Setiap baris aplikasi menyediakan slider volume, mute, dan akses ke presetnya. Tombol **Studio** membuka jendela penuh untuk EQ, efek, routing, dan pengelolaan profil.

```text
┌─ Soundwoof ───────────────────────┐
│ Output  MacBook Pro Speakers   ▾  │
│ Master  ━━━━━━━━━━━●━━━━  78%     │
│                                   │
│ ● Safari       ━━━━━●━━━━  55%  ◖ │
│ ● Music        ━━━━━━━━━●  90%  ◖ │
│ ● Discord      ━━━━━━━━━━━ 100% ◖ │
│                                   │
│ Preset  Balanced               ▾  │
│ EQ & Effects…      Settings…      │
└───────────────────────────────────┘
```

### Alur yang terasa cepat

1. Pengguna memasang Soundwoof dan memberi izin **System Audio Recording** saat macOS memintanya.
2. Ikon menu bar menunjukkan apakah pemrosesan aktif.
3. Pengguna mengubah volume aplikasi atau memilih preset langsung dari panel.
4. Pengaturan disimpan per aplikasi dan, opsional, per perangkat output.

## Fitur produk

### Kontrol per aplikasi

- Slider volume independen (0–100%), mute, dan indikator aktivitas audio.
- Pencarian dan pengurutan aplikasi yang sedang aktif atau pernah diatur.
- Pengaturan tersimpan memakai identitas aplikasi, sehingga tetap berlaku setelah aplikasi dibuka ulang.
- Profil otomatis, misalnya: Safari 55% saat memakai headphone; Discord 90% saat output speaker.
- Tombol **Reset ke 100%** dan bypass cepat untuk memulihkan audio asli.

### Peningkatan suara

- EQ parametrik dengan preset bawaan dan preset buatan pengguna.
- Kontrol Bass, Clarity, Ambience, Stereo Width, dan Dynamic Boost.
- Loudness leveling yang bisa dimatikan, plus master gain dan balance kiri/kanan.
- Preset awal: Balanced, Music, Voice, Movie, Gaming, dan Night.
- A/B: bandingkan suara asli dan hasil pemrosesan pada tingkat volume yang sama.
- Meter level dan indikator clipping untuk membantu mencegah distorsi.

Nama dan daftar efek di atas mengambil inspirasi dari jenis kontrol yang tersedia di FxSound. Soundwoof perlu memiliki desain DSP, UI, preset, dan implementasinya sendiri; brief ini tidak mengusulkan menyalin kode atau aset FxSound.

### Menu bar dan jendela Studio

- Menu bar menjadi pusat kontrol harian: aplikasi aktif, volume, mute, output, dan preset.
- Studio berisi EQ grafis, efek lanjutan, kurva frekuensi, profil per aplikasi/perangkat, shortcut, dan diagnostik.
- Ikon dan warna status membedakan normal, pemrosesan aktif, bypass, dan izin yang belum diberikan.
- Dukungan keyboard shortcut untuk mute app aktif, ubah preset, dan buka panel.
- Launch at Login opsional; aplikasi berjalan tanpa Dock icon saat panel ditutup.

## Arah visual — Liquid Glass

UI mengikuti bahasa visual macOS terbaru dengan **Liquid Glass** sebagai lapisan kontrol yang mengambang di atas desktop. Panel menu bar terasa ringan dan menyatu dengan sistem, sementara informasi audio tetap tegas dan mudah dibaca.

### Penerapan pada Soundwoof

- **Panel menu bar:** gunakan popover native dengan material sistem. Pada macOS 26+, gunakan komponen dan efek Liquid Glass sistem; hindari menggambar ulang efek kaca secara manual.
- **Kontrol utama:** tombol aksi, pemilih output, dan kontrol aktif mendapat aksen glass yang halus. Slider volume tetap besar dan jelas; nilai persentasenya selalu terlihat.
- **Konten:** daftar aplikasi, nama output, kurva EQ, dan meter audio berada pada lapisan konten yang solid/standar agar tidak tenggelam dalam blur.
- **Studio:** gunakan material standar untuk kanvas dan panel pengaturan. Glass dipakai seperlunya pada toolbar, navigasi, atau kontrol yang mengambang.
- **Warna:** latar mengikuti tampilan terang/gelap macOS. Satu aksen Soundwoof bernuansa cyan digunakan untuk status audio aktif dan fokus; warna tidak menjadi satu-satunya penanda status.
- **Gerakan:** transisi panel dan perubahan status singkat, halus, serta terkait tindakan pengguna. Hindari animasi terus-menerus pada meter atau slider yang mengganggu.
- **Aksesibilitas:** jaga kontras teks dan nilai slider; dukung Reduce Transparency, Increase Contrast, dan Reduce Motion. Bila efek transparansi dimatikan, panel tetap punya latar yang cukup opak.
- **Performa:** batasi jumlah efek glass kustom yang tampil bersamaan. Utamakan komponen sistem agar tampilan tetap responsif.

### Kompatibilitas tampilan

Liquid Glass native tersedia pada macOS 26 dan lebih baru. Karena target audio awal tetap macOS 14.2+, pada versi macOS sebelumnya gunakan material sistem seperti `NSVisualEffectView` sebagai fallback, dengan tata letak, warna status, dan hierarki kontrol yang sama. Fitur audio tidak bergantung pada efek visual.

## Rancangan teknis

### Fondasi native

- **Swift + SwiftUI/AppKit** untuk aplikasi macOS dan panel menu bar (`MenuBarExtra` atau `NSStatusItem`).
- **Liquid Glass SwiftUI** pada macOS 26+; fallback material native AppKit pada versi minimum yang lebih lama.
- **Core Audio / Audio HAL** untuk perangkat output, proses, stream, dan perubahan perangkat.
- **Core Audio process taps** untuk mengambil stream dari proses terpilih dan membisukan jalur aslinya saat stream dialihkan ke pemrosesan.
- **Audio Unit / render callback real-time** sebagai jalur DSP dan pengeluaran audio.
- **Accelerate/vDSP** untuk operasi DSP yang memanfaatkan CPU Apple silicon.
- Penyimpanan lokal dengan `UserDefaults` atau file profil terstruktur; audio tidak perlu dikirim ke cloud.

### Jalur sinyal yang dituju

`Aplikasi sumber → process tap → gain per app → EQ/efek → limiter pengaman → output pilihan`

Volume per aplikasi harus diterapkan pada stream masing-masing sebelum stream dicampur kembali ke output. Process tap menangkap audio, tetapi slider saja tidak mengubah volume aplikasi: aplikasi perlu merutekan hasil tangkapan ke jalur output pemrosesan. Perilaku bypass harus mengembalikan sumber ke output tanpa memprosesnya.

### Batasan dan risiko teknis yang perlu dibuktikan

- Process tap memerlukan macOS 14.2 atau lebih baru dan izin perekaman audio sistem dari pengguna.
- Mengambil dan mengeluarkan ulang audio menambah kompleksitas sinkronisasi, latensi, perubahan sample rate, serta pergantian perangkat Bluetooth.
- Kompatibilitas perlu diuji untuk aplikasi yang memakai audio eksklusif, proses helper, atau proteksi konten. Tampilkan status per aplikasi bila suatu stream tidak dapat dikontrol.
- Hindari loop audio: stream keluaran Soundwoof tidak boleh tertangkap kembali sebagai masukan untuk DSP yang sama.
- Efek seperti surround/ambience bisa menambah latensi; sediakan mode **Low Latency** yang menonaktifkan efek yang mahal.
- Jangan mengklaim “lossless” atau “zero latency” sebelum diukur pada beberapa Mac dan output.

### Driver virtual: opsi tahap lanjutan

Mulai dengan process taps agar prototipe tidak bergantung pada driver kustom. Jika pengujian menunjukkan cakupan atau kestabilan routing belum cukup, evaluasi **AudioDriverKit system extension** sebagai perangkat virtual pada versi berikutnya. DriverKit mendukung audio di Mac Apple silicon, tetapi membutuhkan entitlement, signing, instalasi system extension, dan persetujuan pengguna. Karena itu ia menambah biaya distribusi dan dukungan, bukan prasyarat untuk konsep awal.

## Tahapan pengembangan

### Tahap 1 — bukti kelayakan audio

- Enumerasi proses yang sedang mengeluarkan audio.
- Buat tap untuk satu aplikasi, ubah gain, dan keluarkan audio ke perangkat aktif.
- Ukur latensi, CPU, kestabilan, perubahan output, dan bypass.
- Uji izin audio sistem serta penanganan app yang tidak kompatibel.

### Tahap 2 — MVP menu bar

- Panel menu bar native dengan daftar aplikasi aktif, volume per app, mute, master volume, dan pemilihan output.
- Satu rantai DSP sederhana: gain aman dan EQ dasar.
- Preset lokal dan pemulihan audio saat aplikasi berhenti atau Soundwoof keluar.

### Tahap 3 — Soundwoof Studio

- EQ parametrik lengkap, preset kustom, Bass/Clarity/Ambience/Dynamic Boost, loudness leveling, A/B, serta profil per perangkat.
- Hotkey, startup, diagnostik, dan halaman izin.

### Tahap 4 — routing yang lebih luas

- Evaluasi driver AudioDriverKit hanya jika process tap tidak memenuhi kebutuhan kompatibilitas yang sudah terukur.
- Tambahkan onboarding driver, pemulihan saat extension tidak aktif, dan matriks uji lebih luas.

## Keputusan produk untuk MVP

- **Mulai dengan:** kontrol volume per app, mute, output aktif, master gain, EQ dasar, preset, dan bypass.
- **Target:** macOS 14.2+ pada arm64 Apple silicon.
- **Privasi:** proses audio lokal; jelaskan izin dan tujuan penggunaan sebelum prompt sistem muncul.
- **Keberhasilan:** pengguna bisa mengatur volume app tanpa berpindah ke jendela utama, perubahan tersimpan, bypass memulihkan audio asli, dan audio tetap stabil saat output berganti.
- **Di luar MVP:** akun, sinkronisasi cloud, marketplace preset, dan driver virtual sampai kebutuhan routing terbukti.

## Sumber rujukan

- [FxSound: aplikasi dan kode DSP](https://github.com/fxsound2/fxsound-app) — proyek menyebut dirinya aplikasi Windows dan menjelaskan GUI, passthrough audio, DSP, serta kebutuhan driver audio virtual.
- [Apple: Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) — process tap, aggregate device, serta izin dan minimum macOS 14.2.
- [Apple: AudioDriverKit](https://developer.apple.com/documentation/audiodriverkit) — audio driver extension untuk macOS dan dukungan Apple silicon.
- [Apple HIG: Materials](https://developer.apple.com/design/human-interface-guidelines/materials) dan [SwiftUI: Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) — Liquid Glass untuk lapisan kontrol/navigasi, pemakaian terbatas, aksesibilitas, dan optimasi performa.
