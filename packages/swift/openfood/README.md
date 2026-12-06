# OpenFood for Swift

`OpenFood` provides the asynchronous SDK and the public food, nutrition,
request, and result models. Add the core Swift package as a dependency and
select the `OpenFood` product. Install the Open Food Facts or FoodData
Central package separately when needed. Applications can also implement
`FoodProvider` in Swift.

The private archives from `scripts/package/swift.sh` contain prebuilt native
code. Extract the core and any provider archives as siblings, keeping their
directory names. For example, a SwiftPM manifest in a neighboring directory
can declare `.package(path: "../openfood")` and depend on
`.product(name: "OpenFood", package: "openfood")`.

The Apple archive uses XCFrameworks and targets macOS 13 and iOS 16 with a
Swift 6 compiler. Build and device validation are recorded in the repository
implementation ledger. Linux development archives contain a native library
for the build host. On Linux add each extracted package's `Native/lib/pkgconfig`
directory to `PKG_CONFIG_PATH` for compilation and its `Native/lib` directory
to `LD_LIBRARY_PATH` at runtime. Rust is required to produce the archives.

```swift
import OpenFood

func findOats(using client: OpenFoodClient) async throws -> [FoodGroup] {
    let page = try await client.search("rolled oats", options: QueryOptions(profile: .nutrition))
    return page.result.items
}
```

Register the providers before sending requests. Call `close()` to cancel
outstanding requests and release registrations when the client is no longer
needed. A Swift task can cancel an individual operation. Custom providers
can observe that cancellation through `ProviderContext`.

OpenFood SDK code is available under the MIT or Apache-2.0 license. Source
data and media retain their own terms and provenance.
