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

    func testMultiSelectionCountsOnlyEligibleTabsOnPhone() {
        let pages = (1...4).map { index in
            Tab(uid: "web-\(index)", link: Link(title: nil, url: URL(string: "https://example.com/\(index)")!), fireTab: false)
        }
        let excluded = [
            Tab(uid: "home", fireTab: false),
            Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false),
        ]
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)
        let mixedSelection = [pages[0], excluded[0], pages[1], excluded[1], pages[2]]

        XCTAssertEqual(feature.eligibleMultiSelection(in: mixedSelection, isPhone: true).map(\.uid), ["web-1", "web-2", "web-3"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: pages, isPhone: true).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: excluded, isPhone: true).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: mixedSelection, isPhone: false).isEmpty)
        flags.enabledFeatureFlags = []
        XCTAssertTrue(feature.eligibleMultiSelection(in: mixedSelection, isPhone: true).isEmpty)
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
