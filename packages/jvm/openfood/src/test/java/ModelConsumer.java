import java.math.BigInteger;
import java.util.List;
import java.util.Map;
import org.openfood.sdk.DataProfile;
import org.openfood.sdk.Food;
import org.openfood.sdk.FoodIdentity;
import org.openfood.sdk.MeasurementUnit;
import org.openfood.sdk.NutrientAmount;
import org.openfood.sdk.Nutrition;
import org.openfood.sdk.NutritionSet;
import org.openfood.sdk.NutritionSource;
import org.openfood.sdk.Provenance;
import org.openfood.sdk.QueryOptions;
import org.openfood.sdk.StandardNutrient;

public final class ModelConsumer {
    private ModelConsumer() {}

    public static void main(String[] args) {
        var identity = new FoodIdentity("fixture", "one");
        var food = new Food(identity, "Example oats", new Provenance("2026-01-01T00:00:00.123456789Z"));
        var count = new BigInteger("18446744073709551615");
        var source = new NutritionSource("fixture", count);
        var set = new NutritionSet(Map.of("protein", new NutrientAmount(0.0, MeasurementUnit.GRAM)));
        var options = new QueryOptions.Builder().profile(DataProfile.NUTRITION).pageSize(5).build();
        if (!food.getIdentity().equals(identity) || !source.getIndex().equals(count)
                || new Nutrition(List.of(set)).getSets().get(0).get(StandardNutrient.PROTEIN).getValue() != 0.0
                || set.get(StandardNutrient.SALT) != null || options.getPageSize() != 5) {
            throw new AssertionError("Java model access did not preserve the supplied values");
        }
        System.out.println("PASS OpenFood Java common models");
    }
}
