//
//  TabSidebarListViewControllerTests.swift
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

/// A list in a window at the snapshot harness's size and metrics: pinned rows at y 8, 46, 84 and tab rows from y 137, all every 38pt.
@MainActor
final class TabSidebarListHost {

    let window: NSWindow
    let list: TabSidebarListViewController
    var actions: [TabSidebarAction] = []

    init(pinned: [TabSidebarItem] = TabSidebarListHost.pinned, tabs: [TabSidebarItem] = TabSidebarListHost.tabs,
         width: CGFloat = 256, height: CGFloat = 560, pinnedTabsGrid: Bool = false, styleMask: NSWindow.StyleMask = .borderless) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: styleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let style = TabSidebarStyle(palette: ThemeName.default.designColorPalette)
        list = TabSidebarListViewController(configuration: .init(layout: .expanded, railWidth: 76, expandedListPadding: 8, style: style, pinnedTabsGrid: pinnedTabsGrid))
        list.setContent(TabSidebarContent(pinned: pinned, tabs: tabs, selectedID: tabs.first?.id), animated: false)
        list.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.contentView = list.view
        list.onAction = { [weak self] in self?.actions.append($0) }
        settle()
    }

    static let pinned = ["p1", "p2", "p3"].map { TabSidebarItem(id: $0, title: $0) }
    static let tabs = ["t1", "t2", "t3", "t4"].map { TabSidebarItem(id: $0, title: $0) }

    func settle() {
        for _ in 0..<4 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// A point `y` points from the list's top, in window coordinates.
    func windowPoint(y: CGFloat, x: CGFloat = 128) -> NSPoint {
        NSPoint(x: x, y: window.contentView!.bounds.height - y)
    }

    /// The pinned tabs' collection view, then the tabs'.
    func collectionViews() -> [NSCollectionView] {
        var views: [NSView] = [list.view]
        var found: [NSCollectionView] = []
        while !views.isEmpty {
            let view = views.removeFirst()
            if let collectionView = view as? NSCollectionView {
                found.append(collectionView)
            }
            views.append(contentsOf: view.subviews)
        }
        return found
    }

    /// The rows on screen: the tab bar's cells, each driven by its collection view item.
    func rows() -> [TabSidebarItemView] {
        collectionViews().flatMap { $0.visibleItems() }.compactMap { $0 as? TabSidebarItemView }
    }

    /// Where row `id` sits from the list's top.
    func top(_ id: TabIdentifier) -> CGFloat? {
        row(id).map { list.view.convert($0.view.bounds, from: $0.view).minY }
    }

    func row(_ id: TabIdentifier) -> TabSidebarItemView? {
        rows().first { $0.item.id == id && !$0.view.isHidden }
    }

    func close() {
        window.close()
    }
}

@MainActor
@Suite("Tab sidebar list drops")
struct TabSidebarListDropTests {

    private func tabDrag(at point: NSPoint, source: Any?) -> MockDraggingInfo {
        let pasteboard = NSPasteboard(name: .init("TabSidebarListDropTests-\(UUID().uuidString)"))
        pasteboard.declareTypes([TabBarViewItemPasteboardWriter.utiInternalType], owner: nil)
        pasteboard.setData(Data(), forType: TabBarViewItemPasteboardWriter.utiInternalType)
        return MockDraggingInfo(draggingSourceOperationMask: .private, draggingLocation: point, draggingPasteboard: pasteboard, draggingSource: source)
    }

    @available(macOS 13, *)
    @Test("Dragging a tab over its own list reorders it within its section", .timeLimit(.minutes(1)))
    func ownDragReorders() {
        let host = TabSidebarListHost()
        defer { host.close() }

        host.list.draggingID = "t1"
        // Upper half of t2 (175...211).
        #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: 180), source: host.list)) == .reorder("t1", section: .tabs, gap: 1))

        host.list.draggingID = "p1"
        // Upper half of p2 (46...82).
        #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: 50), source: host.list)) == .reorder("p1", section: .pinned, gap: 1))
        // A pinned tab doesn't drop among unpinned ones.
        #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: 180), source: host.list)) == nil)
    }

    @available(macOS 13, *)
    @Test("A tab dropped on New Tab or the space below its list moves to the end", .timeLimit(.minutes(1)))
    func dropBelowTabsMovesToEnd() {
        let host = TabSidebarListHost()
        defer { host.close() }
        host.list.draggingID = "t1"

        // t4 ends at 285; New Tab follows it, then empty space to the foot.
        for y: CGFloat in [300, 500] {
            #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: y), source: host.list)) == .reorder("t1", section: .tabs, gap: 4))
        }
        // Pinned tabs still don't take an unpinned one.
        #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: 50), source: host.list)) == nil)
    }

    @available(macOS 13, *)
    @Test("A tab dragged from elsewhere is received, not reordered", .timeLimit(.minutes(1)))
    func foreignDragIsReceived() {
        let host = TabSidebarListHost()
        let other = TabSidebarListHost()
        defer { host.close(); other.close() }

        #expect(host.list.drop(for: tabDrag(at: host.windowPoint(y: 180), source: other.list)) == .tab(gap: 1))
    }
}

@MainActor
@Suite("Tab sidebar list rows")
struct TabSidebarListRowTests {

    @available(macOS 13, *)
    @Test("VoiceOver reads the pinned section by name", .timeLimit(.minutes(1)))
    func pinnedSectionIsNamed() throws {
        let host = TabSidebarListHost()
        defer { host.close() }
        let collectionView = try #require(host.collectionViews().first)

        let sections = collectionView.accessibilityChildren() ?? []
        let first = try #require(sections.first as? NSObject)
        let label = first.perform(#selector(NSView.accessibilityLabel))?.takeUnretainedValue() as? String
        #expect(label == UserText.tabSidebarPinnedTabs)
    }

    @available(macOS 13, *)
    @Test("Pinned rows and tab rows sit the same distance apart", .timeLimit(.minutes(1)))
    func pinnedAndTabRowsShareSpacing() throws {
        let host = TabSidebarListHost()
        defer { host.close() }
        func top(_ id: TabIdentifier) throws -> CGFloat { try #require(host.row(id)).view.frame.minY }

        #expect(try top("p2") - top("p1") == top("t2") - top("t1"))
    }

    @available(macOS 13, *)
    @Test("Rows sit where they did when pinned and tab rows shared one list", .timeLimit(.minutes(1)))
    func rowsKeepTheirPlaces() {
        let host = TabSidebarListHost()
        defer { host.close() }

        #expect(["p1", "p2", "p3", "t1", "t2"].map { host.top($0) } == [8, 46, 84, 137, 175])
    }

    @available(macOS 13, *)
    @Test("Under a window's titlebar, as after leaving full screen, rows keep their places", .timeLimit(.minutes(1)))
    func rowsIgnoreTitlebarInsets() {
        let host = TabSidebarListHost(styleMask: [.titled, .fullSizeContentView])
        defer { host.close() }

        #expect(["p1", "p2", "p3", "t1", "t2"].map { host.top($0) } == [8, 46, 84, 137, 175])
    }

    @available(macOS 13, *)
    @Test("Pinned tabs stay at the top while tabs scroll under them", .timeLimit(.minutes(1)))
    func pinnedTabsStayWhileTabsScroll() throws {
        let tabs = (1...50).map { TabSidebarItem(id: "t\($0)", title: "t\($0)") }
        let host = TabSidebarListHost(tabs: tabs, height: 400)
        defer { host.close() }
        let clipView = try #require(host.row("t1")?.view.enclosingScrollView?.contentView)

        clipView.scroll(to: NSPoint(x: 0, y: 300))
        #expect(host.top("p1") == 8)
        let t10 = try #require(host.top("t10"))
        #expect(abs(t10 - (137 + 9 * 38 - 300)) < 0.5)
        // Tabs scrolled under the pinned tabs are clipped below their line.
        #expect(host.row("t10")?.view.enclosingScrollView?.frame.minY == 129)
    }

    @available(macOS 13, *)
    @Test("Pinned tabs past half the list scroll on their own", .timeLimit(.minutes(1)))
    func manyPinnedTabsScroll() throws {
        let pinned = (1...20).map { TabSidebarItem(id: "p\($0)", title: "p\($0)") }
        let host = TabSidebarListHost(pinned: pinned, height: 400)
        defer { host.close() }
        let pinnedScrollView = try #require(host.row("p1")?.view.enclosingScrollView)
        let tabsScrollView = try #require(host.row("t1")?.view.enclosingScrollView)

        #expect(pinnedScrollView.frame.height == 200)
        #expect(tabsScrollView.frame.minY == 200)
    }

    @available(macOS 13, *)
    @Test("The crash explanation closes when its indicator scrolls away", .timeLimit(.minutes(1)))
    func crashInfoClosesWhenScrolledAway() throws {
        let tabs = (1...20).map { TabSidebarItem(id: "t\($0)", title: "t\($0)", showsCrashIndicator: $0 == 1) }
        let host = TabSidebarListHost(pinned: [], tabs: tabs, height: 300)
        defer { host.close() }
        let anchor = try #require(host.list.crashIndicator(for: "t1"))
        host.list.crashInfoAnchor = ("t1", anchor)

        let clipView = try #require(host.row("t1")?.view.enclosingScrollView?.contentView)
        clipView.scroll(to: NSPoint(x: 0, y: 10))
        #expect(host.actions.isEmpty)

        clipView.scroll(to: NSPoint(x: 0, y: 400))
        #expect(host.actions == [.dismissCrashInfo("t1")])
        #expect(host.list.crashInfoAnchor?.id == nil)
    }

    @available(macOS 13, *)
    @Test("The crash explanation closes when its row stops showing the indicator", .timeLimit(.minutes(1)))
    func crashInfoClosesWhenIndicatorGoes() throws {
        var tabs = TabSidebarListHost.tabs
        tabs[0].showsCrashIndicator = true
        let host = TabSidebarListHost(tabs: tabs)
        defer { host.close() }
        let anchor = try #require(host.list.crashIndicator(for: "t1"))
        host.list.crashInfoAnchor = ("t1", anchor)

        tabs[0].showsCrashIndicator = false
        host.list.setContent(TabSidebarContent(pinned: TabSidebarListHost.pinned, tabs: tabs, selectedID: "t1"), animated: false)
        #expect(host.actions == [.dismissCrashInfo("t1")])
    }

    @available(macOS 13, *)
    @Test("A row's drag image carries its rounded plate and loading ring", .timeLimit(.minutes(1)))
    func dragImageCarriesLayers() throws {
        var tabs = TabSidebarListHost.tabs
        tabs[1].isLoading = true
        let host = TabSidebarListHost(tabs: tabs)
        defer { host.close() }

        func pixels(_ id: TabIdentifier) throws -> NSBitmapImageRep {
            try bitmap(of: #require(host.row(id)).view)
        }
        // Points to bitmap pixels, so 1x CI runners sample the same spot as Retina Macs.
        func at(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> NSColor? {
            let scale = Double(rep.pixelsWide) / rep.size.width
            return rep.colorAt(x: Int(Double(x) * scale), y: Int(Double(y) * scale))
        }
        // t1 is selected: its plate fills the row's left edge but not its rounded corner; t3 has none.
        let selected = try pixels("t1"), plain = try pixels("t3")
        #expect((at(selected, 4, 18)?.alphaComponent ?? 0) > 0.5)
        #expect((at(selected, 0, 0)?.alphaComponent ?? 1) < 0.01)
        #expect((at(plain, 4, 18)?.alphaComponent ?? 1) < 0.01)

        // t2's ring: the ring frame differs from t4's resting favicon frame.
        let loading = try pixels("t2"), resting = try pixels("t4")
        var differing = 0
        for x in 10..<32 {
            for y in 8..<28 where at(loading, x, y) != at(resting, x, y) { differing += 1 }
        }
        #expect(differing > 12)
        if let directory = ProcessInfo.processInfo.environment["TABSIDEBAR_SNAPSHOT_DIR"] {
            for (name, rep) in [("drag-selected", selected), ("drag-loading", loading)] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
            }
        }
    }
}

/// The view's drag image as a bitmap measured in points.
@MainActor
func bitmap(of view: NSView) throws -> NSBitmapImageRep {
    let image = view.imageRepresentation()
    let rep = NSBitmapImageRep(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    rep.size = image.size
    return rep
}
