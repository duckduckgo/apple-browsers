// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
//  Package.swift
//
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
    name: "EventHub",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        .library(
            name: "EventHub",
            targets: ["EventHub"]),
    ],
    dependencies: [
        .package(path: "../Common"),
        .package(path: "../Persistence"),
        .package(path: "../BrowserServicesKit"),
        .package(path: "../UserScript"),
    ],
    targets: [
        .target(
            name: "EventHub",
            dependencies: [
                .product(name: "Common", package: "Common"),
                .product(name: "Persistence", package: "Persistence"),
                .product(name: "UserScript", package: "UserScript"),
                .product(name: "PrivacyConfig", package: "BrowserServicesKit"),
            ]),
        .testTarget(
            name: "EventHubTests",
            dependencies: [
                "EventHub",
                .product(name: "PrivacyConfigTestsUtils", package: "BrowserServicesKit"),
            ],
            swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]
        ),
    ]
)
