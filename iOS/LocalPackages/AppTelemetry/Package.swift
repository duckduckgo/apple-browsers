// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AppTelemetry",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "AppExtensionTelemetry", targets: ["AppExtensionTelemetry"]),
        .library(name: "AppTelemetry", targets: ["AppTelemetry"])
    ],
    dependencies: [
        .package(path: "../AppEnvironment"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../InstallStatistics"),
        .package(path: "../../../SharedPackages/Networking"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/UserScript")
    ],
    targets: [
        .target(
            name: "AppExtensionTelemetry",
            dependencies: [
                .product(name: "AppEnvironment", package: "AppEnvironment"),
                .product(name: "Common", package: "Common"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit")
            ]
        ),
        .target(
            name: "AppTelemetry",
            dependencies: [
                "AppExtensionTelemetry",
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Configuration", package: "BrowserServicesKit"),
                .product(name: "ContentBlocking", package: "BrowserServicesKit"),
                .product(name: "DDGSync", package: "BrowserServicesKit"),
                .product(name: "InstallStatistics", package: "InstallStatistics"),
                .product(name: "MaliciousSiteProtection", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "UserScript", package: "UserScript")
            ],
            exclude: ["PixelEvent+PixelKit.md"]
        )
    ]
)
