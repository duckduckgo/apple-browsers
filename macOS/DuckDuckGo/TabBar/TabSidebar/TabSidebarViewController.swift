//
//  TabSidebarViewController.swift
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
import Combine
import DesignResourcesKit
import SwiftUI
import UIComponents

/// Hosts the shared `TabSidebarView` down a window's full height, expanded or as a rail of favicons, with the traffic lights at its top.
/// Lives between `install(in:parent:)` and `uninstall()`; the window's tab bar takes over again after that.
@MainActor
final class TabSidebarViewController: NSViewController, ThemeUpdateListening {

    enum Constants {
        static let defaultWidth: CGFloat = 240
        static let widthRange: ClosedRange<CGFloat> = 200...360
        static let resizeHandleWidth: CGFloat = 6
        static let separatorWidth: CGFloat = 1
    }

    let themeManager: ThemeManaging
    var themeUpdateCancellable: AnyCancellable?

    /// Called after each presentation change, e.g. to update the toggle's glyph.
    var onPresentationChange: (TabSidebarPresentation) -> Void = { _ in }

    private(set) var state: TabSidebarPresentationState
    var presentation: TabSidebarPresentation { state.presentation }
    /// The expanded width, kept while the sidebar is a rail.
    private(set) var expandedWidth: CGFloat
    /// The rail's width: as much room right of the traffic lights as left of them.
    private(set) var railWidth: CGFloat = TabSidebarMetrics.compactWidth
    /// The open list's side padding, matching the traffic lights' inset from the window's edge.
    private(set) var expandedListPadding: CGFloat?

    private let adapter: TabSidebarContentAdapter
    private let appearancePreferences: AppearancePreferences
    private weak var mainView: MainView?

    /// The toolbar's surface, as on iPadOS; the separator is the only division from the content.
    private let backgroundView = ColorView(frame: .zero)
    /// The traffic-light row above the tabs, which drags the window.
    private let titlebarDraggingView = WindowDraggingView()
    private let separatorView = ColorView(frame: .zero)
    private lazy var hostingView = NSHostingView(rootView: makeRootView())
    private let resizeHandle = TabSidebarResizeHandle()
    /// The list keeps its width while the sidebar's clip animates, so SwiftUI doesn't lay out every frame.
    private lazy var hostingWidthConstraint = hostingView.widthAnchor.constraint(equalToConstant: listWidth)
    /// Bumped by each presentation change, so a superseded collapse doesn't narrow the list when it ends.
    private var animationGeneration = 0

    init(adapter: TabSidebarContentAdapter,
         appearancePreferences: AppearancePreferences,
         themeManager: ThemeManaging) {
        self.adapter = adapter
        self.appearancePreferences = appearancePreferences
        self.themeManager = themeManager
        self.state = TabSidebarPresentationState(layout: appearancePreferences.isTabSidebarCompact ? .compact : .expanded)
        self.expandedWidth = Self.clampedWidth(appearancePreferences.tabSidebarWidth ?? Constants.defaultWidth)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarViewController: Bad initializer")
    }

    static func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, Constants.widthRange.lowerBound), Constants.widthRange.upperBound)
    }

    /// The width the sidebar takes in its current layout.
    var width: CGFloat {
        state.layout == .compact ? railWidth : expandedWidth
    }

    /// Open, the list stops at the separator so its padding reads the same on both sides;
    /// as a rail it spans the full width, so favicons centre under the traffic lights.
    private var listWidth: CGFloat {
        state.layout == .compact ? width : width - Constants.separatorWidth
    }

    // MARK: - View

    override func loadView() {
        let view = NSView()
        view.setAccessibilityElement(false)

        for subview in [backgroundView, titlebarDraggingView, hostingView, separatorView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: separatorView.leadingAnchor),
            backgroundView.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            titlebarDraggingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titlebarDraggingView.trailingAnchor.constraint(equalTo: separatorView.leadingAnchor),
            titlebarDraggingView.topAnchor.constraint(equalTo: view.topAnchor),
            titlebarDraggingView.bottomAnchor.constraint(equalTo: hostingView.topAnchor),

            hostingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingWidthConstraint,
            hostingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            separatorView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separatorView.topAnchor.constraint(equalTo: view.topAnchor),
            separatorView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            separatorView.widthAnchor.constraint(equalToConstant: Constants.separatorWidth),
        ])
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        subscribeToThemeChanges()
        applyThemeStyle()
    }

    private func makeRootView() -> TabSidebarRootView {
        TabSidebarRootView(model: adapter.model,
                           strings: Self.strings,
                           layout: state.layout,
                           railWidth: railWidth,
                           expandedListPadding: expandedListPadding,
                           palette: themeManager.theme.name.designColorPalette)
    }

    private func updateRootView() {
        hostingView.rootView = makeRootView()
    }

    private static var strings: TabSidebarStrings {
        TabSidebarStrings(newTab: UserText.mainMenuFileNewTab,
                          closeTab: UserText.closeTab,
                          muteTab: UserText.muteTab,
                          unmuteTab: UserText.unmuteTab,
                          moveUp: UserText.tabSidebarMoveTabUp,
                          moveDown: UserText.tabSidebarMoveTabDown,
                          pinnedTabs: UserText.tabSidebarPinnedTabs,
                          untitled: UserText.tabUntitledTitle)
    }

    func applyThemeStyle(theme: ThemeStyleProviding) {
        backgroundView.backgroundColor = theme.colorsProvider.navigationBackgroundColor
        // Same line as the divider under the toolbar.
        separatorView.backgroundColor = theme.addToolbarShadow ? theme.palette.unifiedInputFieldFillSecondary : NSColor(resource: .addressBarSolidSeparator)
        updateRootView()
    }

    // MARK: - Install

    func install(in mainView: MainView, parent: NSViewController) {
        self.mainView = mainView
        parent.addAndLayoutChild(self, into: mainView.tabSidebarContainerView)
        mainView.tabSidebarContainerView.wantsLayer = true
        mainView.tabSidebarContainerView.layer?.masksToBounds = true

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        mainView.addSubview(resizeHandle, positioned: .above, relativeTo: mainView.tabSidebarContainerView)
        NSLayoutConstraint.activate([
            // The tabs start below the navigation bar's row, which the traffic lights share.
            hostingView.topAnchor.constraint(equalTo: mainView.divider.bottomAnchor),

            resizeHandle.centerXAnchor.constraint(equalTo: mainView.tabSidebarContainerView.trailingAnchor),
            resizeHandle.topAnchor.constraint(equalTo: mainView.divider.bottomAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: mainView.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: Constants.resizeHandleWidth),
        ])
        resizeHandle.widthAtDragStart = { [weak self] in self?.width ?? Constants.defaultWidth }
        resizeHandle.onResize = { [weak self] width, isFinished in self?.resize(to: width, isFinished: isFinished) }

        mainView.isTabSidebarLayout = true
        apply(animated: false)
    }

    /// Fits the sidebar to the window's traffic lights: the rail's width, in which favicons centre in both layouts,
    /// and the open list's side padding.
    func setTrafficLightMetrics(railWidth newWidth: CGFloat, expandedListPadding padding: CGFloat) {
        guard newWidth > 0, newWidth != railWidth || padding != expandedListPadding else { return }
        railWidth = newWidth
        expandedListPadding = padding
        updateRootView()
        guard mainView != nil else { return }
        hostingWidthConstraint.constant = listWidth
        mainView?.layoutTabSidebar(width: width, isHidden: presentation == .hiddenInFullScreen, animated: false)
    }

    func uninstall() {
        resizeHandle.removeFromSuperview()
        mainView?.isTabSidebarLayout = false
        removeCompletely()
    }

    // MARK: - Presentation

    /// Applies `event`; the toolbar button and edge snaps unfurl the sidebar, keyboard and menu switch it at once.
    func handle(_ event: TabSidebarPresentationState.Event, animated: Bool = false) {
        let oldPresentation = presentation
        state.handle(event)
        appearancePreferences.isTabSidebarCompact = state.layout == .compact
        guard presentation != oldPresentation else { return }
        apply(animated: animated)
    }

    /// Unfurls by animating only the sidebar's clip and the content column's edge; the list is already at its widest.
    private func apply(animated: Bool) {
        guard let mainView else { return }
        animationGeneration += 1
        let generation = animationGeneration
        let isHidden = presentation == .hiddenInFullScreen
        resizeHandle.isHidden = isHidden
        updateRootView()
        onPresentationChange(presentation)

        let shouldAnimate = animated && mainView.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Expanding widens the list first; collapsing keeps it wide until the clip has closed over it.
        hostingWidthConstraint.constant = shouldAnimate ? max(listWidth, hostingWidthConstraint.constant) : listWidth
        guard shouldAnimate else {
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: false)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = TabSidebarMetrics.unfurlDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.animationGeneration == generation else { return }
                self.hostingWidthConstraint.constant = self.listWidth
            }
        })
    }

    /// Follows a drag of the sidebar's edge: narrower than `collapseWidth` snaps to the rail, wider expands it again.
    private func resize(to proposedWidth: CGFloat, isFinished: Bool) {
        let wasCompact = state.layout == .compact
        let oldPresentation = presentation
        state.handle(.dragged(width: proposedWidth))
        if state.layout == .expanded {
            // Out of the rail, the sidebar comes back at its remembered width before following the pointer.
            expandedWidth = wasCompact ? max(expandedWidth, Self.clampedWidth(proposedWidth)) : Self.clampedWidth(proposedWidth)
        }
        if presentation != oldPresentation {
            appearancePreferences.isTabSidebarCompact = state.layout == .compact
            apply(animated: true)
        } else {
            hostingWidthConstraint.constant = listWidth
            mainView?.layoutTabSidebar(width: width, isHidden: false, animated: false)
        }
        if isFinished, state.layout == .expanded {
            appearancePreferences.tabSidebarWidth = expandedWidth
        }
    }
}

// MARK: - SwiftUI root

private struct TabSidebarRootView: View {
    let model: TabSidebarModel
    let strings: TabSidebarStrings
    let layout: TabSidebarLayout
    let railWidth: CGFloat
    let expandedListPadding: CGFloat?
    let palette: ColorPalette

    var body: some View {
        TabSidebarView(model: model, strings: strings, layout: layout, compactWidth: railWidth, expandedListPadding: expandedListPadding)
            .environment(\.designSystemPalette, palette)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(UserText.tabSidebarAccessibilityLabel)
    }
}

// MARK: - Resize handle

/// Straddles the sidebar's trailing edge; dragging it resizes the sidebar.
private final class TabSidebarResizeHandle: NSView {
    var widthAtDragStart: () -> CGFloat = { 0 }
    var onResize: (_ width: CGFloat, _ isFinished: Bool) -> Void = { _, _ in }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let startX = event.locationInWindow.x
        let startWidth = widthAtDragStart()
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { event, stop in
            guard let event else { return }
            let delta = event.locationInWindow.x - startX
            let isFinished = event.type == .leftMouseUp
            onResize(startWidth + delta, isFinished)
            if isFinished {
                stop.pointee = true
            }
        }
    }
}
