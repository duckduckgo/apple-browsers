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

    private let style = TabSidebarStyle(palette: ThemeName.default.designColorPalette, loadingColor: .accentPrimary)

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
        #expect(anchor.frame.size == CGSize(width: 20, height: 20))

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
        let strings = TabSidebarStrings.current
        let muted = actionNames(row(TabSidebarItem(id: "a", title: "A", audio: .muted), isCompact: true))
        #expect(muted.contains(strings.unmuteTab))

        let crashed = actionNames(row(TabSidebarItem(id: "a", title: "A", showsCrashIndicator: true), isCompact: true))
        #expect(crashed.contains(UserText.tabCrashPopoverTitle))
    }
}

@MainActor
@Suite("Tab sidebar loading ring")
struct TabSidebarLoadingViewTests {

    private func animationCount(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        return (layer.animationKeys()?.count ?? 0) + (layer.sublayers ?? []).map(animationCount).reduce(0, +)
    }

    private func removeAnimations(_ layer: CALayer?) {
        layer?.removeAllAnimations()
        layer?.sublayers?.forEach(removeAnimations)
    }

    @available(macOS 13, *)
    @Test("A running ring restarts its motion when Reduce Motion changes", .timeLimit(.minutes(1)))
    func reduceMotionChangeRestartsRing() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = TabSidebarLoadingView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        view.style = TabSidebarStyle(palette: ThemeName.default.designColorPalette, loadingColor: .accentPrimary)
        window.contentView?.addSubview(view)
        view.configure(favicon: nil, isLoading: true, animated: false)
        #expect(animationCount(view.layer) > 0)

        removeAnimations(view.layer)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(animationCount(view.layer) > 0)
    }
}
