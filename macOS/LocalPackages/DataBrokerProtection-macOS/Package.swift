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
    name: "DataBrokerProtection-macOS",
    defaultLocalization: "en",
    platforms: [ .macOS("12.3") ],
    products: [
        .library(
            name: "DataBrokerProtection-macOS",
            targets: ["DataBrokerProtection-macOS"])
    ],
    dependencies: [
        .package(path: "../../../SharedPackages/WideEvent"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/PixelKit"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/Subscription"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../../../SharedPackages/DataBrokerProtectionCore"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKit"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKitIcons"),
        .package(path: "../../../SharedPackages/UIComponents"),
        .package(path: "../SwiftUIExtensions"),
        .package(path: "../AppKitExtensions"),
        .package(path: "../XPCHelper"),
        .package(path: "../Freemium"),
        .package(path: "../NetworkProtectionMac"),
        .package(path: "../FeatureFlags-macOS"),
        .package(path: "../../../SharedPackages/VPN"),
        .package(path: "../LoginItems"),
    ],
    targets: [
        .target(
            name: "DataBrokerProtection-macOS",
            dependencies: [
                .product(name: "WideEvent", package: "WideEvent"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "DataBrokerProtectionCore", package: "DataBrokerProtectionCore"),
                .product(name: "DataBrokerProtectionDebugServer", package: "DataBrokerProtectionCore"),
                .product(name: "DesignResourcesKit", package: "DesignResourcesKit"),
                .product(name: "DesignResourcesKitIcons", package: "DesignResourcesKitIcons"),
                .product(name: "SwiftUIExtensions", package: "SwiftUIExtensions"),
                .product(name: "UIComponents", package: "UIComponents"),
                .product(name: "AppKitExtensions", package: "AppKitExtensions"),
                .byName(name: "XPCHelper"),
                .product(name: "PixelKit", package: "PixelKit"),
                .product(name: "Configuration", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
                .product(name: "Freemium", package: "Freemium"),
                .product(name: "VPN", package: "VPN"),
                .product(name: "NetworkProtectionIPC", package: "NetworkProtectionMac"),
                .product(name: "NetworkProtectionProxy", package: "NetworkProtectionMac"),
                .product(name: "LoginItems", package: "LoginItems"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
            ],
            resources: [.process("Resources")],
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "DataBrokerProtection-macOSTests",
            dependencies: [
                "DataBrokerProtection-macOS",
                "DataBrokerProtectionCore",
                .product(name: "DataBrokerProtectionCoreTestsUtils", package: "DataBrokerProtectionCore"),
                "BrowserServicesKit",
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                "Freemium",
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "Subscription", package: "Subscription"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
                .product(name: "FeatureFlags-macOS", package: "FeatureFlags-macOS"),
            ]
        )
    ]
)
