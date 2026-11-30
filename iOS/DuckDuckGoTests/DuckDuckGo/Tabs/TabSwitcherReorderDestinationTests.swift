//
//  TabSwitcherReorderDestinationTests.swift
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

import Testing

@testable import DuckDuckGo

@Suite("Tab switcher reorder destination")
struct TabSwitcherReorderDestinationTests {

    @available(iOS 16, macOS 13, *)
    @Test("A drop on empty space moves the tab to the end", .timeLimit(.minutes(1)))
    func dropWithoutProposedRowMovesToEnd() {
        #expect(TabSwitcherPageViewController.reorderDestinationRow(proposedRow: nil, tabCount: 5) == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A drop on a tab uses the proposed row", .timeLimit(.minutes(1)))
    func dropOnTabUsesProposedRow() {
        #expect(TabSwitcherPageViewController.reorderDestinationRow(proposedRow: 2, tabCount: 5) == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A proposed row past the last tab is clamped to the last tab", .timeLimit(.minutes(1)))
    func proposedRowPastEndIsClamped() {
        #expect(TabSwitcherPageViewController.reorderDestinationRow(proposedRow: 5, tabCount: 5) == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test("There is no destination without tabs", .timeLimit(.minutes(1)))
    func noDestinationWithoutTabs() {
        #expect(TabSwitcherPageViewController.reorderDestinationRow(proposedRow: nil, tabCount: 0) == nil)
    }
}
