// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "FaviconCache",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "FaviconCache", targets: ["FaviconCache"])
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions")
    ],
    targets: [
        .target(
            name: "FaviconCache",
            dependencies: [
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions")
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        )
    ]
)
