//
//  MainWindowController.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import Cocoa
import Combine
import Common
import ConcurrencyExtensions
import FeatureFlags_macOS
import FoundationExtensions
import os.log
import PixelKit
import PrivacyConfig
import UIComponents
import WebKit

@MainActor
final class MainWindowController: NSWindowController {

    private var fireViewModel: FireViewModel
    private var cancellables: Set<AnyCancellable> = []
    private static var knownFullScreenMouseDetectionWindows = Set<NSValue>()
    let fireWindowSession: FireWindowSession?
    let fireWindowOpenTrigger: FireWindowOpenTrigger?
    private let appearancePreferences: AppearancePreferences = NSApp.delegateTyped.appearancePreferences
    let fullscreenController = FullscreenController()
    /// The tab sidebar replaces the tab bar and the navigation bar becomes the top row; the toolbar grows to its height so the traffic lights center on it.
    private var isTabSidebarMode = false
    private var isInFullScreen = false

    let themeManager: ThemeManaging
    var themeUpdateCancellable: AnyCancellable?

    private weak var windowControllersManager: WindowControllersManager?

    private(set) var lastWindowDidBecomeKeyTimestamp: TimeInterval = 0

    var mainViewController: MainViewController {
        // swiftlint:disable force_cast
        contentViewController as! MainViewController
        // swiftlint:enable force_cast
    }

    @MainActor
    init(window: NSWindow? = nil,
         mainViewController: MainViewController,
         fireWindowSession: FireWindowSession? = nil,
         fireWindowOpenTrigger: FireWindowOpenTrigger? = nil,
         fireViewModel: FireViewModel,
         themeManager: ThemeManaging,
         windowControllersManager: WindowControllersManager = Application.appDelegate.windowControllersManager,
         featureFlagger: FeatureFlagger = Application.appDelegate.featureFlagger) {

        // Compute initial window frame
        let frame = InitialWindowFrameProvider.initialFrame()

        assert(window == nil || [.unitTests, .integrationTests].contains(AppVersion.runType),
               "Window should not be set in non-test environment")
        let popUp = mainViewController.isInPopUpWindow
        let window = window ?? (popUp
            ? PopUpWindow(frame: frame)
            : MainWindow(frame: frame))
        window.contentViewController = mainViewController
        window.setContentSize(frame.size)
        self.fireViewModel = fireViewModel

        assert(!mainViewController.isBurner || fireWindowSession != nil)
        self.fireWindowSession = fireWindowSession
        self.fireWindowOpenTrigger = fireWindowOpenTrigger
        fireWindowSession?.addWindow(window)

        self.themeManager = themeManager
        self.windowControllersManager = windowControllersManager
        self.featureFlagger = featureFlagger

        super.init(window: window)

        setupWindow(window)
        setupToolbar()
        subscribeToTrafficLightsAlpha()
        subscribeToBurningData()
        subscribeToResolutionChange()
        subscribeToFullScreenToolbarChanges()
        subscribeToTabSidebarSetting()
        subscribeToTabSidebarSplitSetting()
        subscribeToKeyWindow()
        subscribeToThemeChanges()
        subscribeToEffectiveAppearance()
        subscribeToWindowOcclusion()

        applyThemeStyle()

        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            webExtensionManager.eventsListener.didOpenWindow(self)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
#if DEBUG
        MainActor.assumeMainThread {
            // Check that the window deallocates
            window?.ensureObjectDeallocated(after: 8.0, do: .interrupt)

            // Check that the main view controller deallocates
            mainViewController.ensureObjectDeallocated(after: 8.0, do: .interrupt)
        }
#endif
        NotificationCenter.default.removeObserver(self)
    }

    private var shouldShowOnboarding: Bool {

        /// Check if we override onboarding flag and show/hide onboarding accordingly
        /// If onboarding is not overridden, show onboarding only if users have not seen it.
        func shouldShow() -> Bool {
            switch LaunchOptionsHandler().onboardingStatus {
            case .notOverridden:
                let isOnboardingCompleted = OnboardingActionsManager.isOnboardingFinished || LocalStatisticsStore().waitlistUnlocked
                return !isOnboardingCompleted
            case let .overridden(.developer(isOnboardingCompleted)):
                return !isOnboardingCompleted
            case let .overridden(.uiTests(isOnboardingCompleted)):
                // Set onboarding settings so state is persisted across app re-launches during UI Tests
                if isOnboardingCompleted {
                    OnboardingActionsManager.isOnboardingFinished = true
                    OnboardingActionsManager.applyAdBlockingRolloutDuckPlayerDefaultIfNeeded(featureFlagger: Application.appDelegate.featureFlagger)
                }
                return !isOnboardingCompleted
            }
        }

 #if DEBUG
        if AppVersion.runType == .unitTests || AppVersion.runType == .integrationTests {
            return false
        }

        return shouldShow()
 #else
        if !AppVersion.runType.allowsOnboarding {
            Application.appDelegate.onboardingContextualDialogsManager.state = .onboardingCompleted
            OnboardingActionsManager.isOnboardingFinished = true
            OnboardingActionsManager.applyAdBlockingRolloutDuckPlayerDefaultIfNeeded(featureFlagger: Application.appDelegate.featureFlagger)
            return false
        } else {
            if AppVersion.runType == .uiTestsOnboarding {
                Application.appDelegate.onboardingContextualDialogsManager.state = .onboardingCompleted
            }

            return shouldShow()
        }
#endif
    }

    private func setupWindow(_ window: NSWindow) {
        window.delegate = self
        startOnboardingIfNeeded()
    }

    private func startOnboardingIfNeeded() {
        guard shouldShowOnboarding, let selectedTab = mainViewController.tabCollectionViewModel.selectedTabViewModel?.tab else {
            return
        }

        selectedTab.startOnboarding()
        // Lock immediately to avoid flicker while the onboarding script loads.
        windowControllersManager?.setUserInteractionLock(.locked())
    }

    private func subscribeToResolutionChange() {
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeScreenParameters), name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    }

    private func subscribeToEffectiveAppearance() {
        // The titlebarView layer color set in applyThemeStyle is a frozen CGColor that, unlike
        // window.backgroundColor, does not track the effective appearance. Re-apply the theme when the
        // appearance changes (e.g. the system switches between light and dark while following the system
        // setting) so the strip above the tab bar stays in sync. Only relevant on Liquid Glass UI.
        guard AppVersion.isLiquidGlassSupported else { return }
        NSApp.publisher(for: \.effectiveAppearance)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyThemeStyle()
            }
            .store(in: &cancellables)
    }

    private func subscribeToWindowOcclusion() {
        // A window occluded by a full screen Space — either another window's native Full Screen or a
        // WKFullScreenWindowController video — doesn't reliably repaint its titlebar strip when the
        // system appearance changes while it's off screen: subscribeToEffectiveAppearance() runs, but
        // the layer color assignment doesn't stick until the window is on screen again. Re-apply the
        // theme when the window becomes visible, when its effective appearance is guaranteed current.
        guard AppVersion.isLiquidGlassSupported, let window else { return }
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)
            .filter { ($0.object as? NSWindow)?.occlusionState.contains(.visible) == true }
            .sink { [weak self] _ in
                self?.applyThemeStyle()
            }
            .store(in: &cancellables)
    }

    private func subscribeToFullScreenToolbarChanges() {
        NotificationCenter.default.publisher(for: AppearancePreferences.Notifications.showTabsAndBookmarksBarOnFullScreenChanged)
            .compactMap { $0.userInfo?[AppearancePreferences.Constants.showTabsAndBookmarksBarOnFullScreenParameter] as? Bool }
            .sink { [weak self] showTabsAndBookmarksBarOnFullScreen in
                if self?.window?.isFullScreen == true {
                    self?.mainViewController.tabSidebarViewController?.handle(.fullScreen(!showTabsAndBookmarksBarOnFullScreen))
                    if showTabsAndBookmarksBarOnFullScreen {
                        self?.showTabBarAndBookmarksBar()
                    } else {
                        self?.hideTabBarAndBookmarksBar()
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func subscribeToTabSidebarSetting() {
        guard !mainViewController.isInPopUpWindow else { return }
        appearancePreferences.isTabSidebarEnabledPublisher
            .sink { [weak self] isEnabled in
                self?.setTabSidebarMode(isEnabled)
            }
            .store(in: &cancellables)
    }

    /// PROTOTYPE: rebuilds the sidebar when the split setting changes.
    private func subscribeToTabSidebarSplitSetting() {
        guard !mainViewController.isInPopUpWindow else { return }
        appearancePreferences.$tabSidebarSplitsPinnedTabs
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, isTabSidebarMode else { return }
                setTabSidebarMode(false)
                setTabSidebarMode(true)
            }
            .store(in: &cancellables)
    }

    private var isTabSidebarSplit: Bool {
        isTabSidebarMode && appearancePreferences.tabSidebarSplitsPinnedTabs
    }

    private func setTabSidebarMode(_ isEnabled: Bool) {
        guard isEnabled != isTabSidebarMode else { return }
        isTabSidebarMode = isEnabled
        mainViewController.setTabSidebarEnabled(isEnabled)
        // In full screen the toolbar is gone only when the full-screen setting hides the tab bar; otherwise rebuild it for the new layout.
        if !isInFullScreen || appearancePreferences.showTabsAndBookmarksBarOnFullScreen {
            setupToolbar()
        }
        applyThemeStyle()
    }

    /// Leaves as much room right of the zoom button as left of the close button, and pads the open list so its favicons
    /// sit under the close button's centre; kept while full screen hides the buttons.
    private func updateTabSidebarTrafficLightMetrics() {
        guard isTabSidebarMode, !isInFullScreen,
              let close = window?.standardWindowButton(.closeButton),
              let zoom = window?.standardWindowButton(.zoomButton) else { return }
        zoom.superview?.layoutSubtreeIfNeeded()
        let closeFrame = close.convert(close.bounds, to: nil)
        let zoomFrame = zoom.convert(zoom.bounds, to: nil)
        let faviconInset = TabSidebarMetrics.rowHorizontalPadding + TabSidebarMetrics.faviconSize / 2
        // PROTOTYPE: with the tab bar out of the titlebar the close button sits too near the edge to align under,
        // so the open list keeps the rail's inset and its tiles start where the rail's do.
        let expandedListPadding = isTabSidebarSplit ? TabSidebarMetrics.railListPadding : max(0, closeFrame.midX - faviconInset)
        mainViewController.tabSidebarViewController?.setTrafficLightMetrics(railWidth: zoomFrame.maxX + closeFrame.minX,
                                                                            expandedListPadding: expandedListPadding)
    }

    private func subscribeToKeyWindow() {
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] notification in
                self?.windowDidBecomeKeyNotification(notification)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)
            .sink { [weak self] notification in
                self?.windowDidResignKeyNotification(notification)
            }
            .store(in: &cancellables)
    }

    @objc
    private func didChangeScreenParameters(_ notification: NSNotification) {
        if let visibleWindowFrame = window?.screen?.visibleFrame,
           let windowFrame = window?.frame {

            if windowFrame.width > visibleWindowFrame.width || windowFrame.height > visibleWindowFrame.height {
                window?.performZoom(nil)
            }
        }
    }

    private func setupToolbar() {
#if DEBUG
        // animation retains the toolbar in tests
        if [.unitTests, .integrationTests].contains(AppVersion.runType) { return }
#endif
        // The navigation bar is the top row with the tab sidebar; in full screen a toolbar would cover it.
        if isTabSidebarMode && isInFullScreen {
            window?.toolbar = nil
            return
        }
        // Empty toolbar ensures that window buttons are centered vertically
        window?.toolbar = NSToolbar()
        let isNavigationBarTopRow = isTabSidebarMode && !isTabSidebarSplit
        // PROTOTYPE: with the sidebar first, the sidebar's column owns the traffic lights, so no line crosses the window.
        let isSidebarFirst = mainViewController.mainView.tabSidebarSplitLayout == .sidebarFirst
        window?.toolbar?.showsBaselineSeparator = !isNavigationBarTopRow && !isSidebarFirst
        // `.unified` is as tall as the navigation bar, so the traffic lights center on it.
        window?.toolbarStyle = isNavigationBarTopRow ? .unified : .unifiedCompact
        window?.titlebarSeparatorStyle = isNavigationBarTopRow || isSidebarFirst ? .none : .automatic
        moveTabBarView(toTitlebarView: true)
        updateTabSidebarTrafficLightMetrics()
    }

    private let featureFlagger: FeatureFlagger
    private var trafficLightAlphaObserver: TrafficLightAlphaObserver?
    private var trafficLightsAlphaCancellables = [AnyCancellable]()
    private func subscribeToTrafficLightsAlpha() {
        guard let window else {
            return
        }

        if featureFlagger.isFeatureOn(.trafficLightObserver) {
            trafficLightAlphaObserver = TrafficLightAlphaObserver(window: window)
            return
        }

        let semaphoreButtonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let semaphoreButtons = semaphoreButtonTypes.compactMap { type in
            window.standardWindowButton(type)
        }

        for button in semaphoreButtons {
            button
                .publisher(for: \.alphaValue)
                .sink { [weak button] alphaValue in
                    if let button, alphaValue != .activeViewAlpha {
                        button.alphaValue = .activeViewAlpha
                    }
                }
                .store(in: &trafficLightsAlphaCancellables)
        }
    }

    private var burningDataCancellable: AnyCancellable?
    private var delayedBlockingWorkItem: DispatchWorkItem?
    private var didMoveTabBarForFireAnimation = false
    private(set) var isClosingAndBurning = false

    private func subscribeToBurningData() {
        burningDataCancellable = fireViewModel.fire.burningDataPublisher
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] burningData in
                guard let self else { return }
                // The tab bar is only moved out of the titlebar so the fire animation can cover it.
                // Site-level burns (e.g. from the New Tab Page) don't play the full-screen animation, so
                // we're leaving the tab bar in place to avoid a flash from needlessly reparenting it.
                if let burningData, burningData.shouldPlayFireAnimation(decider: fireViewModel.fire.visualizeFireAnimationDecider) {
                    moveTabBarView(toTitlebarView: false)
                    // The titlebar has an opaque background (see applyThemeStyle) and sits above the
                    // full-window fire animation. With the tab bar moved out, that leaves a blank bar
                    // over the animation — clear it so the animation shows through, and restore it after.
                    setTitlebarBackgroundColor(.clear)
                    didMoveTabBarForFireAnimation = true
                } else if burningData == nil, didMoveTabBarForFireAnimation {
                    moveTabBarView(toTitlebarView: true)
                    didMoveTabBarForFireAnimation = false
                }
            }
    }

    func userInteraction(lock: UserInteractionLock) {
        mainViewController.userInteraction(lock: lock)

        NSApplication.shared.mainMenuTyped.menuItemsForUserPrevention.forEach { $0.isEnabled = !lock.isLocked }
    }

    /// Replaces the window's tabs even while it's locked, then locks the new tab too.
    func replaceTabs(with tab: Tab) {
        mainViewController.tabCollectionViewModel.removeAllTabs(andAppend: tab, forceChange: true)
        if let lock = windowControllersManager?.userInteractionLock {
            userInteraction(lock: lock)
        }
    }

    private func moveTabBarView(toTitlebarView: Bool) {
        // PROTOTYPE: with the sidebar first, the tab bar lives in the content column, never the titlebar.
        let isSidebarFirst = mainViewController.mainView.tabSidebarSplitLayout == .sidebarFirst
        let toTitlebarView = toTitlebarView && !isSidebarFirst
        let parentView = isSidebarFirst ? mainViewController.mainView.tabBarContainerView : (toTitlebarView ? window?.titlebarView : mainViewController.view)
        guard let newParentView = parentView else {
            assertionFailure("Failed to move tab bar view")
            return
        }
        let tabBarViewController = mainViewController.tabBarViewController
        tabBarViewController.view.removeFromSuperview()

        if toTitlebarView {
            // Prevent 1px line from appearing below Tab Bar when hiding and subsequently showing it in fullscreen mode
            // https://app.asana.com/1/137249556945/project/1201048563534612/task/1209999815083499?focus=true
            newParentView.layer?.masksToBounds = true
            newParentView.addSubview(tabBarViewController.view)
            // The toolbar may have been rebuilt (e.g. when the tab bar is shown again in or after full screen),
            // so restore the titlebar's opaque background whenever the tab bar is placed back into it.
            setTitlebarBackgroundColor(titlebarBackgroundColor(theme: theme))
        } else {
            if isSidebarFirst {
                // The titlebar painted the tab row before; in the content column the row paints itself.
                newParentView.wantsLayer = true
                newParentView.layer?.backgroundColor = theme.colorsProvider.baseBackgroundColor.cgColor
            }
            newParentView.addSubview(tabBarViewController.view, positioned: .below, relativeTo: isSidebarFirst ? nil : mainViewController.fireViewController.view)
        }

        // enable Tab Bar appear as an AX child of the Window
        // this won‘t work by-default since we‘re adding it to the NSToolbar view
        // providing its own a11y implementation: see TabBarViewController
        if let toolbarView = newParentView.subviews.first(where: { $0.className == "NSToolbarView" }) {
            toolbarView.setAccessibilityEnabled(false)
            toolbarView.setAccessibilityElement(false)
            tabBarViewController.view.setAccessibilityParent(window)

            // macOS 26 Glass Container prevents right clicks
            if let glassContainer = toolbarView.subviews.first(where: { $0.className == "NSGlassContainerView" }) {
                glassContainer.removeFromSuperview()
            }
        }

        tabBarViewController.view.frame = newParentView.bounds
        tabBarViewController.view.translatesAutoresizingMaskIntoConstraints = false

        let tabBarPaddingTop = theme.addressBarStyleProvider.tabBarBackgroundTopPadding
        let constraints = tabBarViewController.view.addConstraints(to: newParentView, [
            .leading: .leading(),
            .trailing: .trailing(),
            .top: .top(const: tabBarPaddingTop)
        ])
        NSLayoutConstraint.activate(constraints)
    }

    /// Sets the titlebar view's layer background color on Liquid Glass, where the titlebar has an
    /// opaque background (see `applyThemeStyle`). Used both to apply the theme background and to
    /// clear it during the fire animation so the full-window animation shows through the titlebar.
    private func setTitlebarBackgroundColor(_ color: NSColor) {
        guard AppVersion.isLiquidGlassSupported, let titlebarView = window?.titlebarView else { return }
        titlebarView.wantsLayer = true
        titlebarView.effectiveAppearance.performAsCurrentDrawingAppearance {
            titlebarView.layer?.backgroundColor = color.cgColor
        }
    }

    override func showWindow(_ sender: Any?) {
        window?.makeKeyAndOrderFront(sender)
        register()
    }

    override func cancelOperation(_ sender: Any?) {
        guard let window, !fullscreenController.shouldPreventFullscreenExit else {
            // Just consume the ESC key to prevent exiting from full screen
            fullscreenController.resetFullscreenExitFlag()
            return
        }

        if window.styleMask.contains(.fullScreen) {
            fullscreenController.manuallyExitFullscreen(window: window)
        }
    }

    func orderWindowBack(_ sender: Any?) {
        if let lastKeyWindow = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.window {
            window?.order(.below, relativeTo: lastKeyWindow.windowNumber)
        } else {
            window?.orderFront(sender)
        }
        register()
    }

    private func register() {
        Application.appDelegate.windowControllersManager.register(self)
    }

}

extension MainWindowController: ThemeUpdateListening {

    func applyThemeStyle(theme: ThemeStyleProviding) {
        // Prevent a 2px white line from appearing above the tab bar on macOS 26.
        // With the tab sidebar the window is see-through, so the sidebar's material blurs what's behind it;
        // the sidebar, navigation bar and page cover every point of it.
        window?.backgroundColor = isTabSidebarMode ? .clear : theme.colorsProvider.baseBackgroundColor
        window?.isOpaque = !isTabSidebarMode

        // The tab bar is added to the titlebarView with a 2pt top padding on Liquid Glass,
        // leaving a thin strip above it that shows through to whatever is behind the titlebarView.
        // In fullscreen the titlebarView lives in an auxiliary window whose contentView is opaque
        // white, so coloring the titlebarView's layer itself is the only way to fill that strip.
        setTitlebarBackgroundColor(titlebarBackgroundColor(theme: theme))
    }

    /// With the tab sidebar, the navigation bar draws under the titlebar itself.
    private func titlebarBackgroundColor(theme: ThemeStyleProviding) -> NSColor {
        isTabSidebarMode && (!isTabSidebarSplit || mainViewController.mainView.tabSidebarSplitLayout == .sidebarFirst) ? .clear : theme.colorsProvider.baseBackgroundColor
    }
}

extension MainWindowController: NSWindowDelegate {

    private func windowDidBecomeKeyNotification(_ notification: Notification) {
        guard let keyWindow = notification.object as? NSWindow,
              let mainWindow = self.window,
              keyWindow.isInHierarchy(of: mainWindow) else { return }

        mainViewController.windowDidBecomeKey()
        lastWindowDidBecomeKeyTimestamp = CACurrentMediaTime()
        if !mainWindow.isPopUpWindow {
            Application.appDelegate.windowControllersManager.didChangeKeyWindowController.send(self)
        }

        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            webExtensionManager.eventsListener.didFocusWindow(self)
        }
    }

    private func windowDidResignKeyNotification(_ notification: Notification) {
        guard let exKeyWindow = notification.object as? NSWindow,
              let mainWindow = self.window,
              exKeyWindow.isInHierarchy(of: mainWindow),
              // if one of the windows in the window controller chain became key instead of a sheet
              NSApp.keyWindow?.isInHierarchy(of: mainWindow) != true else { return }

        mainViewController.windowDidResignKey()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        isInFullScreen = true
        mainViewController.tabBarViewController.draggingSpace.isHidden = true
        mainViewController.windowWillEnterFullScreen()
        mainViewController.tabSidebarViewController?.handle(.fullScreen(!appearancePreferences.showTabsAndBookmarksBarOnFullScreen))

        if !appearancePreferences.showTabsAndBookmarksBarOnFullScreen {
            hideTabBarAndBookmarksBar()
        } else if isTabSidebarMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.setupToolbar()
            }
        }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        isInFullScreen = false
        mainViewController.tabBarViewController.draggingSpace.isHidden = false
        mainViewController.tabSidebarViewController?.handle(.fullScreen(false))

        if !appearancePreferences.showTabsAndBookmarksBarOnFullScreen {
            showTabBarAndBookmarksBar()
        } else if isTabSidebarMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.setupToolbar()
            }
        }

        fullscreenController.resetFullscreenExitFlag()
    }

    private func hideTabBarAndBookmarksBar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            mainViewController.disableTabPreviews()
            mainViewController.mainView.setTabBarShown(false, animated: true)
            mainViewController.mainView.webContainerTopBinding = .navigationBar
            mainViewController.updateBookmarksBarViewVisibility(visible: false)
            moveTabBarView(toTitlebarView: false)
            window?.titlebarAppearsTransparent = false
            window?.toolbar = nil
        }
    }

    private func showTabBarAndBookmarksBar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            mainViewController.enableTabPreviews()
            mainViewController.mainView.setTabBarShown(true, animated: true)
            mainViewController.mainView.webContainerTopBinding = .tabBar
            mainViewController.updateBookmarksBarViewVisibility(visible: mainViewController.shouldShowBookmarksBar)
            window?.titlebarAppearsTransparent = true
            setupToolbar()
        }
    }

    func windowWillMiniaturize(_ notification: Notification) {
        mainViewController.windowWillMiniaturize()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard let window = self.window else { return }

        // Color the auxiliary fullscreen toolbar window's background to match the theme,
        // hiding the white line above the title bar that appears on macOS 26 Liquid Glass UI.
        if AppVersion.isLiquidGlassSupported {
            applyThemeStyle()
        }

        // Detect split screen vs regular fullscreen mode
        if window.isApproximatelyHalfScreenWide {
            // Fire pixel for split screen usage
            PixelKit.fire(GeneralPixel.windowSplitScreen, frequency: .dailyAndCount)
        } else {
            // Fire pixel for regular fullscreen usage
            PixelKit.fire(GeneralPixel.windowFullscreen, frequency: .dailyAndCount)
        }

        // fix NSToolbarFullScreenWindow occurring beneath the MainWindow
        // https://app.asana.com/0/1177771139624306/1203853030672990/f
        // NSApp should be active at the moment of window ordering otherwise toolbar would disappear on activation
        for window in NSApp.windows {
            let windowValue = NSValue(nonretainedObject: window)

            guard window.className.contains("NSFullScreenMouseDetectionWindow"),
                  !Self.knownFullScreenMouseDetectionWindows.contains(windowValue),
                  window.screen == self.window!.screen else { continue }

            // keep record of NSFullScreenMouseDetectionWindow to avoid adding other‘s windows
            Self.knownFullScreenMouseDetectionWindows.insert(windowValue)
            window.onDeinit {
                Self.knownFullScreenMouseDetectionWindows.remove(windowValue)
            }

            // add NSFullScreenMouseDetectionWindow as a child window to activate the app without revealing all of its windows
            let activeApp = NSWorkspace.shared.frontmostApplication
            if activeApp != .current {
                self.window!.addChildWindow(window, ordered: .above)
            }

            // remove the child window and reactivate initially active app as soon as current app becomes active
            // otherwise the fullscreen will reactivate its Space when switching to window in another Space
            var cancellable: AnyCancellable!
            cancellable = NSApp.isActivePublisher().dropFirst().sink { [weak self, weak window] _ in
                withExtendedLifetime(cancellable) {
                    if let activeApp, activeApp != .current {
                        activeApp.activate()
                    }

                    if let self, let window, self.window?.childWindows?.contains(window) == true {
                        self.window?.removeChildWindow(window)
                    }
                    cancellable = nil
                }
            }

            break
        }
    }

    func windowWillClose(_ notification: Notification) {
        // close all presented popovers before closing to avoid leaks
        for case let .some(popover as NSPopover) in (window?.childWindows ?? []).map(\.contentViewController?.nextResponder) where popover.isShown {
            popover.close()
        }

        mainViewController.windowWillClose()

        window?.resignKey()
        window?.resignMain()

        // Unregistering triggers deinitialization of this object.
        // Because it's also the delegate, deinit within this method caused crash
        // Push the Window Controller into current autorelease pool so it‘s released when the event loop pass ends
        _=Unmanaged.passRetained(self).autorelease()

        let windowControllersManager = self.windowControllersManager ?? Application.appDelegate.windowControllersManager
        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            for tab in webExtensionTabsClosing(with: windowControllersManager) {
                webExtensionManager.eventsListener.didCloseTab(tab, windowIsClosing: true)
            }
        }

        // Unregister before didCloseWindow so WebKit's tab queries recognize this window as closing.
        windowControllersManager.unregister(self)

        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            webExtensionManager.eventsListener.didCloseWindow(self)
        }
#if DEBUG
        // Check that the window controller deallocates after close
        self.ensureObjectDeallocated(after: 4.0, do: .interrupt)
#endif
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard mainViewController.tabCollectionViewModel.isBurner else { return true }

        burnAndClose(window)
        return false
    }

    @available(macOS 15.4, *)
    func webExtensionTabsForClosingWindow(in context: WKWebExtensionContext) -> [Tab]? {
        // WebKit removes the window from openWindows before querying its tabs in didCloseWindow.
        // On opening, it adds the window first, even before our window manager registers it.
        let windowControllersManager = self.windowControllersManager ?? Application.appDelegate.windowControllersManager
        var isWindowClosing: Bool {
            // windowWillClose unregisters this controller before notifying WebKit via didCloseWindow.
            !windowControllersManager.mainWindowControllers.contains(where: { $0 === self })
        }
        guard isWindowClosing,
              !context.openWindows.contains(where: { $0 === self }) else { return nil }

        return webExtensionTabsClosing(with: windowControllersManager)
    }

    /// Tabs that genuinely close with this window; shared pins and tabs retained by another window survive.
    private func webExtensionTabsClosing(with windowControllersManager: WindowControllersManager) -> [Tab] {
        let tabsInRemainingWindows = windowControllersManager.mainWindowControllers
            .filter { $0 !== self }
            .flatMap { $0.mainViewController.tabCollectionViewModel.loadedPinnedTabs + $0.mainViewController.tabCollectionViewModel.loadedTabs }
        // App-level shared pins survive even when the last window closes.
        let sharedPinnedTabs = windowControllersManager.pinnedTabsManagerProvider.pinnedTabsMode == .shared
            ? windowControllersManager.pinnedTabsManagerProvider.currentPinnedTabManagers.flatMap(\.tabCollection.loadedTabs)
            : []
        return Self.tabsToCloseForWebExtensions(
            in: mainViewController.tabCollectionViewModel.loadedPinnedTabs + mainViewController.tabCollectionViewModel.loadedTabs,
            retainedByOpenWindows: tabsInRemainingWindows,
            retainedBySharedPinnedTabs: sharedPinnedTabs)
    }

    static func tabsToCloseForWebExtensions(in closingWindow: [Tab],
                                            retainedByOpenWindows: [Tab],
                                            retainedBySharedPinnedTabs: [Tab]) -> [Tab] {
        let retainedTabIdentifiers = Set((retainedByOpenWindows + retainedBySharedPinnedTabs).map(ObjectIdentifier.init))
        return closingWindow.filter { !retainedTabIdentifiers.contains(ObjectIdentifier($0)) }
    }

    /// `NSWindow.close()` bypasses `windowShouldClose(_:)`, so programmatic Fire Window closes have to come
    /// through here or they lose the fire animation and the in-progress downloads warning.
    func burnAndClose(_ window: NSWindow) {
        // A burn already has the animation on screen and closes windows itself (see Fire.closeWindows).
        guard fireViewModel.fire.burningData == nil else {
            window.close()
            return
        }

        if showAlertIfActiveDownloadsPresent(in: window) {
            return
        }

        animateBurningIfNeededAndClose(window)
    }

    private func showAlertIfActiveDownloadsPresent(in window: NSWindow) -> Bool {
        guard let fireWindowSessionRef = FireWindowSessionRef(window: window),
              let fireWindowSession = fireWindowSessionRef.fireWindowSession else {
            assertionFailure("No FireWindowSession in Fire Window \(window)")
            return false
        }
        // only check if it‘s the last Fire Window from the Burner Session
        guard fireWindowSession.windows == [window] else { return false }
        let fireWindowDownloads = Set(mainViewController.downloadManager.downloads.filter { $0.fireWindowSession == fireWindowSessionRef && $0.state.isDownloading })
        guard !fireWindowDownloads.isEmpty else { return false }

        let alert = NSAlert.activeDownloadsFireWindowClosingAlert(for: fireWindowDownloads)
        let downloadsFinishedCancellable = FileDownloadManager.observeDownloadsFinished(fireWindowDownloads) {
            // close alert and burn the window when all downloads finished
            window.endSheet(alert.window, returnCode: .OK)
        }
        alert.beginSheetModal(for: window) { response in
            downloadsFinishedCancellable.cancel()
            if response == .OK {
                fireWindowDownloads.forEach { download in
                    download.cancel()
                }
                self.animateBurningIfNeededAndClose(window)
                return
            } else if self.mainViewController.tabCollectionViewModel.tabs.isEmpty {
                // reopen last closed tab if the window stays open
                DispatchQueue.main.async {
                    self.mainViewController.browserTabViewController.openNewTab(with: .newtab)
                }
            }
        }
        return true
    }

    private func animateBurningIfNeededAndClose(_ window: NSWindow) {
        // The animation is awaited, so the window stays around and closable in the meantime.
        guard !isClosingAndBurning else { return }
        isClosingAndBurning = true

        guard !window.isPopUpWindow else {
            window.close()
            return
        }
        Task {
            moveTabBarView(toTitlebarView: false)
            await mainViewController.fireViewController.animateFireWhenClosing()
            window.close()
        }
    }

}

fileprivate extension MainMenu {

    var menuItemsForUserPrevention: [NSMenuItem] {
        return [
            newWindowMenuItem,
            newTabMenuItem,
            openLocationMenuItem,
            closeWindowMenuItem,
            closeAllWindowsMenuItem,
            closeTabMenuItem,
            importBrowserDataMenuItem,
            manageBookmarksMenuItem,
            importBookmarksMenuItem,
            preferencesMenuItem
        ]
    }
}

extension NSWindow {
    var isFullScreen: Bool {
        return self.styleMask.contains(.fullScreen) && self.isMiniaturized == false
    }
}
