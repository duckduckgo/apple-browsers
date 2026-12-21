// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "AddressBarPerformance",
    platforms: [
        .macOS("12.3")
    ],
    products: [
        .library(
            name: "AddressBarPerformance",
            targets: ["AddressBarPerformance"]
        )
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/PixelKit"),
    ],
    targets: [
        .target(
            name: "AddressBarPerformance",
            dependencies: [
                .product(name: "PixelKit", package: "PixelKit")
            ]
        ),
        .testTarget(
            name: "AddressBarPerformanceTests",
            dependencies: [
                "AddressBarPerformance",
                .product(name: "PixelKit", package: "PixelKit")
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        )
    ]
)
