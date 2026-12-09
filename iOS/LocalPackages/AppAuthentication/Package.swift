// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AppAuthentication",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "AppAuthentication", targets: ["AppAuthentication"])
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/Common")
    ],
    targets: [
        .target(
            name: "AppAuthentication",
            dependencies: [
                .product(name: "Common", package: "Common")
            ]
        )
    ]
)
