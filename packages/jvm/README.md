# OpenFood for Kotlin and Java

The artifacts are on Maven Central:

```kotlin
dependencies {
    implementation("io.github.mehmetbahadirgungor:openfood-jvm:0.1.0")
    implementation("io.github.mehmetbahadirgungor:openfood-off-jvm:0.1.0")  // Open Food Facts
    implementation("io.github.mehmetbahadirgungor:openfood-usda-jvm:0.1.0") // USDA FoodData Central
}
```

On Android, use `openfood-android`, `openfood-off-android` and
`openfood-usda-android` instead. The JVM artifacts need Java 17 or newer. The
AARs need API 24 or newer and include `arm64-v8a` and `x86_64` libraries. The
native libraries are bundled, so consumers do not need Rust.

The Maven group is `io.github.mehmetbahadirgungor`, while the Kotlin and Java
packages start with `org.openfood.sdk`.

Kotlin uses suspend requests and supports cancellation through its coroutine
job. Close the client to release its registered providers and cancel its
requests.

```kotlin
import org.openfood.sdk.DataProfile
import org.openfood.sdk.OpenFoodClient
import org.openfood.sdk.QueryOptions
import org.openfood.sdk.off.OpenFoodFactsProvider

suspend fun searchOats() = OpenFoodClient().let { client ->
    try {
        OpenFoodFactsProvider("ExamplePantry/1.0 (pantry@example.invalid)").register(client)
        client.search("rolled oats", QueryOptions(profile = DataProfile.NUTRITION)).use { it.result.items }
    } finally {
        client.close()
    }
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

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

To build the artifacts from source, run `scripts/package/jvm.sh`. Add
`--android <output-directory>` for the AARs.
