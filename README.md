# 📦 UploadTelegram

Pipeline otomatisasi arsip dan upload media ke Telegram berbasis PowerShell dan Java, lengkap dengan validasi `.env`, state terpusat (`.state`), deteksi error permanen vs sementara, retry dengan notifikasi suara, serta pemulihan folder otomatis.

## 🗂️ Struktur Folder dan Fungsi

- 📁 `UploadTelegram/` — Direktori utama proyek, skrip orkestrasi (`1run`–`5run`), `Common.ps1`, `.env`, dan `.gitignore`.
- 🛠️ `tools/` — Modul helper PowerShell (`Config.ps1`, `Sound.ps1`, `Logger.ps1`, `Env.ps1`, `FileHelper.ps1`, `JavaRunner.ps1`) yang di-load oleh `Common.ps1`.
- ☕ `src/` — Kode sumber Java (`TelegramSequentialUploader.java`, `UploadConfig.java`, `TelegramApiClient.java`, `MediaMetadataHelper.java`, `MediaResizeService.java`).
- 🏗️ `build/` — Hasil kompilasi `.class` Java sebelum dijalankan.
- 🗄️ `.state/` — Penyimpanan state progres terpusat (`progress_<hash>.state`) dan file sementara tulis atomic (`.tmp.$PID`) agar tidak ikut ter-scan uploader.
- 🔊 `sounds/` (atau folder audio kerja) — File audio cue seperti `fahhhh-loud.mp3` (error/retry) dan `csgo-okay-lets-go.mp3` (sukses/notifikasi).
- 🖼️ `Convert/` — Folder sementara hasil konversi `.heic` ke `.jpg` sebelum di-rename menjadi `Heic to Jpg/`.
- 🎞️ `Heic to Jpg/` — Folder hasil akhir konversi JPG yang dirapikan oleh tahap cleanup.
- 🗃️ `Heic/` — Arsip sementara file `.heic` yang sudah dikonversi, lalu dikembalikan ke folder induk saat cleanup.
- 🎬 `Video Besar/` — Penampungan video berukuran besar (>= 50 MiB) dari hasil penyisiran tahap awal.
- 📸 `Foto Besar HP Ervin/` & `Foto Besar HP Novivi/` — Penampungan foto besar (>= 10 MiB atau melebihi batas upload Telegram) per perangkat.
- 📐 `File Dimensi HP Ervin/` & `File Dimensi HP Novivi/` — Penampungan file yang memicu error dimensi saat auto-resize.

## ⚙️ Komponen Utama

- 📜 `Common.ps1` — Memuat seluruh modul di `tools/` secara berurutan; wajib ada sebelum memanggil helper seperti `Test-IsPermanentFileError` atau `Get-UniqueDestinationPath`.
- ▶️ `1runManualJava.ps1` — Validasi `.env` di awal, kompilasi Java, lalu eksekusi `TelegramSequentialUploader` secara manual.
- 🔄 `2runConvertHeicToJpg.ps1` — Cek `ffmpeg` dan `exiftool` di awal, konversi `.heic` ke `.jpg` (validasi ukuran > 0 byte), salin metadata/timestamp, retry pindah ke `Heic/` dengan deteksi error permanen, rekap file gagal, dan `exit 1` jika ada error.
- 🧹 `3runAfterCompletedUploadAll.ps1` — Hapus log upload, rename/gabung `Convert` ke `Heic to Jpg` dengan verifikasi + `Get-UniqueDestinationPath`, kembalikan isi `Heic/`, `Foto Besar`, dan `File Dimensi` dengan retry 3x, hapus sisa `(Large)`/`(Medium)`, lalu `exit 1` jika ada error.
- ✂️ `4runLargeFileSplitter.ps1` — Filter atribut hidden/system dan file sampah OS (`desktop.ini`, `thumbs.db`, `.ds_store`, `*.tmp`), pisahkan video/foto besar dengan nama unik, rekap kegagalan, dan `exit 1` jika ada error.
- 🚀 `5runAutoAll.ps1` — Orkestrator Tahap 0–5 dengan cek sisa disk (>= 2 GB), pembersihan state yatim (> 14 hari), baca/tulis atomic `.state\progress_<hash>.state`, stopwatch durasi total, penghapusan state & `.upload_progress.state` lama setelah cleanup sukses, serta reset `MESSAGE_THREAD_ID`.
- 🧩 `TelegramSequentialUploader.java` — Scan album dengan mengabaikan folder tersembunyi/staging, file log, dan file berawalan `.` (`.upload_progress.state`), unggah berurutan Mode 1 & Mode 2, serta auto-resize saat kena limit ukuran/dimensi.

## 🔀 Alur Kerja (`5runAutoAll.ps1`)

1. 🔐 **Inisialisasi & Guard** — Validasi `.env`, cek sisa ruang disk drive kerja & target, bersihkan state lama > 14 hari, lalu hitung `progress_<hash>.state` di `.state/`.
2. 🎬 **Tahap 0 — Sisir Video Besar** — Jalankan `4runLargeFileSplitter.ps1 -OnlyVideo -SkipSound`; jika gagal, bunyikan break dan tahan state.
3. ☕ **Tahap 1 — Compile Java** — Kompilasi `src/` ke `build/`; gagal langsung stop dan tahan state.
4. 📤 **Tahap 2 — Upload Mode 1** — Kirim file per HP (`HP Ervin` lalu `HP Novivi`) via Java dengan pencatatan log.
5. 🖼️ **Tahap 3 — Konversi HEIC** — Jalankan `2runConvertHeicToJpg.ps1 -SkipSound`; gagal langsung stop dan tahan state.
6. 📲 **Tahap 4 — Upload Mode 2** — Kirim foto/video berurutan + auto-resize bila perlu.
7. 🧹 **Tahap 5 — Cleanup & Finalisasi** — Jalankan `3runAfterCompletedUploadAll.ps1 -SkipSound`; jika sukses, hapus state aktif & legacy, reset `MESSAGE_THREAD_ID`, cetak ringkasan durasi, dan putar suara selesai.

## 🛡️ Penanganan Error & Resume

- 🔁 **Retry vs Permanen** — Error sementara dicoba ulang (hingga 3x dengan jeda dan suara break); `Test-IsPermanentFileError` memutus retry lebih awal untuk kasus seperti path terlalu panjang atau akses ditolak.
- 🔒 **State Aman** — Penulisan `.state` memakai file `.tmp.$PID` + `Move-Item -Force` dengan retry untuk meredam `IOException`.
- ♻️ **Restart dari Awal** — Hapus file `progress_<hash>.state` di `.state/` (dan `.upload_progress.state` lama jika ada) untuk menjalankan ulang dari Tahap 0.