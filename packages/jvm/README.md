# OpenFood for Kotlin and Java

Use `org.openfood:openfood-jvm:0.1.0` from a local Maven repository for the
JVM SDK. Add `org.openfood:openfood-off-jvm:0.1.0` for Open Food Facts or
`org.openfood:openfood-usda-jvm:0.1.0` for FoodData Central. The provider
artifacts depend on the same core and register into an application-owned
client. Use `scripts/package/jvm.sh` to build local host-specific artifacts.
An installed artifact includes the native Rust library for its build host.

Android applications use `org.openfood:openfood-android:0.1.0` and can add
`org.openfood:openfood-off-android:0.1.0` or
`org.openfood:openfood-usda-android:0.1.0`. Build the three AARs with
`scripts/package/jvm.sh --android <output-directory>`. The AARs declare API
24 and bundle `x86_64` and `arm64-v8a` libraries. Their Maven dependencies
select the Android JNA artifact. The validation ledger records the Android
runtimes exercised.

Kotlin uses suspend requests and supports cancellation through its coroutine
job. Close the client to release its registered providers and cancel its
requests.

```kotlin
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.off.OpenFoodFactsProvider

suspend fun searchOats() = OpenFoodClient().let { client ->
    try {
        OpenFoodFactsProvider("ExamplePantry/1.0 (pantry@example.invalid)").register(client)
        client.search("rolled oats").use { it.result.items }
    } finally {
        client.close()
    }
}
```

Java uses `JavaOpenFoodClient`, `CompletableFuture`, and a shared model.
Call `closeAsync()` to shut the client down. A search page owns a
continuation and can be closed when the caller has finished paging.

```java
var client = new org.openfood.sdk.JavaOpenFoodClient();
try {
    new org.openfood.sdk.usda.UsdaProvider(apiKey).register(client);
    var lookup = client.getById("usda", "171077").join();
    for (var group : lookup.getItems()) {
        System.out.println(group.getPrimary().getName());
    }
} finally {
    client.closeAsync().join();
}
```

Supply FoodData Central credentials through local configuration, or use
`UsdaProvider.withProxy(URI)` with a compatible HTTPS proxy. FoodData Central
data is available under CC0 1.0; retain source attribution and respect API
quotas. [FoodData Central API guide](https://fdc.nal.usda.gov/api-guide/)

Preserve Open Food Facts attribution and follow the ODbL for its database.
Images and other assets can have separate licenses. [Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use)
