//
//  MainViewController.swift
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

import AIChat
import BrokenSitePrompt
import Cocoa
import Carbon.HIToolbox
import Combine
import Common
import FoundationExtensions
import History
import NetworkProtectionIPC
import NetworkQualityMonitor
import os.log
import PerformanceTest
import PixelKit
import PrivacyConfig
import SwiftUI
import VPN
import WebExtensions

final class MainViewController: NSViewController {
    private(set) lazy var mainView = MainView(frame: NSRect(x: 0, y: 0, width: 600, height: 660))

    let tabBarViewController: TabBarViewController
    /// Replaces the tab bar while "Show tabs vertically" is on.
    var tabSidebarViewController: TabSidebarViewController?
    let navigationBarViewController: NavigationBarViewController
    let browserTabViewController: BrowserTabViewController
    let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    let aiChatCoordinator: AIChatCoordinating
    let aiChatSummarizer: AIChatSummarizer
    let aiChatTranslator: AIChatTranslator
    let aiChatSelectionContextAttacher: AIChatSelectionContextAttaching
    let selectionSkillExecutor: SelectionSkillExecutor
    private(set) lazy var aiChatLinkContextAttacher: AIChatLinkContextAttaching = AIChatLinkContextAttacher(
        aiChatMenuConfig: aiChatMenuConfig,
        aiChatCoordinator: aiChatCoordinator,
        pixelFiring: PixelKit.shared,
        currentPageContextProvider: { [weak tabCollectionViewModel] in
            tabCollectionViewModel?.selectedTabViewModel?.tab.pageContext
        }
    )

    private(set) lazy var findInPageViewController: FindInPageViewController = {
        let vc = FindInPageViewController.create()
        vc.delegate = self
        addAndLayoutChild(vc, into: mainView.findInPageContainerView)
        return vc
    }()

    let fireViewController: FireViewController
    let bookmarksBarViewController: BookmarksBarViewController
    let aiChatOmnibarContainerViewController: AIChatOmnibarContainerViewController
    let aiChatOmnibarTextContainerViewController: AIChatOmnibarTextContainerViewController
    let featureFlagger: FeatureFlagger
    let fireCoordinator: FireCoordinator
    private let aiChatConversationSourceHandler: AIChatConversationSourceHandler
    private let bookmarksBarVisibilityManager: BookmarksBarVisibilityManager
    private let defaultBrowserAndDockPromptPresenting: DefaultBrowserAndDockPromptPresenting
    private let vpnUpsellPopoverPresenter: VPNUpsellPopoverPresenter
    private let winBackOfferPromptPresenting: WinBackOfferPromptPresenting
    let tabsPreferences: TabsPreferences
    private let duckPlayer: DuckPlayer

    let tabCollectionViewModel: TabCollectionViewModel
    let bookmarkManager: BookmarkManager
    let historyCoordinator: HistoryCoordinator
    let fireproofDomains: FireproofDomains
    let downloadManager: FileDownloadManagerProtocol
    let isBurner: Bool
    let pinningManager: PinningManager
    let duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging

    private var addressBarBookmarkIconVisibilityCancellable: AnyCancellable?
    private var selectedTabViewModelCancellable: AnyCancellable?
    private weak var newTabAwaitingAddressBarFocus: TabViewModel?
    private var viewEventsCancellables = Set<AnyCancellable>()
    private var tabViewModelCancellables = Set<AnyCancellable>()
    private var bookmarksBarVisibilityChangedCancellable: AnyCancellable?
    private var bannerPromptObserver: Any?
    private var bannerDismissedCancellable: AnyCancellable?

    private var bookmarksBarIsVisible: Bool {
        return bookmarksBarViewController.parent != nil
    }

    private let startupProfiler: StartupProfiler

    let themeManager: ThemeManaging
    var themeUpdateCancellable: AnyCancellable?

    private var theme: ThemeStyleProviding {
        themeManager.theme
    }

    private(set) var allowsUserInteraction: Bool = true

    var shouldShowBookmarksBar: Bool {
        return !isInPopUpWindow
        && bookmarksBarVisibilityManager.isBookmarksBarVisible
        && (!(view.window?.isFullScreen ?? false) || NSApp.delegateTyped.appearancePreferences.showTabsAndBookmarksBarOnFullScreen)
    }

    var isInPopUpWindow: Bool {
        tabCollectionViewModel.isPopup
    }

    required init?(coder: NSCoder) {
        fatalError("MainViewController: Bad initializer")
    }

    init(tabCollectionViewModel: TabCollectionViewModel,
         bookmarkManager: BookmarkManager = NSApp.delegateTyped.bookmarkManager,
         bookmarkDragDropManager: BookmarkDragDropManager = NSApp.delegateTyped.bookmarkDragDropManager,
         historyCoordinator: HistoryCoordinator = NSApp.delegateTyped.historyCoordinator,
         recentlyClosedCoordinator: RecentlyClosedCoordinating = NSApp.delegateTyped.recentlyClosedCoordinator,
         contentBlocking: ContentBlockingProtocol = NSApp.delegateTyped.privacyFeatures.contentBlocking,
         fireproofDomains: FireproofDomains = NSApp.delegateTyped.fireproofDomains,
         windowControllersManager: WindowControllersManager = NSApp.delegateTyped.windowControllersManager,
         permissionManager: PermissionManagerProtocol = NSApp.delegateTyped.permissionManager,
         autofillPopoverPresenter: AutofillPopoverPresenter,
         vpnXPCClient: VPNControllerXPCClient = .shared,
         aiChatMenuConfig: AIChatMenuVisibilityConfigurable = NSApp.delegateTyped.aiChatMenuConfiguration,
         aiChatSessionStore: AIChatSessionStoring,
         aiChatTabOpener: AIChatTabOpening = NSApp.delegateTyped.aiChatTabOpener,
         aiChatConversationSourceHandler: AIChatConversationSourceHandler = NSApp.delegateTyped.aiChatConversationSourceHandler,
         brokenSitePromptLimiter: BrokenSitePromptLimiter = NSApp.delegateTyped.brokenSitePromptLimiter,
         featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
         searchPreferences: SearchPreferences = NSApp.delegateTyped.searchPreferences,
         defaultBrowserPreferences: DefaultBrowserPreferences = NSApp.delegateTyped.defaultBrowserPreferences,
         defaultBrowserAndDockPromptPresenting: DefaultBrowserAndDockPromptPresenting = NSApp.delegateTyped.defaultBrowserAndDockPromptService.presenter,
         downloadManager: FileDownloadManagerProtocol = NSApp.delegateTyped.downloadManager,
         downloadListCoordinator: DownloadListCoordinator = NSApp.delegateTyped.downloadListCoordinator,
         downloadsPreferences: DownloadsPreferences = NSApp.delegateTyped.downloadsPreferences,
         tabsPreferences: TabsPreferences = NSApp.delegateTyped.tabsPreferences,
         webTrackingProtectionPreferences: WebTrackingProtectionPreferences = NSApp.delegateTyped.webTrackingProtectionPreferences,
         cookiePopupProtectionPreferences: CookiePopupProtectionPreferences = NSApp.delegateTyped.cookiePopupProtectionPreferences,
         aiChatPreferences: AIChatPreferences = NSApp.delegateTyped.aiChatPreferences,
         aboutPreferences: AboutPreferences = NSApp.delegateTyped.aboutPreferences,
         dockPreferences: DockPreferencesModel = NSApp.delegateTyped.dockPreferences,
         accessibilityPreferences: AccessibilityPreferences = NSApp.delegateTyped.accessibilityPreferences,
         duckPlayer: DuckPlayer = NSApp.delegateTyped.duckPlayer,
         themeManager: ThemeManager = NSApp.delegateTyped.themeManager,
         fireCoordinator: FireCoordinator = NSApp.delegateTyped.fireCoordinator,
         tabDragAndDropManager: TabDragAndDropManager = NSApp.delegateTyped.tabDragAndDropManager,
         pixelFiring: PixelFiring? = PixelKit.shared,
         visualizeFireAnimationDecider: VisualizeFireSettingsDecider = NSApp.delegateTyped.visualizeFireSettingsDecider,
         vpnUpsellPopoverPresenter: VPNUpsellPopoverPresenter = NSApp.delegateTyped.vpnUpsellPopoverPresenter,
         sessionRestorePromptCoordinator: SessionRestorePromptCoordinating = NSApp.delegateTyped.sessionRestorePromptCoordinator,
         winBackOfferPromptPresenting: WinBackOfferPromptPresenting = NSApp.delegateTyped.winBackOfferPromptPresenter,
         pinningManager: PinningManager = NSApp.delegateTyped.pinningManager,
         duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging = LocalDuckAIChromeButtonsVisibilityManager(),
         memoryUsageMonitor: MemoryUsageMonitor = NSApp.delegateTyped.memoryUsageMonitor,
         startupProfiler: StartupProfiler = NSApp.delegateTyped.startupProfiler,
         adBlockingAvailability: AdBlockingAvailabilityProviding = NSApp.delegateTyped.adBlockingAvailability
    ) {

        self.aiChatMenuConfig = aiChatMenuConfig
        self.tabCollectionViewModel = tabCollectionViewModel
        self.bookmarkManager = bookmarkManager
        self.historyCoordinator = historyCoordinator
        self.fireproofDomains = fireproofDomains
        self.isBurner = tabCollectionViewModel.isBurner
        self.featureFlagger = featureFlagger
        self.aiChatConversationSourceHandler = aiChatConversationSourceHandler
        self.defaultBrowserAndDockPromptPresenting = defaultBrowserAndDockPromptPresenting
        self.downloadManager = downloadManager
        self.themeManager = themeManager
        self.fireCoordinator = fireCoordinator
        self.winBackOfferPromptPresenting = winBackOfferPromptPresenting
        self.tabsPreferences = tabsPreferences
        self.duckPlayer = duckPlayer
        self.pinningManager = pinningManager
        self.duckAIChromeButtonsVisibilityManager = duckAIChromeButtonsVisibilityManager

        let duckAiNativeStorageHandler = if tabCollectionViewModel.isBurner {
            NSApp.delegateTyped.burnerDuckAiStorageRegistry?.handler(for: tabCollectionViewModel.burnerMode)
        } else {
            NSApp.delegateTyped.duckAiNativeStorageHandler
        }
        tabBarViewController = TabBarViewController.create(
            tabCollectionViewModel: tabCollectionViewModel,
            bookmarkManager: bookmarkManager,
            fireproofDomains: fireproofDomains,
            activeRemoteMessageModel: NSApp.delegateTyped.activeRemoteMessageModel,
            featureFlagger: featureFlagger,
            aiChatMenuConfig: aiChatMenuConfig,
            nativeStorageHandler: duckAiNativeStorageHandler,
            tabDragAndDropManager: tabDragAndDropManager,
            cookiePopupsBlockedPromoDelegate: NSApp.delegateTyped.cookiePopupsBlockedPromoDelegate
        )
        bookmarksBarVisibilityManager = BookmarksBarVisibilityManager(selectedTabPublisher: tabCollectionViewModel.$selectedTabViewModel.eraseToAnyPublisher())

        let networkProtectionPopoverManager: NetPPopoverManager = { @MainActor in
#if DEBUG
            guard case .normal = AppVersion.runType else {
                return NetPPopoverManagerMock()
            }
#endif

            vpnXPCClient.register { error in
                NetworkProtectionKnownFailureStore().lastKnownFailure = KnownFailure(error)
            }

            let vpnUninstaller = VPNUninstaller(pinningManager: pinningManager, ipcClient: vpnXPCClient)

            return NetworkProtectionNavBarPopoverManager(
                ipcClient: vpnXPCClient,
                vpnUninstaller: vpnUninstaller,
                vpnUIPresenting: Application.appDelegate.windowControllersManager,
                freeTrialConversionService: Application.appDelegate.freeTrialConversionService)
        }()
        let networkProtectionStatusReporter: NetworkProtectionStatusReporter = {
            var connectivityIssuesObserver: ConnectivityIssueObserver!
            var controllerErrorMessageObserver: ControllerErrorMesssageObserver!
#if DEBUG
            if ![.normal, .integrationTests].contains(AppVersion.runType) {
                connectivityIssuesObserver = ConnectivityIssueObserverMock()
                controllerErrorMessageObserver = ControllerErrorMesssageObserverMock()
            }
#endif
            connectivityIssuesObserver = connectivityIssuesObserver ?? DisabledConnectivityIssueObserver()
            controllerErrorMessageObserver = controllerErrorMessageObserver ?? ControllerErrorMesssageObserverThroughDistributedNotifications()

            return DefaultNetworkProtectionStatusReporter(
                vpnEnabledObserver: vpnXPCClient.ipcVPNEnabledObserver,
                statusObserver: vpnXPCClient.ipcStatusObserver,
                serverInfoObserver: vpnXPCClient.ipcServerInfoObserver,
                connectionErrorObserver: vpnXPCClient.ipcConnectionErrorObserver,
                connectivityIssuesObserver: connectivityIssuesObserver,
                controllerErrorMessageObserver: controllerErrorMessageObserver,
                dataVolumeObserver: vpnXPCClient.ipcDataVolumeObserver,
                knownFailureObserver: KnownFailureObserverThroughDistributedNotifications()
            )
        }()

        browserTabViewController = BrowserTabViewController(
            tabCollectionViewModel: tabCollectionViewModel,
            bookmarkManager: bookmarkManager,
            defaultBrowserPreferences: defaultBrowserPreferences,
            downloadsPreferences: downloadsPreferences,
            searchPreferences: searchPreferences,
            tabsPreferences: tabsPreferences,
            webTrackingProtectionPreferences: webTrackingProtectionPreferences,
            cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
            aiChatPreferences: aiChatPreferences,
            aboutPreferences: aboutPreferences,
            dockPreferences: dockPreferences,
            accessibilityPreferences: accessibilityPreferences,
            duckPlayer: duckPlayer,
            permissionManager: permissionManager,
            pinningManager: pinningManager,
            adBlockingAvailability: adBlockingAvailability
        )
        aiChatCoordinator = AIChatCoordinator(
            sidebarHost: browserTabViewController,
            sessionStore: aiChatSessionStore,
            aiChatMenuConfig: aiChatMenuConfig,
            aiChatTabOpener: aiChatTabOpener,
            windowControllersManager: windowControllersManager,
            pixelFiring: pixelFiring,
            featureFlagger: featureFlagger
        )
        tabBarViewController.aiChatCoordinator = aiChatCoordinator
        aiChatSummarizer = AIChatSummarizer(
            aiChatMenuConfig: aiChatMenuConfig,
            aiChatCoordinator: aiChatCoordinator,
            aiChatTabOpener: aiChatTabOpener,
            pixelFiring: pixelFiring,
            currentPageContextProvider: { [weak tabCollectionViewModel] in
                tabCollectionViewModel?.selectedTabViewModel?.tab.pageContext
            },
            featureFlagger: featureFlagger,
            summarizePrompt: { NSApp.delegateTyped.selectionSkillActions.summarizePrompt() }
        )

        aiChatTranslator = AIChatTranslator(
            aiChatMenuConfig: aiChatMenuConfig,
            aiChatCoordinator: aiChatCoordinator,
            aiChatTabOpener: aiChatTabOpener,
            pixelFiring: pixelFiring,
            currentPageContextProvider: { [weak tabCollectionViewModel] in
                tabCollectionViewModel?.selectedTabViewModel?.tab.pageContext
            },
            currentTabProvider: { [weak tabCollectionViewModel] in
                tabCollectionViewModel?.selectedTabViewModel?.tab
            },
            pageContentExtractor: { tab in
                await AIChatUserScriptHandler.extractPageContext(from: tab)
            },
            featureFlagger: featureFlagger,
            translatePrompt: { NSApp.delegateTyped.selectionSkillActions.translatePrompt(into: $0) }
        )

        aiChatSelectionContextAttacher = AIChatSelectionContextAttacher(
            aiChatMenuConfig: aiChatMenuConfig,
            aiChatCoordinator: aiChatCoordinator,
            pixelFiring: pixelFiring,
            currentPageContextProvider: { [weak tabCollectionViewModel] in
                tabCollectionViewModel?.selectedTabViewModel?.tab.pageContext
            }
        )

        selectionSkillExecutor = SelectionSkillExecutor(
            summarizer: aiChatSummarizer,
            translator: aiChatTranslator,
            selectionContextAttacher: aiChatSelectionContextAttacher,
            skillRunner: AIChatSelectionSkillRunner(
                aiChatMenuConfig: aiChatMenuConfig,
                aiChatCoordinator: aiChatCoordinator,
                pixelFiring: pixelFiring,
                currentPageContextProvider: { [weak tabCollectionViewModel] in
                    tabCollectionViewModel?.selectedTabViewModel?.tab.pageContext
                }
            ),
            tld: Application.appDelegate.tld
        )
        browserTabViewController.selectionSkillExecutor = selectionSkillExecutor

        navigationBarViewController = NavigationBarViewController.create(tabCollectionViewModel: tabCollectionViewModel,
                                                                         downloadListCoordinator: downloadListCoordinator,
                                                                         bookmarkManager: bookmarkManager,
                                                                         bookmarkDragDropManager: bookmarkDragDropManager,
                                                                         historyCoordinator: historyCoordinator,
                                                                         recentlyClosedCoordinator: recentlyClosedCoordinator,
                                                                         contentBlocking: contentBlocking,
                                                                         fireproofDomains: fireproofDomains,
                                                                         permissionManager: permissionManager,
                                                                         networkProtectionPopoverManager: networkProtectionPopoverManager,
                                                                         networkProtectionStatusReporter: networkProtectionStatusReporter,
                                                                         autofillPopoverPresenter: autofillPopoverPresenter,
                                                                         brokenSitePromptLimiter: brokenSitePromptLimiter,
                                                                         adBlockingAvailability: adBlockingAvailability,
                                                                         searchPreferences: searchPreferences,
                                                                         webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                                                                         aiChatMenuConfig: aiChatMenuConfig,
                                                                         aiChatCoordinator: aiChatCoordinator,
                                                                         vpnUpsellPopoverPresenter: vpnUpsellPopoverPresenter,
                                                                         sessionRestorePromptCoordinator: sessionRestorePromptCoordinator,
                                                                         defaultBrowserPreferences: defaultBrowserPreferences,
                                                                         downloadsPreferences: downloadsPreferences,
                                                                         tabsPreferences: tabsPreferences,
                                                                         accessibilityPreferences: accessibilityPreferences,
                                                                         pinningManager: pinningManager,
                                                                         memoryUsageMonitor: memoryUsageMonitor)

        fireViewController = FireViewController.create(tabCollectionViewModel: tabCollectionViewModel, fireViewModel: fireCoordinator.fireViewModel, visualizeFireAnimationDecider: visualizeFireAnimationDecider, featureFlagger: featureFlagger)
        bookmarksBarViewController = BookmarksBarViewController.create(
            tabCollectionViewModel: tabCollectionViewModel,
            bookmarkManager: bookmarkManager,
            dragDropManager: bookmarkDragDropManager,
            pinningManager: pinningManager,
            featureFlagger: featureFlagger
        )

        // Create the shared AI Chat omnibar controller
        let suggestionsReader = AIChatSuggestionsReader(
            suggestionsReader: SuggestionsReader(
                featureFlagger: featureFlagger,
                privacyConfig: contentBlocking.privacyConfigurationManager,
                nativeStorageHandler: NSApp.delegateTyped.duckAiNativeStorageHandler,
                featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger)
            ),
            historySettings: AIChatHistorySettings(privacyConfig: contentBlocking.privacyConfigurationManager)
        )
        let aiChatOmnibarController = AIChatOmnibarController(
            aiChatTabOpener: aiChatTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: AddressBarPromptPixelHandler(),
            suggestionsReader: suggestionsReader,
            // Fire Windows run an isolated Duck.ai session; persisted chat-history suggestions
            // from the regular session can't be opened here, so suppress them.
            isBurner: tabCollectionViewModel.isBurner,
            preferences: NSApp.delegateTyped.aiChatPreferencesPersistor,
            usageLimitsStore: DuckAiUsageLimitsStore(storageHandler: duckAiNativeStorageHandler),
            userDefaultModelStorage: duckAiNativeStorageHandler
        )

        aiChatOmnibarContainerViewController = AIChatOmnibarContainerViewController(
            themeManager: themeManager,
            omnibarController: aiChatOmnibarController,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            burnerMode: tabCollectionViewModel.burnerMode,
            launcherPromo: NSApp.delegateTyped.duckAiLauncherPromo,
            promptSuggestionsProvider: NSApp.delegateTyped.aiChatPromptSuggestionsProvider
        )
        aiChatOmnibarTextContainerViewController = AIChatOmnibarTextContainerViewController(
            omnibarController: aiChatOmnibarController,
            themeManager: themeManager,
            isBurner: tabCollectionViewModel.isBurner
        )
        self.vpnUpsellPopoverPresenter = vpnUpsellPopoverPresenter
        self.startupProfiler = startupProfiler

        super.init(nibName: nil, bundle: nil)

        aiChatOmnibarController.delegate = self
        browserTabViewController.delegate = self
    }

    override func loadView() {
        view = mainView

        addAndLayoutChild(tabBarViewController, into: mainView.tabBarContainerView)
        addAndLayoutChild(bookmarksBarViewController, into: mainView.bookmarksBarContainerView)
        addAndLayoutChild(navigationBarViewController, into: mainView.navigationBarContainerView)
        addAndLayoutChild(browserTabViewController, into: mainView.webContainerView)
        addAndLayoutChild(fireViewController, into: mainView.fireContainerView)
        addAndLayoutChild(aiChatOmnibarContainerViewController, into: mainView.aiChatOmnibarContainerView)
        addAndLayoutChild(aiChatOmnibarTextContainerViewController, into: mainView.aiChatOmnibarTextContainerView)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        listenToKeyDownEvents()
        subscribeToMouseTrackingArea()
        subscribeToSelectedTabViewModel()
        subscribeToBookmarkBarVisibility()
        subscribeToSetAsDefaultAndAddToDockPromptsNotifications()
        subscribeToThemeChanges()
        mainView.findInPageContainerView.applyDropShadow()

        view.registerForDraggedTypes([.URL, .fileURL])

        mainView.setupAIChatOmnibarTextContainerConstraints(addressBarStack: navigationBarViewController.addressBarStack)
        mainView.setupAIChatOmnibarContainerConstraints(addressBarStack: navigationBarViewController.addressBarStack)

        wireAIChatOmnibarUpdates()
    }

    override func viewWillAppear() {
        subscribeToFirstResponder()

        if isInPopUpWindow {
            tabBarViewController.view.isHidden = true
            mainView.tabBarContainerView.isHidden = true
            mainView.setTabBarShown(false, animated: false)
            resizeNavigationBar(isHomePage: false, animated: false)

            updateBookmarksBarViewVisibility(visible: false)
        } else {
            mainView.navigationBarContainerView.wantsLayer = true
            mainView.navigationBarContainerView.layer?.masksToBounds = false

            if tabCollectionViewModel.selectedTabViewModel?.tab.content == .newtab {
                resizeNavigationBar(isHomePage: true, animated: lastTabContent != .newtab)
            } else {
                resizeNavigationBar(isHomePage: false, animated: false)
            }
        }

        refreshDividerColor()
    }

    override func viewDidAppear() {
        startupProfiler.measureOnce(.timeToInteractive, startStep: .appDelegateInit)

        mainView.setMouseAboveWebViewTrackingAreaEnabled(true)

        adjustFirstResponder(force: true)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        mainView.setMouseAboveWebViewTrackingAreaEnabled(false)
    }

    override func viewDidLayout() {
        mainView.findInPageContainerView.applyDropShadow()
    }

    /// Called when this window becomes the key window (gains focus).
    func windowDidBecomeKey() {
        updateBackMenuItem()
        updateForwardMenuItem()
        updateReloadMenuItem()
        updateStopMenuItem()
        browserTabViewController.windowDidBecomeKey()
        showWinBackOfferIfNeeded()
    }

    func windowDidResignKey() {
        browserTabViewController.windowDidResignKey()
        tabBarViewController.hideTabPreview()
    }

    override func encodeRestorableState(with coder: NSCoder) {
        fatalError("Default AppKit State Restoration should not be used")
    }

    func windowWillClose() {
        navigationBarViewController.windowWillClose()
        closeFloatingAIChatsForCurrentWindow()
        viewEventsCancellables.removeAll()
        aiChatOmnibarContainerViewController.cleanup()
    }

    private func closeFloatingAIChatsForCurrentWindow() {
        let regularTabIDs = Array(tabCollectionViewModel.tabViewModels.keys)
        let pinnedTabIDs = tabCollectionViewModel.pinnedTabsManager.map { Array($0.tabViewModels.keys) } ?? []

        for tabID in Set(regularTabIDs + pinnedTabIDs) {
            aiChatCoordinator.closeFloatingWindow(for: tabID)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: nil)

#if DEBUG

        // Check that TabCollectionViewModel deallocates
        tabCollectionViewModel.ensureObjectDeallocated(after: 1.0, do: .interrupt)

        if isViewLoaded {
            view.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
        tabBarViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        navigationBarViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        browserTabViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        if isLazyVar(named: "findInPageViewController", initializedIn: self) {
            findInPageViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
        fireViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        bookmarksBarViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        aiChatOmnibarContainerViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        aiChatOmnibarTextContainerViewController.ensureObjectDeallocated(after: 1.0, do: .interrupt)
#endif
    }

    func windowWillMiniaturize() {
        tabBarViewController.hideTabPreview()
    }

    func windowWillEnterFullScreen() {
        tabBarViewController.hideTabPreview()
    }

    func disableTabPreviews() {
        tabBarViewController.tabPreviewsEnabled = false
    }

    func enableTabPreviews() {
        tabBarViewController.tabPreviewsEnabled = true
    }

    func toggleBookmarksBarVisibility() {
        updateBookmarksBarViewVisibility(visible: !isInPopUpWindow && !mainView.isBookmarksBarShown)
    }

    func updateAIChatOmnibarContainerVisibility(visible: Bool, shouldKeepSelection: Bool = false, shouldFetchSuggestions: Bool = true) {
        if visible {
            // Re-expanding from unfocused-in-duck.ai keeps the container on screen; fully reactivate suggestions.
            aiChatOmnibarContainerViewController.setSuggestionsCollapsedByUnfocus(false)
            aiChatOmnibarContainerViewController.refreshPromptSuggestions()

            let desiredHeight = aiChatOmnibarTextContainerViewController.calculateDesiredPanelHeight()
            let suggestionsHeight = aiChatOmnibarContainerViewController.suggestionsHeight
            let additionalHeight = aiChatOmnibarContainerViewController.additionalContentHeight
            let totalHeight = desiredHeight + suggestionsHeight + additionalHeight
            mainView.updateAIChatOmnibarContainerHeight(totalHeight, animated: false)
            // Allow clicks to pass through text container to reach suggestions and tool buttons
            let passthroughHeight = aiChatOmnibarContainerViewController.totalPassthroughHeight
            mainView.updateAIChatOmnibarTextContainerPassthrough(passthroughHeight)
            aiChatOmnibarTextContainerViewController.setPassthroughBottomHeight(passthroughHeight)

            /// Sync text into the prompt view BEFORE flipping isHidden so the panel appears already populated —
            /// otherwise the normal async `$currentText → textView.string` subscription races the show and the
            /// user sees the text "filling in" after the panel is visible.
            aiChatOmnibarContainerViewController.omnibarController.onOmnibarActivated(shouldFetchSuggestions: shouldFetchSuggestions)
            aiChatOmnibarTextContainerViewController.syncTextViewToCurrentText()
        }

        mainView.isAIChatOmnibarContainerShown = visible

        if visible {
            // The row only counts as shown once the panel is on screen.
            aiChatOmnibarContainerViewController.refreshPromptSuggestions()
        }

        navigationBarViewController.addressBarViewController?.setAIChatOmnibarVisible(visible, shouldKeepSelection: shouldKeepSelection)

        if visible {
            aiChatOmnibarContainerViewController.startEventMonitoring()
            aiChatOmnibarTextContainerViewController.startEventMonitoring()

            aiChatOmnibarTextContainerViewController.focusTextViewRestoringCursorPosition()

            // Suppress mouse hover until mouse actually moves
            aiChatOmnibarContainerViewController.omnibarController.suggestionsViewModel.suppressMouseHoverUntilMouseMoves()

            let maxHeight = mainView.calculateMaxAIChatOmnibarHeight()
            aiChatOmnibarTextContainerViewController.updateScrollingBehavior(maxHeight: maxHeight)
        } else {
            aiChatOmnibarContainerViewController.cleanup()
            aiChatOmnibarTextContainerViewController.stopEventMonitoring()

            if !shouldKeepSelection {
                aiChatOmnibarContainerViewController.omnibarController.suggestionsViewModel.clearSelection()
            }
        }
    }

    /// Fully hides the Duck.ai panel on address-bar unfocus while leaving the tab's per-tab Duck.ai state
    /// (mode flag, prompt text, tool selection, attachments) intact so re-entry restores the draft.
    /// The `isCleaningUp` guards on the container VC / controller prevent the hide-driven view resets from
    /// writing back into the tab's shared state.
    func hideAIChatOmnibarPanelKeepingTabState() {
        guard mainView.isAIChatOmnibarContainerShown else { return }

        aiChatOmnibarContainerViewController.setShadowVisible(false)
        aiChatOmnibarContainerViewController.omnibarController.suggestionsViewModel.clearSelection()
        aiChatOmnibarContainerViewController.inputHidden()
        mainView.updateAIChatOmnibarContainerHeight(0, animated: true)
        mainView.isAIChatOmnibarContainerShown = false
        aiChatOmnibarContainerViewController.promptSuggestionsPanelDidHide()
        aiChatOmnibarTextContainerViewController.stopEventMonitoring()
    }

    /// Re-shows the Duck.ai panel when the user refocuses the address bar in `.inactiveWithAIChat`.
    /// Delegates to the standard visibility path so the panel reappears with the preserved draft / tool / attachments.
    func showAIChatOmnibarPanelForRefocus() {
        updateAIChatOmnibarContainerVisibility(visible: true, shouldKeepSelection: false, shouldFetchSuggestions: false)
    }

    /// Insertion only shows the pane synchronously for a *new* tab.
    /// Reusing an existing Settings tab swaps panes asynchronously, so the destination is applied here instead of waiting on that.
    func openSettings(at destination: PreferencesDestination) {
        tabCollectionViewModel.insertOrAppendNewTab(.settings(pane: destination.pane))
        browserTabViewController.navigateSettings(to: destination)
    }

    func openNewDuckAIChatTab() {
        openDuckAIChatTab(with: .newChat, source: .tabBarButton)
    }

    func openDuckAIChatHistory() {
        openDuckAIChatTab(with: .chatHistory, source: .tabBarChats)
    }

    private func openDuckAIChatTab(with trigger: AIChatOpenTrigger, source: AIChatConversationSource) {
        let behavior: LinkOpenBehavior = tabCollectionViewModel.selectedTabViewModel?.tab.content == .newtab
            ? .currentTab
            : .newTab(selected: true)
        aiChatConversationSourceHandler.setData(source)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: trigger, behavior: behavior)
    }

    private func wireToggleReferenceToAIChatTextContainer() {
        if let searchModeToggleControl = navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.searchModeToggleControl {
            aiChatOmnibarTextContainerViewController.customToggleControl = searchModeToggleControl
        }

        aiChatOmnibarTextContainerViewController.containerViewController = aiChatOmnibarContainerViewController

        /// Bridge the nav bar toggle's Tab press into the AI chat tab cycle.
        /// MainVC is the only entity that knows about both the nav bar and the AI chat area.
        navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.onToggleTabPressedInAIChatMode = { [weak self] in
            self?.aiChatOmnibarTextContainerViewController.handleToggleTabPressed()
        }

        /// Refocus duck.ai when the user clicks the prompt while the address bar is unfocused-in-duck.ai.
        aiChatOmnibarTextContainerViewController.onTextViewDidBecomeFirstResponder = { [weak self] in
            self?.navigationBarViewController.addressBarViewController?.refocusInAIChatMode()
        }
    }

    private func resizeAIChatOmnibarContainerForContent(inCurrentAnimationContext: Bool) {
        guard mainView.isAIChatOmnibarContainerShown else { return }

        // Resize container to accommodate attachments
        let textHeight = aiChatOmnibarTextContainerViewController.calculateDesiredPanelHeight()
        let suggestionsHeight = aiChatOmnibarContainerViewController.suggestionsHeight
        let additionalHeight = aiChatOmnibarContainerViewController.additionalContentHeight
        let totalHeight = textHeight + suggestionsHeight + additionalHeight
        mainView.updateAIChatOmnibarContainerHeight(totalHeight, animated: false, inCurrentAnimationContext: inCurrentAnimationContext)

        let passthroughHeight = aiChatOmnibarContainerViewController.totalPassthroughHeight
        mainView.updateAIChatOmnibarTextContainerPassthrough(passthroughHeight)
        aiChatOmnibarTextContainerViewController.setPassthroughBottomHeight(passthroughHeight)
    }

    private func wireAIChatOmnibarHeightUpdates() {
        aiChatOmnibarTextContainerViewController.heightDidChange = { [weak self] desiredHeight in
            guard let self = self else { return }

            let suggestionsHeight = self.aiChatOmnibarContainerViewController.suggestionsHeight
            let additionalHeight = self.aiChatOmnibarContainerViewController.additionalContentHeight
            let totalHeight = desiredHeight + suggestionsHeight + additionalHeight

            self.mainView.updateAIChatOmnibarContainerHeight(totalHeight, animated: true)

            let maxHeight = self.mainView.calculateMaxAIChatOmnibarHeight()
            self.aiChatOmnibarTextContainerViewController.updateScrollingBehavior(maxHeight: maxHeight)
        }

        // Wire up suggestions height changes
        aiChatOmnibarContainerViewController.onSuggestionsHeightChanged = { [weak self] suggestionsHeight in
            guard let self else { return }

            let textHeight = self.aiChatOmnibarTextContainerViewController.calculateDesiredPanelHeight()
            let additionalHeight = self.aiChatOmnibarContainerViewController.additionalContentHeight
            let totalHeight = textHeight + suggestionsHeight + additionalHeight

            self.mainView.updateAIChatOmnibarContainerHeight(totalHeight, animated: false)

            // Allow clicks to pass through text container to reach suggestions and tool buttons
            let passthroughHeight = self.aiChatOmnibarContainerViewController.totalPassthroughHeight
            self.mainView.updateAIChatOmnibarTextContainerPassthrough(passthroughHeight)
            self.aiChatOmnibarTextContainerViewController.setPassthroughBottomHeight(passthroughHeight)

            let maxHeight = self.mainView.calculateMaxAIChatOmnibarHeight()
            self.aiChatOmnibarTextContainerViewController.updateScrollingBehavior(maxHeight: maxHeight)
        }

        // Wire up passthrough height updates when tools visibility or attachments change
        aiChatOmnibarContainerViewController.onPassthroughHeightNeedsUpdate = { [weak self] in
            self?.resizeAIChatOmnibarContainerForContent(inCurrentAnimationContext: false)
        }
        aiChatOmnibarContainerViewController.onPassthroughHeightNeedsAnimatedUpdate = { [weak self] in
            self?.resizeAIChatOmnibarContainerForContent(inCurrentAnimationContext: true)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidResize),
            name: NSWindow.didResizeNotification,
            object: view.window
        )
    }

    private func wireAIChatOmnibarUpdates() {
        wireToggleReferenceToAIChatTextContainer()
        wireAIChatOmnibarHeightUpdates()
        wireAIChatOmnibarHitTesting()
        wireAIChatOmnibarEscapeHandling()
    }

    /// When the duck.ai omnibar's `@`-mention picker is open, Esc should dismiss only the
    /// picker — without touching the omnibar's focus or duck.ai mode. The address bar's
    /// `escapeKeyDown()` consults the closure we install here BEFORE running its own
    /// focus-resign logic; returning `true` short-circuits all of that.
    private func wireAIChatOmnibarEscapeHandling() {
        navigationBarViewController.addressBarViewController?.aiChatOmnibarHandledEscape = { [weak self] in
            self?.aiChatOmnibarTextContainerViewController.dismissMentionPickerIfPresented() ?? false
        }
    }

    @objc private func windowDidResize() {
        guard mainView.isAIChatOmnibarContainerShown else { return }

        let textHeight = aiChatOmnibarTextContainerViewController.calculateDesiredPanelHeight()
        let suggestionsHeight = aiChatOmnibarContainerViewController.suggestionsHeight
        let additionalHeight = aiChatOmnibarContainerViewController.additionalContentHeight
        let totalHeight = textHeight + suggestionsHeight + additionalHeight

        mainView.updateAIChatOmnibarContainerHeight(totalHeight, animated: false)

        let maxHeight = mainView.calculateMaxAIChatOmnibarHeight()
        aiChatOmnibarTextContainerViewController.updateScrollingBehavior(maxHeight: maxHeight)
    }

    private func wireAIChatOmnibarHitTesting() {
        navigationBarViewController.addressBarViewController?.isPointInAIChatOmnibar = { [weak self] locationInWindow in
            guard let self = self else { return false }
            guard self.mainView.isAIChatOmnibarContainerShown else { return false }

            let containerFrame = self.mainView.aiChatOmnibarContainerView.frame
            let pointInMainView = self.mainView.convert(locationInWindow, from: nil)
            if containerFrame.contains(pointInMainView) {
                return true
            }

            let textContainerFrame = self.mainView.aiChatOmnibarTextContainerView.frame
            if textContainerFrame.contains(pointInMainView) {
                return true
            }

            return false
        }
    }

    // `loadView()` attaches the bar before its visibility is known, so attachment alone can't tell when it first shows.
    private var wasBookmarksBarShown = false

    // Can be updated via keyboard shortcut so needs to be internal visibility
    func updateBookmarksBarViewVisibility(visible showBookmarksBar: Bool) {
        if showBookmarksBar {
            if bookmarksBarViewController.parent == nil {
                addChild(bookmarksBarViewController)

                bookmarksBarViewController.view.frame = mainView.bookmarksBarContainerView.bounds
                mainView.bookmarksBarContainerView.addSubview(bookmarksBarViewController.view)
            }
        } else {
            bookmarksBarViewController.removeFromParent()
            bookmarksBarViewController.view.removeFromSuperview()
        }

        if showBookmarksBar, !wasBookmarksBarShown {
            NotificationCenter.default.post(name: .bookmarksBarShown, object: self)
        }
        wasBookmarksBarShown = showBookmarksBar

        mainView.isBookmarksBarShown = showBookmarksBar
        mainView.layoutSubtreeIfNeeded()
        mainView.updateTrackingAreas()

        refreshDividerColor()
    }

    private func refreshDividerColor() {
        let isShowingHomepage = tabCollectionViewModel.selectedTabViewModel?.tab.content == .newtab
        refreshDividerColor(isShowingHomePage: isShowingHomepage)
    }

    private func refreshDividerColor(isShowingHomePage isHomePage: Bool) {
        NSAppearance.withAppAppearance {
            if theme.addToolbarShadow {
                if mainView.isBannerViewShown {
                    mainView.divider.backgroundColor = NSColor(resource: .bannerViewDivider)
                } else {
                    mainView.divider.backgroundColor = theme.palette.unifiedInputFieldFillSecondary
                }
            } else {
                let backgroundColor: NSColor = {
                    if mainView.isBannerViewShown {
                        return bookmarksBarIsVisible ? NSColor(resource: .bookmarkBarBackground) : NSColor(resource: .addressBarSolidSeparator)
                    } else {
                        return (bookmarksBarIsVisible || isHomePage) ? NSColor(resource: .bookmarkBarBackground) : NSColor(resource: .addressBarSolidSeparator)
                    }
                }()

                mainView.divider.backgroundColor = backgroundColor
            }
        }
    }

    private func subscribeToMouseTrackingArea() {
        addressBarBookmarkIconVisibilityCancellable = mainView.$isMouseAboveWebView
            .sink { [weak self] isMouseAboveWebView in
                self?.navigationBarViewController.addressBarViewController?
                    .addressBarButtonsViewController?.isMouseOverNavigationBar = isMouseAboveWebView
            }
    }

    private func subscribeToSelectedTabViewModel() {
        selectedTabViewModelCancellable = tabCollectionViewModel.$selectedTabViewModel.sink { [weak self] tabViewModel in
            guard let self, let tabViewModel else { return }

            tabViewModelCancellables.removeAll(keepingCapacity: true)
            subscribeToCanGoBackForward(of: tabViewModel)
            subscribeToFindInPage(of: tabViewModel)
            subscribeToTitleChange(of: tabViewModel)
            subscribeToTabContent(of: tabViewModel)
        }
    }

    private func subscribeToTitleChange(of selectedTabViewModel: TabViewModel?) {
        guard let selectedTabViewModel else { return }

        let updateWindowTitle = { [weak self] (title: String) in
            guard let self, let window = self.view.window else { return }
            guard !isBurner else {
                // Fire Window: don‘t display active Tab title as the Window title
                window.title = UserText.burnerWindowHeader
                return
            }
            let truncatedTitle = title.truncated(to: MainMenu.Constants.maxTitleLength, position: .tail)

            window.title = truncatedTitle
        }

        // Update once the view is added to a window.
        view.observe(\.window) { [weak selectedTabViewModel] view, _ in
            guard view.window != nil else { return }
            updateWindowTitle(selectedTabViewModel?.title ?? "")
        }.store(in: &tabViewModelCancellables)

        selectedTabViewModel.$title
            .receive(on: DispatchQueue.main)
            .sink { title in
                updateWindowTitle(title)
            }
            .store(in: &tabViewModelCancellables)
    }

    private func subscribeToBookmarkBarVisibility() {
        bookmarksBarVisibilityChangedCancellable = bookmarksBarVisibilityManager
            .$isBookmarksBarVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateBookmarksBarViewVisibility(visible: self!.shouldShowBookmarksBar)
            }
    }

    private func resizeNavigationBar(isHomePage homePage: Bool, animated: Bool) {
        refreshDividerColor(isShowingHomePage: homePage)
        navigationBarViewController.resizeAddressBar(for: homePage ? .homePage : (isInPopUpWindow ? .popUpWindow : .default), animated: animated)
    }

    private var lastTabContent = Tab.TabContent.none
    private func subscribeToTabContent(of selectedTabViewModel: TabViewModel?) {
        selectedTabViewModel?.tab.$content
            .sink { [weak self, weak selectedTabViewModel] content in
                guard let self, let selectedTabViewModel else { return }
                defer { lastTabContent = content }

                if content == .newtab {
                    resizeNavigationBar(isHomePage: true, animated: lastTabContent != .newtab)
                } else {
                    resizeNavigationBar(isHomePage: false, animated: false)
                }
                adjustFirstResponder(selectedTabViewModel: selectedTabViewModel, tabContent: content)
                updateHandoffActivity(for: content)
            }
            .store(in: &self.tabViewModelCancellables)
    }

    /// Offers the selected tab's page to the user's other Apple devices.
    /// AppKit makes the activity current while this window is main.
    private func updateHandoffActivity(for content: Tab.TabContent) {
        let webpageURL = featureFlagger.isFeatureOn(.browsingHandoff)
            ? BrowsingHandoff.webpageURL(for: content, isBurner: isBurner)
            : nil
        guard webpageURL != userActivity?.webpageURL else { return }
        userActivity?.invalidate()
        userActivity = webpageURL.map { webpageURL in
            let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            activity.webpageURL = webpageURL
            return activity
        }
    }

    private func subscribeToFirstResponder() {
        guard let window = view.window else {
            assert([.unitTests, .integrationTests].contains(AppVersion.runType),
                   "MainViewController.subscribeToFirstResponder: view.window is nil")
            return
        }

        NotificationCenter.default
            .publisher(for: MainWindow.firstResponderDidChangeNotification, object: window)
            .sink { [weak self] in
                self?.firstResponderDidChange($0)
            }
            .store(in: &viewEventsCancellables)
    }

    private func firstResponderDidChange(_ notification: Notification) {
        // when window first responder is reset (to the window): activate Tab Content View
        if view.window?.firstResponder === view.window {
            browserTabViewController.adjustFirstResponder()
        }
    }

    private func subscribeToFindInPage(of selectedTabViewModel: TabViewModel?) {
        selectedTabViewModel?.findInPage?
            .$isVisible
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateFindInPage()
            }
            .store(in: &self.tabViewModelCancellables)
    }

    private func subscribeToCanGoBackForward(of selectedTabViewModel: TabViewModel) {
        selectedTabViewModel.$canGoBack.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateBackMenuItem()
        }.store(in: &self.tabViewModelCancellables)
        selectedTabViewModel.$canGoForward.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateForwardMenuItem()
        }.store(in: &self.tabViewModelCancellables)
        selectedTabViewModel.$canReload.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateReloadMenuItem()
        }.store(in: &self.tabViewModelCancellables)
        selectedTabViewModel.$isLoading.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.updateStopMenuItem()
        }.store(in: &self.tabViewModelCancellables)
    }

    private func updateFindInPage() {
        guard let model = tabCollectionViewModel.selectedTabViewModel?.findInPage else {
            findInPageViewController.makeMeFirstResponder()
            Logger.general.error("MainViewController: Failed to get find in page model")
            return
        }

        mainView.findInPageContainerView.isHidden = !model.isVisible
        findInPageViewController.model = model
        if model.isVisible {
            findInPageViewController.makeMeFirstResponder()
        }
    }

    private func updateBackMenuItem() {
        guard self.view.window?.isMainWindow == true else { return }
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.general.error("MainViewController: No tab view model selected")
            return
        }
        NSApp.mainMenuTyped.backMenuItem.isEnabled = selectedTabViewModel.canGoBack
    }

    private func updateForwardMenuItem() {
        guard self.view.window?.isMainWindow == true else { return }
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.general.error("MainViewController: No tab view model selected")
            return
        }
        NSApp.mainMenuTyped.forwardMenuItem.isEnabled = selectedTabViewModel.canGoForward
    }

    private func updateReloadMenuItem() {
        guard self.view.window?.isMainWindow == true else { return }
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.general.error("MainViewController: No tab view model selected")
            return
        }
        NSApp.mainMenuTyped.reloadMenuItem.isEnabled = selectedTabViewModel.canReload
    }

    private func updateStopMenuItem() {
        guard self.view.window?.isMainWindow == true else { return }
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.general.error("MainViewController: No tab view model selected")
            return
        }
        NSApp.mainMenuTyped.stopMenuItem.isEnabled = selectedTabViewModel.isLoading
    }

    // MARK: - Set As Default and Add To Dock Prompts configuration

    private func subscribeToSetAsDefaultAndAddToDockPromptsNotifications() {
        bannerDismissedCancellable = defaultBrowserAndDockPromptPresenting.bannerDismissedPublisher
            .sink { [weak self] in
                self?.hideBanner()
            }
    }

    func getSourceViewToShowSetAsDefaultAndAddToDockPopover() -> NSView? {
        guard isViewLoaded && view.window?.isKeyWindow == true else {
            return nil
        }

        if bookmarksBarVisibilityManager.isBookmarksBarVisible {
            return bookmarksBarViewController.view
        } else {
            return navigationBarViewController.addressBarViewController?.view
        }
    }

    func getSourceWindowToShowInactiveUserModal() -> NSWindow? {
        guard isViewLoaded && view.window?.isKeyWindow == true else {
            return nil
        }
        return view.window
    }

    /// **BANNER DISPLAY HANDLER**
    ///
    /// Called by `DefaultBrowserAndDockPromptPresenter` when a banner prompt should be shown.
    /// The banner is a persistent bar displayed at the top of the window with action buttons.
    ///
    /// **Banner Lifecycle:**
    /// - Created in `DefaultBrowserAndDockPromptPresenter.getBanner()`
    /// - Displayed here in the main view's banner container
    /// - Shown in ALL windows until user takes action (confirm, dismiss, or close)
    /// - Dismissed via `hideBanner()` when user interacts or banner is closed
    ///
    /// **See also:**
    /// - `DefaultBrowserAndDockPromptPresenter.getBanner()` - creates the banner view controller
    /// - `hideBanner()` - removes the banner from view
    func showMessageBanner(banner: BannerMessageViewController) {
        if mainView.isBannerViewShown { return } // If view is being shown already we do not want to show it.

        addAndLayoutChild(banner, into: mainView.bannerContainerView)
        mainView.isBannerViewShown = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshDividerColor()
        }
    }

    private func hideBanner() {
        mainView.bannerContainerView.subviews.forEach { $0.removeFromSuperview() }
        mainView.isBannerViewShown = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDividerColor()
        }
    }

    // MARK: - Win-Back Offer

    private func showWinBackOfferIfNeeded() {
        winBackOfferPromptPresenting.tryToShowPrompt(in: view.window)
    }

    // MARK: - First responder

    func adjustFirstResponder(selectedTabViewModel: TabViewModel? = nil, tabContent: Tab.TabContent? = nil, force: Bool = false) {
        guard let selectedTabViewModel = selectedTabViewModel ?? tabCollectionViewModel.selectedTabViewModel else {
            return
        }
        let tabContent = tabContent ?? selectedTabViewModel.tab.content

        /// When duck.ai is the persistent mode for the incoming tab, the tab-switch flow has already restored
        /// the panel (unfocused + prompt preserved). Skip the panel tear-down and the address-bar focus grab
        /// below — otherwise we'd reset the tab's shared duck.ai flag and exit back to search.
        let isIncomingTabInDuckAIMode = selectedTabViewModel.addressBarSharedTextState.isInDuckAIMode
        if isIncomingTabInDuckAIMode {
            return
        }

        /// Close AI Chat omnibar if visible before adjusting first responder
        /// https://app.asana.com/1/137249556945/project/1204167627774280/task/1212252449969913?focus=true
        if mainView.isAIChatOmnibarContainerShown {
            updateAIChatOmnibarContainerVisibility(visible: false, shouldKeepSelection: false)
            aiChatOmnibarContainerViewController.cleanup()
        }

        if case .newtab = tabContent {
            // Combine reports a tab switch to us and to `browserTabViewController` in no fixed order. Focusing the
            // address bar while the old tab's web view is still in the window makes it resign, and WebKit then
            // clears that page's selection. So wait until the new tab is shown.
            guard browserTabViewController.tabViewModel === selectedTabViewModel else {
                newTabAwaitingAddressBarFocus = selectedTabViewModel
                return
            }
            navigationBarViewController.addressBarViewController?.addressBarTextField.makeMeFirstResponder()
        } else {
            // ignore published tab switch: BrowserTabViewController
            // adjusts first responder itself
            guard selectedTabViewModel === tabCollectionViewModel.selectedTabViewModel || force else { return }
            browserTabViewController.adjustFirstResponder(force: force, tabContent: tabContent)
        }
    }

}
extension MainViewController: NSDraggingDestination {

    func draggingEntered(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return draggingUpdated(draggingInfo)
    }

    func draggingUpdated(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return browserTabViewController.draggingUpdated(draggingInfo)
    }

    func performDragOperation(_ draggingInfo: NSDraggingInfo) -> Bool {
        // open new tab if url dropped outside of the address bar
        guard let url = draggingInfo.draggingPasteboard.url else {
            return false
        }
        browserTabViewController.openNewTab(with: .url(url, source: .appOpenUrl))
        return true
    }

}

// MARK: - Mouse & Keyboard Events

/// The key a Command shortcut matches on any keyboard layout, the way AppKit matches menu key equivalents.
///
/// The Command layer gives "t" for Cmd+T on Russian, Greek or Hebrew, where `charactersIgnoringModifiers`
/// returns the base-layer letter. On French or Czech the number row types `&é"'(` or `+ěšč`: AppKit
/// moves Cmd+1…9 to the key whose Shift layer types the digit, so the Shift digit is used; HIToolbox
/// falls back to the same key with Control, which covers layouts like Skolt Sámi.
enum ShortcutKey {

    static func key(for event: NSEvent) -> String {
        key(characters: event.characters(byApplyingModifiers:))
    }

    /// Reads the Command layer, then the Shift and Control layers only until one gives a digit.
    static func key(characters: (NSEvent.ModifierFlags) -> String?) -> String {
        let key = characters(.command)?.lowercased() ?? ""
        if isDigit(key) {
            return key
        }
        if let digit = characters([.command, .shift]), isDigit(digit) {
            return digit
        }
        if let digit = characters([.command, .control]), isDigit(digit) {
            return digit
        }
        return key
    }

    private static func isDigit(_ characters: String) -> Bool {
        characters.count == 1 && "0123456789".contains(characters)
    }

}

// This needs to be handled here or else there will be a "beep" even if handled in a different view controller. This now
//  matches Safari behaviour.
extension MainViewController {

    func listenToKeyDownEvents() {
        NSEvent.addLocalCancellableMonitor(forEventsMatching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.customKeyDown(with: event) ? nil : event
        }.store(in: &viewEventsCancellables)
        NSEvent.addLocalCancellableMonitor(forEventsMatching: .otherMouseUp) { [weak self] event in
            guard let self else { return event }
            return self.otherMouseUp(with: event)
        }.store(in: &viewEventsCancellables)
    }

    func customKeyDown(with event: NSEvent) -> Bool {
        guard let locWindow = self.view.window,
              NSApplication.shared.keyWindow === locWindow else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)

        if handleReturnKey(event: event, flags: flags) {
            return true
        }

        if handleEscapeKey(event: event) {
            return true
        }

        if handleControlTab(event: event, flags: flags) {
            return true
        }

        // Only Command shortcuts below need the event's characters.
        guard flags.contains(.command) else { return false }

        let key = ShortcutKey.key(for: event)
        let isWebViewFocused = view.window?.firstResponder is WebView

        if handleTabSwitching(flags: flags, key: key) {
            return true
        }

        if handleBrowserActions(key: key, flags: flags, isWebViewFocused: isWebViewFocused, event: event) {
            return true
        }

        return false
    }

    private func handleReturnKey(event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard event.keyCode == kVK_Return,
              let addressBarTextField = navigationBarViewController.addressBarViewController?.addressBarTextField,
              addressBarTextField.isFirstResponder else {
            return false
        }

        if addressBarTextField.editor?.hasMarkedText() == true {
            return false
        }

        if flags.contains(.option) || flags.contains(.shift),
           let buttonsViewController = navigationBarViewController.addressBarViewController?.addressBarButtonsViewController {
            let isSwitchingToAIChatMode = buttonsViewController.searchModeToggleControl?.selectedSegment == 0
            buttonsViewController.toggleSearchMode()
            if isSwitchingToAIChatMode {
                let currentText = addressBarTextField.stringValueWithoutSuffix
                self.aiChatOmnibarTextContainerViewController.insertNewlineIfHasContent(addressBarText: currentText)
            }
            return true
        } else if flags.contains(.control) {
            addressBarTextField.openAIChatWithPrompt()
            return true
        } else if flags.contains(.shift) && aiChatMenuConfig.shouldDisplayAddressBarShortcutWhenTyping {
            navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.aiChatButtonAction(self)
        } else {
            addressBarTextField.addressBarEnterPressed()
        }
        return true
    }

    private func handleEscapeKey(event: NSEvent) -> Bool {
        guard event.keyCode == kVK_Escape else { return false }

        var isHandled = false
        if !mainView.findInPageContainerView.isHidden {
            findInPageViewController.findInPageDone(self)
            isHandled = true
        }
        if let addressBarVC = navigationBarViewController.addressBarViewController {
            isHandled = isHandled || addressBarVC.escapeKeyDown()
        }
        return isHandled
    }

    /// Runs the hidden "Show Tab N" menu action directly, whatever has focus: on French or Czech the event
    /// types `&` or `+`, which the hidden menu items' "1"…"9" key equivalents don't match.
    private func handleTabSwitching(flags: NSEvent.ModifierFlags, key: String) -> Bool {
        guard [.command, [.command, .numericPad]].contains(flags),
              key.count == 1, "123456789".contains(key) else {
            return false
        }

        let menuItem = NSMenuItem(title: "", action: #selector(showTab), keyEquivalent: key)
        if validateMenuItem(menuItem) {
            showTab(menuItem)
        }
        return true
    }

    private func handleControlTab(event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard event.keyCode == kVK_Tab, [.control, [.control, .shift]].contains(flags) else {
            return false
        }

        NSApp.menu?.performKeyEquivalent(with: event)
        return true
    }

    private func handleBrowserActions(key: String, flags: NSEvent.ModifierFlags, isWebViewFocused: Bool, event: NSEvent) -> Bool {
        guard isWebViewFocused else { return false }

        switch (key, flags, flags.contains(.command)) {
        case ("n", [.command], _),
            ("t", [.command], _), ("t", [.command, .shift], _),
            ("w", _, true),
            ("q", [.command], _),
            ("r", [.command], _):
            NSApp.menu?.performKeyEquivalent(with: event)
            return true
        default:
            return false
        }
    }

    func otherMouseUp(with event: NSEvent) -> NSEvent? {
        guard event.window === self.view.window,
              mainView.webContainerView.isMouseLocationInsideBounds(event.locationInWindow),
              let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel
        else { return event }

        switch event.button {
        case .back:
            guard allowsUserInteraction, selectedTabViewModel.canGoBack else { return nil }
            selectedTabViewModel.tab.goBack()
            return nil
        case .forward:
            guard allowsUserInteraction, selectedTabViewModel.canGoForward else { return nil }
            selectedTabViewModel.tab.goForward()
            return nil
        default:
            return event
        }
    }

    // MARK: - Network Quality Testing

    @objc func testNetworkQuality() {
        let windowController = NetworkQualitySwiftUIWindowController()
        windowController.showWindow(nil)
    }

}

// MARK: - Preventing User Interaction

extension MainViewController {

    func userInteraction(lock: UserInteractionLock) {
        let prevented = lock.isLocked
        allowsUserInteraction = !prevented
        tabCollectionViewModel.changesEnabled = !prevented
        tabCollectionViewModel.selectedTabViewModel?.tab.contentChangeEnabled = !prevented
        tabCollectionViewModel.selectedTabViewModel?.tab.webView.allowsBackForwardNavigationGestures = !prevented

        tabBarViewController.fireButton.isEnabled = lock.allows(.fire)
        tabBarViewController.isInteractionPrevented = prevented

        navigationBarViewController.userInteraction(prevented: prevented)
        bookmarksBarViewController.userInteraction(prevented: prevented)
    }
}

// MARK: - Performance Testing

extension MainViewController {

    @objc func testCurrentSitePerformance() {
        // Get the current tab's web view
        guard let currentTab = tabCollectionViewModel.selectedTabViewModel?.tab else {
            let alert = NSAlert()
            alert.messageText = "No Active Page"
            alert.informativeText = "Please navigate to a webpage first to test its performance."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }

        // Use the package to handle everything
        let windowController = PerformanceTestWindowController(
            webView: currentTab.webView,
            createNewTab: { @MainActor [weak self] in
                guard let self = self else {
                    Logger.general.error("MainViewController deallocated during performance test - cannot create new tab")
                    return nil
                }

                // Create a new tab with duckduckgo.com for JS warmup
                guard let warmupURL = URL(string: "https://duckduckgo.com") else {
                    Logger.general.error("Failed to create warmup URL")
                    return nil
                }
                self.tabCollectionViewModel.appendNewTab(with: .url(warmupURL, source: .ui), selected: true)

                // Return the newly selected tab's webView
                guard let newWebView = self.tabCollectionViewModel.selectedTabViewModel?.tab.webView else {
                    Logger.general.error("Failed to get webView from newly created tab")
                    return nil
                }

                return newWebView
            },
            closeTab: { @MainActor [weak self] in
                guard let self = self else { return }

                // Close the currently selected tab (the one we just tested in)
                guard let currentIndex = self.tabCollectionViewModel.selectionIndex else {
                    Logger.general.debug("closeTab: No tab selected")
                    return
                }
                Logger.general.debug("closeTab: Closing currently selected tab")
                self.tabCollectionViewModel.remove(at: currentIndex)
                Logger.general.debug("closeTab: Tab closed")
            }
        )
        windowController.showWindow(nil)
    }

}

// MARK: - BrowserTabViewControllerDelegate

extension MainViewController: BrowserTabViewControllerDelegate {

    func highlightFireButton() {
        tabBarViewController.startFireButtonPulseAnimation()
    }

    func dismissViewHighlight() {
        tabBarViewController.stopFireButtonPulseAnimation()
        navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.stopHighlightingPrivacyShield()
    }

    func highlightPrivacyShield() {
        navigationBarViewController.addressBarViewController?.addressBarButtonsViewController?.highlightPrivacyShield()
    }

    func browserTabViewControllerDidShowSelectedTab(_ tabViewModel: TabViewModel?) {
        guard let tabViewModel, tabViewModel === newTabAwaitingAddressBarFocus else { return }
        newTabAwaitingAddressBarFocus = nil
        adjustFirstResponder(selectedTabViewModel: tabViewModel)
    }

    /// Closes the window if it has no more regular tabs and its pinned tabs are available in other windows
    func closeWindowIfNeeded() -> Bool {
        guard let window = view.window,
              tabCollectionViewModel.tabCollection.tabs.isEmpty else { return false }

        let noPinnedTabs = tabCollectionViewModel.isBurner || tabCollectionViewModel.pinnedTabsManager?.tabCollection.tabs.isEmpty != false

        var isSharedPinnedTabsMode: Bool {
            tabsPreferences.pinnedTabsMode == .shared
        }

        lazy var areOtherWindowsWithPinnedTabsAvailable: Bool = {
            Application.appDelegate.windowControllersManager.mainWindowControllers
                .contains { mainWindowController -> Bool in
                    mainWindowController.mainViewController !== self
                    && mainWindowController.mainViewController.isBurner == false
                    && !mainWindowController.mainViewController.isInPopUpWindow
                }
        }()

        if noPinnedTabs || (isSharedPinnedTabsMode && areOtherWindowsWithPinnedTabsAvailable) {
            // A Fire Window vanishing because its last tab closed still owes the user the fire animation,
            // and `NSWindow.close()` would skip it.
            if tabCollectionViewModel.isBurner,
               let windowController = window.windowController as? MainWindowController {
                windowController.burnAndClose(window)
            } else {
                window.close()
            }
            return true
        }
        return false
    }

}

// MARK: - AIChatOmnibarControllerDelegate
extension MainViewController: AIChatOmnibarControllerDelegate {
    func aiChatOmnibarControllerDidSubmit(_ controller: AIChatOmnibarController) {
        /// Explicit exit: user submitted the prompt. Clear the current tab's duck.ai flag so re-entering starts fresh.
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.setDuckAIMode(false)
        updateAIChatOmnibarContainerVisibility(visible: false, shouldKeepSelection: false)
    }

    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didRequestNavigationToURL url: URL) {
        /// Explicit exit: prompt classified as URL and user is navigating. Clear the current tab's duck.ai flag.
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.setDuckAIMode(false)
        updateAIChatOmnibarContainerVisibility(visible: false, shouldKeepSelection: false)
        guard !DeviceSyncCoordinator.openPairingFromAddressBarIfNeeded(for: url.absoluteString, isSuggestionSelected: false) else { return }
        browserTabViewController.loadURLInCurrentTab(url)
    }

    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didSelectSuggestion suggestion: AIChatSuggestion) {
        /// Explicit exit: user selected a saved chat suggestion. Clear the current tab's duck.ai flag.
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.setDuckAIMode(false)
        updateAIChatOmnibarContainerVisibility(visible: false, shouldKeepSelection: false)
        aiChatConversationSourceHandler.setData(.omnibarRecentChat)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: .existingChat(chatId: suggestion.chatId), behavior: .currentTab)
    }
}

// MARK: - DefaultBrowserAndDockPromptUIHosting

extension MainViewController: DefaultBrowserAndDockPromptUIHosting {
    func providePopoverAnchor() -> NSView? {
        getSourceViewToShowSetAsDefaultAndAddToDockPopover()
    }

    func addSetAsDefaultBanner(_ banner: BannerMessageViewController) {
        showMessageBanner(banner: banner)
    }

    func provideModalAnchor() -> NSWindow? {
        getSourceWindowToShowInactiveUserModal()
    }
}

extension MainViewController: ThemeUpdateListening {

    func applyThemeStyle(theme: ThemeStyleProviding) {
        refreshDividerColor()
    }
}

#if DEBUG
@available(macOS 14.0, *)
#Preview(traits: .fixedLayout(width: 700, height: 660)) {

    let bkman = LocalBookmarkManager(
        bookmarkStore: BookmarkStoreMock(
            bookmarks: [
                BookmarkFolder(id: "1", title: "Folder", children: [
                    Bookmark(id: "2", url: URL.duckDuckGo.absoluteString, title: "DuckDuckGo", isFavorite: true)
                ]),
                Bookmark(id: "3", url: URL.duckDuckGo.absoluteString, title: "DuckDuckGo", isFavorite: true, parentFolderUUID: "1")
            ]
        ),
        appearancePreferences: .mock
    )
    bkman.loadBookmarks()

    let vc = MainViewController(tabCollectionViewModel: TabCollectionViewModel(tabCollection: TabCollection()), bookmarkManager: bkman, autofillPopoverPresenter: DefaultAutofillPopoverPresenter(pinningManager: Application.appDelegate.pinningManager), aiChatSessionStore: AIChatSessionStore(featureFlagger: MockFeatureFlagger()))
    var c: AnyCancellable!
    c = vc.publisher(for: \.view.window).sink { window in
        window?.titlebarAppearsTransparent = true
        window?.titleVisibility = .hidden
        withExtendedLifetime(c) {}
    }

    return vc
}
#endif
