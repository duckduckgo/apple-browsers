// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "BrowserPrivacy",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "EmbeddedPrivacyConfiguration", targets: ["EmbeddedPrivacyConfiguration"]),
        .library(name: "BrowserPrivacy", targets: ["BrowserPrivacy"])
    ],
    dependencies: [
        .package(path: "../AIChatShare"),
        .package(path: "../AppEnvironment"),
        .package(path: "../AppTelemetry"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Common"),
        .package(path: "../InstallStatistics"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(url: "https://github.com/duckduckgo/TrackerRadarKit.git", exact: "4.0.0"),
        .package(path: "../../../SharedPackages/UserScript")
    ],
    targets: [
        .target(
            name: "EmbeddedPrivacyConfiguration",
            dependencies: [
                .product(name: "Configuration", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit")
            ],
            resources: [
                .process("ios-config.json")
            ]
        ),
        .target(
            name: "BrowserPrivacy",
            dependencies: [
                .product(name: "AIChatShare", package: "AIChatShare"),
                .product(name: "AppEnvironment", package: "AppEnvironment"),
                .product(name: "AppExtensionTelemetry", package: "AppTelemetry"),
                .product(name: "AppTelemetry", package: "AppTelemetry"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "Configuration", package: "BrowserServicesKit"),
                .product(name: "ContentBlocking", package: "BrowserServicesKit"),
                "EmbeddedPrivacyConfiguration",
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "InstallStatistics", package: "InstallStatistics"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PixelExperimentKit", package: "BrowserServicesKit"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "RemoteMessaging", package: "BrowserServicesKit"),
                .product(name: "TrackerRadarKit", package: "TrackerRadarKit"),
                .product(name: "UserScript", package: "UserScript")
            ],
            resources: [
                .process("ContentBlocker/Domain/trackerData.json"),
                .process("SmarterEncryption/Resources"),
                .process("Javascript/contentblocking/login-form-detection.js")
            ]
        )
    ]
)
