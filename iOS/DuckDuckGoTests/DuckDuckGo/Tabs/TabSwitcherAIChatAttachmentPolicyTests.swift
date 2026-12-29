//
//  TabSwitcherAIChatAttachmentPolicyTests.swift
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

import AppStatistics
import XCTest
@testable import DuckDuckGo

final class TabSwitcherAIChatAttachmentPolicyTests: XCTestCase {

    func testOnlyWebPagesAreEligible() {
        let tabs = [
            Tab(uid: "web", link: Link(title: nil, url: URL(string: "https://example.com")!), fireTab: false),
            Tab(uid: "home", fireTab: false),
            Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false),
        ]

        XCTAssertEqual(TabSwitcherAIChatAttachmentPolicy.eligibleTabs(in: tabs).map(\.uid), ["web"])
    }

    func testLongPressWithEmptySelectionUsesOnlyThePressedWebTab() {
        let page = Tab(uid: "web", link: Link(title: nil, url: URL(string: "https://example.com")!), fireTab: false)
        let home = Tab(uid: "home", fireTab: false)
        let chat = Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false)

        let eligible = TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [], contextTabs: [page], configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["web"])
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [], configuredLimit: 3).isEmpty)
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [], contextTabs: [home], configuredLimit: 3).isEmpty)
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [], contextTabs: [chat], configuredLimit: 3).isEmpty)
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [], contextTabs: [page, home], configuredLimit: 3).isEmpty)
    }

    func testLongPressWithSelectionRequiresThePressedTabToBeSelected() {
        let first = Tab(uid: "first", link: Link(title: nil, url: URL(string: "https://example.com/first")!), fireTab: false)
        let second = Tab(uid: "second", link: Link(title: nil, url: URL(string: "https://example.com/second")!), fireTab: false)

        let eligible = TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [first, second], contextTabs: [second], configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["first", "second"])
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: [first], contextTabs: [second], configuredLimit: 3).isEmpty)
    }

    func testMultiSelectionCountsOnlyEligibleTabs() {
        let pages = (1...4).map { index in
            Tab(uid: "web-\(index)", link: Link(title: nil, url: URL(string: "https://example.com/\(index)")!), fireTab: false)
        }
        let excluded = [
            Tab(uid: "home", fireTab: false),
            Tab(uid: "chat", link: Link(title: nil, url: URL(string: "https://duck.ai")!), fireTab: false),
        ]
        let mixedSelection = [pages[0], excluded[0], pages[1], excluded[1], pages[2]]

        let eligible = TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: mixedSelection, configuredLimit: 3)
        XCTAssertEqual(eligible.map(\.uid), ["web-1", "web-2", "web-3"])
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: mixedSelection, configuredLimit: 2).isEmpty)
        let withinLowerLimit = [pages[0], excluded[0], pages[1], excluded[1]]
        XCTAssertEqual(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: withinLowerLimit, configuredLimit: 2).map(\.uid), ["web-1", "web-2"])
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: pages, configuredLimit: 3).isEmpty)
        let withinHigherLimit = TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: pages, configuredLimit: 4)
        XCTAssertEqual(withinHigherLimit.map(\.uid), ["web-1", "web-2", "web-3", "web-4"])
        XCTAssertTrue(TabSwitcherAIChatAttachmentPolicy.eligibleMultiSelection(in: excluded, configuredLimit: 3).isEmpty)
    }
}
