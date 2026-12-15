// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "VPN",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        .library(name: "VPN", targets: ["VPN"]),
        .library(name: "VPNTestUtils", targets: ["VPNTestUtils"]),
        .library(name: "VPNDebug", targets: ["VPNDebug"]),
    ],
    dependencies: [
        .package(path: "../WideEvent"),
        .package(path: "../Common"),
        .package(path: "../Persistence"),
        .package(path: "../PixelKit"),
        .package(path: "../BrowserServicesKit"),
        .package(path: "../Subscription"),
        .package(path: "../Networking"),
        .package(path: "../Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../DuckWireGuard"),
    ],
    targets: [
        .target(
            name: "VPN",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                .target(name: "WireGuardC"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "PixelKit", package: "PixelKit")
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        .target(name: "WireGuardC"),

        .target(
            name: "VPNDebug",
            dependencies: [
                "VPN",
                .product(name: "DuckWireGuard", package: "DuckWireGuard")
            ],
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),

        .testTarget(
            name: "VPNDebugTests",
            dependencies: ["VPNDebug", "VPN", .product(name: "DuckWireGuard", package: "DuckWireGuard")],
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),

        .target(
            name: "VPNTestUtils",
            dependencies: [
                "VPN",
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),

        .testTarget(
            name: "VPNTests",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                "VPN",
                "VPNTestUtils",
                .product(name: "Networking", package: "Networking"),
            ],
            resources: [
                .copy("Resources/servers-original-endpoint.json"),
                .copy("Resources/servers-updated-endpoint.json"),
                .copy("Resources/locations-endpoint.json")
            ]
        ),

    ]
)
