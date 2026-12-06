import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import kotlin.ResultKt;
import kotlin.Unit;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.CoroutineContext;
import kotlin.coroutines.EmptyCoroutineContext;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import org.openfood.sdk.internal.bridge.BridgeClient;
import org.openfood.sdk.internal.bridge.BridgePage;

public final class JavaConsumer {
    private static final String CAPABILITIES = """
        {"text_search":true,"barcode_lookup":false,"id_lookup":false,"batch_lookup":false,
         "pagination":false,"upstream_field_selection":false,"filters":{"brand":false,"category":false,"country":false},
         "localization":{"language":false,"country":false},"restrictions":{"allow_caching":false,
         "allow_raw_data":false,"allow_extensions":false}}
        """;

    private JavaConsumer() {}

    public static void main(String[] args) throws Exception {
        try (var client = new BridgeClient(null, null)) {
            client.registerHost("pantry", CAPABILITIES, (packet, cancellation, continuation) -> {
                CompletableFuture.runAsync(() -> {
                    try (cancellation) {
                        if (!packet.contains("\"query\":\"oats\"")) {
                            continuation.resumeWith(ResultKt.createFailure(new AssertionError("Missing Java callback query")));
                            return;
                        }
                        continuation.resumeWith("""
                            {"version":1,"outcome":{"status":"success","reply":{"operation":"search","foods":[
                              {"identity":{"provider_id":"pantry","external_id":"java"},"name":"Java pantry",
                               "provenance":{"retrieved_at":"2026-01-01T00:00:00Z"}}]}}}
                            """);
                    }
                });
                return IntrinsicsKt.getCOROUTINE_SUSPENDED();
            }, null);
            CompletableFuture<BridgePage> search = invoke(continuation -> client.search("oats", null, null, continuation));
            try (var page = search.get(5, TimeUnit.SECONDS)) {
                if (!page.resultJson().contains("\"name\":\"Java pantry\"")) {
                    throw new AssertionError("Java callback result is missing");
                }
            }
            JavaConsumer.<Unit>invoke(client::shutdown).get(5, TimeUnit.SECONDS);
            if (!client.lifecycle().equals("closed")) throw new AssertionError("Java client must close");
        }
        System.out.println("PASS OpenFood Java UniFFI bridge");
    }

    private interface Invocation<T> {
        Object call(Continuation<? super T> continuation) throws Exception;
    }

    private static <T> CompletableFuture<T> invoke(Invocation<T> operation) throws Exception {
        var future = new CompletableFuture<T>();
        var continuation = new Continuation<T>() {
            @Override
            public CoroutineContext getContext() {
                return EmptyCoroutineContext.INSTANCE;
            }

            @Override
            @SuppressWarnings("unchecked")
            public void resumeWith(Object result) {
                try {
                    ResultKt.throwOnFailure(result);
                    future.complete((T) result);
                } catch (Throwable failure) {
                    future.completeExceptionally(failure);
                }
            }
        };
        Object result = operation.call(continuation);
        if (result != IntrinsicsKt.getCOROUTINE_SUSPENDED()) continuation.resumeWith(result);
        return future;
    }
}
