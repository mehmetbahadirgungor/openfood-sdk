// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "pantry-example",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../openfood"),
    ],
    targets: [
        .executableTarget(
            name: "PantryExample",
            dependencies: [
                .product(name: "OpenFood", package: "openfood"),
            ]
        ),
    ]
)
