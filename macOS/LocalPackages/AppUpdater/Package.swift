// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AppUpdater",
    platforms: [ .macOS("12.3") ],
    products: [
        .library(name: "AppUpdaterShared", targets: ["AppUpdaterShared"]),
        .library(name: "AppStoreAppUpdater", targets: ["AppStoreAppUpdater"]),
        .library(name: "SparkleAppUpdater", targets: ["SparkleAppUpdater"]),
        .library(name: "AppUpdaterTestHelpers", targets: ["AppUpdaterTestHelpers"]),
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/WideEvent"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.1"),
        .package(path: "../../../SharedPackages/DDGError"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Subscription"),
        .package(path: "../../../SharedPackages/UserScript"),
        .package(path: "../../../SharedPackages/Networking"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../FeatureFlags-macOS"),
    ],
    targets: [
        .target(
            name: "AppUpdaterShared",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
                .product(name: "DDGNavigation", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "Subscription", package: "Subscription"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "AppStoreAppUpdater",
            dependencies: [
                .product(name: "DDGError", package: "DDGError"),
                "AppUpdaterShared",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "SparkleAppUpdater",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                "AppUpdaterShared",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "UserScript", package: "UserScript"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
        // MARK: - Tests
        .target(
            name: "AppUpdaterTestHelpers",
            dependencies: [
                "AppUpdaterShared",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
            ],
            path: "Tests/AppUpdaterTestHelpers",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "AppUpdaterSharedTests",
            dependencies: [
                "AppUpdaterShared",
                "AppUpdaterTestHelpers",
                .product(name: "Common", package: "Common"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "Persistence", package: "Persistence"),
            ]
        ),
        .testTarget(
            name: "AppStoreAppUpdaterTests",
            dependencies: [
                "AppStoreAppUpdater",
                "AppUpdaterShared",
                "AppUpdaterTestHelpers",
                .product(name: "Networking", package: "Networking"),
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
            ]
        ),
        .testTarget(
            name: "SparkleAppUpdaterTests",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                "SparkleAppUpdater",
                "AppUpdaterShared",
                "AppUpdaterTestHelpers",
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
    ]
)
