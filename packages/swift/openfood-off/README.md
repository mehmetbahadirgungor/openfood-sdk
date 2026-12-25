# Open Food Facts for Swift

Add `https://github.com/mehmetbahadirgungor/openfood-off-swift.git` and the core
`openfood-swift` package with SwiftPM, then select the `OpenFoodOff` product. On
Linux, extract the release archive beside the core and add its native library and
pkg-config directories to the same search paths.

Supply a user agent with an application name, version,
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
