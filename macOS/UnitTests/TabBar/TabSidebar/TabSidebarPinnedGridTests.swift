//
//  TabSidebarPinnedGridTests.swift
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
import Testing

@testable import DuckDuckGo_Privacy_Browser

/// Five pinned tabs; at the host's 256pt width with 8pt padding, two 117pt columns: x 8 and 131, rows at y 8, 50 and 92.
@MainActor
@Suite("Tab sidebar pinned grid")
struct TabSidebarPinnedGridTests {

    private static let pinned = (1...5).map { TabSidebarItem(id: "p\($0)", title: "p\($0)") }

    /// Row `id`'s frame in the list.
    private func frame(_ host: TabSidebarListHost, _ id: TabIdentifier) throws -> CGRect {
        let row = try #require(host.row(id))
        return host.list.view.convert(row.view.bounds, from: row.view)
    }

    @available(macOS 13, *)
    @Test("Tiles fill as many columns of at least 80pt as fit, from 2 to 4", .timeLimit(.minutes(1)),
          arguments: [(CGFloat(160), 2), (200, 2), (256, 2), (300, 3), (400, 4), (600, 4)])
    func columnsFollowWidth(width: CGFloat, columns: Int) throws {
        let host = TabSidebarListHost(pinned: Self.pinned, width: width, pinnedTabsGrid: true)
        defer { host.close() }

        let firstRowTop = try frame(host, "p1").minY
        let firstRow = try Self.pinned.filter { try frame(host, $0.id).minY == firstRowTop }
        #expect(firstRow.count == columns)
        for item in firstRow {
            #expect(try frame(host, item.id).width >= TabSidebarPinnedGrid.minTileWidth || columns == 2)
        }
    }

    @available(macOS 13, *)
    @Test("Tiles don't overlap, and tab rows start below the grid and its edge-to-edge line", .timeLimit(.minutes(1)))
    func tilesSitAboveTabs() throws {
        let host = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        defer { host.close() }
        let tiles = try Self.pinned.map { try frame(host, $0.id) }

        for (index, tile) in tiles.enumerated() {
            #expect(tile.height == TabSidebarMetrics.rowHeight)
            for other in tiles[(index + 1)...] { #expect(!tile.intersects(other)) }
        }
        #expect(tiles.map(\.minX) == [8, 131, 8, 131, 8])
        #expect(tiles.map(\.minY) == [8, 8, 50, 50, 92])
        // Last tile row ends at 128; the line sits 8pt below it, and tabs 8pt below the line.
        #expect(try frame(host, "t1").minY == 145)
        let line = try #require(host.collectionViews().first?.visibleSupplementaryViews(ofKind: TabSidebarListLayout.separatorKind).first)
        #expect(line.frame.minX == 0)
        #expect(line.frame.width == 256)
    }

    @available(macOS 13, *)
    @Test("A grid shorter than its rows keeps New Tab following the tabs", .timeLimit(.minutes(1)))
    func gridHeightPlacesNewTab() throws {
        let pinned = (1...8).map { TabSidebarItem(id: "p\($0)", title: "p\($0)") }
        // Rows: 302pt of pinned tabs overflow 450pt; the grid's four tile rows, 162pt, don't.
        let rows = TabSidebarListHost(pinned: pinned, height: 450)
        let grid = TabSidebarListHost(pinned: pinned, height: 450, pinnedTabsGrid: true)
        defer { rows.close(); grid.close() }

        #expect(try newTabTop(rows) == 450 - 8 - TabSidebarMetrics.rowHeight)
        #expect(try newTabTop(grid) == frame(grid, "t4").maxY + TabSidebarMetrics.listBottomPadding)
    }

    @available(macOS 13, *)
    @Test("The collapsed rail keeps one pinned favicon per row", .timeLimit(.minutes(1)))
    func railIgnoresGrid() throws {
        let host = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        defer { host.close() }
        var configuration = host.list.configuration
        configuration.layout = .compact
        host.list.setConfiguration(configuration, animated: false)
        host.settle()

        let p1 = try frame(host, "p1"), p2 = try frame(host, "p2")
        #expect(p1.minX == p2.minX)
        #expect(p2.minY == p1.maxY + TabSidebarMetrics.rowSpacing)
        #expect(try #require(host.row("p1")).state.isGridTile == false)
    }

    @available(macOS 13, *)
    @Test("Pinned tabs keep their fill as they move between the grid and the rail; other tabs have none", .timeLimit(.minutes(1)))
    func pinnedFillMovesWithTiles() throws {
        let host = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        defer { host.close() }
        var configuration = host.list.configuration
        configuration.layout = .compact
        host.list.setConfiguration(configuration, animated: false)
        host.settle()
        #expect(try #require(host.row("p1")).state.tileFill != nil)

        configuration.layout = .expanded
        host.list.setConfiguration(configuration, animated: true)
        let moving = try #require(host.row("p1")).state
        #expect(moving.isGridTile)
        #expect(moving.tileFill != nil)

        configuration.layout = .compact
        host.list.setConfiguration(configuration, animated: true)
        #expect(try #require(host.row("p1")).state.tileFill != nil)
        #expect(try #require(host.row("t1")).state.tileFill == nil)
    }

    @available(macOS 13, *)
    @Test("A pinned tab's favicon moves with its tile instead of jumping to where it ends", .timeLimit(.minutes(1)))
    func faviconMovesWithTile() throws {
        let host = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        defer { host.close() }
        var configuration = host.list.configuration
        configuration.layout = .compact
        host.list.setConfiguration(configuration, animated: true)

        let favicon = try #require(host.row("p1")?.cell.faviconView.layer)
        #expect(favicon.animationKeys()?.isEmpty == false)
    }

    @available(macOS 13, *)
    @Test("Dragging a pinned tab over the grid drops before or after the tile under the pointer", .timeLimit(.minutes(1)))
    func gridReorderReadsBothAxes() {
        let host = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        defer { host.close() }
        host.list.draggingID = "p1"

        func gap(x: CGFloat, y: CGFloat) -> TabSidebarListViewController.Drop? {
            host.list.drop(for: TabSidebarPinnedGridTests.tabDrag(at: host.windowPoint(y: y, x: x), source: host.list))
        }
        // Right half of p2, top row.
        #expect(gap(x: 200, y: 20) == .reorder("p1", section: .pinned, gap: 2))
        // Right half of p3 and left half of p4, middle row: the same gap.
        #expect(gap(x: 100, y: 60) == .reorder("p1", section: .pinned, gap: 3))
        #expect(gap(x: 140, y: 60) == .reorder("p1", section: .pinned, gap: 3))
        // Left half of p5, bottom row; and the empty cell beside it.
        #expect(gap(x: 20, y: 100) == .reorder("p1", section: .pinned, gap: 4))
        #expect(gap(x: 200, y: 100) == .reorder("p1", section: .pinned, gap: 5))
    }

    @available(macOS 13, *)
    @Test("Tiles show favicons on a resting plate; full-width rows have neither change", .timeLimit(.minutes(1)))
    func tilesHideTitlesOnAPlate() throws {
        let grid = TabSidebarListHost(pinned: Self.pinned, pinnedTabsGrid: true)
        let rows = TabSidebarListHost(pinned: Self.pinned)
        defer { grid.close(); rows.close() }

        #expect(try #require(grid.row("p2")).cell.titleView.isHidden)
        #expect(try !#require(grid.row("t3")).cell.titleView.isHidden)
        #expect(try !#require(rows.row("p2")).cell.titleView.isHidden)

        // Left edge, mid-height: inside the plate's rounded corners.
        #expect(try alpha(grid, "p2", x: 4, y: 18) > 0.01)
        #expect(try alpha(grid, "t3", x: 4, y: 18) < 0.01)
        #expect(try alpha(rows, "p2", x: 4, y: 18) < 0.01)
    }

    // MARK: - Helpers

    private static func tabDrag(at point: NSPoint, source: Any?) -> MockDraggingInfo {
        let pasteboard = NSPasteboard(name: .init("TabSidebarPinnedGridTests-\(UUID().uuidString)"))
        pasteboard.declareTypes([TabBarViewItemPasteboardWriter.utiInternalType], owner: nil)
        pasteboard.setData(Data(), forType: TabBarViewItemPasteboardWriter.utiInternalType)
        return MockDraggingInfo(draggingSourceOperationMask: .private, draggingLocation: point, draggingPasteboard: pasteboard, draggingSource: source)
    }

    /// The row as drawn, sampled at a point; scaled so 1x CI runners sample the same spot as Retina Macs.
    private func alpha(_ host: TabSidebarListHost, _ id: TabIdentifier, x: Int, y: Int) throws -> CGFloat {
        let rep = try bitmap(of: #require(host.row(id)).view)
        let scale = Double(rep.pixelsWide) / rep.size.width
        return rep.colorAt(x: Int(Double(x) * scale), y: Int(Double(y) * scale))?.alphaComponent ?? 0
    }

    /// The top of the visible New Tab button, in the list's coordinates.
    private func newTabTop(_ host: TabSidebarListHost) throws -> CGFloat {
        var views: [NSView] = [host.list.view]
        var buttons: [NSView] = []
        while let view = views.popLast() {
            if view.accessibilityIdentifier() == "TabSidebar.newTabButton", !view.isHiddenOrHasHiddenAncestor { buttons.append(view) }
            views.append(contentsOf: view.subviews)
        }
        let button = try #require(buttons.count == 1 ? buttons.first : nil)
        return button.convert(button.bounds, to: host.list.view).minY
    }
}

@Suite("Tab sidebar grid drop indicator")
struct TabSidebarGridIndicatorTests {

    /// Two columns of 100pt with 6pt gaps; tile 2 starts the second row.
    private let tiles: [Int: CGRect] = [
        0: CGRect(x: 0, y: 0, width: 100, height: 36),
        1: CGRect(x: 106, y: 0, width: 100, height: 36),
        2: CGRect(x: 0, y: 42, width: 100, height: 36),
    ]

    @available(macOS 13, *)
    @Test("The bar sits in the gap beside the tile, on the pointer's row", .timeLimit(.minutes(1)))
    func indicatorFollowsPointerRow() {
        #expect(TabSidebarReorder.indicatorX(forGap: 1, tileFrames: tiles, near: CGPoint(x: 90, y: 10), spacing: 6)?.x == 103)
        // Gap 2 ends the first row and starts the second.
        #expect(TabSidebarReorder.indicatorX(forGap: 2, tileFrames: tiles, near: CGPoint(x: 190, y: 10), spacing: 6)?.x == 209)
        #expect(TabSidebarReorder.indicatorX(forGap: 2, tileFrames: tiles, near: CGPoint(x: 10, y: 50), spacing: 6)?.x == -3)
        #expect(TabSidebarReorder.indicatorX(forGap: 2, tileFrames: [:], near: .zero, spacing: 6) == nil)
    }
}
