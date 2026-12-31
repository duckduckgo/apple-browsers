// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "BrowserUtilities",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BrowserUtilities", targets: ["BrowserUtilities"])
    ],
    dependencies: [
        .package(path: "../AppRouting"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../../../SharedPackages/WideEvent")
    ],
    targets: [
        .target(
            name: "BrowserUtilities",
            dependencies: [
                .product(name: "AppRouting", package: "AppRouting"),
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "WideEvent", package: "WideEvent")
            ]
        )
    ]
)
