# USDA FoodData Central for Swift

Extract this SwiftPM package beside the `openfood` core package and select
the `OpenFoodUsda` product from package `openfood-usda`. On Linux add this
package's native library and pkg-config directories to the same search
paths as the core. Retrieve the API key from the application's local
configuration.

```swift
import OpenFood
import OpenFoodUsda

func registerFoodDataCentral(with client: OpenFoodClient, apiKey: String) throws {
    try USDAProvider(apiKey: apiKey).register(with: client)
}
```

Use `USDAProvider(proxyBaseURL:)` with a compatible consumer-operated HTTPS
proxy when the distributed client would expose a confidential API key. The
proxy supplies its own upstream credentials.

FoodData Central data is available under CC0 1.0. Retain the source
attribution and follow the API terms and quotas. [FoodData Central API guide](https://fdc.nal.usda.gov/api-guide/)
