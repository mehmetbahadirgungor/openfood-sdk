# OpenFood for Swift

`OpenFood` provides the asynchronous SDK and the public food, nutrition,
request, and result models. Add the core Swift package as a dependency and
select the `OpenFood` product. Install the Open Food Facts or FoodData
Central package separately when needed. Applications can also implement
`FoodProvider` in Swift.

On macOS 13+ and iOS 16+, add the packages with SwiftPM. They need a Swift 6
compiler and include prebuilt XCFrameworks.

```swift
dependencies: [
    .package(url: "https://github.com/mehmetbahadirgungor/openfood-swift.git", from: "0.1.0"),
    .package(url: "https://github.com/mehmetbahadirgungor/openfood-off-swift.git", from: "0.1.0"),
    .package(url: "https://github.com/mehmetbahadirgungor/openfood-usda-swift.git", from: "0.1.0"),
]
```

Then depend on `.product(name: "OpenFood", package: "openfood-swift")`, and on
`OpenFoodOff` or `OpenFoodUsda` from the matching provider package.

On Linux, download the Swift archives from the
[GitHub Release](https://github.com/mehmetbahadirgungor/openfood-sdk/releases/tag/v0.1.0)
and extract them as siblings. Declare the core with `.package(path: "../openfood")`.
Add each package's `Native/lib/pkgconfig` directory to `PKG_CONFIG_PATH` for
compilation and its `Native/lib` directory to `LD_LIBRARY_PATH` at runtime.

```swift
import OpenFood

func findOats(using client: OpenFoodClient) async throws -> [FoodGroup] {
    let page = try await client.search("rolled oats", options: QueryOptions(profile: .nutrition))
    return page.result.items
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Register the providers before sending requests. Call `close()` to cancel
outstanding requests and release registrations when the client is no longer
needed. A Swift task can cancel an individual operation. Custom providers
can observe that cancellation through `ProviderContext`.

OpenFood SDK code is available under the MIT or Apache-2.0 license. Source
data and media retain their own terms and provenance.
