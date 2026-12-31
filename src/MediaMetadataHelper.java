import com.drew.imaging.ImageMetadataReader;
import com.drew.metadata.Metadata;
import com.drew.metadata.exif.ExifSubIFDDirectory;
import com.drew.metadata.mov.QuickTimeDirectory;
import com.drew.metadata.mp4.Mp4Directory;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.Set;

public final class MediaMetadataHelper {

    private static final Set<String> METADATA_CAPABLE_EXTENSIONS = Set.of(
            ".jpg", ".jpeg", ".heic", ".heif", ".webp", ".tif", ".tiff",
            ".mp4", ".mov", ".m4v", ".3gp", ".avi", ".mkv", ".webm"
    );

    private static final Set<String> IGNORED_FOLDER_NAMES = Set.of(
            "foto besar hp ervin",
            "foto besar hp novivi",
            "file dimensi hp ervin",
            "file dimensi hp novivi",
            "file dimensi",
            "video besar",
            "heic"
    );

    private MediaMetadataHelper() {
    }

    public static Instant extractCaptureInstant(Path file) {
        String nameLower = file.getFileName().toString().toLowerCase(Locale.ROOT);
        int dotIdx = nameLower.lastIndexOf('.');
        String ext = (dotIdx > 0) ? nameLower.substring(dotIdx) : "";

        if (METADATA_CAPABLE_EXTENSIONS.contains(ext)) {
            try {
                Metadata metadata = ImageMetadataReader.readMetadata(file.toFile());

            ExifSubIFDDirectory exif = metadata.getFirstDirectoryOfType(ExifSubIFDDirectory.class);
            if (exif != null && exif.getDateOriginal() != null) {
                return exif.getDateOriginal().toInstant();
            }

            Mp4Directory mp4 = metadata.getFirstDirectoryOfType(Mp4Directory.class);
            if (mp4 != null && mp4.getDate(Mp4Directory.TAG_CREATION_TIME) != null) {
                return mp4.getDate(Mp4Directory.TAG_CREATION_TIME).toInstant();
            }

            QuickTimeDirectory qt = metadata.getFirstDirectoryOfType(QuickTimeDirectory.class);
            if (qt != null && qt.getDate(QuickTimeDirectory.TAG_CREATION_TIME) != null) {
                return qt.getDate(QuickTimeDirectory.TAG_CREATION_TIME).toInstant();
            }

            for (var dir : metadata.getDirectories()) {
                for (var tag : dir.getTags()) {
                    String name = tag.getTagName().toLowerCase(Locale.ROOT);
                    if (name.contains("date") || name.contains("time") || name.contains("created")) {
                        Object obj = dir.getObject(tag.getTagType());
                        if (obj instanceof Date d) {
                            return d.toInstant();
                        }
                    }
                }
                }
            } catch (Exception ignored) {
            }
        }

        try {
            return Files.getLastModifiedTime(file).toInstant();
        } catch (IOException e) {
            return Instant.EPOCH;
        }
    }

    public static boolean isVideo(String fileName) {
        String lower = fileName.toLowerCase(Locale.ROOT);
        return lower.endsWith(".mp4") || lower.endsWith(".mov")
                || lower.endsWith(".mkv") || lower.endsWith(".avi") || lower.endsWith(".webm");
    }

    public static boolean isLargeOrMediumFile(String fileName) {
        int dotIdx = fileName.lastIndexOf('.');
        String baseName = (dotIdx > 0) ? fileName.substring(0, dotIdx) : fileName;
        return baseName.toLowerCase(Locale.ROOT).matches(".*\\s*\\((large|medium)\\)\\s*$");
    }

    public static boolean isInsideIgnoredFolder(Path file, Path rootFolder) {
        Path relative = rootFolder.relativize(file);
        Path parent = relative.getParent();
        if (parent == null) {
            return false;
        }
        for (Path part : parent) {
            String folderName = part.toString().toLowerCase(Locale.ROOT).trim();
            if (IGNORED_FOLDER_NAMES.contains(folderName)) {
                return true;
            }
        }
        return false;
    }

    public static List<String> getConfiguredDeviceFolders() {
        String raw = System.getenv("DEVICE_FOLDERS");
        if (raw == null || raw.isBlank()) {
            return List.of("HP Ervin", "HP Novivi");
        }
        List<String> list = new ArrayList<>();
        for (String part : raw.split(";")) {
            String trimmed = part.trim();
            if (!trimmed.isEmpty()) {
                list.add(trimmed);
            }
        }
        return list.isEmpty() ? List.of("HP Ervin", "HP Novivi") : list;
    }

    public static String resolveHpFolderName(Path sourceFile, Path albumRootFolder) {
        List<String> devices = getConfiguredDeviceFolders();
        try {
            Path relative = albumRootFolder.relativize(sourceFile);
            for (Path part : relative) {
                String lower = part.toString().trim().toLowerCase(Locale.ROOT);
                for (String dev : devices) {
                    String devLower = dev.toLowerCase(Locale.ROOT);
                    if (lower.equals(devLower) || lower.endsWith(devLower)) {
                        return dev;
                    }
                }
            }
        } catch (IllegalArgumentException ignored) {
        }
        return null;
    }

    public static Path resolveUniquePath(Path targetDir, String fileName) {
        Path candidate = targetDir.resolve(fileName);
        if (!Files.exists(candidate)) {
            return candidate;
        }

        int dotIdx = fileName.lastIndexOf('.');
        String baseName = (dotIdx > 0) ? fileName.substring(0, dotIdx) : fileName;
        String ext = (dotIdx > 0) ? fileName.substring(dotIdx) : "";

        int counter = 1;
        while (true) {
            Path next = targetDir.resolve(baseName + " (" + counter + ")" + ext);
            if (!Files.exists(next)) {
                return next;
            }
            counter++;
        }
    }
}