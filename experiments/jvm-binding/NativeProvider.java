package poc;

import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.TimeUnit;

public final class NativeProvider {
    static {
        System.load(System.getenv("POC_JNI_LIBRARY"));
    }

    private static native String search(String libraryPath, String query);

    private static CompletableFuture<String> searchAsync(String libraryPath, String query) {
        return CompletableFuture.supplyAsync(() -> search(libraryPath, query));
    }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    public static void main(String[] args) throws Exception {
        String offLibrary = System.getenv("POC_NATIVE_OFF");
        String usdaLibrary = System.getenv("POC_NATIVE_USDA");

        CompletableFuture<String> off = searchAsync(offLibrary, "apple");
        CompletableFuture<String> usda = searchAsync(usdaLibrary, "süt");
        check(off.get(10, TimeUnit.SECONDS).equals("off:apple"), "OFF JNI result mismatch");
        check(usda.get(10, TimeUnit.SECONDS).equals("usda:süt"), "USDA JNI result mismatch");
        check(searchAsync(offLibrary, "🍎").get(10, TimeUnit.SECONDS).equals("off:🍎"),
                "Supplementary Unicode roundtrip mismatch");
        check(searchAsync(offLibrary, "").get(10, TimeUnit.SECONDS).equals("off:"),
                "Empty query mismatch");

        CompletableFuture<String> customProvider = CompletableFuture.supplyAsync(
                () -> "custom:rice");
        check(customProvider.get(10, TimeUnit.SECONDS).equals("custom:rice"),
                "Java async provider callback contract mismatch");

        try {
            searchAsync(offLibrary, "x".repeat(4097)).join();
            throw new AssertionError("oversized input was accepted");
        } catch (CompletionException error) {
            check(error.getCause() instanceof IllegalArgumentException,
                    "Native error was not mapped to IllegalArgumentException: " + error);
        }
        System.out.println("PASS Java JNI C ABI baseline: async wrapper, separate providers, UTF-8, errors");
    }
}
