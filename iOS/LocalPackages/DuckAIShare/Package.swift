// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "DuckAIShare",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(
            name: "DuckAIShare",
            targets: ["DuckAIShare"]
        )
    ],
    dependencies: [
        .package(path: "../AppRouting"),
        .package(path: "../../../SharedPackages/DDGError")
    ],
    targets: [
        .target(
            name: "DuckAIShare",
            dependencies: [
                .product(name: "AppRouting", package: "AppRouting"),
                .product(name: "DDGError", package: "DDGError")
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "DuckAIShareTests",
            dependencies: [
                "DuckAIShare"
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        )
    ]
)
