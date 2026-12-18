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
import DesignResourcesKitIcons

/// Shows the tab list down a window's full height, expanded or as a rail of favicons, with the traffic lights at its top.
/// Lives between `install(in:parent:)` and `uninstall()`; the window's tab bar takes over again after that.
@MainActor
final class TabSidebarViewController: NSViewController, ThemeUpdateListening {

    enum Constants {
        static let defaultWidth: CGFloat = 256
        static let widthRange: ClosedRange<CGFloat> = 200...400
        static let resizeHandleWidth: CGFloat = 6
        /// The rail opens on hover, as on Windows: the pointer rests this long before the rail opens, and is gone this long before it closes.
        static let peekOpenDelay: TimeInterval = 0.08
        static let peekCloseDelay: TimeInterval = 0.1
        /// The toolbar row's buttons sit this far in from the rail's edge (the toggle) and the sidebar's (the options button).
        static let toolbarButtonInset: CGFloat = 10
        /// PROTOTYPE: in split layouts the toggle's centre (8 + 28 / 2) sits over the first tab's favicon centre (22pt in).
        static let splitToggleInset: CGFloat = 8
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
    private let instrumentation: TabSidebarInstrumentation
    private weak var mainView: MainView?
    private weak var navigationBar: NavigationBarViewController?

    /// The traffic-light row above the tabs, which drags the window. The window material shows through: see `MainView.tabSidebarBackdropView`.
    private let titlebarDraggingView = WindowDraggingView()
    /// Sits in the toolbar row just past the rail, at the same spot in every presentation: in the navigation bar
    /// beside the rail, on the sidebar once it opens. Lives in `MainView`, above both.
    private let toggleButton = MouseOverButton(frame: .zero)
    private var toggleLeadingConstraint: NSLayoutConstraint?
    /// Sidebar options, at the open sidebar's trailing edge; fades with the titles.
    private let optionsButton = MouseOverButton(frame: .zero)
    private lazy var toolbarButtonSizeConstraints = [toggleButton, optionsButton].flatMap {
        [$0.widthAnchor.constraint(equalToConstant: 28), $0.heightAnchor.constraint(equalToConstant: 28)]
    }
    /// The toolbar's bottom line, carried across the sidebar in the toolbar divider's colour.
    private let toolbarLineView = ColorView(frame: .zero)
    private lazy var listViewController = makeListViewController()
    private var listView: NSView { listViewController.view }
    private let resizeHandle = TabSidebarResizeHandle()
    /// The panel's own material while the rail opens over the page.
    private let peekBackdropView = TabSidebarBackdropView(blendingMode: .withinWindow)
    /// The rail is open over the page (the pointer rests on it). The presentation stays compact throughout.
    private var isPeeking = false
    private var pendingHover: DispatchWorkItem?
    /// The list keeps its width while the sidebar's clip animates, so it doesn't lay out every frame.
    private lazy var listWidthConstraint = listView.widthAnchor.constraint(equalToConstant: width)
    /// Bumped by each presentation change, so a superseded collapse doesn't narrow the list when it ends.
    private var animationGeneration = 0
    /// The layout and expanded width when the current edge drag began.
    private var dragStart: (layout: TabSidebarLayout, width: CGFloat)?

    init(adapter: TabSidebarContentAdapter,
         appearancePreferences: AppearancePreferences,
         themeManager: ThemeManaging,
         instrumentation: TabSidebarInstrumentation = DefaultTabSidebarInstrumentation()) {
        self.adapter = adapter
        self.appearancePreferences = appearancePreferences
        self.instrumentation = instrumentation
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

        configureToolbarButton(toggleButton, action: #selector(toggleButtonClicked))
        configureToolbarButton(optionsButton, action: #selector(optionsButtonClicked))
        optionsButton.image = DesignSystemImages.Glyphs.Size16.menuDots
        optionsButton.toolTip = UserText.tabSidebarOptions
        optionsButton.setAccessibilityTitle(UserText.tabSidebarOptions)
        optionsButton.setAccessibilityIdentifier("TabSidebar.OptionsButton")
        toggleButton.setAccessibilityIdentifier("TabSidebar.ToggleButton")

        titlebarDraggingView.menu = makeSidebarMenu()

        addChild(listViewController)
        for subview in [peekBackdropView, titlebarDraggingView, toolbarLineView, listView, optionsButton] {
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
            titlebarDraggingView.bottomAnchor.constraint(equalTo: listView.topAnchor),

            toolbarLineView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbarLineView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbarLineView.bottomAnchor.constraint(equalTo: listView.topAnchor),
            toolbarLineView.heightAnchor.constraint(equalToConstant: 1),

            listView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listWidthConstraint,
            listView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // On the list's trailing edge, which holds still while the sidebar's clip animates.
            optionsButton.trailingAnchor.constraint(equalTo: listView.trailingAnchor, constant: -Constants.toolbarButtonInset),
        ] + toolbarButtonSizeConstraints)
        self.view = view
    }

    /// The titlebar's and the list's empty-space menu.
    private func makeSidebarMenu() -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: UserText.showTabsVertically, action: #selector(showTabsHorizontallyFromSidebarMenu), keyEquivalent: "")
        item.target = self
        item.state = .on
        menu.addItem(item)
        return menu
    }

    @objc private func showTabsHorizontallyFromSidebarMenu() {
        appearancePreferences.setShowTabsInSidebar(false, source: .sidebarMenu, instrumentation: instrumentation)
    }

    @objc private func showTabsHorizontallyFromOptions() {
        appearancePreferences.setShowTabsInSidebar(false, source: .optionsMenu, instrumentation: instrumentation)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        subscribeToThemeChanges()
        applyThemeStyle()
    }

    private var listConfiguration: TabSidebarListViewController.Configuration {
        TabSidebarListViewController.Configuration(layout: displayedLayout,
                                                   railWidth: railWidth,
                                                   expandedListPadding: expandedListPadding,
                                                   style: TabSidebarStyle(palette: themeManager.theme.name.designColorPalette),
                                                   // Pinned tabs tile in the open sidebar; the hover panel lists them, as a grid is harder to move through in a passing panel.
                                                   pinnedTabsGrid: !isPeeking)
    }

    private func makeListViewController() -> TabSidebarListViewController {
        let list = TabSidebarListViewController(configuration: listConfiguration)
        list.onAction = { [weak adapter] action in adapter?.handle(action) }
        list.contextMenu = { [weak adapter] id in adapter?.contextMenu(id) }
        list.sidebarMenu = { [weak self] in self?.makeSidebarMenu() }
        list.setContent(adapter.content, animated: false)
        adapter.onContentChange = { [weak list] content in list?.setContent(content, animated: true) }
        adapter.onCrashInfoChange = { [weak self] id, isShown in self?.setCrashInfoShown(isShown, for: id) }
        list.onHoverChange = { [weak self] hovered in self?.tabHoverDidChange(hovered) }
        return list
    }

    // MARK: - Tab preview

    /// Shows the tab bar's preview, from its top-left point in the window, while `isStillHovered`.
    var showTabPreview: (_ previewable: Previewable, _ isSelected: Bool, _ topLeftInWindow: NSPoint, _ isStillHovered: @escaping () -> Bool) -> Void = { _, _, _, _ in }
    var hideTabPreview: () -> Void = {}
    private var hoveredTabID: TabIdentifier?

    /// Beside the hovered row, past the sidebar's trailing edge, as the tab bar shows it below a tab.
    private func tabHoverDidChange(_ hovered: (id: TabIdentifier, frameInWindow: NSRect)?) {
        hoveredTabID = hovered?.id
        guard let hovered, let preview = adapter.previewable(for: hovered.id) else {
            hideTabPreview()
            return
        }
        let trailingEdge = listView.convert(listView.bounds, to: nil).maxX
        let topLeft = NSPoint(x: trailingEdge + TabPreviewWindowController.padding, y: hovered.frameInWindow.maxY)
        showTabPreview(preview.previewable, preview.isSelected, topLeft) { [weak self] in self?.hoveredTabID == hovered.id }
    }

    private weak var crashInfoViewController: PopoverMessageViewController?
    private var crashInfoID: TabIdentifier?

    /// The tab bar's crash explanation, anchored on the row's indicator.
    private func setCrashInfoShown(_ isShown: Bool, for id: TabIdentifier) {
        guard isShown else {
            // Only its own tab closes it.
            guard id == crashInfoID else { return }
            crashInfoID = nil
            listViewController.crashInfoAnchor = nil
            crashInfoViewController?.dismiss()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let anchor = listViewController.crashIndicator(for: id) else {
                self?.adapter.handle(.dismissCrashInfo(id))
                return
            }
            crashInfoViewController?.dismiss()
            crashInfoID = id
            listViewController.crashInfoAnchor = (id, anchor)
            let dismiss: () -> Void = { [weak adapter] in adapter?.handle(.dismissCrashInfo(id)) }
            let viewController = PopoverMessageViewController(title: UserText.tabCrashPopoverTitle,
                                                              message: UserText.tabCrashPopoverMessage,
                                                              autoDismissDuration: nil,
                                                              maxWidth: TabCrashIndicatorModel.Const.popoverWidth,
                                                              presentMultiline: true,
                                                              clickAction: dismiss,
                                                              onDismiss: dismiss)
            crashInfoViewController = viewController
            viewController.show(onParent: self, relativeTo: anchor, behavior: .semitransient)
        }
    }

    private func updateList() {
        listViewController.setConfiguration(listConfiguration, animated: true)
        updateToggleButton()
    }

    // MARK: - Toolbar row

    private func configureToolbarButton(_ button: MouseOverButton, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.bezelStyle = .shadowlessSquare
        button.imagePosition = .imageOnly
        button.title = ""
        button.wantsLayer = true
        button.target = self
        button.action = action
    }

    /// Navigation bar buttons' size, radius and colours, so the toggle reads as one of them beside the rail.
    private func styleToolbarButtons(theme: ThemeStyleProviding) {
        for button in [toggleButton, optionsButton] {
            button.normalTintColor = theme.colorsProvider.iconsColor
            button.mouseOverColor = theme.colorsProvider.buttonMouseOverColor
            button.mouseDownColor = theme.colorsProvider.buttonMouseDownColor
            button.setCornerRadius(theme.toolbarButtonsCornerRadius)
        }
        let side = theme.addressBarStyleProvider.addressBarButtonSize
        toolbarButtonSizeConstraints.forEach { $0.constant = side }
    }

    @objc private func optionsButtonClicked(_ sender: NSButton) {
        let menu = NSMenu()
        let horizontal = NSMenuItem(title: UserText.showTabsHorizontally, action: #selector(showTabsHorizontallyFromOptions), keyEquivalent: "")
        horizontal.target = self
        menu.addItem(horizontal)
        let hover = NSMenuItem(title: UserText.tabSidebarExpandWhileHovering, action: #selector(toggleExpandWhileHovering), keyEquivalent: "")
        hover.target = self
        hover.state = appearancePreferences.tabSidebarExpandsOnHover ? .on : .off
        menu.addItem(hover)
        // Held down while the menu is open, as toolbar buttons are while their popover is.
        sender.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        sender.highlight(false)
    }

    /// Either way, the sidebar goes back to the rail.
    @objc private func toggleExpandWhileHovering() {
        appearancePreferences.tabSidebarExpandsOnHover.toggle()
        instrumentation.expandWhileHoveringChanged(isOn: appearancePreferences.tabSidebarExpandsOnHover)
        if presentation == .expanded {
            handle(.toggle, animated: true)
        } else {
            pendingHover?.cancel()
            setPeeking(false)
        }
    }

    /// Each glyph shows what a click does: the open sidebar closes; a rail or the hover panel docks open.
    private func updateToggleButton() {
        let isDocked = presentation == .expanded
        let glyph = isDocked ? DesignSystemImages.Glyphs.Size16.sidebarLeftClose : DesignSystemImages.Glyphs.Size16.sidebarLeftOpen
        let image = glyph.copy() as? NSImage
        image?.isTemplate = true
        toggleButton.image = image
        let title = isDocked ? UserText.collapseTabSidebar : UserText.expandTabSidebar
        toggleButton.toolTip = title
        toggleButton.setAccessibilityTitle(title)
        toggleButton.isHidden = presentation == .hiddenInFullScreen
    }

    @objc private func toggleButtonClicked(_ sender: Any?) {
        handle(.toggle, source: .toggleButton, animated: true)
    }

    /// The toggle's trailing edge in the navigation bar, beside the rail; `nil` while the sidebar is open or hidden.
    private var navigationBarToggleSlot: CGFloat? {
        // PROTOTYPE: split layouts give the sidebar no toolbar row, so the toggle always leads the navigation bar.
        guard presentation == .compact || mainView?.tabSidebarSplitLayout != nil else { return nil }
        let inset = mainView?.tabSidebarSplitLayout != nil ? Constants.splitToggleInset : Constants.toolbarButtonInset
        return inset + themeManager.theme.addressBarStyleProvider.addressBarButtonSize
    }

    /// Fades the options button with the titles.
    private func setOptionsButtonShown(_ isShown: Bool, animated: Bool) {
        optionsButton.isEnabled = isShown
        // Hidden once faded out, so VoiceOver can't land on it.
        if isShown { optionsButton.isHidden = false }
        let alpha: CGFloat = isShown ? 1 : 0
        guard animated, optionsButton.alphaValue != alpha, let layer = optionsButton.layer else {
            optionsButton.alphaValue = alpha
            optionsButton.isHidden = !isShown
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = Float(alpha)
        // The titles' timing: in with the morph's curve, out a little ahead of it.
        fade.duration = isShown ? TabSidebarMetrics.Unfurl.expand.duration : TabSidebarMetrics.titleFadeOutDuration
        fade.timingFunction = isShown ? TabSidebarMetrics.Unfurl.expand.timing : CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeMainThread {
                // A toggle back during the fade keeps it shown.
                guard let self, self.optionsButton.alphaValue == 0 else { return }
                self.optionsButton.isHidden = true
            }
        }
        optionsButton.alphaValue = alpha
        layer.add(fade, forKey: "unfurlFade")
        CATransaction.commit()
    }

    func applyThemeStyle(theme: ThemeStyleProviding) {
        mainView?.tabSidebarBackdropView.tint = theme.palette.surfaceBackdrop
        mainView?.pageCardView.color = theme.palette.shadowPrimary
        mainView?.tabSidebarPeekCardView.color = theme.palette.shadowSecondary
        peekBackdropView.tint = theme.palette.surfaceBackdrop
        toolbarLineView.backgroundColor = theme.palette.surfaceDecorationPrimary
        styleToolbarButtons(theme: theme)
        updateList()
    }

    // MARK: - Install

    func install(in mainView: MainView, parent: NSViewController, navigationBar: NavigationBarViewController) {
        self.mainView = mainView
        self.navigationBar = navigationBar
        parent.addAndLayoutChild(self, into: mainView.tabSidebarContainerView)
        mainView.tabSidebarContainerView.wantsLayer = true
        mainView.tabSidebarContainerView.layer?.masksToBounds = true

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        mainView.addSubview(resizeHandle, positioned: .above, relativeTo: mainView.tabSidebarContainerView)
        mainView.addSubview(toggleButton)
        let splitLayout = mainView.tabSidebarSplitLayout
        let toggleLeading: NSLayoutConstraint
        if splitLayout != nil {
            toggleLeading = toggleButton.leadingAnchor.constraint(equalTo: mainView.navigationBarContainerView.leadingAnchor,
                                                                  constant: Constants.splitToggleInset)
        } else {
            toggleLeading = toggleButton.leadingAnchor.constraint(equalTo: mainView.leadingAnchor)
            toggleLeadingConstraint = toggleLeading
        }
        // PROTOTYPE: split layouts start the pins beside the first row they share with the page, with no toolbar line over them.
        let listTop: NSLayoutYAxisAnchor = switch splitLayout {
        case .sidebarFirst: mainView.tabBarContainerView.bottomAnchor
        case .toolbarFirst: mainView.tabSidebarContainerView.topAnchor
        case nil: mainView.divider.bottomAnchor
        }
        toolbarLineView.isHidden = splitLayout != nil
        NSLayoutConstraint.activate([
            toggleLeading,
            toggleButton.centerYAnchor.constraint(equalTo: navigationBar.goBackButton.centerYAnchor),
            optionsButton.centerYAnchor.constraint(equalTo: navigationBar.goBackButton.centerYAnchor),

            // The tabs start below the navigation bar's row, which the traffic lights share.
            listView.topAnchor.constraint(equalTo: listTop),

            resizeHandle.centerXAnchor.constraint(equalTo: mainView.tabSidebarContainerView.trailingAnchor),
            resizeHandle.topAnchor.constraint(equalTo: listTop),
            resizeHandle.bottomAnchor.constraint(equalTo: mainView.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: Constants.resizeHandleWidth),
        ])
        resizeHandle.widthAtDragStart = { [weak self] in self?.width ?? Constants.defaultWidth }
        resizeHandle.onResize = { [weak self] width, isFinished in self?.resize(to: width, isFinished: isFinished) }

        mainView.isTabSidebarLayout = true
        updateToggleLeading()
        apply(animated: false)
    }

    /// Fits the sidebar to the window's traffic lights: the rail's width, in which favicons centre in both layouts,
    /// and the open list's side padding.
    func setTrafficLightMetrics(railWidth newWidth: CGFloat, expandedListPadding padding: CGFloat) {
        guard newWidth > 0, newWidth != railWidth || padding != expandedListPadding else { return }
        railWidth = newWidth
        expandedListPadding = padding
        updateToggleLeading()
        updateList()
        navigationBar?.setTabSidebarToggleSlot(trailing: navigationBarToggleSlot, animated: false)
        guard mainView != nil else { return }
        listWidthConstraint.constant = width
        mainView?.layoutTabSidebar(width: width, isHidden: presentation == .hiddenInFullScreen, animated: false)
    }

    private func updateToggleLeading() {
        toggleLeadingConstraint?.constant = railWidth + Constants.toolbarButtonInset
    }

    func uninstall() {
        hideTabPreview()
        pendingHover?.cancel()
        endPeek()
        resizeHandle.removeFromSuperview()
        toggleButton.removeFromSuperview()
        mainView?.isTabSidebarLayout = false
        removeCompletely()
    }

    // MARK: - Presentation

    /// Applies `event`; the toolbar button, View menu, shortcut and edge snaps unfurl the sidebar.
    /// - Parameter source: The user's control, when they changed the layout; `nil` for anything the app does.
    func handle(_ event: TabSidebarPresentationState.Event, source: TabSidebarPixel.LayoutSource? = nil, animated: Bool = false) {
        // Docking from the hover panel keeps the open list where it is; the page then makes room.
        let wasPeeking = isPeeking
        endPeek()
        let (oldPresentation, oldLayout) = (presentation, state.layout)
        state.handle(event)
        // New windows open in the last layout chosen; full screen alone doesn't choose one.
        if state.layout != oldLayout {
            appearancePreferences.isTabSidebarCompact = state.layout == .compact
            if let source {
                instrumentation.layoutChanged(to: state.layout, source: source)
            }
        }
        // Entering full screen over the hover panel keeps the rail, but the panel's wide list must still close.
        guard presentation != oldPresentation || wasPeeking else { return }
        apply(animated: animated && presentation != oldPresentation)
    }

    /// Unfurls by animating only the sidebar's clip and the content column's edge; the list is already at its widest.
    private func apply(animated: Bool) {
        guard let mainView else { return }
        animationGeneration += 1
        let generation = animationGeneration
        let isHidden = presentation == .hiddenInFullScreen
        resizeHandle.isHidden = isHidden
        updateList()

        let shouldAnimate = animated && mainView.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Expanding widens the list first; collapsing keeps it wide until the clip has closed over it.
        listWidthConstraint.constant = shouldAnimate ? max(width, listWidthConstraint.constant) : width
        setOptionsButtonShown(presentation == .expanded && mainView.tabSidebarSplitLayout == nil, animated: shouldAnimate)
        guard shouldAnimate else {
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: false)
            navigationBar?.setTabSidebarToggleSlot(trailing: navigationBarToggleSlot, animated: false)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            let unfurl = presentation == .expanded ? TabSidebarMetrics.Unfurl.expand : .collapse
            context.duration = unfurl.duration
            context.timingFunction = unfurl.timing
            mainView.layoutTabSidebar(width: width, isHidden: isHidden, animated: true)
            navigationBar?.setTabSidebarToggleSlot(trailing: navigationBarToggleSlot, animated: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.animationGeneration == generation else { return }
                self.listWidthConstraint.constant = self.width
            }
        })
    }

    // MARK: - Hover panel

    private func pointerDidHover(_ isInside: Bool) {
        pendingHover?.cancel()
        // Turning Expand While Hovering off mid-peek still lets the panel close.
        guard presentation == .compact, appearancePreferences.tabSidebarExpandsOnHover || isPeeking else { return }
        guard isInside != isPeeking else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if isInside {
                guard self.isPointerOverRail else { return }
            } else if self.isPointerOverSidebar {
                // The titlebar over the panel's top row reports an exit; check again until the pointer really leaves.
                self.pointerDidHover(false)
                return
            }
            self.setPeeking(isInside)
        }
        pendingHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isInside ? Constants.peekOpenDelay : Constants.peekCloseDelay), execute: work)
    }

    /// Tracking areas rebuilt under a still pointer as the sidebar collapses report it entering, so check where it really is.
    private var isPointerOverRail: Bool {
        pointerLocation.map { view.bounds.contains($0) && $0.x < railWidth } ?? false
    }

    private var isPointerOverSidebar: Bool {
        pointerLocation.map { view.bounds.contains($0) } ?? false
    }

    private var pointerLocation: NSPoint? {
        view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    }

    /// Opens the rail over the page at the expanded width, or closes it again; the page doesn't move.
    private func setPeeking(_ isPeeking: Bool) {
        guard let mainView, isPeeking != self.isPeeking else { return }
        // A context menu takes the pointer away; keep the panel until it closes.
        if !isPeeking, RunLoop.current.currentMode == .eventTracking {
            pointerDidHover(false)
            return
        }
        self.isPeeking = isPeeking
        if isPeeking {
            instrumentation.hoverPanelOpened()
        }
        animationGeneration += 1
        let generation = animationGeneration
        resizeHandle.isHidden = isPeeking
        updateList()
        if isPeeking {
            mainView.setTabSidebarPeeking(true)
        }
        listWidthConstraint.constant = max(displayedWidth, listWidthConstraint.constant)
        let shouldAnimate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setOptionsButtonShown(isPeeking, animated: shouldAnimate)
        NSAnimationContext.runAnimationGroup({ context in
            // The hover panel opens and closes on the toolbar button's timing.
            let unfurl = isPeeking ? TabSidebarMetrics.Unfurl.expand : .collapse
            context.duration = shouldAnimate ? unfurl.duration : 0
            context.timingFunction = unfurl.timing
            mainView.layoutTabSidebar(width: displayedWidth, contentLeading: railWidth, isHidden: false, animated: shouldAnimate)
            (shouldAnimate ? peekBackdropView.animator() : peekBackdropView).alphaValue = isPeeking ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.animationGeneration == generation else { return }
                self.listWidthConstraint.constant = self.displayedWidth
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
        setOptionsButtonShown(presentation == .expanded, animated: false)
        mainView?.setTabSidebarPeeking(false)
        resizeHandle.isHidden = presentation == .hiddenInFullScreen
    }

    /// Follows a drag of the sidebar's edge: narrower than `collapseWidth` snaps to the rail, wider expands it again.
    private func resize(to proposedWidth: CGFloat, isFinished: Bool) {
        let start = dragStart ?? (state.layout, expandedWidth)
        dragStart = isFinished ? nil : start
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
            listWidthConstraint.constant = width
            mainView?.layoutTabSidebar(width: width, isHidden: false, animated: false)
        }
        if isFinished {
            if state.layout == .expanded {
                appearancePreferences.tabSidebarWidth = expandedWidth
            }
            reportDrag(from: start)
        }
    }

    /// One report per drag, from where it began to where it ended, however often it crossed the collapse width.
    private func reportDrag(from start: (layout: TabSidebarLayout, width: CGFloat)) {
        if state.layout != start.layout {
            instrumentation.layoutChanged(to: state.layout, source: .edgeDrag)
        } else if state.layout == .expanded, expandedWidth != start.width {
            instrumentation.sidebarResized()
        }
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
