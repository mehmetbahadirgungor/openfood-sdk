# USDA FoodData Central for Swift

Add `https://github.com/mehmetbahadirgungor/openfood-usda-swift.git` and the core
`openfood-swift` package with SwiftPM, then select the `OpenFoodUsda` product. On
Linux, extract the release archive beside the core and add its native library and
pkg-config directories to the same search paths.

Retrieve the API key from the application's local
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
