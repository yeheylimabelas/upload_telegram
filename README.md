# 📦 UploadTelegram

Pipeline otomatisasi arsip dan upload media ke Telegram berbasis PowerShell dan Java, lengkap dengan validasi `.env`, state terpusat (`.state`), deteksi error permanen vs sementara, retry dengan notifikasi suara, serta pemulihan folder otomatis.

## 🗂️ Struktur Folder dan Fungsi

- 📁 `UploadTelegram/` — Direktori utama proyek berisi launcher `run.ps1`, `.env`, `AGENTS.md`, dan `.gitignore`.
- 📜 `scripts/` — Skrip eksekusi utama (`1runManualJava.ps1`–`5runAutoAll.ps1`) serta `Common.ps1` sebagai loader modul.
- 🛠️ `tools/` — Modul helper PowerShell (`Config.ps1`, `Sound.ps1`, `Logger.ps1`, `Env.ps1`, `FileHelper.ps1`, `JavaRunner.ps1`) yang di-load oleh `scripts/Common.ps1`.
- ☕ `src/` — Kode sumber Java (`TelegramSequentialUploader.java`, `UploadConfig.java`, `TelegramApiClient.java`, `MediaMetadataHelper.java`, `MediaResizeService.java`).
- 🏗️ `build/` — Hasil kompilasi `.class` Java sebelum dijalankan (di-skip otomatis bila `src/*.java` tidak berubah).
- 🗄️ `.state/` — Penyimpanan state progres terpusat (`progress_<hash>.state`) dan file sementara tulis atomic (`.tmp.$PID`) agar tidak ikut ter-scan uploader.
- 📝 `.logs/` — Salinan log sesi otomatis (`session_*.log`) dengan pembersihan berkala (> 14 hari).
- 🔊 `sound/` — File audio notifikasi (`ding.mp3`, `fahhhh-loud.mp3`, `children-yey-sfx.mp3`, `bf-retry-sfx.mp3`, `csgo-okay-lets-go.mp3`).
- 🖼️ `Convert/` — Folder sementara hasil konversi `.heic` ke `.jpg` sebelum di-rename menjadi `Heic to Jpg/`.
- 🎞️ `Heic to Jpg/` — Folder hasil akhir konversi JPG yang dirapikan oleh tahap cleanup.
- 🗃️ `Heic/` — Arsip sementara file `.heic` yang sudah dikonversi, lalu dikembalikan ke folder induk saat cleanup.
- 🎬 `Video Besar/` — Penampungan video berukuran besar (>= 48.5 MiB agar aman dari overhead multipart 50 MiB) dari hasil penyisiran tahap awal.
- 📸 `Foto Besar HP Ervin/` & `Foto Besar HP Novivi/` — Penampungan foto besar (>= 10 MiB atau melebihi batas upload Telegram) per perangkat.
- 📐 `File Dimensi HP Ervin/` & `File Dimensi HP Novivi/` — Penampungan file yang memicu error dimensi saat auto-resize.

## ⚙️ Komponen Utama

- 🚀 `run.ps1` — Entry-point launcher dari root proyek; jalankan `.\run.ps1` untuk menu interaktif (1–5) atau langsung `.\run.ps1 5` (mendukung penerusan argumen tambahan).
- 📜 `scripts/Common.ps1` — Memuat seluruh modul di `tools/` secara berurutan; wajib ada sebelum memanggil helper seperti `Invoke-MoveItemWithRetry` atau `Get-UniqueDestinationPath`.
- ▶️ `scripts/1runManualJava.ps1` — Validasi `.env` di awal, kompilasi Java, lalu eksekusi `TelegramSequentialUploader` secara manual dengan log berformat dan notifikasi suara penuh.
- 🔄 `scripts/2runConvertHeicToJpg.ps1` — Cek `ffmpeg` di awal, konversi `.heic` ke `.jpg` secara paralel terbatas (maks 3 worker) dengan nama unik (validasi ukuran > 0 byte), salin timestamp, retry pindah ke `Heic/` via `Invoke-MoveItemWithRetry`, rekap file gagal, dan `exit 1` jika ada error.
- 🧹 `scripts/3runAfterCompletedUploadAll.ps1` — Hapus log upload, rename/gabung `Convert` ke `Heic to Jpg` dengan verifikasi + `Get-UniqueDestinationPath`, kembalikan isi `Heic/`, `Foto Besar`, dan `File Dimensi` via `Invoke-MoveItemWithRetry` dan verifikasi folder kosong sebelum dihapus, hapus sisa `(Large)`/`(Medium)`, lalu `exit 1` jika ada error.
- ✂️ `scripts/4runLargeFileSplitter.ps1` — Filter atribut hidden/system dan file sampah OS (`desktop.ini`, `thumbs.db`, `.ds_store`, `*.tmp`), pisahkan video (>= 48.5 MiB) dan foto besar (>= 10 MiB) via `Invoke-MoveItemWithRetry` dengan nama unik, rekap kegagalan, dan `exit 1` jika ada error.
- 🤖 `scripts/5runAutoAll.ps1` — Orkestrator Tahap 0–5 dengan validasi format `.env`, cek dependensi (`java`, `javac`, `ffmpeg`), cek sisa disk (>= 2 GB), pembersihan state yatim (> 14 hari), baca/tulis atomic `.state\progress_<hash>.state`, stopwatch durasi total, penghapusan state & `.upload_progress.state` lama setelah cleanup sukses, serta reset `MESSAGE_THREAD_ID` (UTF-8 tanpa BOM).
- 🧩 `TelegramSequentialUploader.java` & `TelegramApiClient.java` — Scan album (skip membaca metadata file yang sudah `Berhasil`, skip file kosong 0 byte), kunci log relative-path di Mode 2, pemotongan aman caption (1024 karakter), log ukuran file + durasi upload + ringkasan sesi, streaming multipart hemat RAM, timeout upload dinamis, probe `getMe` + backoff bertahap saat sinyal terputus, masking `BOT_TOKEN` pada pesan error, serta auto-resize multi-pass (`MediaResizeService.java`) hingga <= 10 MiB.

## 🔀 Alur Kerja (`.\run.ps1 5` / `scripts/5runAutoAll.ps1`)

1. 🔐 **Inisialisasi & Guard** — Validasi `.env` (termasuk format token/ID), cek dependensi (`java`, `javac`, `ffmpeg`), cek sisa ruang disk drive kerja & target, bersihkan state lama > 14 hari, lalu hitung `progress_<hash>.state` di `.state/`.
2. 🎬 **Tahap 0 — Sisir Video Besar** — Jalankan `scripts/4runLargeFileSplitter.ps1 -OnlyVideo -SkipSound`; jika gagal, bunyikan break dan tahan state.
3. ☕ **Tahap 1 — Compile Java** — Kompilasi `src/` ke `build/` (otomatis dilewati bila tidak ada perubahan di `src/*.java`); gagal langsung stop dan tahan state.
4. 📤 **Tahap 2 — Upload Mode 1** — Kirim file per HP (`HP Ervin` lalu `HP Novivi`) via Java dengan pencatatan log.
5. 🖼️ **Tahap 3 — Konversi HEIC** — Jalankan `scripts/2runConvertHeicToJpg.ps1 -SkipSound`; gagal langsung stop dan tahan state.
6. 📲 **Tahap 4 — Upload Mode 2** — Kirim foto/video berurutan + auto-resize multi-pass bila ukuran/dimensi melebihi batas Telegram.
7. 🧹 **Tahap 5 — Cleanup & Finalisasi** — Jalankan `scripts/3runAfterCompletedUploadAll.ps1 -SkipSound`; jika sukses, hapus state aktif & legacy, reset `MESSAGE_THREAD_ID`, cetak ringkasan durasi, dan putar suara selesai (`-WaitBeforeExit`).

## 🛡️ Penanganan Error & Resume

- 🔁 **Retry vs Permanen** — Error jaringan memicu probe `getMe` dengan backoff bertahap (maks 30 detik) sebelum kirim ulang; error permanen Telegram (`PHOTO_INVALID_DIMENSIONS`, `is too big`, HTTP 400/401/403/404/413) langsung dilempar agar ditangani auto-resize tanpa loop tak terbatas. Pada operasi file PowerShell, `Test-IsPermanentFileError` memutus retry lebih awal untuk kasus seperti path terlalu panjang atau akses ditolak.
- 🔒 **Validasi Path & State Aman** — `Resolve-ValidFolderInput` menolak root drive dan folder sistem Windows; penulisan `.state` memakai file `.tmp.$PID` + `Move-Item -Force` dengan retry untuk meredam `IOException`.
- ♻️ **Restart dari Awal** — Hapus file `progress_<hash>.state` di `.state/` (dan `.upload_progress.state` lama jika ada) untuk menjalankan ulang dari Tahap 0.