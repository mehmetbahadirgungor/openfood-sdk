import java.math.BigInteger;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import org.openfood.sdk.Food;
import org.openfood.sdk.FoodIdentity;
import org.openfood.sdk.JavaFoodProvider;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.Provenance;
import org.openfood.sdk.ProviderCapabilities;
import org.openfood.sdk.ProviderContext;
import org.openfood.sdk.ProviderSearchPage;
import org.openfood.sdk.ProviderSearchRequest;

public final class JavaPantryExample {
    private JavaPantryExample() {}

    private static final class Pantry implements JavaFoodProvider {
        private final List<Food> foods = List.of(
                new Food(new FoodIdentity("pantry", "rolled-oats"), "Rolled oats", new Provenance("2026-01-01T00:00:00Z")),
                new Food(new FoodIdentity("pantry", "brown-rice"), "Brown rice", new Provenance("2026-01-01T00:00:00Z")));

        @Override
        public String getId() {
            return "pantry";
        }

        @Override
        public ProviderCapabilities getCapabilities() {
            return new ProviderCapabilities(true);
        }

        @Override
        public CompletionStage<ProviderSearchPage> search(
                ProviderSearchRequest request,
                ProviderContext context) {
            var query = request.getQuery().toLowerCase(Locale.ROOT);
            var matches = foods.stream()
                    .filter(food -> food.getName().toLowerCase(Locale.ROOT).contains(query))
                    .limit(request.getPageSize())
                    .toList();
            return CompletableFuture.completedFuture(
                    new ProviderSearchPage(matches, BigInteger.valueOf(matches.size())));
        }
    }

    public static void main(String[] args) throws Exception {
        var client = JavaOpenFoodClient.withProviders(List.of(new Pantry()));
        try (var page = client.search("oats").join()) {
            for (var group : page.getResult().getItems()) {
                var food = group.getPrimary();
                System.out.println(food.getName() + " (" + food.getIdentity().getProviderId() + ")");
            }
        } finally {
            client.closeAsync().join();
        }
    }
}
