import java.math.BigInteger;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import org.openfood.sdk.BatchItem;
import org.openfood.sdk.BatchItemOutcome;
import org.openfood.sdk.ClientLifecycle;
import org.openfood.sdk.ErrorCode;
import org.openfood.sdk.FallbackConfig;
import org.openfood.sdk.FallbackTrigger;
import org.openfood.sdk.Food;
import org.openfood.sdk.FoodIdentity;
import org.openfood.sdk.JavaFoodProvider;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.MeasurementUnit;
import org.openfood.sdk.NutrientAmount;
import org.openfood.sdk.Nutrition;
import org.openfood.sdk.NutritionBasis;
import org.openfood.sdk.NutritionSet;
import org.openfood.sdk.OpenFoodJson;
import org.openfood.sdk.PreparationState;
import org.openfood.sdk.ProviderCapabilities;
import org.openfood.sdk.ProviderBarcodeResult;
import org.openfood.sdk.ProviderContext;
import org.openfood.sdk.ProviderPolicy;
import org.openfood.sdk.ProviderSearchPage;
import org.openfood.sdk.ProviderSearchRequest;
import org.openfood.sdk.Provenance;
import org.openfood.sdk.QueryOptions;
import org.openfood.sdk.RankingStrategy;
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
        public ProviderCapabilities getCapabilities() { return new ProviderCapabilities(true, true, true, true, true); }

        @Override
        public CompletionStage<ProviderSearchPage> search(ProviderSearchRequest request, ProviderContext context) {
            if (request.getQuery().equals("hold")) {
                context.getCancellation().whenCancelled().thenRun(() -> stopped.complete(null));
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

        @Override
        public CompletionStage<ProviderBarcodeResult> getByBarcode(String gtin, ProviderContext context) {
            var food = new Food(new FoodIdentity(getId(), "barcode", gtin), "Java pantry", record("barcode").getProvenance());
            return CompletableFuture.completedFuture(new ProviderBarcodeResult(List.of(food)));
        }

        @Override
        public CompletionStage<List<BatchItem>> getBatch(List<String> ids, ProviderContext context) {
            return CompletableFuture.completedFuture(ids.stream().map(id -> new BatchItem(id, id.equals("missing")
                    ? BatchItemOutcome.NotFound.INSTANCE : new BatchItemOutcome.Found(record(id)))).toList());
        }

        private Food record(String id) {
            return new Food(new FoodIdentity("pantry", id), "Java pantry", new Provenance("2026-01-01T00:00:00.123456789Z"));
        }
    }

    public static void main(String[] args) throws Exception {
        var client = new JavaOpenFoodClient(null, (foods, query, cancellation) -> {
            check(query.equals("oats") && !cancellation.isCancelled(), "custom Java ranker context");
            return CompletableFuture.completedFuture(foods.stream().map(food -> Long.MIN_VALUE).toList());
        });
        var pantry = new Pantry();
        client.register(pantry, new ProviderPolicy(true, 5));
        check(client.provider("pantry").getPriority() == 5, "Java registration policy");
        client.disableProvider("pantry");
        check(!client.providers().get(0).getEnabled(), "Java disabled source");
        client.enableProvider("pantry");
        client.setProviderPriority("pantry", -7);
        check(client.provider("pantry").getPriority() == -7, "Java priority override");
        client.clearCache();
        var options = new QueryOptions.Builder().deduplicate(false).ranking(RankingStrategy.CUSTOM).build();
        try (var page = get(client.search("oats", options))) {
            check(page.getResult().getTotalCount().equals(MAX_COUNT), "page count");
            check(page.getResult().getItems().get(0).getPrimary().getProvenance().getRetrievedAt()
                    .equals("2026-01-01T00:00:00.123456789Z"), "precise provenance");
            try (var next = get(page.nextPage())) {
                check(next.getResult().getItems().get(0).getPrimary().getIdentity().getExternalId().equals("second"), "continuation");
                check(get(next.nextPage()) == null, "exhausted cursor");
            }
        }
        var lookup = get(client.getByBarcode("036000291452"));
        check(lookup.getItems().get(0).getPrimary().getGtin().equals("00036000291452"), "Java barcode and source identity");
        check(get(client.getById("pantry", "missing")).getItems().isEmpty(), "missing ID");
        var ids = List.of("one", "missing", "one");
        var batch = get(client.getBatch("pantry", ids));
        check(batch.getItems().stream().map(BatchItem::getExternalId).toList().equals(ids)
                && batch.getItems().get(1).getOutcome() == BatchItemOutcome.NotFound.INSTANCE, "Java ordered batch and missing record");
        var pending = client.search("hold");
        get(pantry.entered);
        client.removeProvider("pantry");
        check(pending.cancel(true), "request future cancellation");
        get(pantry.stopped);
        check(pantry.waiting.isCancelled(), "provider future cancellation");
        get(client.closeAsync());
        get(client.closeAsync());
        check(client.getLifecycle() == ClientLifecycle.CLOSED, "closed lifecycle");
        check(client.providers().isEmpty(), "empty providers after close");
        check(client.provider("pantry") == null, "null provider lookup after close");
        try {
            client.clearCache();
            throw new AssertionError("Closed Java SDK client admitted clearCache");
        } catch (SDKException error) {
            check(error.getCode() == ErrorCode.CLIENT_CLOSED, "closed clearCache error code");
        }
        try {
            get(client.search("closed"));
            throw new AssertionError("Closed Java SDK client accepted a request");
        } catch (ExecutionException error) {
            check(error.getCause() instanceof SDKException failure && failure.getCode() == ErrorCode.CLIENT_CLOSED, "closed error code");
        }
        var sampleSet = new NutritionSet(
                Map.of("protein", new NutrientAmount(4.0, MeasurementUnit.GRAM)),
                100.0, MeasurementUnit.GRAM, NutritionBasis.STANDARD_AMOUNT, PreparationState.AsSold.INSTANCE, null, null, false);
        var sampleNutrition = new Nutrition(List.of(sampleSet));
        check(sampleNutrition.getPer100g().getProtein().getValue() == 4.0, "Java nutrition per100g accessor");
        var sampleFood = new Food(new FoodIdentity("pantry", "j1"), "Java oats", new Provenance("2026-01-01T00:00:00Z"));
        check(OpenFoodJson.decodeFood(OpenFoodJson.encodeFood(sampleFood)).equals(sampleFood), "Java public JSON round trip");
        var fallbackOpts = new QueryOptions.Builder()
                .fallback(new FallbackConfig(true, List.of("pantry"), java.util.Set.of(FallbackTrigger.TIMEOUT), 1L))
                .build();
        check(fallbackOpts.getFallback().getEnabled(), "Java QueryOptions fallback builder");
        var presetClient = new JavaOpenFoodClient(null, List.of(new Pantry()), (foods, query, c) -> CompletableFuture.completedFuture(List.of()));
        check(presetClient.provider("pantry") != null && presetClient.getLifecycle() == ClientLifecycle.ACTIVE, "Java providers constructor");
        presetClient.removeProvider("pantry");
        check(presetClient.providers().isEmpty(), "Java removed provider");
        get(presetClient.closeAsync());

        // Constructor source compatibility: (null, null) resolves unambiguously to (ClientConfiguration, JavaRanker).
        var nullPairClient = new JavaOpenFoodClient(null, null);
        get(nullPairClient.closeAsync());

        // Java withProviders factory + end-to-end FR-028 fallback invocation.
        JavaFoodProvider failingPrimary = new JavaFoodProvider() {
            @Override public String getId() { return "primary"; }
            @Override public ProviderCapabilities getCapabilities() { return new ProviderCapabilities(false, true, false, false, false); }
            @Override public CompletionStage<ProviderBarcodeResult> getByBarcode(String gtin, ProviderContext context) {
                return CompletableFuture.failedFuture(new SDKException(ErrorCode.PROVIDER_UNAVAILABLE));
            }
        };
        var fallbackClient = JavaOpenFoodClient.withProviders(List.of(failingPrimary, new Pantry()));
        try {
            var fbResult = get(fallbackClient.getByBarcode(
                    "036000291452",
                    new QueryOptions.Builder()
                            .providers(List.of("primary"))
                            .fallback(new FallbackConfig(true, List.of("pantry"), java.util.Set.of(FallbackTrigger.PROVIDER_UNAVAILABLE), 1L))
                            .build()));
            check(fbResult.getItems().size() == 1
                    && fbResult.getItems().get(0).getPrimary().getIdentity().getProviderId().equals("pantry"),
                    "Java FR-028 fallback execution");
            var fbZero = get(fallbackClient.getByBarcode(
                    "036000291452",
                    new QueryOptions.Builder()
                            .providers(List.of("primary"))
                            .fallback(new FallbackConfig(true, List.of("pantry"), java.util.Set.of(FallbackTrigger.PROVIDER_UNAVAILABLE), 0L))
                            .build()));
            check(fbZero.getItems().isEmpty(), "Java fallback maxAttempts 0");
        } finally {
            get(fallbackClient.closeAsync());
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
