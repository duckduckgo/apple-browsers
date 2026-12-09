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

let package = Package(
    name: "AIChat",
    defaultLocalization: "en",
    platforms: [
        .iOS("16.0"),
        .macOS("12.3")
    ],
    products: [
        .library(
            name: "AIChat",
            targets: ["AIChat"]
        ),
        .library(
            name: "AIChatTestingUtilities",
            targets: ["AIChatTestingUtilities"]
        ),
        .library(
            name: "AIChatDebugServer",
            targets: ["AIChatDebugServer"]
        ),
    ],
    dependencies: [
        .package(path: "../Infrastructure/DesignResourcesKit"),
        .package(path: "../Infrastructure/DesignResourcesKitIcons"),
        .package(path: "../DDGError"),
        .package(path: "../Common"),
        .package(path: "../Persistence"),
        .package(path: "../BrowserServicesKit"),
        .package(path: "../Subscription"),
        .package(path: "../SecureStorage"),
        .package(path: "../UserScript"),
        .package(path: "../Networking"),
        .package(path: "../Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../DebugServer"),
        .package(path: "../LlamaRuntime"),
        .package(url: "https://github.com/duckduckgo/sync_crypto", exact: "0.7.0")
    ],
    targets: [
        .target(
            name: "AIChat",
            dependencies: [
                .product(name: "DDGError", package: "DDGError"),
                "DesignResourcesKit",
                "DesignResourcesKitIcons",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Common", package: "Common"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "DDGSync", package: "BrowserServicesKit"),
                .product(name: "History", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "SecureStorage", package: "SecureStorage"),
                .product(name: "UserScript", package: "UserScript"),
                .product(name: "DuckAiDataStore", package: "BrowserServicesKit"),
                .product(name: "WKAbstractions", package: "BrowserServicesKit"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "DDGSyncCrypto", package: "sync_crypto"),
                .product(name: "LlamaRuntime", package: "LlamaRuntime")
            ],
            resources: [
                .process("Resources"),
                // Copied rather than processed: every skill's file is named SKILL.md, and processing flattens folders.
                .copy("Shared/Skills/Bundled")
            ]
        ),
        .target(
            name: "AIChatTestingUtilities",
            dependencies: [
                "AIChat"
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .target(
            name: "AIChatDebugServer",
            dependencies: [
                "AIChat",
                "DebugServer",
                .product(name: "DuckAiDataStore", package: "BrowserServicesKit"),
            ]
        ),
        .testTarget(
            name: "AIChatTests",
            dependencies: [
                "AIChat",
                "AIChatTestingUtilities",
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
                .product(name: "SecureStorage", package: "SecureStorage"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "WKAbstractions", package: "BrowserServicesKit"),
                .product(name: "LlamaRuntime", package: "LlamaRuntime")
            ]
        )
    ]
)
