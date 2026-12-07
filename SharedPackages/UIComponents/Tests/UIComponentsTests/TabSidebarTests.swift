//
//  TabSidebarTests.swift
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

import CoreGraphics
import Testing
@testable import UIComponents

@Suite("Tab sidebar drop position")
struct TabSidebarDropPositionTests {

    /// Rows of 36, 80 and 36pt with 2pt spacing: midpoints at 18, 78 and 138.
    private let mixedHeights: [Int: CGRect] = [
        0: CGRect(x: 0, y: 0, width: 200, height: 36),
        1: CGRect(x: 0, y: 38, width: 200, height: 80),
        2: CGRect(x: 0, y: 120, width: 200, height: 36),
    ]

    @available(iOS 16, macOS 13, *)
    @Test("Drop above a row's midpoint inserts before that row, whatever the row heights", .timeLimit(.minutes(1)),
          arguments: [(CGFloat(-10), 0), (10, 0), (20, 1), (77, 1), (79, 2), (137, 2), (139, 3), (500, 3)])
    func dropInsertsBeforeTheFirstRowWhoseMidpointIsBelow(y: CGFloat, expectedGap: Int) {
        #expect(TabSidebarReorder.insertionGap(atY: y, rowFrames: mixedHeights, rowCount: 3) == expectedGap)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Rows scrolled out of a lazy stack don't shift the gap", .timeLimit(.minutes(1)))
    func gapCountsUnmeasuredRowsAbove() {
        let visible: [Int: CGRect] = [
            10: CGRect(x: 0, y: 380, width: 200, height: 36),
            11: CGRect(x: 0, y: 418, width: 200, height: 36),
        ]

        #expect(TabSidebarReorder.insertionGap(atY: 390, rowFrames: visible, rowCount: 20) == 10)
        #expect(TabSidebarReorder.insertionGap(atY: 405, rowFrames: visible, rowCount: 20) == 11)
        #expect(TabSidebarReorder.insertionGap(atY: 450, rowFrames: visible, rowCount: 20) == 12)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With no measured rows the drop goes to the end", .timeLimit(.minutes(1)))
    func noFramesAppends() {
        #expect(TabSidebarReorder.insertionGap(atY: 40, rowFrames: [:], rowCount: 4) == 4)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Moving down lands one before the gap; moving up lands at the gap", .timeLimit(.minutes(1)),
          arguments: [(0, 3, 2), (0, 5, 4), (4, 0, 0), (3, 1, 1), (2, 99, 4), (2, -3, 0)])
    func destinationIndex(source: Int, gap: Int, expected: Int) {
        #expect(TabSidebarReorder.destinationIndex(movingFrom: source, toGap: gap, count: 5) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dropping a row next to itself is not a move", .timeLimit(.minutes(1)), arguments: [(2, 2), (2, 3)])
    func dropNextToItselfIsNoOp(source: Int, gap: Int) {
        #expect(TabSidebarReorder.destinationIndex(movingFrom: source, toGap: gap, count: 5) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The indicator sits in the spacing between rows", .timeLimit(.minutes(1)))
    func indicatorSitsBetweenRows() {
        #expect(TabSidebarReorder.indicatorY(forGap: 0, rowFrames: mixedHeights, spacing: 2) == -1)
        #expect(TabSidebarReorder.indicatorY(forGap: 2, rowFrames: mixedHeights, spacing: 2) == 119)
        #expect(TabSidebarReorder.indicatorY(forGap: 3, rowFrames: mixedHeights, spacing: 2) == 157)
        #expect(TabSidebarReorder.indicatorY(forGap: 3, rowFrames: [:], spacing: 2) == nil)
    }
}

@MainActor
@Suite("Tab sidebar model actions")
struct TabSidebarModelActionTests {

    private func makeModel() -> (TabSidebarModel, () -> [TabSidebarAction]) {
        var sent: [TabSidebarAction] = []
        let tabs = ["a", "b", "c", "d"].map { TabSidebarItem(id: $0, title: $0.uppercased()) }
        let model = TabSidebarModel(content: TabSidebarContent(pinned: [TabSidebarItem(id: "pinned", title: "P")], tabs: tabs, selectedID: "b")) {
            sent.append($0)
        }
        return (model, { sent })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Actions reach the host handler unchanged", .timeLimit(.minutes(1)))
    func sendForwardsToHandler() {
        let (model, sent) = makeModel()

        model.send(.select("c"))
        model.send(.close("a"))
        model.send(.newTab)
        model.send(.toggleMute("d"))

        #expect(sent() == [.select("c"), .close("a"), .newTab, .toggleMute("d")])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Move up and down send the neighbouring index", .timeLimit(.minutes(1)))
    func moveUpAndDown() {
        let (model, sent) = makeModel()

        model.moveUp("c")
        model.moveDown("b")

        #expect(sent() == [.move("c", toIndex: 1), .move("b", toIndex: 2)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Move up on the first tab and down on the last send nothing", .timeLimit(.minutes(1)))
    func moveAtEdgesIsIgnored() {
        let (model, sent) = makeModel()

        model.moveUp("a")
        model.moveDown("d")
        model.moveUp("pinned")

        #expect(sent().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pinned tabs move among pinned tabs only", .timeLimit(.minutes(1)))
    func pinnedTabsMoveWithinPinnedSection() {
        var sent: [TabSidebarAction] = []
        let pinned = ["p1", "p2", "p3"].map { TabSidebarItem(id: $0, title: $0) }
        let tabs = [TabSidebarItem(id: "a", title: "A")]
        let model = TabSidebarModel(content: TabSidebarContent(pinned: pinned, tabs: tabs, selectedID: "a")) { sent.append($0) }

        model.moveUp("p2")
        model.moveDown("p2")
        model.moveUp("p1")
        model.moveDown("p3")

        #expect(sent == [.move("p2", toIndex: 0), .move("p2", toIndex: 2)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dropping below the last row moves a tab to the end", .timeLimit(.minutes(1)))
    func dropAtEndMovesToLastIndex() {
        let (model, sent) = makeModel()

        model.drop("a", atGap: 4)

        #expect(sent() == [.move("a", toIndex: 3)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dropping a tab or pinned tab where it already is sends nothing", .timeLimit(.minutes(1)))
    func noOpDropsAreIgnored() {
        let (model, sent) = makeModel()

        model.drop("b", atGap: 1)
        model.drop("b", atGap: 2)
        model.drop("pinned", atGap: 0)

        #expect(sent().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dropping a pinned tab counts gaps among pinned tabs", .timeLimit(.minutes(1)))
    func pinnedDropsMoveWithinPinnedSection() {
        var sent: [TabSidebarAction] = []
        let pinned = ["p1", "p2", "p3"].map { TabSidebarItem(id: $0, title: $0) }
        let tabs = ["a", "b"].map { TabSidebarItem(id: $0, title: $0) }
        let model = TabSidebarModel(content: TabSidebarContent(pinned: pinned, tabs: tabs, selectedID: "a")) { sent.append($0) }

        model.drop("p1", atGap: 3)
        model.drop("p3", atGap: 0)

        #expect(sent == [.move("p1", toIndex: 2), .move("p3", toIndex: 0)])
    }
}

@Suite("Tab sidebar rail geometry")
struct TabSidebarRailGeometryTests {

    @available(iOS 16, macOS 13, *)
    @Test("Favicons centre in any rail width the host passes", .timeLimit(.minutes(1)), arguments: [60.0, 76.0, 92.0])
    func faviconCentresInRail(railWidth: CGFloat) {
        let faviconCentre = TabSidebarMetrics.listHorizontalPadding(compactWidth: railWidth)
            + TabSidebarMetrics.rowHorizontalPadding + TabSidebarMetrics.faviconSize / 2

        #expect(faviconCentre == railWidth / 2)
    }
}
