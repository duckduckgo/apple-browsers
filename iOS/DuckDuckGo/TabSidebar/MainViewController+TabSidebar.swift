//
//  MainViewController+TabSidebar.swift
//  DuckDuckGo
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

import Combine
import DesignResourcesKit
import DesignResourcesKitIcons
import UIComponents
import UIKit

/// The tabs sidebar: a full-height column on the leading edge that replaces the tabs bar in regular-width windows.
/// `ChromeLayout` decides when it shows; this file installs it, keeps it in step with the tabs, and applies its commands
/// through the same paths as the tabs bar.
extension MainViewController {

    private enum TabSidebarConstants {
        static let toggleCrossfadeDuration: TimeInterval = 0.2
        static let pageDissolve = (delay: 0.08, duration: 0.3)
    }

    /// The flag, the user's setting and a device that can be wide enough. The window's size class decides the rest.
    private var prefersTabSidebar: Bool {
        TabSidebarAvailability(featureFlagger: featureFlagger, canDeviceShowTabSidebar: AppWidthObserver.shared.isPad)
            .prefersTabSidebar(appSettings)
    }

    var isTabSidebarActive: Bool {
        AppWidthObserver.shared.chromeLayout == .tabSidebar
    }

    /// The column the sidebar takes, titled tabs or the rail; zero when the sidebar layout is off.
    var tabSidebarColumnWidth: CGFloat {
        viewCoordinator.constraints.tabSidebarColumnWidth.constant
    }

    /// Wires up everything that can turn the sidebar on or off while the app runs. Called once from `viewDidLoad`.
    func startTabSidebarObservation() {
        let settingsChanges = NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.tabSidebarSettingsChanged).map { _ in () }
        settingsChanges.merge(with: featureFlagger.updatesPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.tabSidebarInputsDidChange() }
            .store(in: &tabSidebarCancellables)
        updateChromeLayoutInputs()
    }

    /// Feeds `ChromeLayout` everything but the width, which `AppWidthObserver.willResize(toWidth:)` tracks.
    func updateChromeLayoutInputs() {
        AppWidthObserver.shared.horizontalSizeClass = traitCollection.horizontalSizeClass
        AppWidthObserver.shared.prefersTabSidebar = prefersTabSidebar
    }

    /// A size class change can switch the layout without a width change that `viewWillTransition` would catch.
    func tabSidebarTraitsDidChange(from previous: UITraitCollection?) {
        guard traitCollection.horizontalSizeClass != previous?.horizontalSizeClass else { return }
        tabSidebarInputsDidChange()
    }

    private func tabSidebarInputsDidChange() {
        let previousLayout = AppWidthObserver.shared.chromeLayout
        updateChromeLayoutInputs()
        if AppWidthObserver.shared.chromeLayout == previousLayout {
            // A toggle has already applied its own change, animated or not.
            guard appSettings.tabSidebarPresentation != appliedTabSidebarPresentation || !isTabSidebarActive else { return }
            applyTabSidebarLayout(animated: viewIfLoaded?.window != nil)
        } else {
            applyWidth()
        }
        fitContextualSurfaceBesideTabSidebar()
    }

    /// The docked tabs sidebar wins the width: a Duck.ai chat beside the page moves to a sheet when both don't fit,
    /// and moves back when the tabs sidebar hides, as it does when the window resizes.
    private func fitContextualSurfaceBesideTabSidebar() {
        guard let coordinator = currentTab?.aiChatContextualSheetCoordinator else { return }
        if coordinator.isSheetInSidebar, !canPresentContextualSidebar {
            coordinator.parkSurfaceForResize(animated: true)
        }
        if coordinator.hasParkedSurface || canPresentContextualSidebar {
            coordinator.adaptSurface(toPresenter: self)
        }
    }

    /// Sizes the sidebar's column for the current layout and presentation. The toggle stays at the start of the address
    /// bar row in both widths; the column unfurls below it and the page beside it follows.
    func applyTabSidebarLayout(animated: Bool) {
        let isActive = isTabSidebarActive
        guard isActive || tabSidebarController != nil else { return }

        let presentation = appSettings.tabSidebarPresentation
        appliedTabSidebarPresentation = isActive ? presentation : nil
        let sidebar = installTabSidebarIfNeeded()
        sidebar.adapter.refresh()
        let windowWidth = AppWidthObserver.shared.currentWidth
        updateTabSidebarToggle(isActive: isActive, presentation: presentation)
        placeTabsBarButtons(inAddressBarRow: isActive)
        viewCoordinator.tabSidebarChromeSurface = isActive ? DefaultOmniBarView.chromeSurfaceColor : nil
        (omniBar.barView as? DefaultOmniBarView)?.usesCompactButtonSpacing = isActive && ChromeLayout.usesCompactTopRow(windowWidth: windowWidth)
        layOutTabSidebarToggle(isActive: isActive)
        sidebar.view.isHidden = !isActive

        // A tap mid-way reverses from wherever the column has got to.
        tabSidebarAnimator?.stopAnimation(true)
        tabSidebarAnimator = nil
        let isAnimated = animated && view.window != nil && !UIAccessibility.isReduceMotionEnabled

        // Expanding, the list takes its full width and titles at once and the column's clip reveals it left to right;
        // collapsing, the titles fade as the clip closes and the list narrows to the rail once it's hidden.
        let expandedWidth = ChromeLayout.tabSidebarWidth(windowWidth: windowWidth)
        let listWidth = presentation == .expanded ? expandedWidth : TabSidebarMetrics.compactWidth
        sidebar.layout = presentation.layout
        if presentation == .expanded { sidebar.setListWidth(expandedWidth) }
        if isAnimated {
            // Lays the list out at its new width under the old clip, so only the clip and the page move from here.
            view.layoutIfNeeded()
            coverPageWithSnapshotForTabSidebarSlide()
        }
        viewCoordinator.constraints.tabSidebarColumnWidth.constant = isActive ? listWidth + TabSidebarViewController.separatorWidth : 0
        guard isAnimated else {
            layOutChromeForTabSidebar()
            sidebar.setListWidth(listWidth)
            return
        }
        let animator = UIViewPropertyAnimator(duration: TabSidebarMetrics.unfurlDuration, curve: .easeInOut) { [weak self] in
            self?.layOutChromeForTabSidebar()
        }
        animator.addCompletion { [weak self] position in
            guard position == .end else { return }
            sidebar.setListWidth(listWidth)
            self?.tabSidebarAnimator = nil
        }
        tabSidebarAnimator = animator
        animator.startAnimation()
    }

    /// The tabs bar is hidden while the sidebar shows, so its Fire button, and its Duck.ai buttons unless the address
    /// field already has one, join the address bar's trailing buttons ahead of the bookmarks and menu buttons.
    private func placeTabsBarButtons(inAddressBarRow: Bool) {
        guard inAddressBarRow else {
            tabsBarController?.reclaimLentButtons()
            (omniBar.barView as? DefaultOmniBarView)?.overflowedToolbarControls = []
            (omniBar.barView as? DefaultOmniBarView)?.fieldFillsSlot = false
            tabSidebarOverflowedControls = []
            return
        }
        updateToolbarOverflow()
    }

    /// Beside the iPad tabs sidebar, controls that would squeeze the address field below its minimum move into the More
    /// menu, in `TabSidebarToolbarControl.overflowOrder`. Decided from the column's final width, so the row settles once
    /// as the sidebar unfurls.
    private func updateToolbarOverflow() {
        guard let bar = omniBar.barView as? DefaultOmniBarView, let tabsBar = tabsBarController, isTabSidebarActive else { return }
        let fieldOffersDuckAI = !bar.isAIChatButtonHidden
        let iconOnlyDuckAI = ChromeLayout.usesCompactTopRow(windowWidth: AppWidthObserver.shared.currentWidth)
        var widths = bar.overflowableControlWidths
        widths[.fire] = tabsBar.fireButton.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        if !fieldOffersDuckAI, let duckAI = tabsBar.visibleDuckAIButton {
            widths[.duckAI] = duckAI.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        }
        let fixed = bar.toolbarFixedWidths(excluding: tabsBar.lendableButtons)
        let overflowed = TabSidebarToolbarOverflow(rowWidth: view.bounds.width - viewCoordinator.constraints.tabSidebarColumnWidth.constant,
                                                   leadingFixedWidth: fixed.leading,
                                                   trailingFixedWidth: fixed.trailing,
                                                   controlWidths: widths,
                                                   buttonSpacing: fixed.buttonSpacing,
                                                   moreButtonWidth: OmniBarMetrics.itemSize).overflowed
        tabsBar.lendButtons(to: bar.trailingButtonsContainer,
                            includingFire: !overflowed.contains(.fire),
                            includingDuckAI: !fieldOffersDuckAI && !overflowed.contains(.duckAI),
                            iconOnlyDuckAI: iconOnlyDuckAI)
        bar.overflowedToolbarControls = Set(overflowed)
        bar.fieldFillsSlot = true
        guard overflowed != tabSidebarOverflowedControls else { return }
        tabSidebarOverflowedControls = overflowed
        bar.moreButtonView.menu = overflowed.isEmpty ? nil : UIMenu(children: overflowed.compactMap { moreMenuAction(for: $0, bar: bar) })
    }

    /// Each control's own icon, name and action.
    private func moreMenuAction(for control: TabSidebarToolbarControl, bar: DefaultOmniBarView) -> UIAction? {
        let button: UIView?
        let title: String
        switch control {
        case .reload:
            button = bar.externalRefreshButtonView
            title = UserText.keyCommandReload
        case .fire:
            button = tabsBarController?.fireButton
            title = UserText.keyCommandFire
        case .duckAI:
            button = tabsBarController?.visibleDuckAIButton
            title = UserText.actionOpenAIChat
        case .forward:
            button = bar.forwardButton
            title = UserText.keyCommandBrowserForward
        }
        guard let button else { return nil }
        let image = (button as? UIButton).flatMap { $0.configuration?.image ?? $0.image(for: .normal) }
            ?? DesignSystemImages.Glyphs.Size24.aiChat
        return UIAction(title: title, image: image) { [weak self] _ in
            switch control {
            case .duckAI:
                self?.tabsBarController?.performDuckAIButtonAction()
            default:
                (button as? UIControl)?.sendActions(for: .touchUpInside)
            }
        }
    }

    private func updateTabSidebarToggle(isActive: Bool, presentation: TabSidebarPresentation) {
        tabSidebarNewTabButton?.isHidden = !isActive
        guard let toggle = tabSidebarToggle else { return }
        toggle.isHidden = !isActive
        let title = Self.tabSidebarToggleTitle(presentation)
        toggle.accessibilityLabel = title
        toggle.largeContentTitle = title
        let image = Self.tabSidebarToggleImage(presentation)
        guard toggle.configuration?.image != image else { return }
        let swap = { toggle.setImage(image) }
        if UIAccessibility.isReduceMotionEnabled || toggle.window == nil {
            swap()
        } else {
            UIView.transition(with: toggle, duration: TabSidebarConstants.toggleCrossfadeDuration, options: .transitionCrossDissolve, animations: swap)
        }
    }

    /// The address bar lives in a collection view cell, which keeps its old width until its layout is invalidated.
    private func layOutChromeForTabSidebar() {
        view.layoutIfNeeded()
        swipeTabsCoordinator?.invalidateLayout()
        viewCoordinator.navigationBarCollectionView.layoutIfNeeded()
    }

    /// The status bar, the safe area and the row's height only settle after the layout pass that follows a launch,
    /// rotation or fold, after `applyTabSidebarLayout` has read them, so the toggle's place is re-read each pass.
    func tabSidebarDidLayoutSubviews() {
        guard isTabSidebarActive, tabSidebarToggle != nil else { return }
        layOutTabSidebarToggle(isActive: true)
        updateToolbarOverflow()
    }

    /// Puts the toggle at the top of the sidebar on the favicons' axis, its glyph as far from the top as from the side,
    /// and centres the address bar row on it. The list starts below it.
    private func layOutTabSidebarToggle(isActive: Bool) {
        let presentation = appSettings.tabSidebarPresentation
        let corner = TabSidebarToggleCorner(compactWidth: TabSidebarMetrics.compactWidth,
                                            glyphSize: Self.tabSidebarToggleImage(presentation).size.width,
                                            glyphInsets: Self.tabSidebarToggleGlyphInsets[presentation] ?? .init(leading: 0, top: 0))
        let topEdge = tabSidebarTopEdge
        Self.setConstant(tabSidebarToggleCenterX, corner.centerX)
        Self.setConstant(tabSidebarToggleCenterY, topEdge + corner.centerY)

        let newTab = TabSidebarToggleCorner.newTabButtonCenter(windowCornerRadius: windowBottomLeadingCornerRadius,
                                                               buttonRadius: OmniBarMetrics.itemSize / 2,
                                                               compactWidth: TabSidebarMetrics.compactWidth)
        Self.setConstant(tabSidebarNewTabCenterX, newTab.x)
        Self.setConstant(tabSidebarNewTabCenterY, -newTab.fromBottom)
        tabSidebarController?.setListInsets(top: topEdge + corner.centerY + OmniBarMetrics.itemSize / 2,
                                            bottom: newTab.fromBottom + OmniBarMetrics.itemSize / 2)

        let rowTopAtRest = (viewCoordinator.constraints.navigationBarContainerTop.secondItem as? UILayoutGuide)?.layoutFrame.minY
            ?? view.safeAreaInsets.top
        let padding = isActive ? corner.rowPadding(rowHeight: omniBar.barView.expectedHeight, rowTopAtRest: rowTopAtRest, topEdge: topEdge) : 0
        if padding != tabSidebarTopRowPadding {
            tabSidebarTopRowPadding = padding
            refreshNavigationBarTopForTabSidebar()
        }
    }

    /// The safe area's top: the status bar's bottom.
    private var tabSidebarTopEdge: CGFloat {
        view.safeAreaInsets.top
    }

    /// Measured once: the layout reads them on every pass.
    private static let tabSidebarToggleGlyphInsets: [TabSidebarPresentation: TabSidebarToggleCorner.GlyphInsets] = [
        .expanded: TabSidebarToggleCorner.glyphInsets(of: tabSidebarToggleImage(.expanded)),
        .compact: TabSidebarToggleCorner.glyphInsets(of: tabSidebarToggleImage(.compact)),
    ]

    /// The window's bottom-leading corner radius, read from a probe whose corners follow the window's (no private API).
    private var windowBottomLeadingCornerRadius: CGFloat {
        guard #available(iOS 26, *) else { return 0 }
        let probe = tabSidebarCornerProbe ?? {
            let probe = UIView()
            probe.isUserInteractionEnabled = false
            probe.isHidden = true
            probe.cornerConfiguration = .corners(radius: .containerConcentric())
            probe.frame = view.bounds
            probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(probe, at: 0)
            tabSidebarCornerProbe = probe
            return probe
        }()
        return probe.effectiveRadius(corner: .bottomLeft)
    }

    private static func setConstant(_ constraint: NSLayoutConstraint?, _ constant: CGFloat) {
        guard let constraint, constraint.constant != constant else { return }
        constraint.constant = constant
    }

    private static func tabSidebarToggleTitle(_ presentation: TabSidebarPresentation) -> String {
        presentation == .expanded ? UserText.tabSidebarCollapse : UserText.tabSidebarExpand
    }

    /// Shows what a tap does: the filled panel collapses the titles to the rail, the outline panel expands them.
    private static func tabSidebarToggleImage(_ presentation: TabSidebarPresentation) -> UIImage {
        presentation == .expanded ? DesignSystemImages.Glyphs.Size24.sidebarClosed : DesignSystemImages.Glyphs.Size24.sidebarOpen
    }

    /// The page lays out for its new width as the slide starts, which reads as a jump with a blank strip beside it.
    /// As the Duck.ai sidebar does: an image of the page at its old size covers it, then fades into the new layout.
    private func coverPageWithSnapshotForTabSidebarSlide() {
        let page = viewCoordinator.contentContainer!
        guard let snapshot = page.snapshotView(afterScreenUpdates: false) else { return }
        let cover = UIView(frame: page.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = currentTab?.webView.underPageBackgroundColor
        cover.isUserInteractionEnabled = false
        snapshot.frame = cover.bounds
        snapshot.autoresizingMask = []
        cover.addSubview(snapshot)
        page.addSubview(cover)
        let dissolve = UIViewPropertyAnimator(duration: TabSidebarConstants.pageDissolve.duration, curve: .easeInOut) {
            cover.alpha = 0
        }
        dissolve.addCompletion { _ in cover.removeFromSuperview() }
        dissolve.startAnimation(afterDelay: TabSidebarConstants.pageDissolve.delay)
    }

    /// - Parameter animated: The toolbar button unfurls the sidebar; the keyboard shortcut switches at once.
    func toggleTabSidebar(animated: Bool = true) {
        guard isTabSidebarActive else { return }
        appSettings.tabSidebarPresentation = appSettings.tabSidebarPresentation.toggled
        applyTabSidebarLayout(animated: animated)
    }

    /// Picks up a new selection or a switch between normal and Fire tabs, which the tabs model doesn't publish.
    func refreshTabSidebar() {
        tabSidebarController?.adapter.refresh()
    }

    @objc func keyboardToggleTabSidebar() {
        toggleTabSidebar(animated: false)
    }

    var tabSidebarKeyCommands: [UIKeyCommand] {
        guard isTabSidebarActive else { return [] }
        let title = Self.tabSidebarToggleTitle(appSettings.tabSidebarPresentation)
        return [UIKeyCommand(title: title, action: #selector(keyboardToggleTabSidebar), input: "l", modifierFlags: [.command, .shift],
                             discoverabilityTitle: title)]
    }

    // MARK: - Installation

    private func installTabSidebarIfNeeded() -> TabSidebarViewController {
        if let tabSidebarController { return tabSidebarController }

        let tabManager = self.tabManager
        let fireModeCapability = self.fireModeCapability
        let adapter = TabSidebarAdapter(tabsModelProvider: { tabManager.currentTabsModel },
                                        isFireModeEnabled: { fireModeCapability.isFireModeEnabled })
        adapter.onCommand = { [weak self] in self?.handleTabSidebarCommand($0) }
        let controller = TabSidebarViewController(adapter: adapter)

        addChild(controller)
        let sidebarView = controller.view!
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        // Under all chrome.
        view.insertSubview(sidebarView, at: 0)
        NSLayoutConstraint.activate([
            sidebarView.topAnchor.constraint(equalTo: view.topAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebarView.trailingAnchor.constraint(equalTo: viewCoordinator.tabSidebarColumn.trailingAnchor),
        ])
        controller.didMove(toParent: self)
        tabSidebarController = controller

        installTabSidebarToggle()
        return controller
    }

    /// The toggle at the rail's top and New Tab at its foot: round, on the favicons' axis, fixed in both layouts.
    /// `layOutTabSidebarToggle` sets where.
    private func installTabSidebarToggle() {
        let toggle = Self.makeTabSidebarButton(image: Self.tabSidebarToggleImage(appSettings.tabSidebarPresentation),
                                               identifier: "Browser.TabSidebar.Toggle")
        toggle.addAction(UIAction { [weak self] _ in self?.toggleTabSidebar() }, for: .touchUpInside)
        view.addSubview(toggle)
        let toggleX = toggle.centerXAnchor.constraint(equalTo: view.leadingAnchor)
        let toggleY = toggle.centerYAnchor.constraint(equalTo: view.topAnchor)

        let button = Self.makeTabSidebarButton(image: DesignSystemImages.Glyphs.Size24.add, identifier: "Browser.TabSidebar.NewTab")
        button.accessibilityLabel = UserText.keyCommandNewTab
        button.largeContentTitle = UserText.keyCommandNewTab
        button.addAction(UIAction { [weak self] _ in self?.handleTabSidebarCommand(.newTab) }, for: .touchUpInside)
        let newTab = Self.makeRoundBackground(for: button)
        view.addSubview(newTab)
        let newTabX = newTab.centerXAnchor.constraint(equalTo: view.leadingAnchor)
        let newTabY = newTab.centerYAnchor.constraint(equalTo: view.bottomAnchor)

        NSLayoutConstraint.activate([toggleX, toggleY, newTabX, newTabY])
        tabSidebarToggleCenterX = toggleX
        tabSidebarToggleCenterY = toggleY
        tabSidebarNewTabCenterX = newTabX
        tabSidebarNewTabCenterY = newTabY
        tabSidebarToggle = toggle
        tabSidebarNewTabButton = newTab
    }

    /// Plain glyphs sized like the address bar's buttons.
    private static func makeTabSidebarButton(image: UIImage, identifier: String) -> BrowserChromeButton {
        let button = BrowserChromeButton()
        button.setImage(image)
        button.accessibilityIdentifier = identifier
        button.showsLargeContentViewer = true
        button.addInteraction(UILargeContentViewerInteraction())
        DefaultOmniBarView.activateItemSizeConstraints(for: button)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// New Tab sits on a circle, as Safari draws it: interactive Liquid Glass on iOS 26, as the address bar's floating
    /// glass is gated, and a filled circle before it.
    private static func makeRoundBackground(for button: BrowserChromeButton) -> UIView {
        guard #available(iOS 26, *) else {
            button.configurationUpdateHandler = { button in
                guard var configuration = button.configuration else { return }
                configuration.background.backgroundInsets = .zero
                configuration.background.cornerRadius = OmniBarMetrics.itemSize / 2
                configuration.background.backgroundColor = UIColor(designSystemColor: button.isHighlighted ? .controlsFillSecondary : .controlsFillPrimary)
                button.configuration = configuration
            }
            return button
        }
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        let glass = UIVisualEffectView(effect: effect)
        glass.cornerConfiguration = .capsule()
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        return glass
    }

    // MARK: - Commands

    private func handleTabSidebarCommand(_ command: TabSidebarCommand) {
        switch command {
        case .select(let tab):
            selectTabFromTabStrip(tab)
        case .close(let tab):
            closeTabOnUserRequest(tab, refreshInPlace: true)
        case .closeOtherTabs(let tab):
            confirmCloseOtherTabs(keeping: tab)
        case .move(let tab, let toIndex):
            tabManager.currentTabsModel.move(tab: tab, to: toIndex)
        case .newTab:
            recordUserOpenedTab()
            newTab()
        }
    }
}
