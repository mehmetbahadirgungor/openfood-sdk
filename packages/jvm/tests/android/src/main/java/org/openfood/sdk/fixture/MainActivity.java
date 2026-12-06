package org.openfood.sdk.fixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.net.URI;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import org.openfood.sdk.ClientConsumerKt;
import org.openfood.sdk.ClientLifecycle;
import org.openfood.sdk.ErrorCode;
import org.openfood.sdk.Food;
import org.openfood.sdk.FoodIdentity;
import org.openfood.sdk.JavaFoodProvider;
import org.openfood.sdk.JavaOpenFoodClient;
import org.openfood.sdk.ProviderCapabilities;
import org.openfood.sdk.ProviderContext;
import org.openfood.sdk.ProviderOutcome;
import org.openfood.sdk.Provenance;
import org.openfood.sdk.off.OpenFoodFactsProvider;
import org.openfood.sdk.usda.UsdaProvider;

public final class MainActivity extends Activity {
    private static final String TAG = "OpenFoodM10";

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        final String run = getIntent().getStringExtra("run");
        new Thread(() -> {
            try {
                File fixture = new File(getFilesDir(), "food.json");
                try (var data = getAssets().open("food.json");
                     var out = new FileOutputStream(fixture)) {
                    byte[] buffer = new byte[8192];
                    int read;
                    while ((read = data.read(buffer)) != -1) {
                        out.write(buffer, 0, read);
                    }
                }
                ClientConsumerKt.main(new String[] {fixture.getAbsolutePath()});
                javaConsumer();
                Log.i(TAG, "PASS Kotlin, Java and independent Android AARs " + run);
            } catch (Throwable failure) {
                Log.e(TAG, "FAIL Android AAR fixture " + run, failure);
            } finally {
                runOnUiThread(this::finish);
            }
        }, "OpenFood SDK verification").start();
    }

    private static void javaConsumer() throws Exception {
        var client = new JavaOpenFoodClient();
        try {
            URI endpoint = URI.create("https://127.0.0.1:9");
            new OpenFoodFactsProvider("OpenFood Android fixture/0.1 (contact@example.invalid)",
                    new OpenFoodFactsProvider.Endpoints(endpoint, endpoint)).register(client);
            UsdaProvider.withProxy(endpoint.resolve("/fdc/v1")).register(client);
            if (client.providers().size() != 2) throw new AssertionError("expected both official provider packages");
            for (String provider : List.of("off", "usda")) {
                var result = client.getById(provider, "fixture.invalid").get(5, TimeUnit.SECONDS);
                if (!(result.getProviderResults().get(0).getOutcome() instanceof ProviderOutcome.Failed failure)
                        || failure.getError().getCode() != ErrorCode.INVALID_REQUEST) {
                    throw new AssertionError("official Android provider did not dispatch " + provider);
                }
            }
            client.register(new JavaFoodProvider() {
                @Override public String getId() { return "android-pantry"; }

                @Override public ProviderCapabilities getCapabilities() { return new ProviderCapabilities(false, false, true); }

                @Override
                public CompletableFuture<Food> getById(String id, ProviderContext context) {
                    return CompletableFuture.supplyAsync(() -> new Food(new FoodIdentity(getId(), id), "Android pantry",
                            new Provenance("2026-01-01T00:00:00.123456789Z")));
                }
            });
            var result = client.getById("android-pantry", "oats").get(5, TimeUnit.SECONDS);
            if (!result.getItems().get(0).getPrimary().getIdentity().getExternalId().equals("oats")) {
                throw new AssertionError("Java provider callback did not produce its record");
            }
        } finally {
            client.closeAsync().get(5, TimeUnit.SECONDS);
        }
        if (client.getLifecycle() != ClientLifecycle.CLOSED) throw new AssertionError("expected closed registry");
    }
}
