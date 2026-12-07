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
    var favicon: NSImage?
    var isLoading: Bool
    var audio: AudioState?
    /// The tab's page crashed and reloaded; as the tab bar's crash indicator.
    var showsCrashIndicator: Bool

    init(id: TabIdentifier, title: String, favicon: NSImage? = nil, isLoading: Bool = false, audio: AudioState? = nil, showsCrashIndicator: Bool = false) {
        self.id = id
        self.title = title
        self.favicon = favicon
        self.isLoading = isLoading
        self.audio = audio
        self.showsCrashIndicator = showsCrashIndicator
    }
}

extension TabSidebarItem {

    /// What a rail favicon's badge shows: crash wins over audio, as on the tab bar's pinned tabs.
    enum RailBadge: Equatable {
        case crash
        case audio(AudioState)
    }

    var railBadge: RailBadge? {
        if showsCrashIndicator { return .crash }
        return audio.map(RailBadge.audio)
    }
}

struct TabSidebarContent: Equatable {
    var pinned: [TabSidebarItem]
    var tabs: [TabSidebarItem]
    var selectedID: TabIdentifier?

    init(pinned: [TabSidebarItem] = [], tabs: [TabSidebarItem] = [], selectedID: TabIdentifier? = nil) {
        self.pinned = pinned
        self.tabs = tabs
        self.selectedID = selectedID
    }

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

struct TabSidebarStrings {
    var newTab = UserText.mainMenuFileNewTab
    var closeTab = UserText.closeTab
    var muteTab = UserText.muteTab
    var unmuteTab = UserText.unmuteTab
    var moveUp = UserText.tabSidebarMoveTabUp
    var moveDown = UserText.tabSidebarMoveTabDown
    var pinnedTabs = UserText.tabSidebarPinnedTabs
    var untitled = UserText.tabUntitledTitle

    static var current: TabSidebarStrings { TabSidebarStrings() }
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
}

enum TabSidebarMetrics {
    static let rowHeight: CGFloat = 36
    /// Default icon rail width; the host passes its measured traffic-light width instead.
    static let compactWidth: CGFloat = 76
    /// The rail's rows span it but for this margin each side, with the favicon centred.
    static let railListPadding: CGFloat = 12
    static let rowHorizontalPadding: CGFloat = 12
    static let rowContentSpacing: CGFloat = 12
    static let titleFontSize: CGFloat = 14
    static let rowSpacing: CGFloat = 2
    /// Pinned rows sit a little further apart than tabs.
    static let pinnedRowSpacing: CGFloat = 8
    static let cornerRadius: CGFloat = 12
    static let accessoryCornerRadius: CGFloat = 6
    /// Inset of the line under pinned tabs, from the sidebar's edges.
    static let separatorInset: CGFloat = 16
    /// A long title fades out over this many points instead of ending in an ellipsis.
    static let titleFadeLength: CGFloat = 16
    /// Gap above New Tab, and below it once it sticks to the foot.
    static let newTabPadding: CGFloat = 8
    static let hoverOpacity: CGFloat = 0.6
    static let listTopPadding: CGFloat = 8
    static let listBottomPadding: CGFloat = 8
    static let faviconSize: CGFloat = 16
    static let accessoryButtonSize: CGFloat = 20
    /// The rail's audio and crash badge, in the row's top-right corner.
    static let railBadgeSize: CGFloat = 14
    /// How far the badge hangs past the row's top and right edges.
    static let railBadgeOverhang: CGFloat = 4
    static let railBadgeGlyphSize: CGFloat = 10
    static let accessorySpacing: CGFloat = 4
    static let insertionIndicatorHeight: CGFloat = 2

    /// Loading: the favicon shrinks into a circle and a ring spins around it.
    static let loadingFaviconScale: CGFloat = 12 / 16
    static let loadingRingSize: CGFloat = 20
    static let loadingRingWidth: CGFloat = 1.5
    /// Fraction of the circle the arc covers, fading in from its tail.
    static let loadingRingArc: CGFloat = 0.6
    static let loadingRevolution: TimeInterval = 0.5
    static let loadingPulse: TimeInterval = 1.2
    static let loadingFadeDuration: TimeInterval = 0.2
    static let loadingFadeTiming = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    static let fillFadeDuration: TimeInterval = 0.083
    static let rowMoveDuration: TimeInterval = 0.3

    /// The expand/collapse: width, rows and titles morph together on one short, steep ease-out.
    static let unfurlDuration: TimeInterval = 0.14
    static let unfurlTimingControlPoints: (Float, Float, Float, Float) = (0.16, 1, 0.3, 1)
    static var unfurlTiming: CAMediaTimingFunction {
        let (c1x, c1y, c2x, c2y) = unfurlTimingControlPoints
        return CAMediaTimingFunction(controlPoints: c1x, c1y, c2x, c2y)
    }
    /// Titles leave ahead of the morph, so none is left half-clipped by the closing rail.
    static let titleFadeOutDuration: TimeInterval = unfurlDuration * 0.6

    /// Sized so the favicon sits at the rail's centre.
    static func listHorizontalPadding(compactWidth: CGFloat) -> CGFloat {
        max(0, (compactWidth - 2 * (rowHorizontalPadding + faviconSize / 2)) / 2)
    }
}
