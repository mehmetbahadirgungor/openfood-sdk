package poc;

import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import uniffi.openfood_poc_uniffi.Client;
import uniffi.openfood_poc_uniffi.Provider;

public class JavaConsumer {
    private static void check(boolean condition) {
        if (!condition) {
            throw new AssertionError("Java UniFFI acceptance assertion failed");
        }
    }

    public static void main(String[] args) throws Exception {
        try (Client client = new Client(); Client isolated = new Client()) {
            CountDownLatch entered = new CountDownLatch(1);
            CompletableFuture<String> release = new CompletableFuture<>();
            Provider callback = new Provider() {
                @Override
                public Object search(String query, Continuation<? super String> continuation) {
                    entered.countDown();
                    release.thenAcceptAsync(value -> continuation.resumeWith(value + query));
                    return IntrinsicsKt.getCOROUTINE_SUSPENDED();
                }
            };
            Provider replacement = (query, continuation) -> "new:" + query;
            check(client.register("java", callback));
            check(isolated.register("java", replacement));
            CompletableFuture<String> pending =
                    CompletableFuture.supplyAsync(() -> JavaFacade.search(client, "java", "süt"));
            try {
                check(entered.await(5, TimeUnit.SECONDS));
                check(client.remove("java"));
                check(client.register("java", replacement));
                check(JavaFacade.search(client, "java", "süt").equals("new:süt"));
                check(JavaFacade.search(isolated, "java", "pear").equals("new:pear"));
            } finally {
                release.complete("java:");
            }
            check(pending.get(5, TimeUnit.SECONDS).equals("java:süt"));
        }
        System.out.println("PASS Java caller and provider through UniFFI with isolation and in-flight replacement");
    }
}
