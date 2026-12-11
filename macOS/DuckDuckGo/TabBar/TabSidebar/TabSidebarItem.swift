//
//  TabSidebarItem.swift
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

/// One tab as the sidebar shows it.
struct TabSidebarItem: Hashable {

    enum AudioState: Hashable {
        case playing
        case muted
    }

    let id: TabIdentifier
    var title: String
    /// Picks the favicon's letter placeholder and when a title change animates, as on the tab bar.
    var url: URL?
    var favicon: NSImage?
    /// Tints a template favicon, as the tab bar does for a Fire window's home tab.
    var tintsFavicon = false
    var isLoading = false
    /// The page has painted since loading began; the spinner turns green.
    var hasRendered = false
    var audio: AudioState?
    /// The tab's page crashed and reloaded; as the tab bar's crash indicator.
    var showsCrashIndicator = false
}

struct TabSidebarContent: Equatable {
    var pinned: [TabSidebarItem] = []
    var tabs: [TabSidebarItem] = []
    var selectedID: TabIdentifier?

    /// The section holding `id`: pinned tabs reorder among pinned tabs, others among others.
    private func section(of id: TabIdentifier) -> [TabSidebarItem] {
        pinned.contains { $0.id == id } ? pinned : tabs
    }

    /// Moves a tab by `offset` places within its section; nil at the section's ends.
    func moveAction(_ id: TabIdentifier, by offset: Int) -> TabSidebarAction? {
        let section = section(of: id)
        guard let index = section.firstIndex(where: { $0.id == id }), section.indices.contains(index + offset) else { return nil }
        return .move(id, toIndex: index + offset)
    }

    /// Drops a tab at `gap`, an insertion point within its section from 0 to the section's count; nil when nothing moves.
    func dropAction(_ id: TabIdentifier, atGap gap: Int) -> TabSidebarAction? {
        let section = section(of: id)
        guard let source = section.firstIndex(where: { $0.id == id }),
              let destination = TabSidebarReorder.destinationIndex(movingFrom: source, toGap: gap, count: section.count) else { return nil }
        return .move(id, toIndex: destination)
    }
}

enum TabSidebarLayout: Equatable {
    case expanded
    case compact
}

enum TabSidebarAction: Equatable {
    case select(TabIdentifier)
    case close(TabIdentifier)
    /// `toIndex` is the item's index in its own section after the move.
    case move(TabIdentifier, toIndex: Int)
    case newTab
    case toggleMute(TabIdentifier)
    /// The crash indicator was clicked: shows its explanation, or hides it if shown.
    case toggleCrashInfo(TabIdentifier)
    /// The crash explanation closed.
    case dismissCrashInfo(TabIdentifier)
    /// A row's drag began; the tab bar's drag manager tracks it from here.
    case beginDrag(TabIdentifier)
    /// A tab from another window was dropped at `toIndex` among tabs.
    case receiveTab(toIndex: Int)
    /// A row's drag ended. `isAccepted`: a tab list took it. `openInNewWindowAt`: dropped away from the sidebar, in screen coordinates.
    case endDrag(TabIdentifier, isAccepted: Bool, openInNewWindowAt: NSPoint?)
    /// A link or file dropped at `atIndex` among tabs.
    case openURL(URL, atIndex: Int)
    /// Text dropped on the sidebar; opens as a search or address, as on the tab bar.
    case openText(String)
}

enum TabSidebarReorder {

    /// Insertion gap (0...rowCount) for a drop at `y`, in a flipped space. `rowFrames` maps row index to frame and may omit rows.
    static func insertionGap(atY y: CGFloat, rowFrames: [Int: CGRect], rowCount: Int) -> Int {
        let known = rowFrames.filter { $0.key >= 0 && $0.key < rowCount }.sorted { $0.key < $1.key }
        guard let last = known.last else { return rowCount }
        return known.first { y < $0.value.midY }?.key ?? last.key + 1
    }

    /// The moved row's index after removal and reinsertion at `gap`, or nil when the drop changes nothing.
    static func destinationIndex(movingFrom source: Int, toGap gap: Int, count: Int) -> Int? {
        guard source >= 0, source < count else { return nil }
        let clamped = min(max(gap, 0), count)
        let destination = clamped > source ? clamped - 1 : clamped
        return destination == source ? nil : destination
    }

    /// Centre line of the insertion indicator for `gap`, halfway into the spacing between rows.
    static func indicatorY(forGap gap: Int, rowFrames: [Int: CGRect], spacing: CGFloat) -> CGFloat? {
        if let below = rowFrames[gap] {
            return below.minY - spacing / 2
        }
        if let above = rowFrames[gap - 1] {
            return above.maxY + spacing / 2
        }
        return nil
    }

    /// Insertion gap (0...tileCount) for a drop at `point` on a grid: before the nearest tile on the nearest row from its left half,
    /// after it from its right half, so the empty end of the last row drops last.
    static func insertionGap(at point: CGPoint, tileFrames: [Int: CGRect], tileCount: Int) -> Int {
        let known = tileFrames.filter { $0.key >= 0 && $0.key < tileCount }
        guard let nearest = known.min(by: { distance(point, $0.value) < distance(point, $1.value) }) else { return tileCount }
        return point.x < nearest.value.midX ? nearest.key : nearest.key + 1
    }

    /// Centre line of the vertical insertion indicator for `gap` on a grid: before tile `gap`, or after the one before it,
    /// whichever shares a row with `point`, as a gap at a row's end is also the next row's start.
    static func indicatorX(forGap gap: Int, tileFrames: [Int: CGRect], near point: CGPoint, spacing: CGFloat) -> (x: CGFloat, tile: CGRect)? {
        let candidates = [
            tileFrames[gap].map { (x: $0.minX - spacing / 2, tile: $0) },
            tileFrames[gap - 1].map { (x: $0.maxX + spacing / 2, tile: $0) },
        ].compactMap { $0 }
        return candidates.min { abs(point.y - $0.tile.midY) < abs(point.y - $1.tile.midY) }
    }

    /// Rows first: vertical distance to the tile, then horizontal.
    private static func distance(_ point: CGPoint, _ rect: CGRect) -> (CGFloat, CGFloat) {
        (max(rect.minY - point.y, 0, point.y - rect.maxY), max(rect.minX - point.x, 0, point.x - rect.maxX))
    }
}

/// Pinned tabs as icon tiles in the expanded sidebar: as many columns of at least `minTileWidth` as fit, from 2 to 4.
struct TabSidebarPinnedGrid: Equatable {
    static let minTileWidth: CGFloat = 80
    static let spacing: CGFloat = 6
    static let columnRange = 2...4

    let columns: Int
    let tileWidth: CGFloat

    /// `width`: the rows' width, between the list's side paddings.
    init(width: CGFloat) {
        let fitting = Int(max(0, (width + Self.spacing) / (Self.minTileWidth + Self.spacing)))
        columns = min(max(fitting, Self.columnRange.lowerBound), Self.columnRange.upperBound)
        tileWidth = max(0, (width - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns))
    }

    /// Tile `index`'s frame, from the grid's top-left; tiles fill rows left to right.
    func frame(at index: Int) -> CGRect {
        let row = index / columns, column = index % columns
        return CGRect(x: CGFloat(column) * (tileWidth + Self.spacing), y: CGFloat(row) * (TabSidebarMetrics.rowHeight + Self.spacing),
                      width: tileWidth, height: TabSidebarMetrics.rowHeight)
    }

    func height(tileCount: Int) -> CGFloat {
        guard tileCount > 0 else { return 0 }
        let rows = (tileCount + columns - 1) / columns
        return CGFloat(rows) * TabSidebarMetrics.rowHeight + CGFloat(rows - 1) * Self.spacing
    }
}

enum TabSidebarMetrics {
    static let rowHeight: CGFloat = 36
    /// Default icon rail width; the host passes its measured traffic-light width instead.
    static let compactWidth: CGFloat = 76
    /// The rail's rows span it but for this margin each side, with the favicon centred.
    static let railListPadding: CGFloat = 12
    /// The favicon's leading edge in a row: the tab bar cell's 20pt favicon box sits at 12pt, its 16pt image centred.
    static let rowHorizontalPadding: CGFloat = 14
    static let rowSpacing: CGFloat = 2
    static let cornerRadius: CGFloat = 12
    /// Inset of the line under pinned tabs, from the sidebar's edges.
    static let separatorInset: CGFloat = 16
    /// Gap above New Tab, and below it once it sticks to the foot.
    static let newTabPadding: CGFloat = 8
    static let listTopPadding: CGFloat = 8
    static let listBottomPadding: CGFloat = 8
    static let faviconSize: CGFloat = 16
    static let insertionIndicatorHeight: CGFloat = 2
    static let fillFadeDuration: TimeInterval = 0.083
    static let rowMoveDuration: TimeInterval = 0.3

    /// The expand/collapse: width, rows and titles morph together, in one timing per direction.
    struct Unfurl {
        let duration: TimeInterval
        let timing: CAMediaTimingFunction

        /// Travel spread across the middle of the move, so the width is seen to slide rather than snap.
        static let curve = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.15, 1)
        static let expand = Unfurl(duration: 0.3, timing: curve)
        /// Closing is a little quicker.
        static let collapse = Unfurl(duration: 0.25, timing: curve)

        static func to(_ layout: TabSidebarLayout) -> Unfurl {
            layout == .expanded ? .expand : .collapse
        }
    }

    /// Titles leave ahead of the morph, so none is left half-clipped by the closing rail.
    static let titleFadeOutDuration: TimeInterval = Unfurl.collapse.duration * 0.6
    /// Pinned tiles' fills fade this quickly as the grid settles or starts to move.
    static let tileFillFadeDuration: TimeInterval = 0.15

    /// Sized so the favicon sits at the rail's centre.
    static func listHorizontalPadding(compactWidth: CGFloat) -> CGFloat {
        max(0, (compactWidth - 2 * (rowHorizontalPadding + faviconSize / 2)) / 2)
    }
}
