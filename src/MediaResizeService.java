import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

public final class MediaResizeService {

    private static final long MAX_TELEGRAM_PHOTO_BYTES = 10L * 1024L * 1024L;

    private static final String[] SCALE_FILTERS = new String[] {
            "scale='if(gt(iw,1920),1920,-1)':'if(gt(ih,1080),1080,-1)':force_original_aspect_ratio=decrease",
            "scale='if(gt(iw,1600),1600,-1)':'if(gt(ih,900),900,-1)':force_original_aspect_ratio=decrease",
            "scale='if(gt(iw,1280),1280,-1)':'if(gt(ih,720),720,-1)':force_original_aspect_ratio=decrease"
    };

    private MediaResizeService() {
    }

    public static boolean isDimensionError(String errMsg) {
        return errMsg != null && errMsg.contains("PHOTO_INVALID_DIMENSIONS");
    }

    public static boolean isFileTooLargeError(String errMsg) {
        if (errMsg == null) {
            return false;
        }
        String lower = errMsg.toLowerCase(Locale.ROOT);
        return lower.contains("file is too big")
                || lower.contains("is too big")
                || lower.contains("maximum size is")
                || lower.contains("too large")
                || lower.contains("request entity too large")
                || lower.contains("http 413");
    }

    public static Path moveFileToStagingFolder(
            Path sourceFile,
            Path albumRootFolder,
            String baseFolderPrefix
    ) throws IOException {
        String hpFolder = MediaMetadataHelper.resolveHpFolderName(sourceFile, albumRootFolder);
        String targetFolderName = (hpFolder != null)
                ? baseFolderPrefix + " " + hpFolder
                : baseFolderPrefix;

        Path targetDir = albumRootFolder.resolve(targetFolderName);
        Files.createDirectories(targetDir);

        String originalName = sourceFile.getFileName().toString();
        Path destPath = MediaMetadataHelper.resolveUniquePath(targetDir, originalName);
        return Files.move(sourceFile, destPath, StandardCopyOption.REPLACE_EXISTING);
    }

    public static Path resizeImageWithFfmpeg(
            Path movedOriginalFile,
            Path albumRootFolder
    ) throws IOException, InterruptedException {
        String hpFolder = MediaMetadataHelper.resolveHpFolderName(movedOriginalFile, albumRootFolder);
        Path targetHpDir = (hpFolder != null)
                ? albumRootFolder.resolve(hpFolder)
                : movedOriginalFile.getParent();
        Files.createDirectories(targetHpDir);

        String fullName = movedOriginalFile.getFileName().toString();
        int dotIdx = fullName.lastIndexOf('.');
        String baseName = (dotIdx > 0) ? fullName.substring(0, dotIdx) : fullName;
        String extLower = (dotIdx > 0) ? fullName.substring(dotIdx).toLowerCase(Locale.ROOT) : "";

        boolean tryPngFirst = extLower.equals(".png");
        int[] jpgQualities = new int[] { 2, 4, 6 };
        Path finalOutFile = null;

        for (int pass = 0; pass < SCALE_FILTERS.length; pass++) {
            boolean usePng = (pass == 0) && tryPngFirst;
            String outExt = usePng ? ".png" : ".jpg";
            Path candidateOut = MediaMetadataHelper.resolveUniquePath(
                    targetHpDir, baseName + " (Large)" + outExt);

            List<String> cmd = new ArrayList<>();
            cmd.add("ffmpeg");
            cmd.add("-hide_banner");
            cmd.add("-loglevel");
            cmd.add("error");
            cmd.add("-y");
            cmd.add("-i");
            cmd.add(movedOriginalFile.toAbsolutePath().toString());
            cmd.add("-vf");
            cmd.add(SCALE_FILTERS[pass]);
            cmd.add("-map_metadata");
            cmd.add("0");
            if (usePng) {
                cmd.add("-f");
                cmd.add("image2");
            } else {
                cmd.add("-q:v");
                cmd.add(String.valueOf(jpgQualities[pass]));
            }
            cmd.add(candidateOut.toAbsolutePath().toString());

            ProcessBuilder pb = new ProcessBuilder(cmd);
            pb.redirectErrorStream(true);
            Process process = pb.start();
            String ffmpegOutput = new String(process.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
            int exitCode = process.waitFor();

            if (exitCode != 0 || !Files.isRegularFile(candidateOut)) {
                throw new IOException("ffmpeg resize gagal (exit=" + exitCode + "): " + ffmpegOutput);
            }

            if (Files.size(candidateOut) <= MAX_TELEGRAM_PHOTO_BYTES || pass == SCALE_FILTERS.length - 1) {
                finalOutFile = candidateOut;
                break;
            }
            Files.deleteIfExists(candidateOut);
        }

        tryCopyExiftoolIfAvailable(movedOriginalFile, finalOutFile);
        Files.setLastModifiedTime(finalOutFile, Files.getLastModifiedTime(movedOriginalFile));

        return finalOutFile;
    }

    private static void tryCopyExiftoolIfAvailable(Path source, Path target) {
        try {
            ProcessBuilder pb = new ProcessBuilder(
                    "exiftool",
                    "-overwrite_original",
                    "-TagsFromFile",
                    source.toAbsolutePath().toString(),
                    "-All:All",
                    target.toAbsolutePath().toString()
            );
            pb.redirectErrorStream(true);
            Process p = pb.start();
            p.waitFor();
        } catch (Exception ignored) {
        }
    }
}