import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Deque;
import java.util.HashSet;
import java.util.List;
import java.util.Scanner;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Stream;

public class TelegramSequentialUploader {

    private static final String UPLOAD_LOG_MODE_1 = "upload_log.md";
    private static final String UPLOAD_LOG_MODE_2 = "upload_log_2.md";
    private static final String MESSAGE_LOG_FILE = "message_file.md";
    private static final String MESSAGE_MEDIA_LOG_FILE = "message_media.md";
    private static final String MEDIA_HEADER_LABEL = "Foto Video YouTube";

    private static final long RETRY_DELAY_MS = 3000;
    private static final long INTER_FILE_PACE_MS = 350;

    private static final ZoneId LOCAL_ZONE = ZoneId.systemDefault();
    private static final DateTimeFormatter LOG_TIME_FORMAT =
            DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss");

    private record MediaItem(Path path, Instant captureTime) {}
    private record HpTarget(String label, Path dir) {}

    public static void main(String[] args) throws Exception {
        UploadConfig config = UploadConfig.load();
        TelegramApiClient apiClient = new TelegramApiClient(config);
        Scanner scanner = new Scanner(System.in);

        String folderInput;
        if (args.length >= 1 && args[0] != null && !args[0].isBlank()) {
            folderInput = args[0].trim();
            System.out.println("Input nama path folder (dari argumen): " + folderInput);
        } else {
            System.out.println("Input nama path folder: ");
            System.out.flush();
            folderInput = scanner.nextLine().trim();
        }

        String mode;
        if (args.length >= 2 && args[1] != null && !args[1].isBlank()) {
            mode = args[1].trim();
            System.out.println("Pilih mode kirim (dari argumen): " + mode);
        } else {
            System.out.println("Pilih mode kirim:");
            System.out.println("1 = Kirim by File");
            System.out.println("2 = Kirim by Foto/Video");
            System.out.println("Masukkan pilihan (1/2): ");
            System.out.flush();
            mode = scanner.nextLine().trim();
        }

        if (!mode.equals("1") && !mode.equals("2")) {
            System.out.println("Pilihan salah. Harus 1 atau 2.");
            return;
        }

        Path folderPath = Path.of(folderInput);
        if (!Files.isDirectory(folderPath)) {
            System.out.println("Path bukan folder yang valid: " + folderInput);
            return;
        }

        if (mode.equals("1")) {
            List<HpTarget> targets = resolveHpTargets(folderPath);
            if (targets.isEmpty()) {
                System.out.println("Tidak ditemukan folder 'HP Ervin' maupun 'HP Novivi' di: " + folderPath);
                return;
            }

            for (HpTarget target : targets) {
                System.out.println("=== Memulai Mode 1 untuk: " + target.label() + " (" + target.dir() + ") ===");
                runMode1ForFolder(apiClient, target.dir(), target.label());
                System.out.println("=== Selesai untuk: " + target.label() + " ===");
            }
            System.out.println("Semua folder target Mode 1 selesai diupload berurutan.");
            return;
        }

        Path uploadLogPath = folderPath.resolve(UPLOAD_LOG_MODE_2);
        Path messageMediaLogPath = folderPath.resolve(MESSAGE_MEDIA_LOG_FILE);

        initUploadLogIfNeeded(uploadLogPath);
        Set<String> alreadySuccessFiles = loadSuccessFiles(uploadLogPath);
        ensureHeaderMessagesSent(apiClient, messageMediaLogPath, MEDIA_HEADER_LABEL, MESSAGE_MEDIA_LOG_FILE);

        List<Path> candidateFiles;
        try (Stream<Path> stream = Files.walk(folderPath)) {
            candidateFiles = stream
                    .filter(Files::isRegularFile)
                    .filter(p -> !MediaMetadataHelper.isInsideIgnoredFolder(p, folderPath))
                    .filter(p -> !isLogFile(p))
                    .filter(p -> !isInternalStateOrDotFile(p))
                    .toList();
        }

        if (candidateFiles.isEmpty()) {
            System.out.println("Tidak ada file untuk dikirim.");
            return;
        }

        int skippedAlready = 0;
        List<Path> pendingFiles = new ArrayList<>();
        for (Path p : candidateFiles) {
            String logKey = buildLogKey(folderPath, p, "2");
            String fileName = p.getFileName().toString();
            if (alreadySuccessFiles.contains(logKey) || alreadySuccessFiles.contains(fileName)) {
                skippedAlready++;
            } else {
                pendingFiles.add(p);
            }
        }
        if (skippedAlready > 0) {
            System.out.println("Skip " + skippedAlready + " file (sudah Berhasil di " + UPLOAD_LOG_MODE_2 + ").");
        }

        List<MediaItem> sortedFiles = pendingFiles.parallelStream()
                .map(p -> new MediaItem(p, MediaMetadataHelper.extractCaptureInstant(p)))
                .sorted(Comparator.comparing(MediaItem::captureTime))
                .toList();

        uploadSequential(apiClient, "2", folderPath, sortedFiles, uploadLogPath, UPLOAD_LOG_MODE_2, alreadySuccessFiles, true, skippedAlready);
        System.out.println("Semua file selesai diupload berurutan.");
    }

    private static List<HpTarget> resolveHpTargets(Path parentFolder) throws IOException {
        List<HpTarget> targets = new ArrayList<>();
        for (String devName : MediaMetadataHelper.getConfiguredDeviceFolders()) {
            Path devDir = findChildDirectoryCaseInsensitive(parentFolder, devName);
            if (devDir != null) {
                targets.add(new HpTarget(devName, devDir));
            } else {
                System.out.println("Folder '" + devName + "' tidak ditemukan, lanjut.");
            }
        }
        return targets;
    }

    private static Path findChildDirectoryCaseInsensitive(Path parent, String targetName) throws IOException {
        try (Stream<Path> stream = Files.list(parent)) {
            return stream
                    .filter(Files::isDirectory)
                    .filter(p -> p.getFileName().toString().equalsIgnoreCase(targetName))
                    .findFirst()
                    .orElse(null);
        }
    }

    private static void runMode1ForFolder(TelegramApiClient apiClient, Path targetFolder, String hpLabel) throws Exception {
        Path uploadLogPath = targetFolder.resolve(UPLOAD_LOG_MODE_1);
        Path messageLogPath = targetFolder.resolve(MESSAGE_LOG_FILE);

        initUploadLogIfNeeded(uploadLogPath);
        Set<String> alreadySuccessFiles = loadSuccessFiles(uploadLogPath);
        ensureHeaderMessagesSent(apiClient, messageLogPath, hpLabel, MESSAGE_LOG_FILE);

        List<Path> candidateFiles;
        try (Stream<Path> stream = Files.list(targetFolder)) {
            candidateFiles = stream
                    .filter(Files::isRegularFile)
                    .filter(p -> !isLogFile(p))
                    .filter(p -> !isInternalStateOrDotFile(p))
                    .filter(p -> !MediaMetadataHelper.isLargeOrMediumFile(p.getFileName().toString()))
                    .toList();
        }

        if (candidateFiles.isEmpty()) {
            System.out.println("Tidak ada file langsung di dalam " + hpLabel + ".");
            return;
        }

        int skippedAlready = 0;
        List<Path> pendingFiles = new ArrayList<>();
        for (Path p : candidateFiles) {
            String fileName = p.getFileName().toString();
            if (alreadySuccessFiles.contains(fileName)) {
                skippedAlready++;
            } else {
                pendingFiles.add(p);
            }
        }
        if (skippedAlready > 0) {
            System.out.println("Skip " + skippedAlready + " file di " + hpLabel + " (sudah Berhasil di " + UPLOAD_LOG_MODE_1 + ").");
        }

        List<MediaItem> sortedFiles = pendingFiles.parallelStream()
                .map(p -> new MediaItem(p, MediaMetadataHelper.extractCaptureInstant(p)))
                .sorted(Comparator.comparing(MediaItem::captureTime))
                .toList();

        uploadSequential(apiClient, "1", targetFolder, sortedFiles, uploadLogPath, UPLOAD_LOG_MODE_1, alreadySuccessFiles, false, skippedAlready);
    }

    private static void uploadSequential(
            TelegramApiClient apiClient,
            String mode,
            Path albumRootFolder,
            List<MediaItem> sortedFiles,
            Path uploadLogPath,
            String uploadLogFileName,
            Set<String> alreadySuccessFiles,
            boolean includeCaption,
            int preSkippedCount
    ) throws Exception {
        Deque<MediaItem> queue = new ArrayDeque<>(sortedFiles);
        int totalCount = queue.size();
        int currentIndex = 0;
        AtomicInteger uploadedNewCount = new AtomicInteger(0);
        AtomicInteger skippedCount = new AtomicInteger(preSkippedCount);
        AtomicInteger autoResizedCount = new AtomicInteger(0);
        AtomicInteger skippedEmptyCount = new AtomicInteger(0);
        AtomicLong uploadedBytes = new AtomicLong(0L);
        AtomicBoolean completed = new AtomicBoolean(false);

        Thread shutdownHook = new Thread(() -> {
            if (!completed.get()) {
                System.out.printf("%n[INTERUPSI] Ringkasan progres Mode %s sebelum berhenti: Baru Terkirim=%d (%s) | Skip Log=%d | Auto-Resize=%d | Skip Kosong=%d%n",
                        mode, uploadedNewCount.get(), formatBytes(uploadedBytes.get()),
                        skippedCount.get(), autoResizedCount.get(), skippedEmptyCount.get());
                System.out.flush();
            }
        });
        Runtime.getRuntime().addShutdownHook(shutdownHook);

        try {
            while (!queue.isEmpty()) {
                currentIndex++;
                MediaItem item = queue.pollFirst();
                String fileName = item.path().getFileName().toString();
                String logKey = buildLogKey(albumRootFolder, item.path(), mode);

                if (!Files.isRegularFile(item.path())) {
                    continue;
                }

                long fileSizeBytes = Files.size(item.path());
                if (fileSizeBytes == 0L) {
                    skippedEmptyCount.incrementAndGet();
                    System.out.printf("[%d/%d] WARNING: Skip (file kosong 0 byte): %s%n",
                            currentIndex, totalCount, logKey);
                    continue;
                }

                if (alreadySuccessFiles.contains(logKey) || alreadySuccessFiles.contains(fileName)) {
                    skippedCount.incrementAndGet();
                    System.out.printf("[%d/%d] Skip (sudah Berhasil di %s): %s%n",
                            currentIndex, totalCount, uploadLogFileName, logKey);
                    continue;
                }

                String method;
                String partName;
                String caption = null;

                if (mode.equals("1")) {
                    method = "sendDocument";
                    partName = "document";
                } else {
                    if (MediaMetadataHelper.isVideo(fileName)) {
                        method = "sendVideo";
                        partName = "video";
                    } else {
                        method = "sendPhoto";
                        partName = "photo";
                    }
                    if (includeCaption) {
                        caption = truncateCaption(fileName);
                    }
                }

                int attempt = 0;
                boolean handledByAutoResize = false;

                String sizeLabel = formatBytes(fileSizeBytes);
                while (true) {
                    attempt++;
                    String uploadTs = nowFormatted();
                    long startNs = System.nanoTime();
                    System.out.printf("[%d/%d] Upload percobaan #%d (%s, %s): %s%n",
                            currentIndex, totalCount, attempt, sizeLabel, item.captureTime(), fileName);

                    try {
                        apiClient.sendSingleFile(mode, method, partName, item.path(), caption);
                        double elapsedSec = (System.nanoTime() - startNs) / 1_000_000_000.0;
                        String responseTs = nowFormatted();
                        appendUploadLogRow(uploadLogPath, logKey, uploadTs, responseTs, "Berhasil");
                        alreadySuccessFiles.add(logKey);
                        uploadedNewCount.incrementAndGet();
                        uploadedBytes.addAndGet(fileSizeBytes);
                        System.out.printf("Berhasil terkirim: %s (%s dalam %.1f detik)%n",
                                fileName, sizeLabel, elapsedSec);
                        if (!queue.isEmpty()) {
                            Thread.sleep(INTER_FILE_PACE_MS);
                        }
                        break;
                    } catch (Exception ex) {
                        String responseTs = nowFormatted();
                        String errMsg = ex.getMessage() != null ? ex.getMessage() : "";
                        appendUploadLogRow(uploadLogPath, logKey, uploadTs, responseTs, "Gagal");
                        System.out.println("Gagal kirim " + fileName + " -> " + errMsg);

                        boolean isVideoFile = MediaMetadataHelper.isVideo(fileName);
                        boolean dimErr = mode.equals("2") && "sendPhoto".equals(method) && MediaResizeService.isDimensionError(errMsg);
                        boolean largeErr = mode.equals("2") && MediaResizeService.isFileTooLargeError(errMsg);

                        if (dimErr || largeErr) {
                            String folderPrefix = isVideoFile ? "Video Besar" : (dimErr ? "File Dimensi" : "Foto Besar");
                            String logStatus = dimErr ? "Dipindah (Dimensi)" : "Dipindah (Besar)";
                            try {
                                Path movedOriginal = MediaResizeService.moveFileToStagingFolder(item.path(), albumRootFolder, folderPrefix);
                                String moveTs = nowFormatted();
                                appendUploadLogRow(uploadLogPath, logKey, moveTs, moveTs, logStatus);
                                System.out.println(" [" + logStatus + "] Asli dipindah ke: " + movedOriginal);

                                if (!isVideoFile) {
                                    Path resizedFile = MediaResizeService.resizeImageWithFfmpeg(movedOriginal, albumRootFolder);
                                    System.out.println(" [RESIZE OK] Dibuat: " + resizedFile);
                                    queue.addFirst(new MediaItem(resizedFile, item.captureTime()));
                                    totalCount++;
                                    autoResizedCount.incrementAndGet();
                                }
                                handledByAutoResize = true;
                                break;
                            } catch (Exception autoEx) {
                                System.out.println(" [GAGAL AUTO-RESIZE] " + fileName + " -> " + autoEx.getMessage());
                                System.out.println("Melewati file yang gagal auto-resize agar proses tidak stuck.");
                                handledByAutoResize = true;
                                break;
                            }
                        }

                        System.out.println("Menunggu " + (RETRY_DELAY_MS / 1000) + " detik lalu ulangi...");
                        Thread.sleep(RETRY_DELAY_MS);
                    }
                }

                if (handledByAutoResize) {
                    continue;
                }
            }

            completed.set(true);
            System.out.printf("Ringkasan Mode %s: Baru Terkirim=%d (%s) | Skip Log=%d | Auto-Resize=%d | Skip Kosong=%d%n",
                    mode, uploadedNewCount.get(), formatBytes(uploadedBytes.get()),
                    skippedCount.get(), autoResizedCount.get(), skippedEmptyCount.get());
        } finally {
            try {
                Runtime.getRuntime().removeShutdownHook(shutdownHook);
            } catch (IllegalStateException ignored) {
            }
        }
    }

    private static String formatBytes(long bytes) {
        if (bytes < 1024L) {
            return bytes + " B";
        }
        double kb = bytes / 1024.0;
        if (kb < 1024.0) {
            return String.format("%.1f KB", kb);
        }
        double mb = kb / 1024.0;
        return String.format("%.2f MB", mb);
    }

    private static boolean isLogFile(Path file) {
        String name = file.getFileName().toString();
        return name.equalsIgnoreCase(UPLOAD_LOG_MODE_1)
                || name.equalsIgnoreCase(UPLOAD_LOG_MODE_2)
                || name.equalsIgnoreCase(MESSAGE_LOG_FILE)
                || name.equalsIgnoreCase(MESSAGE_MEDIA_LOG_FILE);
    }

    private static boolean isInternalStateOrDotFile(Path file) {
        String name = file.getFileName().toString();
        return name.startsWith(".")
                || name.equalsIgnoreCase("upload_log.md")
                || name.equalsIgnoreCase("upload_log_2.md");
    }

    private static void ensureHeaderMessagesSent(
            TelegramApiClient apiClient,
            Path logPath,
            String headerLabel,
            String logFileName
    ) throws Exception {
        Set<String> sentLabels = loadSentMessageLabels(logPath);
        if (sentLabels.contains(headerLabel)) {
            System.out.println("Pesan header untuk '" + headerLabel + "' sudah tercatat di "
                    + logFileName + ". Dilewati.");
            return;
        }

        System.out.println("Mengirim pesan pembuka untuk '" + headerLabel + "'...");
        for (int d = 1; d <= 5; d++) {
            String dotMarker = "dot:" + d;
            if (sentLabels.contains(dotMarker)) {
                System.out.println("Pesan titik ke-" + d + " sudah tercatat di " + logFileName + ". Dilewati.");
                continue;
            }
            apiClient.sendTextMessage(".");
            appendMessageLog(logPath, dotMarker);
            sentLabels.add(dotMarker);
            System.out.println("Terkirim pesan titik ke-" + d);
            Thread.sleep(1200);
        }

        apiClient.sendTextMessage(headerLabel);
        appendMessageLog(logPath, headerLabel);
        sentLabels.add(headerLabel);
        System.out.println("Terkirim pesan: " + headerLabel);
    }

    private static Set<String> loadSentMessageLabels(Path logPath) throws IOException {
        Set<String> labels = new HashSet<>();
        if (!Files.exists(logPath)) {
            return labels;
        }
        for (String line : Files.readAllLines(logPath, StandardCharsets.UTF_8)) {
            String trimmed = line.trim();
            if (!trimmed.isEmpty()) {
                labels.add(trimmed);
            }
        }
        return labels;
    }

    private static void appendMessageLog(Path logPath, String label) throws IOException {
        String entry = label + System.lineSeparator();
        Files.writeString(
                logPath,
                entry,
                StandardCharsets.UTF_8,
                StandardOpenOption.CREATE,
                StandardOpenOption.WRITE,
                StandardOpenOption.APPEND
        );
    }

    private static void initUploadLogIfNeeded(Path logPath) throws IOException {
        if (!Files.exists(logPath)) {
            String header = "|Nama File|Timestamp Upload|Timestamp Response|Status|\n"
                    + "|---|---|---|---|\n";
            Files.writeString(logPath, header, StandardCharsets.UTF_8, StandardOpenOption.CREATE_NEW);
        }
    }

    private static Set<String> loadSuccessFiles(Path logPath) throws IOException {
        Set<String> success = new HashSet<>();
        if (!Files.exists(logPath)) {
            return success;
        }

        List<String> lines = Files.readAllLines(logPath, StandardCharsets.UTF_8);
        for (String line : lines) {
            String trimmed = line.trim();
            if (!trimmed.startsWith("|") || !trimmed.endsWith("|")
                    || trimmed.startsWith("|Nama File|") || trimmed.startsWith("|---")) {
                continue;
            }
            String[] cols = trimmed.split("\\|", -1);
            if (cols.length >= 6) {
                String fileName = cols[1].trim();
                String status = cols[4].trim();
                if (status.equalsIgnoreCase("Berhasil") && !fileName.isEmpty()) {
                    success.add(fileName);
                }
            }
        }
        return success;
    }

    private static void appendUploadLogRow(
            Path logPath,
            String fileName,
            String uploadTs,
            String responseTs,
            String status
    ) throws IOException {
        String safeName = fileName.replace("|", "\\|");
        String row = String.format("|%s|%s|%s|%s|%n", safeName, uploadTs, responseTs, status);
        Files.writeString(
                logPath,
                row,
                StandardCharsets.UTF_8,
                StandardOpenOption.CREATE,
                StandardOpenOption.WRITE,
                StandardOpenOption.APPEND
        );
    }

    private static String truncateCaption(String text) {
        if (text == null) {
            return null;
        }
        int maxLen = 1024;
        return text.length() <= maxLen ? text : text.substring(0, maxLen);
    }

    private static String buildLogKey(Path albumRootFolder, Path filePath, String mode) {
        if ("1".equals(mode)) {
            return filePath.getFileName().toString();
        }
        try {
            return albumRootFolder.relativize(filePath).toString();
        } catch (IllegalArgumentException e) {
            return filePath.getFileName().toString();
        }
    }

    private static String nowFormatted() {
        return LocalDateTime.now(LOCAL_ZONE).format(LOG_TIME_FORMAT);
    }
}