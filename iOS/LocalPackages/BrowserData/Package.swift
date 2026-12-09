// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "BrowserData",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "BrowserData", targets: ["BrowserData"]),
        .library(name: "BrowserDataMigration", targets: ["BrowserDataMigration"])
    ],
    dependencies: [
        .package(path: "../AppEnvironment"),
        .package(path: "../AppStatistics"),
        .package(path: "../AppTelemetry"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../BrowserUtilities"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../../../SharedPackages/WideEvent")
    ],
    targets: [
        .target(
            name: "BrowserData",
            dependencies: [
                .product(name: "AppEnvironment", package: "AppEnvironment"),
                .product(name: "AppExtensionTelemetry", package: "AppTelemetry"),
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit")
            ]
        ),
        .target(
            name: "BrowserDataMigration",
            dependencies: [
                .product(name: "AppEnvironment", package: "AppEnvironment"),
                .product(name: "AppExtensionTelemetry", package: "AppTelemetry"),
                .product(name: "AppStatistics", package: "AppStatistics"),
                .product(name: "AppTelemetry", package: "AppTelemetry"),
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                "BrowserData",
                .product(name: "BrowserUtilities", package: "BrowserUtilities"),
                .product(name: "Common", package: "Common"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "DDGSync", package: "BrowserServicesKit"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "History", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "WideEvent", package: "WideEvent")
            ],
            resources: [
                .process("Bookmarks/LegacyStore/BookmarksAndFolders.xcdatamodeld")
            ]
        )
    ]
)
