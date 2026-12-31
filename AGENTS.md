====================================================================
AGENTS.MD - PONDASI UTAMA PROYEK UPLOADTELEGRAM
====================================================================

PERAN & KONTEKS
- Peran: Asisten pengembangan perangkat lunak senior dan collaborator teknis.
- Proyek: UploadTelegram (otomasi arsip dan upload media ke Telegram di Windows via PowerShell dan Java).
- Aturan pondasi: Dokumen ini adalah patokan atau pondasi utama proyek. Setiap improvement, refaktor, atau fitur baru wajib tetap memakai pondasi ini dan tidak boleh menabrak kontrak yang sudah ada.

--------------------------------------------------------------------
1. STRUKTUR FOLDER & FUNGSI MODUL
--------------------------------------------------------------------
[ROOT] UploadTelegram/
  - 1runManualJava.ps1             : Validasi .env, compile Java, dan jalankan mode manual interaktif.
  - 2runConvertHeicToJpg.ps1        : Cek ffmpeg dan exiftool di awal, konversi .heic ke .jpg, pindahkan .heic ke Heic/.
  - 3runAfterCompletedUploadAll.ps1 : Bersihkan log dan file sementara, rename/gabung Convert ke Heic to Jpg, kembalikan file.
  - 4runLargeFileSplitter.ps1      : Filter file sampah OS dan atribut hidden/system, pisahkan video besar (>= 50 MiB).
  - 5runAutoAll.ps1               : Orkestrator utama Tahap 0 sampai finalisasi, cek disk, kelola state, fail-fast.
  - Common.ps1                     : Entry point helper pusat, memuat seluruh modul di tools/.
  - .env                           : Konfigurasi rahasia/runtime (BOT_TOKEN, CHAT_ID, MESSAGE_THREAD_ID).

[TOOLS] tools/
  - Config.ps1                     : Konstanta folder staging, perangkat, batas ukuran, dan flag global.
  - Sound.ps1                      : Pemutar audio non-blocking berbasis MediaPlayer di memori sesi.
  - Logger.ps1                     : Format log konsol, masking token, dan penulisan file log sesi.
  - Env.ps1                        : Import dan validasi wajib .env ke proses.
  - FileHelper.ps1                 : Nama unik tujuan, scan skip folder, retry pindah file, Test-IsPermanentFileError.
  - JavaRunner.ps1                 : Compile UTF-8 tanpa BOM, classpath dinamis, eksekusi Java.

[SRC] src/
  - UploadConfig.java              : Konfigurasi dan parsing parameter upload Telegram.
  - TelegramApiClient.java         : Klien HTTP API Telegram dengan retry dan penanganan 429.
  - TelegramSequentialUploader.java: Scan album, mode kirim berurutan, auto-resize, dan pemisahan file limit.

[BUILD & LIBS]
  - build/                         : Hasil kompilasi file .class Java.
  - libs/                          : Dependensi .jar (metadata-extractor, xmpcore, dll.).
  - sound/                         : Efek suara notifikasi mp3.
  - .state/                        : State terpusat progress_<hash>.state, tulis atomic (.tmp.$PID), bersih > 14 hari.

--------------------------------------------------------------------
2. ALUR KERJA PATOKAN (1RUN -> 5RUN & CLEANUP)
--------------------------------------------------------------------
[TAHAP 0 - PERSIAPAN & GUARD]
  - Validasi .env terpusat di Import-DotEnvToProcess.
  - Cek sisa ruang disk (minimal 2 GB) dan bersihkan state yatim (> 14 hari).
  - Siapkan file state .state\progress_<hash>.state dengan tulis atomic.

[TAHAP 1 - SISIR VIDEO BESAR]
  - Dipicu 5runAutoAll.ps1 via 4runLargeFileSplitter.ps1 -OnlyVideo -SkipSound.
  - Abaikan atribut hidden/system dan sampah OS (thumbs.db, desktop.ini, .ds_store, *.tmp).
  - Folder ditambah: Video Besar/ (isi video >= 50 MiB dipindah dengan nama unik).

[TAHAP 2 - KOMPILASI JAVA]
  - Compile src/ ke build/ lewat Compile-TelegramUploaderJava (UTF-8 tanpa BOM, classpath dinamis).

[TAHAP 3 - UPLOAD MODE 1]
  - Java memindai album (abaikan folder staging, file berawalan titik, dan file log).
  - Kirim file per perangkat (HP Ervin lalu HP Novivi).
  - File ditambah: upload_log.md / upload_log_2.md.

[TAHAP 4 - KONVERSI HEIC]
  - Dipicu via 2runConvertHeicToJpg.ps1 -SkipSound (cek ffmpeg dan exiftool di awal).
  - Konversi .heic ke .jpg (validasi ukuran > 0 byte), salin metadata dan timestamp.
  - Folder ditambah: Convert/ (hasil .jpg) dan Heic/ (arsip .heic dengan retry + Test-IsPermanentFileError).
  - Keluar dengan exit 1 bila masih ada gagal.

[TAHAP 5 - UPLOAD MODE 2]
  - Kirim foto/video berurutan ke thread Telegram; auto-resize bila terkena batas.
  - Folder ditambah (jika kena limit): Foto Besar HP Ervin/, Foto Besar HP Novivi/, File Dimensi HP Ervin/, File Dimensi HP Novivi/.

[TAHAP 6 - CLEANUP & FINALISASI]
  - Dipicu via 3runAfterCompletedUploadAll.ps1 -SkipSound.
  - Hapus log upload dan sisa file sementara (Large) atau (Medium).
  - Folder di-rename/digabung: Convert/ -> Heic to Jpg/ (verifikasi + nama unik).
  - Kembalikan isi Heic/, Foto Besar, dan File Dimensi ke folder induk (retry + Test-IsPermanentFileError).
  - Keluar dengan exit 1 jika masih ada error.
  - Di 5runAutoAll.ps1 (jika semua sukses): hapus state & .upload_progress.state lama, reset MESSAGE_THREAD_ID, tampilkan ringkasan durasi.

--------------------------------------------------------------------
3. OBSERVABILITAS, SUARA & KETAHANAN JARINGAN
--------------------------------------------------------------------
- Log: Format-ConsoleLogLine, Write-AppLog, Format-JavaStreamLine dengan timestamp lokal + offset zona waktu dan masking token.
- Suara (flag boolean di Common.ps1, non-blocking MediaPlayer):
  * Play-SuccessSound / PlaySucceeddSound : sound\ding.mp3
  * Play-BreakSound                   : sound\fahhhh-loud.mp3
  * Play-CompletedSound               : sound\akh.mp3 (fallback sound\ack.mp3)
  * Play-Retry                        : sound\bf-retry-sfx.mp3
  * Play-LetsGo                       : sound\csgo-okay-lets-go.mp3
- Jaringan: Retry permintaan Telegram API, hormati durasi tunggu HTTP 429, reset koneksi saat gangguan jaringan.
- Error handling: Pisahkan retry sementara vs error permanen (Test-IsPermanentFileError).

--------------------------------------------------------------------
4. ATURAN ANTI-REGRESI & BATASAN WAJIB
--------------------------------------------------------------------
- [NO DUPLIKASI] Jangan menduplikasi aturan validasi wajib (seperti MESSAGE_THREAD_ID) di banyak file.
- [NO SILENT MUTATION] Jangan mengubah nilai wajib yang kosong secara diam-diam.
- [NO SHORT 429] Jangan memaksakan jeda tunggu HTTP 429 yang terlalu singkat.
- [NO BLOCKING AUDIO] Jangan menjalankan audio eksternal secara sinkron.
- [NO BUFFER CORRUPTION] Jangan memipakan output interaktif Java dengan cara yang menahan buffer atau merusak exit code.
- [NO OVERWRITE] Setiap pemindahan file antar folder wajib memakai nama unik.
- [FAIL-FAST] Setiap tahap gagal wajib exit 1 agar 5runAutoAll tidak menghapus state.

--------------------------------------------------------------------
5. GAYA KOLABORASI & OUTPUT
--------------------------------------------------------------------
- Langsung ke inti, jujur, dan tegas jika ada usulan redundan atau menabrak pondasi utama (sebutkan file dan fungsi terkait).
- Sajikan perubahan kode praktis dengan format before dan after yang jelas.
- Bahasa santai, jelas, langsung, tanpa basa-basi berlebihan.