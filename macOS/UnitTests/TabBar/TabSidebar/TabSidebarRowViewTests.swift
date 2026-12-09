//
//  TabSidebarRowViewTests.swift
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

@MainActor
@Suite("Tab sidebar row badges")
struct TabSidebarRowViewTests {

    private let style = TabSidebarStyle(palette: ThemeName.default.designColorPalette)

    private func row(_ item: TabSidebarItem, isCompact: Bool) -> TabSidebarRowView {
        let row = TabSidebarRowView()
        row.frame = NSRect(x: 0, y: 0, width: isCompact ? 52 : 240, height: TabSidebarMetrics.rowHeight)
        row.configure(item: item, state: TabSidebarRowState(isCompact: isCompact), style: style, animated: false)
        row.layoutSubtreeIfNeeded()
        return row
    }

    private func actionNames(_ row: TabSidebarRowView) -> [String] {
        row.accessibilityCustomActions()?.map(\.name) ?? []
    }

    @available(macOS 13, *)
    @Test("A rail badge hangs past the row's corner without widening its hover area", .timeLimit(.minutes(1)))
    func railBadgeOverhangKeepsHoverToRow() throws {
        let rail = row(TabSidebarItem(id: "a", title: "A", audio: .playing), isCompact: true)
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        parent.addSubview(rail)
        rail.updateTrackingAreas()

        let badge = try #require(rail.subviews.first { !$0.isHidden && $0.frame.maxX > rail.bounds.maxX })
        #expect(badge.frame == NSRect(x: 42, y: -4, width: 14, height: 14))
        #expect(rail.trackingAreas.allSatisfy { $0.rect == rail.bounds })
    }

    @available(macOS 13, *)
    @Test("A rail badge shows crash over audio, else audio, else nothing", .timeLimit(.minutes(1)))
    func railBadgePrefersCrash() {
        #expect(TabSidebarItem(id: "a", title: "", audio: .playing, showsCrashIndicator: true).railBadge == .crash)
        #expect(TabSidebarItem(id: "a", title: "", audio: .muted).railBadge == .audio(.muted))
        #expect(TabSidebarItem(id: "a", title: "", audio: .playing).railBadge == .audio(.playing))
        #expect(TabSidebarItem(id: "a", title: "").railBadge == nil)
    }

    @available(macOS 13, *)
    @Test("A crashed tab in the rail anchors its explanation on the visible badge", .timeLimit(.minutes(1)))
    func railCrashAnchorsOnBadge() throws {
        let rail = row(TabSidebarItem(id: "a", title: "A", audio: .playing, showsCrashIndicator: true), isCompact: true)
        let anchor = try #require(rail.crashIndicator)
        #expect(!anchor.isHidden)
        #expect(anchor !== rail.crashButton)
        #expect(anchor.frame.size == CGSize(width: 14, height: 14))

        let expanded = row(TabSidebarItem(id: "a", title: "A", showsCrashIndicator: true), isCompact: false)
        #expect(expanded.crashIndicator === expanded.crashButton)
    }

    @available(macOS 13, *)
    @Test("An audio-only rail badge is no crash anchor", .timeLimit(.minutes(1)))
    func railAudioIsNoCrashAnchor() {
        #expect(row(TabSidebarItem(id: "a", title: "A", audio: .muted), isCompact: true).crashIndicator == nil)
    }

    @available(macOS 13, *)
    @Test("Rail rows offer the mute and crash actions to VoiceOver", .timeLimit(.minutes(1)))
    func railRowsExposeBadgeActions() {
        let muted = actionNames(row(TabSidebarItem(id: "a", title: "A", audio: .muted), isCompact: true))
        #expect(muted.contains(UserText.unmuteTab))

        let crashed = actionNames(row(TabSidebarItem(id: "a", title: "A", showsCrashIndicator: true), isCompact: true))
        #expect(crashed.contains(UserText.tabCrashPopoverTitle))
    }
}

@MainActor
@Suite("Tab sidebar row pointer")
struct TabSidebarRowPointerTests {

    private final class Delegate: TabSidebarRowDelegate {
        var actions: [TabSidebarAction] = []
        func rowDidRequest(_ action: TabSidebarAction) { actions.append(action) }
        func rowMenu(for id: TabIdentifier) -> NSMenu? { nil }
        func rowMoveAction(for id: TabIdentifier, by offset: Int) -> TabSidebarAction? { nil }
        func rowDidBeginDrag(_ row: TabSidebarRowView, event: NSEvent) {}
        func rowHoverDidChange(_ row: TabSidebarRowView) {}
    }

    private func makeRow(in window: NSWindow) -> TabSidebarRowView {
        let row = TabSidebarRowView()
        row.frame = NSRect(x: 0, y: 0, width: 240, height: TabSidebarMetrics.rowHeight)
        window.contentView?.addSubview(row)
        row.configure(item: TabSidebarItem(id: "a", title: "A"), state: TabSidebarRowState(),
                      style: TabSidebarStyle(palette: ThemeName.default.designColorPalette), animated: false)
        return row
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @available(macOS 13, *)
    @Test("Hover follows a pointer the row moved away from or under", .timeLimit(.minutes(1)))
    func hoverFollowsStillPointer() {
        let window = makeWindow()
        defer { window.close() }
        let row = makeRow(in: window)
        let inside = row.convert(NSPoint(x: 20, y: 18), to: nil)

        row.refreshHover(atWindowPoint: inside)
        #expect(row.isHovered)
        row.frame.origin.y = 60
        row.refreshHover(atWindowPoint: inside)
        #expect(!row.isHovered)
    }

    @available(macOS 13, *)
    @Test("Middle-click closes the tab; other buttons don't", .timeLimit(.minutes(1)))
    func middleClickCloses() throws {
        let window = makeWindow()
        defer { window.close() }
        let row = makeRow(in: window)
        let delegate = Delegate()
        row.delegate = delegate

        func click(_ button: CGMouseButton) throws -> NSEvent {
            let cgEvent = try #require(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: button))
            return try #require(NSEvent(cgEvent: cgEvent))
        }
        row.otherMouseDown(with: try click(CGMouseButton(rawValue: 3)!))
        #expect(delegate.actions.isEmpty)
        row.otherMouseDown(with: try click(.center))
        #expect(delegate.actions == [.close("a")])
    }
}

@MainActor
@Suite("Tab sidebar row favicon")
struct TabSidebarRowFaviconTests {

    private let style = TabSidebarStyle(palette: ThemeName.default.designColorPalette)

    private func configured(_ items: TabSidebarItem..., in window: NSWindow) -> TabSidebarRowView {
        let row = TabSidebarRowView()
        row.frame = NSRect(x: 0, y: 0, width: 240, height: TabSidebarMetrics.rowHeight)
        window.contentView?.addSubview(row)
        for item in items {
            row.configure(item: item, state: TabSidebarRowState(), style: style, animated: false)
        }
        row.layoutSubtreeIfNeeded()
        return row
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func subview<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        for child in view.subviews {
            if let match = child as? T ?? subview(type, in: child) { return match }
        }
        return nil
    }

    @available(macOS 13, *)
    @Test("A loading tab spins the tab bar's spinner until loading ends", .timeLimit(.minutes(1)))
    func loadingSpins() throws {
        let window = makeWindow()
        defer { window.close() }
        let url = URL(string: "https://example.com")
        let row = configured(TabSidebarItem(id: "a", title: "A", url: url, isLoading: true), in: window)
        let spinner = try #require(subview(SpinnerView.self, in: row))
        #expect(spinner.isAnimating)

        row.configure(item: TabSidebarItem(id: "a", title: "A", url: url), state: TabSidebarRowState(), style: style, animated: false)
        #expect(!spinner.isAnimating)
    }

    @available(macOS 13, *)
    @Test("A page with no favicon shows its letter placeholder", .timeLimit(.minutes(1)))
    func missingFaviconShowsLetter() throws {
        let window = makeWindow()
        defer { window.close() }
        let page = configured(TabSidebarItem(id: "a", title: "A", url: URL(string: "https://example.com")), in: window)
        #expect(try #require(subview(LetterView.self, in: page)).isShown)

        let blank = configured(TabSidebarItem(id: "b", title: "B"), in: window)
        #expect(!(try #require(subview(LetterView.self, in: blank)).isShown))
    }

    @available(macOS 13, *)
    @Test("A Fire window's home tab tints its icon, as the tab bar does", .timeLimit(.minutes(1)))
    func fireHomeTintsIcon() throws {
        let window = makeWindow()
        defer { window.close() }
        let fire = configured(TabSidebarItem(id: "a", title: "A", tintsFavicon: true), in: window)
        #expect(try #require(subview(FaviconImageView.self, in: fire)).contentTintColor != nil)

        let plain = configured(TabSidebarItem(id: "b", title: "B"), in: window)
        #expect(try #require(subview(FaviconImageView.self, in: plain)).contentTintColor == nil)
    }
}
