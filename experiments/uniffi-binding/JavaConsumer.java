package poc;

import java.util.concurrent.CompletableFuture;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import uniffi.openfood_poc_uniffi.Client;
import uniffi.openfood_poc_uniffi.Provider;

public class JavaConsumer {
    public static void main(String[] args) {
        try (Client client = new Client()) {
            Provider callback = new Provider() {
                @Override
                public Object search(String query, Continuation<? super String> continuation) {
                    CompletableFuture.runAsync(() -> continuation.resumeWith("java:" + query));
                    return IntrinsicsKt.getCOROUTINE_SUSPENDED();
                }
            };
            if (!client.register("java", callback) ||
                    !JavaFacade.search(client, "java", "süt").equals("java:süt")) {
                throw new AssertionError("Java callback failed");
            }
        }
        System.out.println("PASS Java caller and Java provider through UniFFI Kotlin bindings");
    }
}
