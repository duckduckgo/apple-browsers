//
//  TabSidebarSnapshotTests.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons
import XCTest

@testable import DuckDuckGo_Privacy_Browser

/// Renders the sidebar list offscreen at 2x into PNGs, one per state, for pixel comparison between implementations.
/// Runs only when `TABSIDEBAR_SNAPSHOT_DIR` is set (pass `TEST_RUNNER_TABSIDEBAR_SNAPSHOT_DIR` to xcodebuild).
@MainActor
final class TabSidebarSnapshotTests: XCTestCase {

    func testRenderSidebarStates() throws {
        guard let directory = ProcessInfo.processInfo.environment["TABSIDEBAR_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set TABSIDEBAR_SNAPSHOT_DIR to render the sidebar snapshots")
        }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var manifest: [String] = []
        for state in TabSidebarSnapshotState.all {
            let (png, scale) = try render(state)
            try png.write(to: url.appendingPathComponent("\(state.name).png"))
            manifest.append("\(state.name) \(Int(state.size.width))x\(Int(state.size.height)) backingScale=\(scale)")
        }
        try manifest.joined(separator: "\n").appending("\n").write(to: url.appendingPathComponent("manifest.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: - Harness

    private func render(_ state: TabSidebarSnapshotState) throws -> (Data, CGFloat) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: state.size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: state.isDark ? .darkAqua : .aqua)
        let container = SnapshotBackgroundView(frame: NSRect(origin: .zero, size: state.size))
        container.color = NSColor(designSystemColor: .surfaceSecondary, palette: state.theme.designColorPalette)
        window.contentView = container

        let list = TabSidebarSnapshotRenderer.makeListView(for: state)
        list.frame = container.bounds
        list.autoresizingMask = [.width, .height]
        container.addSubview(list)
        // A window that never orders in gets no tracking-area pass, and the tab bar's buttons draw their fill in it, in the app's appearance.
        let appAppearance = NSApp.appearance
        NSApp.appearance = window.appearance
        defer { NSApp.appearance = appAppearance }
        settle(window)
        updateTrackingAreas(in: container)
        settle(window)

        if let hoveredID = state.hoveredID {
            let point = try XCTUnwrap(TabSidebarSnapshotRenderer.center(ofRow: hoveredID, in: state), "No row \(hoveredID)")
            hover(at: point, in: window)
            settle(window)
        }

        let bounds = container.bounds
        let scale: CGFloat = 2
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: Int(bounds.width * scale),
                                                 pixelsHigh: Int(bounds.height * scale),
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        rep.size = bounds.size
        container.cacheDisplay(in: bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        window.close()
        TabSidebarSnapshotRenderer.didFinishRendering()
        return (png, window.backingScaleFactor)
    }

    private func settle(_ window: NSWindow) {
        for _ in 0..<6 {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func updateTrackingAreas(in view: NSView) {
        view.updateTrackingAreas()
        view.subviews.forEach(updateTrackingAreas)
    }

    /// Delivers mouse-entered and mouse-moved to every tracking area under `point` (window coordinates, top-left origin).
    private func hover(at point: NSPoint, in window: NSWindow) {
        guard let root = window.contentView else { return }
        window.acceptsMouseMovedEvents = true
        let location = NSPoint(x: point.x, y: root.bounds.height - point.y)
        let moved = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        var views: [NSView] = [root]
        while let view = views.popLast() {
            views.append(contentsOf: view.subviews)
            let local = view.convert(location, from: nil)
            for area in view.trackingAreas {
                let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                guard rect.contains(local), let owner = area.owner as? NSResponder else { continue }
                // The tracking number is the area itself, so the event carries it as a real one would.
                let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: location, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self),
                                                     userData: nil)
                if let entered { owner.mouseEntered(with: entered) }
                if let moved, area.options.contains(.mouseMoved) { owner.mouseMoved(with: moved) }
            }
        }
        if let moved { window.sendEvent(moved) }
    }
}

private final class SnapshotBackgroundView: NSView {
    var color: NSColor = .clear

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }
}

// MARK: - States

/// One sidebar state; both implementations render from it.
struct TabSidebarSnapshotState {

    enum Audio {
        case playing
        case muted
    }

    struct Row {
        let id: String
        let title: String
        let favicon: NSImage?
        var isLoading = false
        var audio: Audio?
        var isCrashed = false
    }

    /// The host's traffic-light metrics, fixed so every run matches.
    static let railWidth: CGFloat = 76
    static let expandedListPadding: CGFloat = 8

    let name: String
    var pinned: [Row] = Self.pinnedRows
    var tabs: [Row] = Self.tabRows
    var selectedID: String? = "t2"
    var hoveredID: String?
    var isCompact = false
    var expandedWidth: CGFloat = 256
    var height: CGFloat = 560
    var theme: ThemeName = .default
    var isDark = false
    var isBurner = false

    var size: CGSize { CGSize(width: isCompact ? Self.railWidth : expandedWidth, height: height) }

    private static let icons = DesignSystemImages.Color.Size16.self

    static let pinnedRows: [Row] = [
        Row(id: "p1", title: "Duck.ai", favicon: icons.aiChat),
        Row(id: "p2", title: "Calendar", favicon: icons.calendarDay),
        Row(id: "p3", title: "Bookmarks", favicon: icons.bookmark),
    ]

    static let tabRows: [Row] = [
        Row(id: "t1", title: "DuckDuckGo — Privacy, simplified.", favicon: icons.browser),
        Row(id: "t2", title: "A very long article title that keeps going well past the sidebar width", favicon: icons.bookmarkFavorite),
        Row(id: "t3", title: "Lo-fi beats to browse to", favicon: icons.appearance, audio: .playing),
        Row(id: "t4", title: "Muted video with a long title that truncates", favicon: icons.cookie, audio: .muted),
        Row(id: "t5", title: "No favicon here", favicon: nil),
        Row(id: "t6", title: "", favicon: icons.chat),
        Row(id: "t7", title: "Swift Forums", favicon: icons.dashboard),
    ]

    static let loadingRows: [Row] = [
        Row(id: "t1", title: "DuckDuckGo — Privacy, simplified.", favicon: icons.browser),
        Row(id: "t2", title: "Loading with a favicon", favicon: icons.bookmarkFavorite, isLoading: true),
        Row(id: "t3", title: "Loading before a favicon", favicon: nil, isLoading: true),
    ]

    /// Rail badges: playing, muted, crashed, and crashed while playing (crash wins); the selected tab plays.
    static let badgeRows: [Row] = [
        Row(id: "t1", title: "Playing", favicon: icons.browser, audio: .playing),
        Row(id: "t2", title: "Selected and playing", favicon: icons.bookmarkFavorite, audio: .playing),
        Row(id: "t3", title: "Muted", favicon: icons.appearance, audio: .muted),
        Row(id: "t4", title: "Crashed", favicon: icons.cookie, isCrashed: true),
        Row(id: "t5", title: "Crashed while playing", favicon: nil, audio: .playing, isCrashed: true),
        Row(id: "t6", title: "Nothing", favicon: icons.chat),
    ]

    static let badgePinnedRows: [Row] = [
        Row(id: "p1", title: "Duck.ai", favicon: icons.aiChat, audio: .muted),
        Row(id: "p2", title: "Calendar", favicon: icons.calendarDay, isCrashed: true),
        Row(id: "p3", title: "Bookmarks", favicon: icons.bookmark),
    ]

    static let manyRows: [Row] = (1...20).map { index in
        Row(id: "t\(index)", title: "Tab number \(index)", favicon: [icons.browser, icons.cookie, icons.chat, icons.dashboard][index % 4])
    }

    static let all: [TabSidebarSnapshotState] = [
        .init(name: "expanded-light"),
        .init(name: "expanded-dark", isDark: true),
        .init(name: "expanded-violet-light", theme: .violet),
        .init(name: "expanded-desert-dark", theme: .desert, isDark: true),
        .init(name: "expanded-no-pinned-light", pinned: []),
        .init(name: "expanded-narrow-light", expandedWidth: 200),
        .init(name: "rail-light", isCompact: true),
        .init(name: "rail-dark", isCompact: true, isDark: true),
        .init(name: "hover-tab-light", hoveredID: "t5"),
        .init(name: "hover-tab-dark", hoveredID: "t3", isDark: true),
        .init(name: "hover-pinned-light", hoveredID: "p2"),
        .init(name: "hover-selected-light", hoveredID: "t2"),
        .init(name: "rail-hover-selected-light", hoveredID: "t2", isCompact: true),
        .init(name: "rail-hover-tab-dark", hoveredID: "t5", isCompact: true, isDark: true),
        .init(name: "sticky-light", tabs: manyRows, height: 480),
        .init(name: "sticky-dark", tabs: manyRows, height: 480, isDark: true),
        .init(name: "rail-sticky-light", tabs: manyRows, isCompact: true, height: 480),
        .init(name: "loading-light", tabs: loadingRows, selectedID: "t1"),
        .init(name: "loading-dark", tabs: loadingRows, selectedID: "t1", isDark: true),
        .init(name: "loading-fire-light", tabs: loadingRows, selectedID: "t1", isBurner: true),
        .init(name: "loading-rail-light", tabs: loadingRows, selectedID: "t1", isCompact: true),
        .init(name: "rail-badges-light", pinned: badgePinnedRows, tabs: badgeRows, isCompact: true),
        .init(name: "rail-badges-dark", pinned: badgePinnedRows, tabs: badgeRows, isCompact: true, isDark: true),
        .init(name: "rail-badges-hover-selected-light", pinned: badgePinnedRows, tabs: badgeRows, hoveredID: "t2", isCompact: true),
        .init(name: "rail-badges-hover-selected-dark", pinned: badgePinnedRows, tabs: badgeRows, hoveredID: "t2", isCompact: true, isDark: true),
        .init(name: "expanded-badges-light", pinned: badgePinnedRows, tabs: badgeRows),
    ]

    // swiftlint:disable:next function_parameter_count
    init(name: String, pinned: [Row] = Self.pinnedRows, tabs: [Row] = Self.tabRows, selectedID: String? = "t2", hoveredID: String? = nil,
         isCompact: Bool = false, expandedWidth: CGFloat = 256, height: CGFloat = 560, theme: ThemeName = .default,
         isDark: Bool = false, isBurner: Bool = false) {
        self.name = name
        self.pinned = pinned
        self.tabs = tabs
        self.selectedID = selectedID
        self.hoveredID = hoveredID
        self.isCompact = isCompact
        self.expandedWidth = expandedWidth
        self.height = height
        self.theme = theme
        self.isDark = isDark
        self.isBurner = isBurner
    }
}

// MARK: - Implementation under test

/// The only part that changes between implementations.
@MainActor
enum TabSidebarSnapshotRenderer {

    private static var controllers: [TabSidebarListViewController] = []

    static func didFinishRendering() {
        controllers.removeAll()
    }

    static func makeListView(for state: TabSidebarSnapshotState) -> NSView {
        let style = TabSidebarStyle(palette: state.theme.designColorPalette, loadingColor: state.isBurner ? .accentFirePrimary : .accentPrimary)
        let configuration = TabSidebarListViewController.Configuration(layout: state.isCompact ? .compact : .expanded,
                                                                       railWidth: TabSidebarSnapshotState.railWidth,
                                                                       expandedListPadding: TabSidebarSnapshotState.expandedListPadding,
                                                                       style: style)
        let controller = TabSidebarListViewController(configuration: configuration)
        controller.setContent(TabSidebarContent(pinned: state.pinned.map(item), tabs: state.tabs.map(item), selectedID: state.selectedID), animated: false)
        controllers.append(controller)
        let view = controller.view
        if let rotation = ringRotations[state.name] {
            setRingRotation(rotation, in: view)
        }
        return view
    }

    /// SwiftUI's ring angle in each baseline loading state, as `ringphase.swift` measured it (TABSIDEBAR_RING_PHASES).
    private static let ringRotations: [String: CGFloat] = {
        guard let path = ProcessInfo.processInfo.environment["TABSIDEBAR_RING_PHASES"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var rotations: [String: CGFloat] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2, let degrees = Double(parts[1]) { rotations[String(parts[0])] = CGFloat(degrees) }
        }
        return rotations
    }()

    /// Turns every ring to `degrees` clockwise; layout runs later, so the turn is applied after the view settles.
    private static func setRingRotation(_ degrees: CGFloat, in view: NSView) {
        DispatchQueue.main.async {
            var views: [NSView] = [view]
            while let next = views.popLast() {
                views.append(contentsOf: next.subviews)
                guard next is TabSidebarLoadingView else { continue }
                for layer in next.layer?.sublayers ?? [] where layer is CAGradientLayer {
                    layer.removeAllAnimations()
                    layer.transform = CATransform3DMakeRotation(degrees * .pi / 180, 0, 0, 1)
                }
            }
        }
    }

    /// A row's centre from the top-left, by the layout's metrics: list padding 8, pinned rows 36 + 8, separator 17, rows 36 + 2.
    static func center(ofRow id: String, in state: TabSidebarSnapshotState) -> NSPoint? {
        let x = state.size.width / 2
        if let index = state.pinned.firstIndex(where: { $0.id == id }) {
            return NSPoint(x: x, y: 8 + CGFloat(index) * 44 + 18)
        }
        guard let index = state.tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let pinnedHeight = state.pinned.isEmpty ? 0 : CGFloat(state.pinned.count) * 44 - 8 + 17
        return NSPoint(x: x, y: 8 + pinnedHeight + CGFloat(index) * 38 + 18)
    }

    private static func item(_ row: TabSidebarSnapshotState.Row) -> TabSidebarItem {
        let audio: TabSidebarItem.AudioState? = switch row.audio {
        case .playing: .playing
        case .muted: .muted
        case nil: nil
        }
        return TabSidebarItem(id: row.id, title: row.title, favicon: row.favicon, isLoading: row.isLoading, audio: audio,
                              showsCrashIndicator: row.isCrashed)
    }
}
