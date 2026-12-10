//
//  Bundle+AIChat.swift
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

import Foundation

private final class AIChatBundleFinder {}

extension Bundle {

    /// AIChat's resource bundle. Use it instead of `Bundle.module`, which traps in this package's tests on the iOS
    /// simulator: there Xcode loads AIChat as a dynamic framework from `PackageFrameworks`, and puts the resource
    /// bundle next to that folder rather than in the framework or the test runner.
    static let aiChat: Bundle = {
        let name = "AIChat_AIChat.bundle"
        let frameworkFolder = Bundle(for: AIChatBundleFinder.self).bundleURL.deletingLastPathComponent()
        let candidates = [Bundle.main.resourceURL, frameworkFolder.deletingLastPathComponent()]
        for candidate in candidates {
            if let bundle = candidate.flatMap({ Bundle(url: $0.appendingPathComponent(name)) }) {
                return bundle
            }
        }
        return .module
    }()
}
