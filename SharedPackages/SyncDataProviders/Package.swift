// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SyncDataProviders",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        .library(name: "SyncDataProviders", targets: ["SyncDataProviders"])
    ],
    dependencies: [
        .package(path: "../BrowserServicesKit"),
        .package(path: "../Common"),
        .package(path: "../Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../Persistence"),
        .package(path: "../SecureStorage")
    ],
    targets: [
        .target(
            name: "SyncDataProviders",
            dependencies: [
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "DDGSync", package: "BrowserServicesKit"),
                .product(name: "GRDB", package: "SecureStorage"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "SecureStorage", package: "SecureStorage")
            ],
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "SyncDataProvidersTests",
            dependencies: [
                "SyncDataProviders",
                .product(name: "Bookmarks", package: "BrowserServicesKit"),
                .product(name: "BookmarksTestsUtils", package: "BrowserServicesKit"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "DDGSync", package: "BrowserServicesKit"),
                .product(name: "GRDB", package: "SecureStorage"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "SecureStorage", package: "SecureStorage")
            ]
        )
    ]
)
