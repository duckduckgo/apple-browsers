// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
//  Package.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import PackageDescription

let package = Package(
    name: "NetworkProtectionMac",
    defaultLocalization: "en",
    platforms: [
        .macOS("12.3")
    ],
    products: [
        .library(name: "NetworkProtectionIPC", targets: ["NetworkProtectionIPC"]),
        .library(name: "NetworkProtectionProxy", targets: ["NetworkProtectionProxy"]),
        .library(name: "NetworkProtectionUI", targets: ["NetworkProtectionUI"]),
        .library(name: "VPNAppLauncher", targets: ["VPNAppLauncher"]),
        .library(name: "VPNAppState", targets: ["VPNAppState"]),
        .library(name: "VPNNotifications", targets: ["VPNNotifications"]),
    ],
    dependencies: [
        .package(url: "https://github.com/airbnb/lottie-spm", exact: "4.6.1"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKit"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKitIcons"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../AppInfoRetriever"),
        .package(path: "../AppLauncher"),
        .package(path: "../UDSHelper"),
        .package(path: "../XPCHelper"),
        .package(path: "../SwiftUIExtensions"),
        .package(path: "../LoginItems"),
        .package(path: "../SystemExtensionManager"),
        .package(path: "../../../SharedPackages/VPN"),
    ],
    targets: [

        .target(
            name: "VPNAppState",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("DEBUG", .when(configuration: .debug))
            ]),

        // MARK: - NetworkProtectionIPC

        .target(
            name: "NetworkProtectionIPC",
            dependencies: [
                .product(name: "VPN", package: "VPN"),
                .product(name: "XPCHelper", package: "XPCHelper"),
                .product(name: "UDSHelper", package: "UDSHelper"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        // MARK: - NetworkProtectionProxy

        .target(
            name: "NetworkProtectionProxy",
            dependencies: [
                "AppInfoRetriever",
                "VPNAppState",
                .product(name: "VPN", package: "VPN"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        // MARK: - VPNAppLauncher

        .target(
            name: "VPNAppLauncher",
            dependencies: [
                "NetworkProtectionUI",
                .product(name: "AppLauncher", package: "AppLauncher"),
                .product(name: "VPN", package: "VPN"),
                .product(name: "PixelKit", package: "PixelKit"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        .target(
            name: "VPNNotifications",
            dependencies: [
                "VPNAppLauncher",
                .product(name: "AppLauncher", package: "AppLauncher"),
                .product(name: "VPN", package: "VPN"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        // MARK: - VPNPixels

        .target(
            name: "VPNPixels",
            dependencies: [
                .product(name: "PixelKit", package: "PixelKit"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        // MARK: - NetworkProtectionUI

        .target(
            name: "NetworkProtectionUI",
            dependencies: [
                "NetworkProtectionProxy",
                "VPNAppState",
                "VPNPixels",
                .product(name: "VPN", package: "VPN"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "DesignResourcesKit", package: "DesignResourcesKit"),
                .product(name: "DesignResourcesKitIcons", package: "DesignResourcesKitIcons"),
                .product(name: "SwiftUIExtensions", package: "SwiftUIExtensions"),
                .product(name: "LoginItems", package: "LoginItems"),
                .product(name: "SystemExtensionManager", package: "SystemExtensionManager"),
                .product(name: "Lottie", package: "lottie-spm"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
            ],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),

        .testTarget(
            name: "NetworkProtectionUITests",
            dependencies: [
                "NetworkProtectionUI",
                .product(name: "VPNTestUtils", package: "VPN"),
                .product(name: "LoginItems", package: "LoginItems"),
                .product(name: "PixelKit", package: "PixelKit"),
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
    ]
)
