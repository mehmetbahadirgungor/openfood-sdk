import java.math.BigInteger;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import org.openfood.sdk.ClientLifecycle;
import org.openfood.sdk.ErrorCode;
import org.openfood.sdk.Food;
import org.openfood.sdk.FoodIdentity;
import org.openfood.sdk.JavaFoodProvider;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.ProviderCapabilities;
import org.openfood.sdk.ProviderContext;
import org.openfood.sdk.ProviderSearchPage;
import org.openfood.sdk.ProviderSearchRequest;
import org.openfood.sdk.Provenance;
import org.openfood.sdk.QueryOptions;
import org.openfood.sdk.SDKException;

public final class ClientConsumer {
    private ClientConsumer() {}

    private static final BigInteger MAX_COUNT = new BigInteger("18446744073709551615");

    private static final class Pantry implements JavaFoodProvider {
        final CompletableFuture<Void> entered = new CompletableFuture<>();
        final CompletableFuture<ProviderSearchPage> waiting = new CompletableFuture<>();
        final CompletableFuture<Void> stopped = new CompletableFuture<>();

        Pantry() {
            waiting.whenComplete((result, error) -> stopped.complete(null));
        }

        @Override
        public String getId() { return "pantry"; }

        @Override
        public ProviderCapabilities getCapabilities() { return new ProviderCapabilities(true, false, true, false, true); }

        @Override
        public CompletionStage<ProviderSearchPage> search(ProviderSearchRequest request, ProviderContext context) {
            if (request.getQuery().equals("hold")) {
                entered.complete(null);
                return waiting;
            }
            return CompletableFuture.supplyAsync(() -> new ProviderSearchPage(
                    List.of(record(request.getCursor() == null ? "first" : "second")),
                    MAX_COUNT, request.getCursor() == null ? "second" : null));
        }

        @Override
        public CompletionStage<Food> getById(String id, ProviderContext context) {
            return CompletableFuture.completedFuture(id.equals("missing") ? null : record(id));
        }

        private Food record(String id) {
            return new Food(new FoodIdentity("pantry", id), "Java pantry", new Provenance("2026-01-01T00:00:00.123456789Z"));
        }
    }

    public static void main(String[] args) throws Exception {
        var client = new JavaOpenFoodClient();
        var pantry = new Pantry();
        client.register(pantry);
        var options = new QueryOptions.Builder().deduplicate(false).build();
        try (var page = get(client.search("oats", options))) {
            check(page.getResult().getTotalCount().equals(MAX_COUNT), "page count");
            check(page.getResult().getItems().get(0).getPrimary().getProvenance().getRetrievedAt()
                    .equals("2026-01-01T00:00:00.123456789Z"), "precise provenance");
            try (var next = get(page.nextPage())) {
                check(next.getResult().getItems().get(0).getPrimary().getIdentity().getExternalId().equals("second"), "continuation");
                check(get(next.nextPage()) == null, "exhausted cursor");
            }
        }
        check(get(client.getById("pantry", "missing")).getItems().isEmpty(), "missing ID");
        var pending = client.search("hold");
        get(pantry.entered);
        client.removeProvider("pantry");
        check(pending.cancel(true), "request future cancellation");
        get(pantry.stopped);
        check(pantry.waiting.isCancelled(), "provider future cancellation");
        get(client.closeAsync());
        check(client.getLifecycle() == ClientLifecycle.CLOSED, "closed lifecycle");
        try {
            get(client.search("closed"));
            throw new AssertionError("Closed Java SDK client accepted a request");
        } catch (ExecutionException error) {
            check(error.getCause() instanceof SDKException failure && failure.getCode() == ErrorCode.CLIENT_CLOSED, "closed error code");
        }
        System.out.println("PASS OpenFood typed Java client");
    }

    private static <T> T get(CompletableFuture<T> future) throws Exception {
        return future.get(5, TimeUnit.SECONDS);
    }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
}
