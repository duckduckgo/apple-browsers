// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SubscriptionUI",
    defaultLocalization: "en",
    platforms: [ .macOS("12.3") ],
    products: [
        .library(
            name: "SubscriptionUI",
            targets: ["SubscriptionUI"]),
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/WideEvent"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Subscription"),
        .package(path: "../../../SharedPackages/Networking"),
        .package(path: "../PreferencesUI-macOS"),
        .package(path: "../SwiftUIExtensions"),
        .package(path: "../FeatureFlags-macOS")
    ],
    targets: [
        .target(
            name: "SubscriptionUI",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "PreferencesUI-macOS", package: "PreferencesUI-macOS"),
                .product(name: "SwiftUIExtensions", package: "SwiftUIExtensions"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS")
            ],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "SubscriptionUITests",
            dependencies: ["SubscriptionUI"],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
    ]
)
