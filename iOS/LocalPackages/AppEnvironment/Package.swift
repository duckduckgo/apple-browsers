// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AppEnvironment",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "AppEnvironment", type: .dynamic, targets: ["AppEnvironment"])
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions")
    ],
    targets: [
        .target(
            name: "AppEnvironment",
            dependencies: [
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions")
            ]
        )
    ]
)
