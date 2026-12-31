import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.SequenceInputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class TelegramApiClient {

    @FunctionalInterface
    private interface RequestFactory {
        HttpRequest create(String boundary) throws IOException;
    }

    private static final long INITIAL_RETRY_DELAY_MS = 3000L;
    private static final long MAX_RETRY_DELAY_MS = 30000L;
    private static final long MIN_UPLOAD_TIMEOUT_SECONDS = 180L;
    private static final long MAX_UPLOAD_TIMEOUT_SECONDS = 1800L;

    private final UploadConfig config;
    private volatile HttpClient httpClient;

    public TelegramApiClient(UploadConfig config) {
        this.config = config;
        this.httpClient = createHttpClient();
    }

    private static HttpClient createHttpClient() {
        return HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(30))
                .build();
    }

    private void resetHttpClient() {
        this.httpClient = createHttpClient();
    }

    public void sendTextMessage(String text) throws IOException, InterruptedException {
        String url = "https://api.telegram.org/bot" + config.botToken() + "/sendMessage";
        sendWithInfiniteRetry("pesan '" + text + "'", url, boundary -> {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            String crlf = "\r\n";
            writeTextField(out, boundary, "chat_id", config.chatId(), crlf);
            if (config.hasMessageThreadId()) {
                writeTextField(out, boundary, "message_thread_id", config.messageThreadId(), crlf);
            }
            writeTextField(out, boundary, "text", text, crlf);
            out.write(("--" + boundary + "--" + crlf).getBytes(StandardCharsets.UTF_8));

            return HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(Duration.ofSeconds(60))
                    .header("Content-Type", "multipart/form-data; boundary=" + boundary)
                    .POST(HttpRequest.BodyPublishers.ofByteArray(out.toByteArray()))
                    .build();
        });
    }

    public void sendSingleFile(
            String mode,
            String method,
            String partName,
            Path filePath,
            String caption
    ) throws IOException, InterruptedException {
        String url = "https://api.telegram.org/bot" + config.botToken() + "/" + method;
        String label = "file '" + filePath.getFileName() + "' (" + method + ")";
        boolean forceRawDocument = "1".equals(mode);
        long fileSize = Files.size(filePath);
        Duration uploadTimeout = computeUploadTimeout(fileSize);

        sendWithInfiniteRetry(label, url, boundary -> {
            byte[] headerBytes = buildMultipartHeader(boundary, partName, filePath, caption, forceRawDocument);
            byte[] footerBytes = ("\r\n--" + boundary + "--\r\n").getBytes(StandardCharsets.UTF_8);

            HttpRequest.BodyPublisher bodyPublisher = HttpRequest.BodyPublishers.ofInputStream(() -> {
                try {
                    InputStream fileStream = Files.newInputStream(filePath);
                    List<InputStream> parts = List.of(
                            new ByteArrayInputStream(headerBytes),
                            fileStream,
                            new ByteArrayInputStream(footerBytes)
                    );
                    return new SequenceInputStream(Collections.enumeration(parts));
                } catch (IOException e) {
                    throw new java.io.UncheckedIOException(e);
                }
            });

            return HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(uploadTimeout)
                    .header("Content-Type", "multipart/form-data; boundary=" + boundary)
                    .POST(bodyPublisher)
                    .build();
        });
    }

    private static Duration computeUploadTimeout(long fileSizeBytes) {
        long estimatedSeconds = 60L + (fileSizeBytes / (50L * 1024L));
        long clamped = Math.max(MIN_UPLOAD_TIMEOUT_SECONDS, Math.min(MAX_UPLOAD_TIMEOUT_SECONDS, estimatedSeconds));
        return Duration.ofSeconds(clamped);
    }

    private void sendWithInfiniteRetry(
            String actionLabel,
            String url,
            RequestFactory requestFactory
    ) throws IOException, InterruptedException {
        int attempt = 0;
        long backoffMs = INITIAL_RETRY_DELAY_MS;

        while (true) {
            attempt++;
            try {
                String boundary = "----JavaBoundary" + UUID.randomUUID();
                HttpRequest request = requestFactory.create(boundary);
                HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
                int status = response.statusCode();
                String body = response.body() != null ? response.body() : "";

                if (status == 200 && body.contains("\"ok\":true")) {
                    return;
                }

                if (status == 429 || body.contains("\"error_code\":429")) {
                    long waitSec = parseRetryAfterSeconds(body, 30);
                    System.out.println("GAGAL_RETRY_TELEGRAM: Kena rate limit Telegram (429) saat kirim "
                            + actionLabel + " (percobaan #" + attempt + "). Menunggu " + waitSec + " detik...");
                    System.out.flush();
                    Thread.sleep(waitSec * 1000L);
                    backoffMs = INITIAL_RETRY_DELAY_MS;
                    continue;
                }

                if (isPermanentTelegramError(status, body)) {
                    throw new IOException("HTTP " + status + " | " + sanitizeSecrets(body));
                }

                System.out.println("GAGAL_RETRY_TELEGRAM: Gagal kirim " + actionLabel
                        + " (percobaan #" + attempt + ") | HTTP " + status + " | " + sanitizeSecrets(body)
                        + ". Coba ulang dalam " + (backoffMs / 1000L) + " detik...");
                System.out.flush();
                Thread.sleep(backoffMs);
                backoffMs = nextBackoffMs(backoffMs);
            } catch (IOException e) {
                if (isPermanentTelegramErrorMessage(e.getMessage())) {
                    throw e;
                }
                String rawErr = e.getMessage() != null && !e.getMessage().isBlank()
                        ? e.getMessage()
                        : e.getClass().getSimpleName();
                String errMsg = sanitizeSecrets(rawErr);
                System.out.println("GAGAL_RETRY_TELEGRAM: Error jaringan (" + errMsg + ") saat kirim "
                        + actionLabel + " (percobaan #" + attempt + "). Menunggu sinyal kembali pulih...");
                System.out.flush();
                resetHttpClient();
                waitForTelegramConnectivity();
                backoffMs = INITIAL_RETRY_DELAY_MS;
            }
        }
    }

    private void waitForTelegramConnectivity() throws InterruptedException {
        String probeUrl = "https://api.telegram.org/bot" + config.botToken() + "/getMe";
        long delayMs = INITIAL_RETRY_DELAY_MS;
        int probeAttempt = 0;
        long downSinceMs = System.currentTimeMillis();

        while (true) {
            probeAttempt++;
            Thread.sleep(delayMs);
            try {
                HttpRequest probe = HttpRequest.newBuilder()
                        .uri(URI.create(probeUrl))
                        .timeout(Duration.ofSeconds(8))
                        .GET()
                        .build();
                HttpResponse<Void> resp = httpClient.send(probe, HttpResponse.BodyHandlers.discarding());
                if (resp.statusCode() > 0) {
                    long downSec = Math.max(1L, (System.currentTimeMillis() - downSinceMs) / 1000L);
                    System.out.println("Sinyal kembali terhubung setelah " + probeAttempt
                            + " cek koneksi (" + downSec + " detik). Melanjutkan upload...");
                    System.out.flush();
                    return;
                }
            } catch (IOException e) {
                resetHttpClient();
                if (probeAttempt <= 3 || probeAttempt % 5 == 0) {
                    long downSec = Math.max(1L, (System.currentTimeMillis() - downSinceMs) / 1000L);
                    System.out.println("Sinyal masih belum stabil (cek #" + probeAttempt
                            + ", terputus " + downSec + " detik). Cek ulang dalam "
                            + (delayMs / 1000L) + " detik...");
                    System.out.flush();
                }
                delayMs = nextBackoffMs(delayMs);
            }
        }
    }

    private static long nextBackoffMs(long currentMs) {
        long next = (long) (currentMs * 1.5);
        return Math.min(MAX_RETRY_DELAY_MS, Math.max(INITIAL_RETRY_DELAY_MS, next));
    }

    private static boolean isPermanentTelegramError(int status, String body) {
        if (status == 400 || status == 401 || status == 403 || status == 404 || status == 413) {
            return true;
        }
        return isPermanentTelegramErrorMessage(body);
    }

    private static boolean isPermanentTelegramErrorMessage(String msg) {
        if (msg == null) {
            return false;
        }
        if (MediaResizeService.isDimensionError(msg) || MediaResizeService.isFileTooLargeError(msg)) {
            return true;
        }
        String lower = msg.toLowerCase(Locale.ROOT);
        return lower.contains("http 400")
                || lower.contains("http 401")
                || lower.contains("http 403")
                || lower.contains("http 404");
    }

    private byte[] buildMultipartHeader(
            String boundary,
            String partName,
            Path filePath,
            String caption,
            boolean forceRawDocument
    ) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        String crlf = "\r\n";
        String fileName = filePath.getFileName().toString();
        String mimeType = forceRawDocument
                ? "application/octet-stream"
                : Files.probeContentType(filePath);
        if (mimeType == null) {
            mimeType = "application/octet-stream";
        }

        writeTextField(out, boundary, "chat_id", config.chatId(), crlf);
        if (config.hasMessageThreadId()) {
            writeTextField(out, boundary, "message_thread_id", config.messageThreadId(), crlf);
        }
        if (forceRawDocument) {
            writeTextField(out, boundary, "disable_content_type_detection", "true", crlf);
        }
        if (caption != null) {
            writeTextField(out, boundary, "caption", caption, crlf);
        }

        out.write(("--" + boundary + crlf).getBytes(StandardCharsets.UTF_8));
        out.write(("Content-Disposition: form-data; name=\"" + partName + "\"; filename=\""
                + escapeQuotes(fileName) + "\"" + crlf).getBytes(StandardCharsets.UTF_8));
        out.write(("Content-Type: " + mimeType + crlf + crlf).getBytes(StandardCharsets.UTF_8));
        return out.toByteArray();
    }

    private static void writeTextField(
            ByteArrayOutputStream out,
            String boundary,
            String fieldName,
            String value,
            String crlf
    ) throws IOException {
        out.write(("--" + boundary + crlf).getBytes(StandardCharsets.UTF_8));
        out.write(("Content-Disposition: form-data; name=\"" + fieldName + "\"" + crlf + crlf)
                .getBytes(StandardCharsets.UTF_8));
        out.write((value + crlf).getBytes(StandardCharsets.UTF_8));
    }

    private static long parseRetryAfterSeconds(String body, long fallbackSeconds) {
        Matcher m = Pattern.compile("\"retry_after\"\\s*:\\s*(\\d+)").matcher(body);
        if (m.find()) {
            try {
                return Long.parseLong(m.group(1)) + 1L;
            } catch (NumberFormatException ignored) {
            }
        }
        return fallbackSeconds;
    }

    private String sanitizeSecrets(String text) {
        if (text == null || text.isEmpty()) {
            return "";
        }
        String token = config.botToken();
        if (token != null && !token.isBlank()) {
            return text.replace(token, "***");
        }
        return text;
    }

    private static String escapeQuotes(String s) {
        return s.replace("\"", "\\\"");
    }
}
