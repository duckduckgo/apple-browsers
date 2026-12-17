//
//  AIChatImportFlagTests.swift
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

import AppKit
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Duck.ai chat import flag")
struct AIChatImportFlagTests {

    private let flag = FeatureFlag.aiChatImport

    // Remote entry `aiChat` → `chatImport`. No entry means the internal-only default applies.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (nil, true, false),
        ("enabled", true, true),
        ("disabled", false, false)
    ] as [(String?, Bool, Bool)])
    func followsTheRemoteEntry_AndIsOnForInternalUsersWithoutOne(remoteState: String?, isOnForInternalUsers: Bool, isOnForEveryoneElse: Bool) throws {
        guard case .remoteReleasable(let subfeature) = flag.source, case .internalOnly = flag.defaultValue else {
            Issue.record("The flag must be remotely releasable and on by default for internal users only")
            return
        }
        let entry = remoteState.map { #", "features": { "chatImport": { "state": "\#($0)" } }"# } ?? ""
        let json = #"{ "features": { "aiChat": { "state": "enabled", "exceptions": []\#(entry) } }, "unprotectedTemporary": [] }"#
        let config = AppPrivacyConfiguration(data: try PrivacyConfigurationData(data: Data(json.utf8)),
                                             identifier: "",
                                             localProtection: MockDomainsProtectionStore(),
                                             internalUserDecider: DefaultInternalUserDecider(store: InternalUserDeciderStoreMock()))

        // DefaultFeatureFlagger can't run in unit tests; it passes `isInternalUser` as the default for `.internalOnly` flags.
        #expect(config.isSubfeatureEnabled(subfeature, defaultValue: true) == isOnForInternalUsers)
        #expect(config.isSubfeatureEnabled(subfeature, defaultValue: false) == isOnForEveryoneElse)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func debugMenuTurnsItOffForAnInternalUser_AndTheOverrideSurvivesARelaunch() throws {
        let suiteName = "AIChatImportFlagTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let flagger = makeFlagger(defaults: defaults)
        let overrides = try #require(flagger.localOverrides)
        let menu = FeatureFlagOverridesMenu(featureFlagOverrides: flagger)
        menu.update()

        let category = try #require(menu.items.first { ($0.representedObject as? FeatureFlagCategory) == .duckAI })
        let item = try #require(category.submenu?.items.first { ($0.representedObject as? FeatureFlag) == flag })
        #expect(overrides.override(for: flag) == nil)

        let index = try #require(category.submenu?.index(of: item))
        category.submenu?.performActionForItem(at: index)

        #expect(overrides.override(for: flag) == false)
        let relaunched = makeFlagger(defaults: defaults)
        #expect(relaunched.localOverrides?.override(for: flag) == false)
    }

    private func makeFlagger(defaults: UserDefaults) -> MockFeatureFlagger {
        // MockFeatureFlagger ignores `.internalOnly`, so stub the state an internal user starts in.
        let flagger = MockFeatureFlagger(internalUserDecider: PrivacyConfig.MockInternalUserDecider(isInternalUser: true),
                                         featuresStub: [flag.rawValue: true])
        let overrides = FeatureFlagLocalOverrides(keyValueStore: defaults,
                                                  actionHandler: FeatureFlagOverridesPublishingHandler<FeatureFlag>())
        overrides.featureFlagger = flagger
        flagger.localOverrides = overrides
        return flagger
    }
}
