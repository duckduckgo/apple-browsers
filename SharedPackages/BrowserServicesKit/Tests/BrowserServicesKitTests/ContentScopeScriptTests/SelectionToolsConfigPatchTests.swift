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

import Foundation
import Testing
@testable import BrowserServicesKit

struct SelectionToolsConfigPatchTests {

    private struct Generator: CustomisedPrivacyConfigurationJSONGenerating {
        let privacyConfiguration: Data?
    }

    private static func config(_ selectionTools: [String: Any]?, other: [String: Any] = ["state": "enabled"]) -> Data {
        var features: [String: Any] = ["other": other]
        features["selectionTools"] = selectionTools
        return try! JSONSerialization.data(withJSONObject: ["version": 1, "features": features])
    }

    private static func patched(_ config: Data, _ availability: SelectionToolsAvailability) throws -> [String: Any] {
        let patch = SelectionToolsConfigPatch(base: Generator(privacyConfiguration: config), availability: { availability })
        let patched = try #require(patch.privacyConfiguration)
        return try #require(try JSONSerialization.jsonObject(with: patched) as? [String: Any])
    }

    private static func entry(_ root: [String: Any]) throws -> [String: Any] {
        try #require((root["features"] as? [String: Any])?["selectionTools"] as? [String: Any])
    }

    // The page runs the feature when the config has no entry for it, and a remote "disabled" wins over the user.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (nil, SelectionToolsAvailability.toolbar, "enabled"),
        (nil, .contextMenuOnly, "enabled"),
        (nil, .unavailable, "disabled"),
        ("enabled", .unavailable, "disabled"),
        ("disabled", .toolbar, "disabled"),
        ("internal", .toolbar, "internal"),
    ] as [(String?, SelectionToolsAvailability, String)])
    func writesTheState_NeverTurningTheFeatureOn(_ remoteState: String?, _ availability: SelectionToolsAvailability, _ expected: String) throws {
        let remote: [String: Any]? = remoteState.map { ["state": $0] }

        let state = try Self.entry(Self.patched(Self.config(remote), availability))["state"] as? String

        #expect(state == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [SelectionToolsAvailability.toolbar, .contextMenuOnly, .unavailable])
    func mergesShowToolbarIntoTheRemoteSettings(_ availability: SelectionToolsAvailability) throws {
        let remote: [String: Any] = ["state": "enabled", "settings": ["maxVisibleActions": 4, "minChars": 3, "showToolbar": true]]

        let settings = try #require(try Self.entry(Self.patched(Self.config(remote), availability))["settings"] as? [String: Any])

        #expect(settings["maxVisibleActions"] as? Int == 4)
        #expect(settings["minChars"] as? Int == 3)
        #expect(settings["showToolbar"] as? Bool == (availability == .toolbar))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func exceptsDuckDuckGosOwnSites_KeepingTheRemoteOnesWithoutDuplicates() throws {
        let remote: [String: Any] = ["state": "enabled", "exceptions": [["domain": "example.com", "reason": "broken"], ["domain": "Duck.ai"]]]

        let exceptions = try #require(try Self.entry(Self.patched(Self.config(remote), .toolbar))["exceptions"] as? [[String: Any]])

        #expect(exceptions.compactMap { $0["domain"] as? String } == ["example.com", "Duck.ai", "duckduckgo.com"])
        #expect(exceptions.first?["reason"] as? String == "broken")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leavesEverythingElseAlone() throws {
        let other: [String: Any] = ["state": "disabled", "exceptions": [["domain": "a.com"]], "settings": ["key": "value"]]

        let root = try Self.patched(Self.config(nil, other: other), .unavailable)

        #expect(root["version"] as? Int == 1)
        #expect(NSDictionary(dictionary: try #require((root["features"] as? [String: Any])?["other"] as? [String: Any])).isEqual(to: other))
    }

    // Asked again for the same config, it answers with what it patched: every tab builds its own user scripts.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func patchesForTheAvailabilityItIsAskedFor() throws {
        let config = Self.config(nil)

        #expect(try Self.entry(Self.patched(config, .toolbar))["state"] as? String == "enabled")
        #expect(try Self.entry(Self.patched(config, .unavailable))["state"] as? String == "disabled")
        #expect(try Self.entry(Self.patched(config, .toolbar))["state"] as? String == "enabled")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func passesOnAMissingConfig() {
        #expect(SelectionToolsConfigPatch(base: Generator(privacyConfiguration: nil), availability: { .toolbar }).privacyConfiguration == nil)
    }

    // The page only hears whether it reports at all and whether it reports for the toolbar.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (SelectionToolsAvailability.unavailable, #"{"enabled":false,"showToolbar":false}"#),
        (.contextMenuOnly, #"{"enabled":true,"showToolbar":false}"#),
        (.toolbar, #"{"enabled":true,"showToolbar":true}"#),
    ])
    func tellsThePageOnlyWhetherItRunsAndShowsTheToolbar(_ availability: SelectionToolsAvailability, _ expected: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        #expect(String(decoding: try encoder.encode(availability.pageConfig), as: UTF8.self) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("https://duck.ai/chat", true),
        ("https://DUCK.AI/", true),
        ("https://duckduckgo.com/?q=ducks", true),
        ("https://spreadprivacy.duckduckgo.com/", true),
        ("https://notduckduckgo.com/", false),
        ("https://example.com/duck.ai", false),
    ])
    func recognizesDuckDuckGosOwnSitesWithTheirSubdomains(_ url: String, _ expected: Bool) {
        #expect(SelectionToolsOwnSites.contains(URL(string: url)) == expected)
    }
}
