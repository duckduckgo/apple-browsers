// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AppStatistics",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "AppStatistics", targets: ["AppStatistics"])
    ],
    dependencies: [
        .package(path: "../AppEnvironment"),
        .package(path: "../AppRouting"),
        .package(path: "../AppTelemetry"),
        .package(path: "../BrowserPrivacy"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../FeatureFlags-iOS"),
        .package(path: "../InstallStatistics"),
        .package(path: "../../../SharedPackages/Networking"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../../../SharedPackages/URLPredictor")
    ],
    targets: [
        .target(
            name: "AppStatistics",
            dependencies: [
                .product(name: "AppEnvironment", package: "AppEnvironment"),
                .product(name: "AppExtensionTelemetry", package: "AppTelemetry"),
                .product(name: "AppRouting", package: "AppRouting"),
                .product(name: "AppTelemetry", package: "AppTelemetry"),
                .product(name: "BrowserPrivacy", package: "BrowserPrivacy"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FeatureFlags-iOS", package: "FeatureFlags-iOS"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "InstallStatistics", package: "InstallStatistics"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelExperimentKit", package: "BrowserServicesKit"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "URLPredictor", package: "URLPredictor")
            ]
        )
    ]
)
