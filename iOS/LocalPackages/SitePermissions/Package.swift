// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
//  Package.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
    name: "SitePermissions",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(
            name: "SitePermissions",
            targets: ["SitePermissions"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-http-structured-headers.git", from: "1.7.0"),
        .package(path: "../DuckUI"),
        .package(path: "../../../SharedPackages/BrowserServicesKit"),
        .package(path: "../../../SharedPackages/UserScript"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKit"),
        .package(path: "../../../SharedPackages/Infrastructure/DesignResourcesKitIcons"),
        .package(path: "../../../SharedPackages/Infrastructure/MetricBuilder"),
        .package(path: "../../../SharedPackages/Infrastructure/SystemFrameworksExtensions"),
        .package(path: "../../../SharedPackages/Persistence"),
        .package(path: "../../../SharedPackages/UIComponents")
    ],
    targets: [
        .target(
            name: "SitePermissions",
            dependencies: [
                .product(name: "RawStructuredFieldValues", package: "swift-http-structured-headers"),
                .product(name: "DuckUI", package: "DuckUI"),
                .product(name: "UserScript", package: "UserScript"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                "DesignResourcesKit",
                .product(name: "DesignResourcesKitIcons", package: "DesignResourcesKitIcons"),
                .product(name: "MetricBuilder", package: "MetricBuilder"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "UIComponents", package: "UIComponents")
            ],
            resources: [
                .copy("PrivacyInfo.xcprivacy")
            ]
        ),
        .testTarget(
            name: "SitePermissionsTests",
            dependencies: [
                "SitePermissions",
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "BrowserServicesKitTestsUtils", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
                .product(name: "Persistence", package: "Persistence")
            ]
        )
    ]
)
