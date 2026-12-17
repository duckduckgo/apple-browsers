//
//  TabSidebarItemViewTests.swift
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

/// Rows on the tab bar's cell, in a window.
@MainActor
private final class RowHost {

    final class Delegate: TabSidebarRowDelegate {
        var actions: [TabSidebarAction] = []
        func rowDidRequest(_ action: TabSidebarAction) { actions.append(action) }
        func rowMenu(for id: TabIdentifier) -> NSMenu? { nil }
        func rowMoveAction(for id: TabIdentifier, by offset: Int) -> TabSidebarAction? { nil }
        var dragCount = 0
        func rowDidBeginDrag(_ row: TabSidebarItemView, event: NSEvent) { dragCount += 1 }
        func rowHoverDidChange(_ row: TabSidebarItemView) {}
    }

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
    let delegate = Delegate()

    init() {
        window.isReleasedWhenClosed = false
    }

    func row(_ item: TabSidebarItem, state: TabSidebarRowState = .init(), width: CGFloat = 240, in superview: NSView? = nil) -> TabSidebarItemView {
        let row = TabSidebarItemView()
        row.view.frame = NSRect(x: 0, y: 0, width: width, height: TabSidebarMetrics.rowHeight)
        (superview ?? window.contentView)?.addSubview(row.view)
        row.delegate = delegate
        row.configure(item: item, state: state, animated: false)
        row.view.layoutSubtreeIfNeeded()
        return row
    }

    /// A rail row, sized as in a 76pt rail.
    func railRow(_ item: TabSidebarItem, isPinned: Bool = false) -> TabSidebarItemView {
        row(item, state: TabSidebarRowState(isPinned: isPinned, isCompact: true), width: 52)
    }

    func close() {
        window.close()
    }
}

private func subview<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    for child in view.subviews {
        if let match = child as? T ?? subview(type, in: child) { return match }
    }
    return nil
}

@MainActor
@Suite("Tab sidebar row pointer")
struct TabSidebarItemPointerTests {

    @available(macOS 13, *)
    @Test("Hover follows a pointer the row moved away from or under", .timeLimit(.minutes(1)))
    func hoverFollowsStillPointer() {
        let host = RowHost()
        defer { host.close() }
        let row = host.row(TabSidebarItem(id: "a", title: "A"))
        let inside = row.view.convert(NSPoint(x: 20, y: 18), to: nil)

        row.refreshHover(atWindowPoint: inside)
        #expect(row.isHovered)
        row.view.frame.origin.y = 60
        row.refreshHover(atWindowPoint: inside)
        #expect(!row.isHovered)
    }

    @available(macOS 13, *)
    @Test("A row scrolled under the list's edge doesn't hover there", .timeLimit(.minutes(1)))
    func hoverStopsAtClipEdge() {
        let host = RowHost()
        defer { host.close() }
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 100))
        let document = TabSidebarFlippedView(frame: NSRect(x: 0, y: 0, width: 240, height: 300))
        scrollView.documentView = document
        host.window.contentView?.addSubview(scrollView)
        let row = host.row(TabSidebarItem(id: "a", title: "A"), in: document)
        // The row's top 20pt scroll out of view.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 20))

        row.refreshHover(atWindowPoint: row.view.convert(NSPoint(x: 20, y: 30), to: nil))
        #expect(!row.isHovered)
        row.refreshHover(atWindowPoint: row.view.convert(NSPoint(x: 20, y: 5), to: nil))
        #expect(row.isHovered)
    }

    @available(macOS 13, *)
    @Test("Middle-click closes the tab; other buttons don't", .timeLimit(.minutes(1)))
    func middleClickCloses() throws {
        let host = RowHost()
        defer { host.close() }
        let row = host.row(TabSidebarItem(id: "a", title: "A"))

        func click(_ button: CGMouseButton) throws -> NSEvent {
            let cgEvent = try #require(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: button))
            return try #require(NSEvent(cgEvent: cgEvent))
        }
        row.mouseClickView(row.cell.mouseOverView, otherMouseDownEvent: try click(CGMouseButton(rawValue: 3)!))
        #expect(host.delegate.actions.isEmpty)
        row.mouseClickView(row.cell.mouseOverView, otherMouseDownEvent: try click(.center))
        #expect(host.delegate.actions == [.close("a")])
    }

    @available(macOS 13, *)
    @Test("Pressing selects the tab before the drag starts, as the tab bar does", .timeLimit(.minutes(1)))
    func pressSelectsBeforeDrag() throws {
        let host = RowHost()
        defer { host.close() }
        let row = host.row(TabSidebarItem(id: "a", title: "A"))
        let point = row.view.convert(NSPoint(x: 20, y: 18), to: nil)
        func event(_ type: NSEvent.EventType, at location: NSPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                            windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        NSApp.postEvent(try event(.leftMouseDragged, at: NSPoint(x: point.x, y: point.y + 10)), atStart: false)

        row.mouseDown(with: try event(.leftMouseDown, at: point))
        #expect(host.delegate.actions == [.select("a")])
        #expect(host.delegate.dragCount == 1)
    }

    @available(macOS 13, *)
    @Test("In the rail, a hovered tab keeps its favicon in place and shows close at the trailing edge; pinned tabs never close",
          .timeLimit(.minutes(1)))
    func railCloseSitsBesideFavicon() {
        let host = RowHost()
        defer { host.close() }
        let tab = host.railRow(TabSidebarItem(id: "a", title: "A"))
        tab.view.layoutSubtreeIfNeeded()
        #expect(tab.cell.closeButton.isHidden)
        let restingFavicon = tab.cell.faviconView.frame
        tab.refreshHover(atWindowPoint: tab.view.convert(NSPoint(x: 26, y: 18), to: nil))
        tab.view.layoutSubtreeIfNeeded()
        #expect(!tab.cell.closeButton.isHidden)
        #expect(!tab.cell.faviconView.isHidden)
        #expect(tab.cell.faviconView.frame == restingFavicon)
        // Clear of the favicon's 16pt image, which is inset 2pt in its 20pt view.
        #expect(tab.cell.closeButton.frame.minX >= tab.cell.faviconView.frame.maxX - 2)

        let pinned = host.railRow(TabSidebarItem(id: "p", title: "P"), isPinned: true)
        pinned.refreshHover(atWindowPoint: pinned.view.convert(NSPoint(x: 26, y: 18), to: nil))
        #expect(pinned.cell.closeButton.isHidden)
        #expect(!pinned.cell.faviconView.isHidden)
    }

    @available(macOS 13, *)
    @Test("Collapsing, rail favicons sit where the final rail row puts them while the row still narrows", .timeLimit(.minutes(1)))
    func railFaviconHoldsStillWhileNarrowing() {
        let host = RowHost()
        defer { host.close() }
        for isPinned in [false, true] {
            let final = host.railRow(TabSidebarItem(id: "f", title: "F"), isPinned: isPinned)
            let narrowing = host.row(TabSidebarItem(id: "n", title: "N"),
                                     state: TabSidebarRowState(isPinned: isPinned, isCompact: true, railRowWidth: 52), width: 200)
            #expect(narrowing.cell.faviconView.frame.minX == final.cell.faviconView.frame.minX)
        }
    }

    @available(macOS 13, *)
    @Test("In the rail, hovering a tab with a mute or crash button keeps that button in place", .timeLimit(.minutes(1)))
    func railBadgeStaysUnderPointer() {
        let host = RowHost()
        defer { host.close() }
        for item in [TabSidebarItem(id: "a", title: "A", audio: .playing),
                     TabSidebarItem(id: "c", title: "C", showsCrashIndicator: true)] {
            let tab = host.railRow(item)
            tab.view.layoutSubtreeIfNeeded()
            let badge = item.audio != nil ? tab.cell.audioButton : tab.cell.crashIndicatorButton
            let restingFrame = badge.frame

            tab.refreshHover(atWindowPoint: badge.convert(NSPoint(x: badge.bounds.midX, y: badge.bounds.midY), to: nil))
            tab.view.layoutSubtreeIfNeeded()

            #expect(tab.isHovered)
            #expect(tab.cell.closeButton.isHidden)
            #expect(!tab.cell.faviconView.isHidden)
            #expect(badge.frame == restingFrame)
        }
    }
}

@MainActor
@Suite("Tab sidebar row badges")
struct TabSidebarItemBadgeTests {

    @available(macOS 13, *)
    @Test("A crashed tab anchors its explanation on the cell's crash button, expanded or in the rail", .timeLimit(.minutes(1)))
    func crashAnchorsOnCrashButton() {
        let host = RowHost()
        defer { host.close() }
        let crashed = TabSidebarItem(id: "a", title: "A", audio: .playing, showsCrashIndicator: true)
        for row in [host.row(crashed), host.railRow(crashed), host.railRow(crashed, isPinned: true)] {
            #expect(row.crashIndicator === row.cell.crashIndicatorButton)
            #expect(row.crashIndicator?.isHidden == false)
        }
    }

    @available(macOS 13, *)
    @Test("A tab playing audio is no crash anchor", .timeLimit(.minutes(1)))
    func audioIsNoCrashAnchor() {
        let host = RowHost()
        defer { host.close() }
        let row = host.railRow(TabSidebarItem(id: "a", title: "A", audio: .muted), isPinned: true)
        #expect(row.crashIndicator == nil)
        #expect(!row.cell.audioButton.isHidden)
    }
}

@MainActor
@Suite("Tab sidebar row accessibility")
struct TabSidebarItemAccessibilityTests {

    private func actionNames(_ row: TabSidebarItemView) -> [String] {
        row.cell.accessibilityCustomActions()?.map(\.name) ?? []
    }

    @available(macOS 13, *)
    @Test("A row is one selected-aware button whose press selects its tab", .timeLimit(.minutes(1)))
    func rowIsOneButton() {
        let host = RowHost()
        defer { host.close() }
        let row = host.row(TabSidebarItem(id: "a", title: "A"), state: TabSidebarRowState(isSelected: true))

        #expect(row.cell.accessibilityRole() == .button)
        #expect(row.cell.isAccessibilitySelected())
        #expect(row.cell.accessibilityChildren()?.isEmpty ?? true)
        #expect(row.cell.accessibilityPerformPress())
        #expect(host.delegate.actions == [.select("a")])
    }

    @available(macOS 13, *)
    @Test("Rail rows offer the mute and crash actions to VoiceOver; pinned rows don't close", .timeLimit(.minutes(1)))
    func railRowsExposeBadgeActions() {
        let host = RowHost()
        defer { host.close() }
        let muted = actionNames(host.railRow(TabSidebarItem(id: "a", title: "A", audio: .muted)))
        #expect(muted.contains(UserText.unmuteTab))
        #expect(muted.contains(UserText.closeTab))

        let crashed = actionNames(host.railRow(TabSidebarItem(id: "a", title: "A", showsCrashIndicator: true), isPinned: true))
        #expect(crashed.contains(UserText.tabCrashPopoverTitle))
        #expect(!crashed.contains(UserText.closeTab))
    }
}

@MainActor
@Suite("Tab sidebar row favicon")
struct TabSidebarItemFaviconTests {

    @available(macOS 13, *)
    @Test("A suspended tab's favicon and title fade, as on the tab bar", .timeLimit(.minutes(1)))
    func suspendedTabFades() {
        let host = RowHost()
        defer { host.close() }
        var item = TabSidebarItem(id: "a", title: "A")
        item.showsSuspended = true
        let row = host.row(item)
        #expect(row.cell.faviconView.alphaValue == 0.5)
        #expect(row.cell.titleView.alphaValue == 0.5)

        item.showsSuspended = false
        row.configure(item: item, state: row.state, animated: false)
        #expect(row.cell.faviconView.alphaValue == 1)
        #expect(row.cell.titleView.alphaValue == 1)
    }

    @available(macOS 13, *)
    @Test("A loading tab spins the tab bar's spinner until loading ends", .timeLimit(.minutes(1)))
    func loadingSpins() throws {
        let host = RowHost()
        defer { host.close() }
        let url = URL(string: "https://example.com")
        let row = host.row(TabSidebarItem(id: "a", title: "A", url: url, isLoading: true))
        let spinner = try #require(subview(SpinnerView.self, in: row.view))
        #expect(spinner.isAnimating)

        row.configure(item: TabSidebarItem(id: "a", title: "A", url: url), state: TabSidebarRowState(), animated: false)
        #expect(!spinner.isAnimating)
    }

    @available(macOS 13, *)
    @Test("A page with no favicon shows its letter placeholder", .timeLimit(.minutes(1)))
    func missingFaviconShowsLetter() throws {
        let host = RowHost()
        defer { host.close() }
        let page = host.row(TabSidebarItem(id: "a", title: "A", url: URL(string: "https://example.com")))
        #expect(try #require(subview(LetterView.self, in: page.view)).isShown)

        let blank = host.row(TabSidebarItem(id: "b", title: "B"))
        #expect(!(try #require(subview(LetterView.self, in: blank.view)).isShown))
    }

    @available(macOS 13, *)
    @Test("A Fire window's home tab tints its icon, as the tab bar does", .timeLimit(.minutes(1)))
    func fireHomeTintsIcon() throws {
        let host = RowHost()
        defer { host.close() }
        let fire = host.row(TabSidebarItem(id: "a", title: "A", tintsFavicon: true))
        #expect(try #require(subview(FaviconImageView.self, in: fire.view)).contentTintColor != nil)

        let plain = host.row(TabSidebarItem(id: "b", title: "B"))
        #expect(try #require(subview(FaviconImageView.self, in: plain.view)).contentTintColor == nil)
    }
}

@MainActor
@Suite("Tab background shape")
struct TabBackgroundShapeTests {

    private func pathBounds(displaysRamps: Bool) throws -> CGRect {
        let view = TabBackgroundShapeView(frame: NSRect(x: 0, y: 0, width: 200, height: 36))
        view.tabRampSize = TabBackgroundView.Metrics.tabRampSize
        view.tabCornerRadius = TabBackgroundView.Metrics.tabCornerRadius
        view.displaysRamps = displaysRamps
        view.layout()
        let shape = try #require(view.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let box = try #require(shape.path).boundingBoxOfPath
        return CGRect(x: box.minX.rounded(), y: box.minY.rounded(), width: box.width.rounded(), height: box.height.rounded())
    }

    @available(macOS 13, *)
    @Test("The sidebar's plate is a plain rounded rect; the tab bar's ramps reach past its sides", .timeLimit(.minutes(1)))
    func sidebarPlateHasNoRamps() throws {
        #expect(try pathBounds(displaysRamps: false) == CGRect(x: 0, y: 0, width: 200, height: 36))
        #expect(try pathBounds(displaysRamps: true) == CGRect(x: -12, y: 0, width: 224, height: 36))
    }

    @available(macOS 13, *)
    @Test("The sidebar's hover fills the plate; the tab bar's sits inset", .timeLimit(.minutes(1)))
    func sidebarHoverMatchesPlate() throws {
        func hoverFrame(displaysRamps: Bool) throws -> NSRect {
            let view = TabBackgroundView(frame: NSRect(x: 0, y: 0, width: 200, height: 36))
            view.displaysRamps = displaysRamps
            view.layout()
            return try #require(view.subviews.first { $0 is ColorView }).frame
        }
        #expect(try hoverFrame(displaysRamps: false) == NSRect(x: 0, y: 0, width: 200, height: 36))
        #expect(try hoverFrame(displaysRamps: true) == NSRect(x: 4, y: 4, width: 192, height: 28))
    }
}
