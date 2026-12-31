# 📦 UploadTelegram

Pipeline otomatisasi arsip & upload media ke Telegram (PowerShell + Java) dengan validasi `.env`, state atomic (`.state`), deteksi error permanen vs sementara, retry + audio cue, dan cleanup folder otomatis.

## 🗂️ Struktur Folder

| Path                                 | Fungsi                                                                                                                                        |
| :----------------------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------- |
| `UploadTelegram/`                    | Root proyek: `run.ps1`, `.env`, `.env.example`, `AGENTS.md`, `clone-ToGDrive.ps1`, `.vscode/tasks.json`, `.gitignore`                         |
| `scripts/`                           | `1runManualJava.ps1`–`5runAutoAll.ps1` & loader `Common.ps1`                                                                                  |
| `tools/`                             | Helper PS: `Config.ps1`, `Sound.ps1`, `Logger.ps1`, `Env.ps1`, `Preflight.ps1`, `FileHelper.ps1`, `JavaRunner.ps1`                            |
| `src/`                               | Java: `TelegramSequentialUploader.java`, `UploadConfig.java`, `TelegramApiClient.java`, `MediaMetadataHelper.java`, `MediaResizeService.java` |
| `build/`                             | Hasil `.class` (skip otomatis jika hash `.src.hash` dari `src/*.java` & `libs/*.jar` cocok)                                                   |
| `.state/`                            | State `progress_<hash>.state` + tulis atomic `.tmp.$PID` (luput dari scan uploader)                                                           |
| `.logs/`                             | Log sesi `session_*.log` (rotasi maks 30 file atau 14 hari)                                                                                   |
| `sound/`                             | `ding.mp3`, `fahhhh-loud.mp3`, `children-yey-sfx.mp3`, `bf-retry-sfx.mp3`, `csgo-okay-lets-go.mp3`                                            |
| `Convert/` & `Heic to Jpg/`          | Staging hasil konversi `.heic` → `.jpg` lalu di-rename/digabung saat cleanup                                                                  |
| `Heic/`                              | Arsip `.heic` sementara sebelum dikembalikan ke folder induk                                                                                  |
| `Video Besar/`                       | Video >= 48.5 MiB (aman dari overhead multipart 50 MiB)                                                                                       |
| `Foto Besar HP Ervin/` & `Novivi/`   | Foto >= 10 MiB / melebihi batas upload per perangkat                                                                                          |
| `File Dimensi HP Ervin/` & `Novivi/` | File pemicu error dimensi saat auto-resize                                                                                                    |

## ⚙️ Komponen Utama

| Komponen                                                       | Peran & Ringkasan                                                                                                                                                                                                                                                                                                                                                                                                        |
| :------------------------------------------------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 🚀 `run.ps1`                                                    | Launcher `.\run.ps1` (menu 1–5, plus 6 bersihkan `.state` & `.logs`) atau `.\run.ps1 5` (+ argumen tambahan), tersedia di `.vscode/tasks.json`                                                                                                                                                                                                                                                                           |
| 📜 `scripts/Common.ps1`                                         | Load modul `tools/` berurutan (wajib sebelum `Invoke-MoveItemWithRetry` / `Get-UniqueDestinationPath`)                                                                                                                                                                                                                                                                                                                   |
| ▶️ `scripts/1runManualJava.ps1`                                 | Validasi `.env`, compile, jalankan uploader manual (log + suara penuh)                                                                                                                                                                                                                                                                                                                                                   |
| 🔄 `scripts/2runConvertHeicToJpg.ps1`                           | Cek `ffmpeg`, konversi `.heic` → `.jpg` paralel dinamis sesuai core CPU (nama unik, ukuran > 0 B), salin timestamp, retry pindah + verifikasi ukuran ke `Heic/`, rekap gagal, `exit 1`                                                                                                                                                                                                                                   |
| 🧹 `scripts/3runAfterCompletedUploadAll.ps1`                    | Hapus log, rename/gabung `Convert` → `Heic to Jpg` (verifikasi + nama unik), balikin `Heic/` & folder besar/dimensi (verifikasi kosong + retry), hapus `(Large)`/`(Medium)`, `exit 1`                                                                                                                                                                                                                                    |
| ✂️ `scripts/4runLargeFileSplitter.ps1`                          | Filter hidden/system & sampah OS (`desktop.ini`, `thumbs.db`, `.ds_store`, `*.tmp`), pisah video (>= 48.5 MiB) & foto (>= 10 MiB) dengan retry + verifikasi ukuran, rekap jumlah & total MB/GB, `exit 1`                                                                                                                                                                                                                 |
| 🤖 `scripts/5runAutoAll.ps1`                                    | Orkestrator Tahap 0–5: cek `.env`, `Preflight.ps1` (`java`, `javac`, `ffmpeg`, disk ≥ 2 GB fail-fast), bersih state > 14 hari, atomic `.state`, durasi total, hapus state legacy, reset `MESSAGE_THREAD_ID` (UTF-8 tanpa BOM)                                                                                                                                                                                            |
| 🧩 `TelegramSequentialUploader.java` & `TelegramApiClient.java` | Skip metadata file `Berhasil` & non-EXIF, `parallelStream` sorting, skip file 0 B, `DEVICE_FOLDERS` dinamis, kunci log relative-path Mode 2, potong caption 1024 char, jeda adaptif 350 ms, shutdown hook `Ctrl+C`, log ukuran/durasi/total GB/MB, streaming multipart, timeout dinamis, `connectTimeout` 15 dtk, probe `getMe` + backoff, mask `BOT_TOKEN`, auto-resize multi-pass (`MediaResizeService.java` ≤ 10 MiB) |

## 🔀 Alur Kerja (`.\run.ps1 5`)

1. 🔐 **Guard** — Validasi `.env`, dependensi, disk ≥ 2 GB, bersih state > 14 hari, hitung `progress_<hash>.state`.
2. 🎬 **Tahap 0** — `4runLargeFileSplitter.ps1 -OnlyVideo -SkipSound` (gagal → break & tahan state).
3. ☕ **Tahap 1** — Compile `src/` → `build/` (skip bila tidak berubah).
4. 📤 **Tahap 2** — Upload Mode 1 per HP (`HP Ervin`, lalu `HP Novivi`).
5. 🖼️ **Tahap 3** — `2runConvertHeicToJpg.ps1 -SkipSound`.
6. 📲 **Tahap 4** — Upload Mode 2 berurutan + auto-resize multi-pass.
7. 🧹 **Tahap 5** — `3runAfterCompletedUploadAll.ps1 -SkipSound` → hapus state, reset thread, ringkasan durasi, suara selesai (`-WaitBeforeExit`).

## 🛡️ Error & Resume

- 🔁 **Retry vs Permanen** — Jaringan: probe `getMe` + backoff (maks 30 dtk). Permanen Telegram (`PHOTO_INVALID_DIMENSIONS`, `is too big`, HTTP 400/401/403/404/413) masuk ke auto-resize; file PS pakai `Test-IsPermanentFileError`.
- 🔒 **Path & State** — `Resolve-ValidFolderInput` blokir root drive/folder sistem; `.state` pakai `.tmp.$PID` + `Move-Item -Force` + retry.
- ♻️ **Reset** — Hapus `progress_<hash>.state` di `.state/` (dan `.upload_progress.state` lama) untuk ulang dari Tahap 0.