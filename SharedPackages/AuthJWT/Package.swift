// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
//  Package.swift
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
    name: "AuthJWT",
    platforms: [
        .iOS("15.0"),
        .macOS("12.3")
    ],
    products: [
        // Explicitly dynamic, so jwt-kit and its dependencies (swift-crypto, swift-certificates, swift-asn1,
        // swift-log, swift-extras-base64) are linked statically into this one framework.
        .library(name: "AuthJWT", type: .dynamic, targets: ["AuthJWT"]),
    ],
    dependencies: [
        .package(url: "https://github.com/federicocappelli/jwt-kit.git", branch: "lower-macos-12"),
    ],
    targets: [
        .target(
            name: "AuthJWT",
            dependencies: [
                .product(name: "JWTKit", package: "jwt-kit"),
            ]
        ),
    ]
)
