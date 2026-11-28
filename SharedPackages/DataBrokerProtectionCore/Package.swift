// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
//  Package.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import Foundation

// DBP_DEBUG_TOOLS gates the email opt-out debug tools. It's on in debug builds and in CI's test build, which sets
// SPM_FORCE_DEBUG but builds packages in release, so the tools' tests still run there. It never touches DEBUG itself.
let debugToolsSettings: [SwiftSetting] = [.define("DBP_DEBUG_TOOLS", .when(configuration: .debug))]
    + (ProcessInfo.processInfo.environment["SPM_FORCE_DEBUG"] == "1" ? [.define("DBP_DEBUG_TOOLS")] : [])

let package = Package(
    name: "DataBrokerProtectionCore",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        .library(
            name: "DataBrokerProtectionCore",
            targets: ["DataBrokerProtectionCore"]),
        .library(
            name: "DataBrokerProtectionDebugServer",
            targets: ["DataBrokerProtectionDebugServer"]),
        .library(name: "DataBrokerProtectionCoreTestsUtils", targets: ["DataBrokerProtectionCoreTestsUtils"]),
    ],
    dependencies: [
        .package(path: "../WideEvent"),
        .package(path: "../Persistence"),
        .package(path: "../PixelKit"),
        .package(path: "../DDGError"),
        .package(path: "../BrowserServicesKit"),
        .package(path: "../Subscription"),
        .package(path: "../SecureStorage"),
        .package(path: "../Networking"),
        .package(path: "../DebugServer"),
        .package(path: "../Infrastructure/SystemFrameworksExtensions"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
        .package(url: "https://github.com/apple/swift-algorithms", exact: "1.2.1"),
        .package(url: "https://github.com/duckduckgo/TrackerRadarKit.git", exact: "4.0.0"),
    ],
    targets: [
        .target(
            name: "DataBrokerProtectionCore",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "DDGError", package: "DDGError"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                "ZIPFoundation",
                .product(name: "Algorithms", package: "swift-algorithms"),
                "TrackerRadarKit",
            ],
            resources: [.copy("BundleResources")],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ] + debugToolsSettings
        ),
        .target(
            name: "DataBrokerProtectionDebugServer",
            dependencies: [
                "DataBrokerProtectionCore",
                .product(name: "DDGError", package: "DDGError"),
                .product(name: "DebugServer", package: "DebugServer"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "DataBrokerProtectionCoreTestsUtils",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                "DataBrokerProtectionCore",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "Algorithms", package: "swift-algorithms"),
            ],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "DataBrokerProtectionCoreTests",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                "DataBrokerProtectionCore",
                "DataBrokerProtectionCoreTestsUtils",
                "DataBrokerProtectionDebugServer",
                "BrowserServicesKit",
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                .product(name: "SecureStorage", package: "SecureStorage"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Algorithms", package: "swift-algorithms"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
            ],
            resources: [
                .copy("BundleResources")
            ],
            swiftSettings: debugToolsSettings
        )
    ]
)
