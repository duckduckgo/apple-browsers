// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AIChatShare",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(
            name: "AIChatShare",
            targets: ["AIChatShare"]
        )
    ],
    dependencies: [
        .package(path: "../AppRouting"),
        .package(path: "../../../SharedPackages/DDGError")
    ],
    targets: [
        .target(
            name: "AIChatShare",
            dependencies: [
                .product(name: "AppRouting", package: "AppRouting"),
                .product(name: "DDGError", package: "DDGError")
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "AIChatShareTests",
            dependencies: [
                "AIChatShare"
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        )
    ]
)
