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

final class AIChatTabSwitcherMenusFeatureTests: XCTestCase {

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

    func testLongPressWithEmptySelectionUsesOnlyThePressedWebTab() {
        let page = Tab(uid: "web", link: Link(title: nil, url: URL(string: "https://example.com")!), fireTab: false)
        let home = Tab(uid: "home", fireTab: false)
        let chat = Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false)
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)

        let eligible = feature.eligibleMultiSelection(in: [], contextTabs: [page], isPhone: true, configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["web"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: [], isPhone: true, configuredLimit: 3).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: [], contextTabs: [home], isPhone: true, configuredLimit: 3).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: [], contextTabs: [chat], isPhone: true, configuredLimit: 3).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: [], contextTabs: [page, home], isPhone: true, configuredLimit: 3).isEmpty)
    }

    func testLongPressWithSelectionRequiresThePressedTabToBeSelected() {
        let first = Tab(uid: "first", link: Link(title: nil, url: URL(string: "https://example.com/first")!), fireTab: false)
        let second = Tab(uid: "second", link: Link(title: nil, url: URL(string: "https://example.com/second")!), fireTab: false)
        let flags = MockFeatureFlagger(enabledFeatureFlags: [.aiChatTabSwitcherMenus])
        let feature = AIChatTabSwitcherMenusFeature(featureFlagger: flags)

        let eligible = feature.eligibleMultiSelection(in: [first, second], contextTabs: [second], isPhone: true, configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["first", "second"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: [first], contextTabs: [second], isPhone: true, configuredLimit: 3).isEmpty)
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

        let eligible = feature.eligibleMultiSelection(in: mixedSelection, isPhone: true, configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["web-1", "web-2", "web-3"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: mixedSelection, isPhone: true, configuredLimit: 2).isEmpty)
        let withinLowerLimit = [pages[0], excluded[0], pages[1], excluded[1]]
        XCTAssertEqual(feature.eligibleMultiSelection(in: withinLowerLimit, isPhone: true, configuredLimit: 2).map(\.uid), ["web-1", "web-2"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: pages, isPhone: true, configuredLimit: 3).isEmpty)
        let withinHigherLimit = feature.eligibleMultiSelection(in: pages, isPhone: true, configuredLimit: 4)
        XCTAssertEqual(withinHigherLimit.map(\.uid), ["web-1", "web-2", "web-3", "web-4"])
        XCTAssertTrue(feature.eligibleMultiSelection(in: excluded, isPhone: true, configuredLimit: 3).isEmpty)
        XCTAssertTrue(feature.eligibleMultiSelection(in: mixedSelection, isPhone: false, configuredLimit: 3).isEmpty)
        flags.enabledFeatureFlags = []
        XCTAssertTrue(feature.eligibleMultiSelection(in: mixedSelection, isPhone: true, configuredLimit: 3).isEmpty)
    }
}
