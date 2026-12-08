//
//  ScriptletConfigProviderTests.swift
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

import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest
@testable import WebExtensions

@available(macOS 15.4, iOS 18.4, *)
final class ScriptletConfigProviderTests: XCTestCase {

    private var privacyConfig: MockPrivacyConfiguration!
    private var provider: ScriptletConfigProvider!

    override func setUp() {
        super.setUp()
        privacyConfig = MockPrivacyConfiguration()
        provider = ScriptletConfigProvider(privacyConfigManager: MockPrivacyConfigurationManager(privacyConfig: privacyConfig))
    }

    override func tearDown() {
        provider = nil
        privacyConfig = nil
        super.tearDown()
    }

    // MARK: - Web scriptlets

    func testWhenWebScriptletsFeatureIsDisabledThenThereIsNoManifest() {
        privacyConfig.featureSettings = webScriptletsSettings(rules: [])
        privacyConfig.isFeatureEnabledCheck = { feature, _ in feature != .webScriptlets }

        XCTAssertNil(provider.currentManifest(for: .webScriptlets))
    }

    func testWhenWebScriptletsFeatureIsEnabledThenManifestHasTheBundleAndSerialisedRules() throws {
        privacyConfig.featureSettings = webScriptletsSettings(rules: [
            ["scriptlet": "exampleFix", "args": ["x", 1] as [Any], "domains": ["*"], "excludeDomains": ["example.com"]]
        ])
        privacyConfig.isFeatureEnabledCheck = { _, _ in true }

        let manifest = try XCTUnwrap(provider.currentManifest(for: .webScriptlets))

        XCTAssertEqual(manifest.version, "2026.12.8")
        XCTAssertEqual(manifest.scriptlets.map(\.name), ["web-scriptlets/main/scriptlets.js"])
        XCTAssertEqual(manifest.rulesJSON, #"[{"args":["x",1],"domains":["*"],"excludeDomains":["example.com"],"scriptlet":"exampleFix"}]"#)
    }

    func testWhenWebScriptletsRulesAreMissingThenRulesJSONIsAnEmptyArray() throws {
        privacyConfig.featureSettings = webScriptletsSettings(rules: nil)
        privacyConfig.isFeatureEnabledCheck = { _, _ in true }

        let manifest = try XCTUnwrap(provider.currentManifest(for: .webScriptlets))

        XCTAssertEqual(manifest.rulesJSON, "[]")
    }

    func testWhenWebScriptletsRulesAreNotAnArrayThenRulesJSONIsAnEmptyArray() {
        XCTAssertEqual(ScriptletConfigProvider.rulesJSON(from: ["scriptlet": "exampleFix"]), "[]")
    }

    func testWhenWebScriptletsHasOnlyOtherScriptletKeysThenThereIsNoManifest() {
        privacyConfig.featureSettings = [
            "version": "2026.12.8",
            "scriptlets": ["other/scriptlets.js": ["url": "https://example.com/a.js", "signature": "sig"]]
        ]
        privacyConfig.isFeatureEnabledCheck = { _, _ in true }

        XCTAssertNil(provider.currentManifest(for: .webScriptlets))
    }

    // MARK: - Ad blocking

    func testWhenAdBlockingManifestIsReadThenItHasNoRulesAndIgnoresFeatureState() throws {
        privacyConfig.featureSettings = [
            "version": "1.0",
            "scriptlets": ["scriptlets/main/ublock-filters.js": ["url": "https://example.com/a.js", "signature": "sig"]],
            "rules": [["scriptlet": "exampleFix", "domains": ["*"]]] as [[String: Any]]
        ]
        privacyConfig.isFeatureEnabledCheck = { _, _ in false }

        let manifest = try XCTUnwrap(provider.currentManifest(for: .adBlockingExtension))

        XCTAssertEqual(manifest.scriptlets.map(\.name), ["scriptlets/main/ublock-filters.js"])
        XCTAssertNil(manifest.rulesJSON)
    }

    // MARK: - Helpers

    private func webScriptletsSettings(rules: [[String: Any]]?) -> [String: Any] {
        var settings: [String: Any] = [
            "version": "2026.12.8",
            "scriptlets": [
                "web-scriptlets/main/scriptlets.js": ["url": "https://example.com/scriptlets.js", "signature": "sig"],
                "web-scriptlets/main/ignored.js": ["url": "https://example.com/ignored.js", "signature": "sig"]
            ]
        ]
        if let rules {
            settings["rules"] = rules
        }
        return settings
    }
}
