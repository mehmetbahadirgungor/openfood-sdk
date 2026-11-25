// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenFoodPocBinding",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "OpenFoodPocBinding", targets: ["OpenFoodPocBinding"])],
    targets: [
        .binaryTarget(name: "openfood_poc_uniffiFFI", path: "RustBinding.xcframework"),
        .target(
            name: "OpenFoodPocBinding",
            dependencies: ["openfood_poc_uniffiFFI"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
