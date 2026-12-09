//
//  AIChatTabSwitcherMenusFeatureTests.swift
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

import XCTest
@testable import DuckDuckGo
import Core
import FeatureFlags_iOS
import PrivacyConfig

final class AIChatTabSwitcherMenusFeatureTests: XCTestCase {

    func testFlagDefaultsToOffAndCanBeReleasedRemotely() {
        let flag = FeatureFlag.aiChatTabSwitcherMenus
        guard case let .remoteReleasable(subfeature) = flag.source else {
            return XCTFail("Expected a remote-releasable flag")
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .tabSwitcherMenus)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "tabSwitcherMenus")
        guard case .disabled = flag.defaultValue else {
            return XCTFail("Expected a disabled default")
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testOnlyWebPagesAreEligibleWhenTheFlagIsOn() {
        let tabs = [
            Tab(uid: "web", link: Link(title: nil, url: URL(string: "https://example.com")!), fireTab: false),
            Tab(uid: "home", fireTab: false),
            Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false),
        ]
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)

        XCTAssertEqual(feature.eligibleTabs(in: tabs).map(\.uid), ["web"])
        flags.enabledFeatureFlags = []
        XCTAssertTrue(feature.eligibleTabs(in: tabs).isEmpty)
    }

    func testAvailabilityReadsTheCurrentFlagState() {
        let flags = MockFeatureFlagger(enabledFeatureFlags: [])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)

        XCTAssertFalse(feature.isAvailable)
        flags.enabledFeatureFlags = [.aiChatTabSwitcherMenus]
        XCTAssertTrue(feature.isAvailable)
        flags.enabledFeatureFlags = []
        XCTAssertFalse(feature.isAvailable)
    }
}
