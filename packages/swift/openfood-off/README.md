# Open Food Facts for Swift

Extract this SwiftPM package beside the `openfood` core package and select
the `OpenFoodOff` product from package `openfood-off`. On Linux add this
package's native library and pkg-config directories to the same search
paths as the core. Supply a user agent with an application name, version,
and contact address or URL.

```swift
import OpenFood
import OpenFoodOff

func registerOpenFoodFacts(with client: OpenFoodClient) throws {
    let provider = OpenFoodFacts(userAgent: "ExamplePantry/1.0 (pantry@example.invalid)")
    try provider.register(with: client)
}
```

The default endpoints are Product Opener and Search-a-licious. Construct
`OpenFoodFacts.Endpoints` to override both with compatible HTTPS endpoints.

Preserve attribution and follow the ODbL for the database. Images and other
assets can carry separate licenses. [Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use)
