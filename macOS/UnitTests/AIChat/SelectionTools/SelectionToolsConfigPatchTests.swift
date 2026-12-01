//
//  SelectionToolsConfigPatchTests.swift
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

import BrowserServicesKit
import Foundation
import Testing
@testable import DuckDuckGo_Privacy_Browser

/// The patch's rules are tested in BrowserServicesKit. This checks it against the config this app ships with.
@Suite("Selection tools config patch on the macOS config")
struct SelectionToolsConfigPatchTests {

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func patchesTheEmbeddedConfig_WhateverItHolds() throws {
        let embedded = AppPrivacyConfigurationDataProvider().embeddedData
        let original = try #require(try JSONSerialization.jsonObject(with: embedded) as? [String: Any])

        let patched = try #require(SelectionToolsConfigPatch.apply(to: embedded, availability: .unavailable))

        let root = try #require(try JSONSerialization.jsonObject(with: patched) as? [String: Any])
        let features = try #require(root["features"] as? [String: Any])
        let originalFeatures = try #require(original["features"] as? [String: Any])
        let entry = try #require(features["selectionTools"] as? [String: Any])
        let exceptions = entry["exceptions"] as? [[String: Any]] ?? []
        let exceptedDomains = Set(exceptions.compactMap { ($0["domain"] as? String)?.lowercased() })
        #expect(Set(features.keys) == Set(originalFeatures.keys).union(["selectionTools"]))
        #expect(entry["state"] as? String == "disabled")
        #expect((entry["settings"] as? [String: Any])?["showToolbar"] as? Bool == false)
        #expect(exceptedDomains.isSuperset(of: ["duckduckgo.com", "duck.ai"]))
    }
}
