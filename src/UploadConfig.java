public final class UploadConfig {

    private final String botToken;
    private final String chatId;
    private final String messageThreadId;

    private UploadConfig(String botToken, String chatId, String messageThreadId) {
        this.botToken = botToken;
        this.chatId = chatId;
        this.messageThreadId = messageThreadId;
    }

    public static UploadConfig load() {
        String token = safeTrim(System.getenv("BOT_TOKEN"));
        String chat = safeTrim(System.getenv("CHAT_ID"));
        String threadId = safeTrim(System.getenv("MESSAGE_THREAD_ID"));
        return new UploadConfig(token, chat, threadId);
    }

    private static String safeTrim(String value) {
        return value != null ? value.trim() : "";
    }

    public String botToken() {
        return botToken;
    }

    public String chatId() {
        return chatId;
    }

    public String messageThreadId() {
        return messageThreadId;
    }

    public boolean hasMessageThreadId() {
        return messageThreadId != null && !messageThreadId.isBlank();
    }
}
