//
//  TabSidebarToolbarOverflowTests.swift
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
import CoreGraphics
@testable import DuckDuckGo

@Suite("Tab sidebar toolbar overflow")
struct TabSidebarToolbarOverflowTests {

    /// Each side starts with 100pt that can't move (margin, Back or Bookmarks and the browsing menu, the gap to the
    /// field). Forward, Reload and Fire are 44pt, the Duck.ai chip 100pt, each with a 10pt gap; More is 44pt.
    /// Inline, the buttons take 100 + 54 + 54 on the leading side and 100 + 54 + 110 on the trailing side: 472pt.
    private func overflow(row: CGFloat,
                          controls: [TabSidebarToolbarControl] = TabSidebarToolbarControl.allCases) -> TabSidebarToolbarOverflow {
        TabSidebarToolbarOverflow(rowWidth: row,
                                  leadingFixedWidth: 100,
                                  trailingFixedWidth: 100,
                                  controlWidths: Dictionary(uniqueKeysWithValues: controls.map { ($0, $0 == .duckAI ? 100 : 44) }),
                                  buttonSpacing: 10,
                                  moreButtonWidth: 44,
                                  minimumFieldWidth: 280)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Everything stays inline when the field keeps its minimum", .timeLimit(.minutes(1)))
    func allFit() {
        let result = overflow(row: 280 + 472)

        #expect(result.overflowed.isEmpty)
        #expect(!result.showsMoreButton)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Controls leave in priority order, More's own width counted", .timeLimit(.minutes(1)))
    func priorityOrder() {
        // 1pt short: Forward leaves (-54) but More takes its place (+54): Duck.ai leaves too.
        #expect(overflow(row: 280 + 472 - 1).overflowed == [.duckAI, .forward])
        // Without them the buttons take 472 - 54 - 110 + 54 = 362.
        #expect(overflow(row: 280 + 362).overflowed == [.duckAI, .forward])
        // Less: Fire goes too (308).
        #expect(overflow(row: 280 + 362 - 1).overflowed == [.fire, .duckAI, .forward])
        // Less than that: Reload goes as well (254), More stays.
        let crushed = overflow(row: 280 + 308 - 1)
        #expect(crushed.overflowed == [.reload, .fire, .duckAI, .forward])
        #expect(crushed.showsMoreButton)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Controls the row doesn't show never move", .timeLimit(.minutes(1)))
    func absentControls() {
        // No Forward (no history) and no Duck.ai (the field offers it): the buttons take 308.
        #expect(overflow(row: 280 + 308, controls: [.reload, .fire]).overflowed.isEmpty)
        // Fire's place goes to More, so Reload must go too.
        #expect(overflow(row: 280 + 308 - 1, controls: [.reload, .fire]).overflowed == [.reload, .fire])
    }
}
