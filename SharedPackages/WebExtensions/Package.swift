// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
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
import Foundation

// Xcode maps the macOS app's CI configuration to release for Swift packages. Builds that set this flag
// (CI workflows, verify-macos-browser) keep the DEBUG-only manual extension update testing tools, which the
// app's CI configuration compiles in with WEB_EXTENSION_UPDATE_TESTING.
let forceDebug = ProcessInfo.processInfo.environment["SPM_FORCE_DEBUG"] == "1"

let package = Package(
    name: "WebExtensions",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        .library(
            name: "WebExtensions",
            targets: ["WebExtensions"]
        ),
        .library(
            name: "WebExtensionsTestSupport",
            targets: ["WebExtensionsTestSupport"]
        ),
    ],
    dependencies: [
        .package(path: "../Common"),
        .package(path: "../DDGError"),
        .package(path: "../Persistence"),
        .package(path: "../BrowserServicesKit"),
        .package(path: "../Networking"),
        .package(path: "../Infrastructure/SystemFrameworksExtensions"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
    ],
    targets: [
        .target(
            name: "WebExtensions",
            dependencies: [
                .product(name: "Common", package: "Common"),
                .product(name: "DDGError", package: "DDGError"),
                .product(name: "FoundationExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "CombineExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "ConcurrencyExtensions", package: "SystemFrameworksExtensions"),
                .product(name: "BrowserServicesKit", package: "BrowserServicesKit"),
                .product(name: "Networking", package: "Networking"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
                "ZIPFoundation",
            ],
            resources: [
                .copy("BundledWebExtensions"),
                .copy("Autoconsent/site-buckets.json"),
            ],
            swiftSettings: forceDebug ? [.define("DEBUG")] : []
        ),
        .target(
            name: "WebExtensionsTestSupport",
            dependencies: [
                "WebExtensions",
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "WebExtensionsTests",
            dependencies: [
                "WebExtensions",
                "WebExtensionsTestSupport",
                "ZIPFoundation",
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit")
            ]
        ),
    ]
)
