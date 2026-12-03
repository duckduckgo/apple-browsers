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
        static let defaultWidth: CGFloat = 256
        static let widthRange: ClosedRange<CGFloat> = 200...400
        static let resizeHandleWidth: CGFloat = 6
        /// Expand on Hover, as on Windows: the pointer rests this long before the rail opens, and is gone this long before it closes.
        static let peekOpenDelay: TimeInterval = 0.08
        static let peekCloseDelay: TimeInterval = 0.1
        static let peekOpenDuration: TimeInterval = 0.15
        static let peekCloseDuration: TimeInterval = 0.1
    }

    let themeManager: ThemeManaging
    var themeUpdateCancellable: AnyCancellable?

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

    /// The traffic-light row above the tabs, which drags the window. The window material shows through: see `MainView.tabSidebarBackdropView`.
    private let titlebarDraggingView = WindowDraggingView()
    private lazy var hostingView = NSHostingView(rootView: makeRootView())
    private let resizeHandle = TabSidebarResizeHandle()
    /// The panel's own material while the rail opens over the page.
    private let peekBackdropView = TabSidebarBackdropView(blendingMode: .withinWindow)
    /// The rail is open over the page (Expand on Hover). The presentation stays compact throughout.
    private var isPeeking = false
    private var pendingHover: DispatchWorkItem?
    /// The list keeps its width while the sidebar's clip animates, so SwiftUI doesn't lay out every frame.
    private lazy var hostingWidthConstraint = hostingView.widthAnchor.constraint(equalToConstant: width)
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

    private var displayedLayout: TabSidebarLayout { isPeeking ? .expanded : state.layout }
    private var displayedWidth: CGFloat { isPeeking ? expandedWidth : width }

    // MARK: - View

    override func loadView() {
        let view = TabSidebarHoverView()
        view.setAccessibilityElement(false)
        view.onHover = { [weak self] isInside in self?.pointerDidHover(isInside) }
        peekBackdropView.alphaValue = 0

        for subview in [peekBackdropView, titlebarDraggingView, hostingView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            peekBackdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            peekBackdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            peekBackdropView.topAnchor.constraint(equalTo: view.topAnchor),
            peekBackdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            titlebarDraggingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titlebarDraggingView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            titlebarDraggingView.topAnchor.constraint(equalTo: view.topAnchor),
            titlebarDraggingView.bottomAnchor.constraint(equalTo: hostingView.topAnchor),

            hostingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingWidthConstraint,
            hostingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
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
                           layout: displayedLayout,
                           railWidth: railWidth,
                           expandedListPadding: expandedListPadding,
                           palette: themeManager.theme.name.designColorPalette,
                           loadingColor: adapter.isBurner ? .accentFirePrimary : .accentPrimary,
                           toolbar: toolbar)
    }

    /// Sits under the traffic lights, which hold the corner Windows gives it.
    private var toolbar: TabSidebarToolbar {
        let isDocked = presentation == .expanded
        return TabSidebarToolbar(toggleLabel: isDocked ? UserText.collapseTabSidebar : UserText.expandTabSidebar,
                                 isDocked: isDocked,
                                 toggle: { [weak self] in self?.handle(.toggle, animated: true) },
                                 menuLabel: UserText.tabSidebarOptions,
                                 menu: { [weak self] in self?.optionsMenu ?? [] })
    }

    private var optionsMenu: [TabSidebarMenuItem] {
        [.toggle(UserText.tabSidebarExpandOnHover, isOn: appearancePreferences.tabSidebarExpandsOnHover) { [weak self] in
            guard let self else { return }
            appearancePreferences.tabSidebarExpandsOnHover.toggle()
            updateRootView()
        }]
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
        mainView?.tabSidebarBackdropView.tint = theme.palette.surfaceBackdrop
        mainView?.pageCardView.color = theme.palette.shadowPrimary
        mainView?.tabSidebarPeekCardView.color = theme.palette.shadowSecondary
        peekBackdropView.tint = theme.palette.surfaceBackdrop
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
        applyThemeStyle()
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
        hostingWidthConstraint.constant = width
        mainView?.layoutTabSidebar(width: width, isHidden: presentation == .hiddenInFullScreen, animated: false)
    }

    func uninstall() {
        pendingHover?.cancel()
        endPeek()
        resizeHandle.removeFromSuperview()
        mainView?.isTabSidebarLayout = false
        removeCompletely()
    }

    // MARK: - Presentation

    /// Applies `event`; the toolbar button and edge snaps unfurl the sidebar, keyboard and menu switch it at once.
    func handle(_ event: TabSidebarPresentationState.Event, animated: Bool = false) {
        // Docking from the hover panel keeps the open list where it is; the page then makes room.
        endPeek()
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

        let shouldAnimate = animated && mainView.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Expanding widens the list first; collapsing keeps it wide until the clip has closed over it.
        hostingWidthConstraint.constant = shouldAnimate ? max(width, hostingWidthConstraint.constant) : width
        guard shouldAnimate else {
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: false)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = TabSidebarMetrics.unfurlDuration
            let (c1x, c1y, c2x, c2y) = TabSidebarMetrics.unfurlTimingControlPoints
            context.timingFunction = CAMediaTimingFunction(controlPoints: c1x, c1y, c2x, c2y)
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.animationGeneration == generation else { return }
                self.hostingWidthConstraint.constant = self.width
            }
        })
    }

    // MARK: - Expand on Hover

    private func pointerDidHover(_ isInside: Bool) {
        pendingHover?.cancel()
        guard appearancePreferences.tabSidebarExpandsOnHover, presentation == .compact else { return }
        guard isInside != isPeeking else { return }
        let work = DispatchWorkItem { [weak self] in self?.setPeeking(isInside) }
        pendingHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isInside ? Constants.peekOpenDelay : Constants.peekCloseDelay), execute: work)
    }

    /// Opens the rail over the page at the expanded width, or closes it again; the page doesn't move.
    private func setPeeking(_ isPeeking: Bool) {
        guard let mainView, isPeeking != self.isPeeking else { return }
        // A context menu or the options menu takes the pointer away; keep the panel until it closes.
        if !isPeeking, RunLoop.current.currentMode == .eventTracking {
            pointerDidHover(false)
            return
        }
        self.isPeeking = isPeeking
        animationGeneration += 1
        let generation = animationGeneration
        resizeHandle.isHidden = isPeeking
        updateRootView()
        if isPeeking {
            mainView.setTabSidebarPeeking(true)
        }
        hostingWidthConstraint.constant = max(displayedWidth, hostingWidthConstraint.constant)
        let shouldAnimate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = shouldAnimate ? (isPeeking ? Constants.peekOpenDuration : Constants.peekCloseDuration) : 0
            let (c1x, c1y, c2x, c2y) = TabSidebarMetrics.unfurlTimingControlPoints
            context.timingFunction = CAMediaTimingFunction(controlPoints: c1x, c1y, c2x, c2y)
            mainView.layoutTabSidebar(width: displayedWidth, contentLeading: railWidth, isHidden: false, animated: shouldAnimate)
            (shouldAnimate ? peekBackdropView.animator() : peekBackdropView).alphaValue = isPeeking ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.animationGeneration == generation else { return }
                self.hostingWidthConstraint.constant = self.displayedWidth
                if !self.isPeeking {
                    mainView.setTabSidebarPeeking(false)
                }
            }
        })
    }

    /// Drops the hover panel at once, before another presentation change takes over.
    private func endPeek() {
        guard isPeeking else { return }
        isPeeking = false
        peekBackdropView.alphaValue = 0
        mainView?.setTabSidebarPeeking(false)
        resizeHandle.isHidden = presentation == .hiddenInFullScreen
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
            hostingWidthConstraint.constant = width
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
    let loadingColor: DesignSystemColor
    let toolbar: TabSidebarToolbar

    var body: some View {
        TabSidebarView(model: model,
                       strings: strings,
                       layout: layout,
                       compactWidth: railWidth,
                       expandedListPadding: expandedListPadding,
                       loadingColor: loadingColor,
                       toolbar: toolbar)
            .environment(\.designSystemPalette, palette)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(UserText.tabSidebarAccessibilityLabel)
    }
}

// MARK: - Hover tracking

/// Reports the pointer entering and leaving the sidebar, wherever its edge is.
private final class TabSidebarHoverView: NSView {
    var onHover: (Bool) -> Void = { _ in }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        onHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover(false)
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
