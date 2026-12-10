package org.openfood.sdk.fixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.net.URI;
import java.util.ArrayList;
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
                Log.i(TAG, "PASS Kotlin, Java and independent Android AARs " + run + " " + BuildConfig.OPENFOOD_PROVIDER_SET);
            } catch (Throwable failure) {
                Log.e(TAG, "FAIL Android AAR fixture " + run, failure);
            } finally {
                runOnUiThread(this::finish);
            }
        }, "OpenFood SDK verification").start();
    }

    private static Class<?> providerClass(String qualifiedName, boolean installed) throws ClassNotFoundException {
        try {
            Class<?> provider = Class.forName(qualifiedName);
            if (!installed) throw new AssertionError("unexpected additional provider dependency");
            return provider;
        } catch (ClassNotFoundException missing) {
            if (installed) throw missing;
            return null;
        }
    }

    private static void javaConsumer() throws Exception {
        var client = new JavaOpenFoodClient();
        try {
            URI endpoint = URI.create("https://127.0.0.1:9");
            String mode = BuildConfig.OPENFOOD_PROVIDER_SET;
            var configured = new ArrayList<String>();
            var off = providerClass("org.openfood.sdk.off.OpenFoodFactsProvider", mode.equals("off") || mode.equals("both"));
            var usda = providerClass("org.openfood.sdk.usda.UsdaProvider", mode.equals("usda") || mode.equals("both"));
            if (off != null) {
                var endpoints = Class.forName(off.getName() + "$Endpoints");
                var custom = endpoints.getConstructor(URI.class, URI.class).newInstance(endpoint, endpoint);
                var provider = off.getConstructor(String.class, endpoints)
                        .newInstance("OpenFood Android fixture/0.1 (contact@example.invalid)", custom);
                off.getMethod("register", JavaOpenFoodClient.class).invoke(provider, client);
                configured.add("off");
            }
            if (usda != null) {
                var provider = usda.getMethod("withProxy", URI.class).invoke(null, endpoint.resolve("/fdc/v1"));
                usda.getMethod("register", JavaOpenFoodClient.class).invoke(provider, client);
                configured.add("usda");
            }
            if (client.providers().size() != configured.size()) throw new AssertionError("unexpected provider registry size");
            for (String provider : configured) {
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
