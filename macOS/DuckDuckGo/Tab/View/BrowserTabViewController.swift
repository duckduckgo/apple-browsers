//
//  BrowserTabViewController.swift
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

import AppKitExtensions

import AIChat
import BrowserServicesKit
import Cocoa
import Combine
import Common
import DesignResourcesKit
import FoundationExtensions
import DataBrokerProtection_macOS
import FeatureFlags_macOS
import Freemium
import HistoryView
import NewTabPage
import Onboarding
import os.log
import PixelKit
import PrivacyConfig
import ReaderMode
import Subscription
import SwiftUI
import UserScript
import WebExtensions
import WebKit

protocol BrowserTabViewControllerDelegate: AnyObject {
    func highlightFireButton()
    func highlightPrivacyShield()
    func dismissViewHighlight()
    func closeWindowIfNeeded() -> Bool
    func browserTabViewControllerDidShowSelectedTab(_ tabViewModel: TabViewModel?)
}

final class BrowserTabViewController: NSViewController {

    private lazy var browserTabView = BrowserTabView(frame: .zero, backgroundColor: NSColor(resource: .browserTabBackground))
    private(set) lazy var sidebarContainer = ColorView(frame: .zero, backgroundColor: NSColor(resource: .browserTabBackground), borderWidth: 0)
    /// Created on the first hovered link: most tab view controllers never need a tooltip window.
    private var hoveredLinkTooltip: HoveredLinkTooltipPresenter?
    private var hoveredLinkMouseMonitor: AnyCancellable?
    /// Runs the selection toolbar's actions. Set by the main view controller, which makes it after this.
    weak var selectionSkillExecutor: SelectionSkillExecutor?
    private lazy var selectionToolbar: SelectionToolbarPresenter = {
        let configs = NSApp.delegateTyped.selectionToolsConfigs
        return SelectionToolbarPresenter(
            config: { configs.config(for: $0) },
            skillActions: NSApp.delegateTyped.selectionSkillActions,
            perform: { [weak self] request, text, pageURL, pageTitle in
                self?.selectionSkillExecutor?.perform(request, text: text, websiteURL: pageURL, websiteTitle: pageTitle, source: .selectionToolbar)
            },
            hideToolsEverywhere: { [weak self] in
                self?.aiChatPreferences.showSelectionTools = false
            },
            openSettings: {
                Application.appDelegate.windowControllersManager.showTab(with: .settings(pane: .aiChat))
            },
            hostWindow: { [weak self] in self?.view.window }
        )
    }()

    private let activeRemoteMessageModel: ActiveRemoteMessageModel
    private let newTabPageActionsManager: () -> NewTabPageActionsManager
    private let newTabPageCustomizationModel: NewTabPageCustomBackgroundPublishing
    private let themeManager: ThemeManaging

    private var _newTabPageWebViewModel: NewTabPageWebViewModel?
    private lazy var newTabPageRemoteMessageImpressionReporter = NewTabPageRemoteMessageImpressionReporter { [weak self] messageID in
        guard let self else { return }
        Task { await self.activeRemoteMessageModel.markRemoteMessageAsShown(withID: messageID, on: .newTabPage) }
    }
    private var preflightedNewTabPageRemoteMessageTabID: String?
    private var remoteMessageWindowStateCancellable: AnyCancellable?
    private var foregroundBrowserWindowObserver: ForegroundBrowserWindowObserver?
    var newTabPageWebViewModel: NewTabPageWebViewModel {
        if let newTabPageWebViewModel = _newTabPageWebViewModel {
            return newTabPageWebViewModel
        }

        let newTabPageWebViewModel = NewTabPageWebViewModel(
            featureFlagger: featureFlagger,
            actionsManager: newTabPageActionsManager(),
            newTabPageLoadMetrics: newTabPageLoadMetrics,
            customizationModel: newTabPageCustomizationModel,
            themeManager: themeManager
        )
        _newTabPageWebViewModel = newTabPageWebViewModel
        return newTabPageWebViewModel
    }
    let newTabPageLoadMetrics = NewTabPageLoadMetrics()

    private let pinnedTabsManagerProvider: PinnedTabsManagerProviding = Application.appDelegate.pinnedTabsManagerProvider

    private(set) weak var webView: WebView?
    private weak var webViewContainer: NSView?
    @Published private var webViewSnapshot: NSView?
    private var containerStackView: NSStackView
    private var readerModeViewController: ReaderModeViewController?
    private var cookiePopupOptInHostingController: NSHostingController<CookiePopupProtectionOptInView>?
    private var cookiePopupOptInBackdrop: WindowDimmingBlockingView?

    weak var delegate: BrowserTabViewControllerDelegate?
    private(set) var tabViewModel: TabViewModel?

    private let tabCollectionViewModel: TabCollectionViewModel
    private let bookmarkManager: BookmarkManager
    private let bookmarkDragDropManager: BookmarkDragDropManager
    private let onboardingDialogTypeProvider: ContextualOnboardingDialogTypeProviding & ContextualOnboardingStateUpdater

    private let onboardingDialogFactory: ContextualDaxDialogsFactory
    private let featureFlagger: FeatureFlagger
    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let defaultBrowserPreferences: DefaultBrowserPreferences
    private let downloadsPreferences: DownloadsPreferences
    private let searchPreferences: SearchPreferences
    private let tabsPreferences: TabsPreferences
    private let webTrackingProtectionPreferences: WebTrackingProtectionPreferences
    let cookiePopupProtectionPreferences: CookiePopupProtectionPreferences
    private let aiChatPreferences: AIChatPreferences
    private let aboutPreferences: AboutPreferences
    private let dockPreferences: DockPreferencesModel
    private let accessibilityPreferences: AccessibilityPreferences
    private let duckPlayer: DuckPlayer
    private let subscriptionManager: any SubscriptionManager
    private weak var subscriptionPromoDelegate: FireWindowSubscriptionPromoDelegate?
    private let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging
    private let permissionManager: PermissionManagerProtocol
    private let pinningManager: PinningManager
    private let adBlockingAvailability: AdBlockingAvailabilityProviding
    private let webExtensionAvailability: WebExtensionAvailabilityProviding

    private let tld: TLD
    private let onContentOverlayDismissalRequested: @MainActor () -> Void

    private var tabViewModelCancellables = Set<AnyCancellable>()
    private var activeUserDialogCancellable: Cancellable?
    private var duckPlayerConsentCancellable: AnyCancellable?
    private var pinnedTabsDelegatesCancellable: AnyCancellable?
    private var keyWindowSelectedTabCancellable: AnyCancellable?
    private var contentOverlayWindowResizeCancellable: AnyCancellable?
    private var webViewContainerAppearanceCancellable: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()

    private weak var previouslySelectedTab: Tab?

    private var presentedContextualOnboardingDialogType: ContextualDialogType?
    private let onboardingPixelReporter: OnboardingPixelReporting
    private lazy var contextualOnboardingScheduler: ContextualOnboardingDialogScheduler = {
        let scheduler = ContextualOnboardingDialogScheduler(
            dialogProvider: onboardingDialogTypeProvider,
            featureFlagger: featureFlagger,
            isInPopUpWindow: { [weak self] in self?.isInPopUpWindow ?? false })
        scheduler.onUpdate = { [weak self] in self?.apply($0) }
        return scheduler
    }()

    private(set) var transientTabContentViewController: NSViewController?

    public weak var aiChatSidebarHostingDelegate: AIChatSidebarHostingDelegate?
    weak var aiChatSidebarResizeDelegate: AIChatSidebarResizeDelegate?

    /// Resize handle placed on the leading edge of the sidebar container.
    private(set) lazy var sidebarResizeHandle: AIChatSidebarResizeHandleView = {
        let handle = AIChatSidebarResizeHandleView()
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.isHidden = true
        handle.currentWidthProvider = { [weak self] in
            self?.sidebarContainerWidthConstraint?.constant ?? 0
        }
        handle.onResize = { [weak self] proposedWidth in
            self?.aiChatSidebarResizeDelegate?.sidebarHostDidResize(to: proposedWidth) ?? proposedWidth
        }
        handle.onResizeEnd = { [weak self] finalWidth in
            self?.aiChatSidebarResizeDelegate?.sidebarHostDidFinishResize(to: finalWidth)
        }
        return handle
    }()

    var isInPopUpWindow: Bool {
        tabCollectionViewModel.isPopup
    }

    required init?(coder: NSCoder) {
        fatalError("BrowserTabViewController: Bad initializer")
    }

    init(tabCollectionViewModel: TabCollectionViewModel,
         bookmarkManager: BookmarkManager = NSApp.delegateTyped.bookmarkManager,
         bookmarkDragDropManager: BookmarkDragDropManager = NSApp.delegateTyped.bookmarkDragDropManager,
         onboardingPixelReporter: OnboardingPixelReporting = OnboardingPixelReporter(),
         onboardingDialogTypeProvider: ContextualOnboardingDialogTypeProviding & ContextualOnboardingStateUpdater = Application.appDelegate.onboardingContextualDialogsManager,
         onboardingDialogFactory: ContextualDaxDialogsFactory = ContextualDaxDialogsProvider(fireCoordinator: NSApp.delegateTyped.fireCoordinator),
         featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
         newTabPageActionsManager: @autoclosure @escaping @MainActor () -> NewTabPageActionsManager = NSApp.delegateTyped.newTabPageCoordinator.actionsManager,
         newTabPageCustomizationModel: NewTabPageCustomBackgroundPublishing = NSApp.delegateTyped.newTabPageCustomizationModel,
         themeManager: ThemeManaging = NSApp.delegateTyped.themeManager,
         activeRemoteMessageModel: ActiveRemoteMessageModel = NSApp.delegateTyped.activeRemoteMessageModel,
         privacyConfigurationManager: PrivacyConfigurationManaging = NSApp.delegateTyped.privacyFeatures.contentBlocking.privacyConfigurationManager,
         defaultBrowserPreferences: DefaultBrowserPreferences,
         downloadsPreferences: DownloadsPreferences,
         searchPreferences: SearchPreferences,
         tabsPreferences: TabsPreferences,
         webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
         cookiePopupProtectionPreferences: CookiePopupProtectionPreferences,
         aiChatPreferences: AIChatPreferences,
         aboutPreferences: AboutPreferences,
         dockPreferences: DockPreferencesModel,
         accessibilityPreferences: AccessibilityPreferences,
         duckPlayer: DuckPlayer,
         subscriptionManager: any SubscriptionManager = NSApp.delegateTyped.subscriptionManager,
         subscriptionPromoDelegate: FireWindowSubscriptionPromoDelegate? = NSApp.delegateTyped.subscriptionPromoDelegate,
         winBackOfferVisibilityManager: WinBackOfferVisibilityManaging = NSApp.delegateTyped.winBackOfferVisibilityManager,
         permissionManager: PermissionManagerProtocol,
         pinningManager: PinningManager,
         adBlockingAvailability: AdBlockingAvailabilityProviding = NSApp.delegateTyped.adBlockingAvailability,
         webExtensionAvailability: WebExtensionAvailabilityProviding = NSApp.delegateTyped.webExtensionAvailability,
         tld: TLD = NSApp.delegateTyped.tld,
         onContentOverlayDismissalRequested: @escaping @MainActor () -> Void = {}
    ) {
        self.tabCollectionViewModel = tabCollectionViewModel
        self.bookmarkManager = bookmarkManager
        self.bookmarkDragDropManager = bookmarkDragDropManager
        self.onboardingPixelReporter = onboardingPixelReporter
        self.onboardingDialogTypeProvider = onboardingDialogTypeProvider
        self.onboardingDialogFactory = onboardingDialogFactory
        self.featureFlagger = featureFlagger
        self.newTabPageActionsManager = newTabPageActionsManager
        self.newTabPageCustomizationModel = newTabPageCustomizationModel
        self.themeManager = themeManager
        self.activeRemoteMessageModel = activeRemoteMessageModel
        self.privacyConfigurationManager = privacyConfigurationManager
        self.defaultBrowserPreferences = defaultBrowserPreferences
        self.downloadsPreferences = downloadsPreferences
        self.searchPreferences = searchPreferences
        self.tabsPreferences = tabsPreferences
        self.webTrackingProtectionPreferences = webTrackingProtectionPreferences
        self.cookiePopupProtectionPreferences = cookiePopupProtectionPreferences
        self.aiChatPreferences = aiChatPreferences
        self.aboutPreferences = aboutPreferences
        self.dockPreferences = dockPreferences
        self.accessibilityPreferences = accessibilityPreferences
        self.duckPlayer = duckPlayer
        self.subscriptionManager = subscriptionManager
        self.subscriptionPromoDelegate = subscriptionPromoDelegate
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.permissionManager = permissionManager
        self.pinningManager = pinningManager
        self.adBlockingAvailability = adBlockingAvailability
        self.webExtensionAvailability = webExtensionAvailability

        self.tld = tld
        self.onContentOverlayDismissalRequested = onContentOverlayDismissalRequested
        containerStackView = NSStackView()

        super.init(nibName: nil, bundle: nil)
    }

    override func loadView() {
        view = browserTabView

        setupLayout()
    }

    private func setupLayout() {
        view.addSubview(sidebarContainer)

        sidebarContainerLeadingConstraint = sidebarContainer.leadingAnchor.constraint(equalTo: browserTabView.trailingAnchor)
        sidebarContainerWidthConstraint = sidebarContainer.widthAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            sidebarContainer.topAnchor.constraint(equalTo: browserTabView.topAnchor),
            sidebarContainer.bottomAnchor.constraint(equalTo: browserTabView.bottomAnchor),
            sidebarContainerLeadingConstraint!,
            sidebarContainerWidthConstraint!
        ])

        view.addSubview(sidebarResizeHandle)
        NSLayoutConstraint.activate([
            sidebarResizeHandle.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarResizeHandle.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarResizeHandle.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor),
            sidebarResizeHandle.widthAnchor.constraint(equalToConstant: 6)
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        if let webViewContainer {
            removeChild(in: self.containerStackView, webViewContainer: webViewContainer)
        }

        view.registerForDraggedTypes([.URL, .fileURL])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        hoveredLinkTooltip?.updatePosition()

        // Only adjust sidebar width when it is visually on-screen (leading < 0 means pulled into view)
        if let leading = sidebarContainerLeadingConstraint?.constant, leading < 0 {
            aiChatSidebarResizeDelegate?.sidebarHostDidChangeAvailableWidth(view.bounds.width)
        }
    }

    /// Re-sync the WKWebView to its container after navigation. The webview is sized by frame +
    /// autoresizing, so a direct frame set during navigation can leave it full-width (rendered
    /// behind the sidebar) inside an already-narrowed container, with nothing re-running the
    /// container's `layout()`. `needsLayout = true` forces that layout (a bare `layoutSubtreeIfNeeded`
    /// is a no-op when nothing marked it dirty). No-op when the sidebar is hidden (leading < 0 means
    /// it is pulled into view, matching the idiom in `viewDidLayout`).
    private func reconcileWebContentLayoutForSidebarIfNeeded() {
        guard let leading = sidebarContainerLeadingConstraint?.constant, leading < 0,
              let webViewContainer else { return }
        webViewContainer.needsLayout = true
        webViewContainer.layoutSubtreeIfNeeded()
    }

    override func viewWillAppear() {
        super.viewWillAppear()

        activeRemoteMessageModel.$newTabPageRemoteMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.newTabPageRemoteMessageImpressionReporter.updateMessage(message)
            }
            .store(in: &cancellables)

        subscribeToTabs()
        subscribeToSelectedTabViewModel()
        addMouseMonitors()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        hoveredLinkTooltip?.reset()
        selectionToolbar.bind(selectionTools: nil, webView: nil, pageTitle: { nil })

        remoteMessageWindowStateCancellable?.cancel()
        remoteMessageWindowStateCancellable = nil
        foregroundBrowserWindowObserver = nil
        newTabPageRemoteMessageImpressionReporter.updateVisibleTab(nil, message: nil)
        cancellables.removeAll()
    }

    deinit {
#if DEBUG
        if isLazyVar(named: "browserTabView", initializedIn: self) {
            browserTabView.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
        if isLazyVar(named: "sidebarContainer", initializedIn: self) {
            sidebarContainer.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
        transientTabContentViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        preferencesViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        bookmarksViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        burnerHomePageViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        dataBrokerProtectionHomeViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        contentOverlayPopover?.ensureObjectDeallocated(after: 1.0, do: .interrupt)

        webViewContainer?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        webViewSnapshot?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        containerStackView.ensureObjectDeallocated(after: 1.0, do: .interrupt)

        tabCollectionViewModel.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        _newTabPageWebViewModel?.ensureObjectDeallocated(after: 1.0, do: .interrupt)

#endif
    }

    override func viewDidAppear() {
        super.viewDidAppear()

        subscribeToNotifications()
        guard let window = view.window else { return }
        let foregroundBrowserWindowObserver = ForegroundBrowserWindowObserver(window: window)
        self.foregroundBrowserWindowObserver = foregroundBrowserWindowObserver
        remoteMessageWindowStateCancellable?.cancel()
        remoteMessageWindowStateCancellable = foregroundBrowserWindowObserver.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                reconcileNewTabPageRemoteMessagePresentation(for: tabViewModel)
            }
        reconcileNewTabPageRemoteMessagePresentation(for: tabViewModel)
    }

    @objc
    private func windowWillClose(_ notification: NSNotification) {
        closeContentOverlayPopover()
        abandonContextualOnboardingDialog()
        self.removeWebViewFromHierarchy()
        _newTabPageWebViewModel?.removeUserScripts()
    }

    @objc
    private func onDuckDuckGoEmailIncontextSignup(_ notification: Notification) {
        guard Application.appDelegate.windowControllersManager.lastKeyMainWindowController === self.view.window?.windowController else { return }

        self.previouslySelectedTab = tabCollectionViewModel.selectedTab
        let tab = Tab(content: .url(EmailUrls().emailProtectionInContextSignupLink, source: .ui), shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        tabCollectionViewModel.append(tab: tab)
    }

    @objc
    private func onCloseDuckDuckGoEmailProtection(_ notification: Notification) {
        guard Application.appDelegate.windowControllersManager.lastKeyMainWindowController === self.view.window?.windowController,
              let previouslySelectedTab else { return }

        if let activeTab = tabViewModel?.tab,
           let url = activeTab.url,
           EmailUrls().isDuckDuckGoEmailProtection(url: url) {

            self.closeTab(activeTab)
        }

        tabCollectionViewModel.select(tab: previouslySelectedTab)
        previouslySelectedTab.webView.evaluateJavaScript("window.openAutofillAfterClosingEmailProtectionTab()", in: nil, in: WKContentWorld.defaultClient)
        self.previouslySelectedTab = nil
    }

    @objc
    private func onPasswordImportFlowFinish(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard Application.appDelegate.windowControllersManager.lastKeyMainWindowController === self.view.window?.windowController else { return }
            if let previouslySelectedTab {
                tabCollectionViewModel.select(tab: previouslySelectedTab)
                previouslySelectedTab.webView.evaluateJavaScript("window.credentialsImportFinished()", in: nil, in: WKContentWorld.defaultClient)
                self.previouslySelectedTab = nil
            } else {
                webView?.evaluateJavaScript("window.credentialsImportFinished()", in: nil, in: WKContentWorld.defaultClient)
            }
        }
    }

    @objc
    private func onDBPFeatureDisabled(_ notification: Notification) {
        Task { @MainActor in
            tabCollectionViewModel.removeAll(matching: { $0.isDataBrokerProtection })
        }
    }

    @objc
    private func onCloseDataBrokerProtection(_ notification: Notification) {
        guard let activeTab = tabViewModel?.tab,
              view.window?.isKeyWindow == true else { return }

        self.closeTab(activeTab)

        if let previouslySelectedTab = self.previouslySelectedTab {
            tabCollectionViewModel.select(tab: previouslySelectedTab)
            self.previouslySelectedTab = nil
        }
    }

    @objc
    private func onDataBrokerWaitlistGetStartedPressedByUser(_ notification: Notification) {
        Application.appDelegate.windowControllersManager.showDataBrokerProtectionTab()
    }

    @objc
    private func onCloseSubscriptionPage(_ notification: Notification) {
        guard let activeTab = tabViewModel?.tab else { return }
        self.closeTab(activeTab)

        if let previouslySelectedTab = self.previouslySelectedTab {
            tabCollectionViewModel.select(tab: previouslySelectedTab)
            self.previouslySelectedTab = nil
        }

        openNewTab(with: .settings(pane: .subscriptionSettings))
    }

    @objc
    private func onSubscriptionAccountDidSignOut(_ notification: Notification) {
        Task { @MainActor in
            tabCollectionViewModel.removeAll { tabContent in
                if case .subscription = tabContent {
                    return true
                } else if case .identityTheftRestoration = tabContent {
                    return true
                } else {
                    return false
                }
            }
        }
    }

    @objc
    private func onSubscriptionUpgradeFromFreemium(_ notification: Notification) {
        Task { @MainActor in
            tabCollectionViewModel.removeAll(matching: { $0.isDataBrokerProtection })
        }
    }

    @objc
    private func onAutofillScriptDebugSettingsDidChange(_ notification: Notification) {
        closeContentOverlayPopover()
        contentOverlayPopover = nil
    }

    private func subscribeToSelectedTabViewModel() {
        tabCollectionViewModel.$selectedTabViewModel
            .sink { [weak self] selectedTabViewModel in
                guard let self else { return }

                if tabViewModel?.tab !== selectedTabViewModel?.tab {
                    closeContentOverlayPopover()
                }

                tabViewModelCancellables.removeAll(keepingCapacity: true)
                abandonContextualOnboardingDialog()

                generateNativePreviewIfNeeded()
                tabViewModel = selectedTabViewModel
                showTabContent(of: selectedTabViewModel)

                subscribeToTabContent(of: selectedTabViewModel)
                subscribeToHoveredLink(of: selectedTabViewModel)
                subscribeToUserDialogs(of: selectedTabViewModel)
                subscribeToReaderMode(of: selectedTabViewModel)

                contextualOnboardingScheduler.selectedTabDidChange()

                adjustFirstResponder(force: true)
                delegate?.browserTabViewControllerDidShowSelectedTab(selectedTabViewModel)
            }
            .store(in: &cancellables)
    }

    private func subscribeToReaderMode(of tabViewModel: TabViewModel?) {
        guard let tab = tabViewModel?.tab, let readerMode = tab.readerMode else {
            showReaderMode(nil, for: nil)
            return
        }
        readerMode.statePublisher
            .sink { [weak self, weak tab] state in
                guard case .active(let article) = state else {
                    self?.showReaderMode(nil, for: nil)
                    return
                }
                self?.showReaderMode(article, for: tab)
            }
            .store(in: &tabViewModelCancellables)
    }

    private func showReaderMode(_ article: ReaderArticle?, for tab: Tab?) {
        readerModeViewController?.removeCompletely()
        readerModeViewController = nil

        guard let article, let tab else { return }
        let readerModeViewController = ReaderModeViewController(article: article) { [weak tab] url in
            tab?.readerMode?.exit()
            tab?.setUrl(url, source: .link)
        }
        addChild(readerModeViewController)
        let readerView = readerModeViewController.view
        readerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(readerView, positioned: .below, relativeTo: hoverLabelContainer)
        NSLayoutConstraint.activate([
            readerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            readerView.topAnchor.constraint(equalTo: view.topAnchor),
            readerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            readerView.trailingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
        ])
        self.readerModeViewController = readerModeViewController
        view.window?.makeFirstResponder(readerView)
    }

    private func subscribeToTabs() {
        tabCollectionViewModel.tabCollection.loadedTabsPublisher
            .sink { [weak self] loadedTabs in
                guard let self else { return }
                setDelegate(for: loadedTabs)
            }
            .store(in: &cancellables)

        tabCollectionViewModel.tabCollection.$tabs
            .sink { [weak self] tabs in
                guard let self else { return }
                removeDataBrokerViewIfNecessary(for: tabs)
            }
            .store(in: &cancellables)

        tabCollectionViewModel.tabCollection.$tabs
            .dropFirst()
            .sink {  [weak self] _ in
                guard let self else { return }
                aiChatSidebarHostingDelegate?.sidebarHostDidUpdateTabs()
            }
            .store(in: &cancellables)
    }

    private func subscribeToPinnedTabs() {
        pinnedTabsDelegatesCancellable = tabCollectionViewModel.pinnedTabsCollection?.loadedTabsPublisher
            .sink(receiveValue: { [weak self] loadedTabs in
                guard let self else { return }
                setDelegate(for: loadedTabs)
            })
    }

    private func subscribeToNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification,
                                               object: self.view.window)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onDuckDuckGoEmailIncontextSignup),
                                               name: .emailDidIncontextSignup,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onCloseDuckDuckGoEmailProtection),
                                               name: .emailDidCloseEmailProtection,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onPasswordImportFlowFinish),
                                               name: .passwordImportDidCloseImportDialog,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onDBPFeatureDisabled),
                                               name: .dbpWasDisabled,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onCloseDataBrokerProtection),
                                               name: .dbpDidClose,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onCloseSubscriptionPage),
                                               name: .subscriptionPageCloseAndOpenPreferences,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onSubscriptionAccountDidSignOut),
                                               name: .accountDidSignOut,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onSubscriptionUpgradeFromFreemium),
                                               name: .subscriptionUpgradeFromFreemium,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onAutofillScriptDebugSettingsDidChange),
                                               name: .autofillScriptDebugSettingsDidChange,
                                               object: nil)
    }

    private func removeDataBrokerViewIfNecessary(for tabs: [AnyTab]) {
        if let dataBrokerProtectionHomeViewController,
           !tabs.contains(where: { $0.content.isDataBrokerProtection }) {
            dataBrokerProtectionHomeViewController.removeCompletely()
            self.dataBrokerProtectionHomeViewController = nil
        }
    }

    private func setDelegate(for tabs: [Tab]) {
        for tab in tabs {
            tab.setDelegate(self)
            tab.autofill?.setDelegate(self)
            tab.downloads?.delegate = self
        }
    }

    private func removeWebViewFromHierarchy(webView: WebView? = nil,
                                            container: NSView? = nil) {

        func removeWebInspectorFromHierarchy(container: NSView) {
            // Fixes the issue of web inspector unintentionally detaching from the parent view to a standalone window
            for subview in container.subviews where subview.className.contains("WKInspector") {
                subview.removeFromSuperview()
            }
        }

        guard let webView = webView ?? self.webView,
              let container = container ?? self.webViewContainer
        else { return }

        if self.webView === webView {
            self.webView = nil
        }

        if webView.window === view.window, webView.isInspectorShown {
            removeWebInspectorFromHierarchy(container: container)
        }
        container.removeFromSuperview()
        if self.webViewContainer === container {
            self.webViewContainer = nil
        }
    }

    private(set) var sidebarContainerLeadingConstraint: NSLayoutConstraint?
    private(set) var sidebarContainerWidthConstraint: NSLayoutConstraint?

    private func addWebViewToViewHierarchy(_ webView: WebView, tab: Tab) {
        let container = WebViewContainerView(tab: tab, webView: webView, frame: view.bounds)
        self.webViewContainer = container
        // The tab keeps a web view transparent until its first page is on screen; show a dark-aware background behind it.
        // Only for the tab's own web view: the shared New Tab Page web view is always transparent and its model
        // paints the container in the page's theme colour.
        webViewContainerAppearanceCancellable = nil
        if webView === tab.webView, webView.value(forKey: "drawsBackground") as? Bool == false {
            container.wantsLayer = true
            // A CGColor doesn't follow appearance changes, so resolve it again on each change.
            let background = NSColor(singleUseColor: .duckAIWebViewBackground)
            webViewContainerAppearanceCancellable = container.publisher(for: \.effectiveAppearance)
                .sink { [weak container] appearance in
                    appearance.performAsCurrentDrawingAppearance {
                        container?.layer?.backgroundColor = background.cgColor
                    }
                }
        }
        self.webViewContainer?.setContentHuggingPriority(.defaultLow, for: .vertical)
        self.webViewContainer?.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        containerStackView.orientation = .vertical
        containerStackView.alignment = .leading
        containerStackView.distribution = .fill
        containerStackView.spacing = 0

        view.addSubview(containerStackView, positioned: .below, relativeTo: sidebarContainer)

        containerStackView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            containerStackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containerStackView.topAnchor.constraint(equalTo: view.topAnchor),
            containerStackView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            containerStackView.trailingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor)
        ])

        containerStackView.addArrangedSubview(container)
    }

    /// Adds a child view controller with its trailing edge pinned to the sidebar,
    /// so non-web content (bookmarks, settings, etc.) doesn't extend behind it.
    ///
    /// The child is added as a direct subview of `browserTabView` (not inside
    /// `containerStackView`) so that `findContentSubview` can locate it via
    /// `subviews.last` for tab preview snapshot rendering.
    private func addAndLayoutChildBesideSidebar(_ vc: NSViewController) {
        addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(vc.view)
        NSLayoutConstraint.activate([
            vc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            vc.view.topAnchor.constraint(equalTo: view.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            vc.view.trailingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
        ])
    }

    private func abandonContextualOnboardingDialog() {
        if presentedContextualOnboardingDialogType == .subscriptionUpsell,
           onboardingDialogTypeProvider.lastDialog == .subscriptionUpsell {
            contextualOnboardingScheduler.gotItPressed(displayed: presentedContextualOnboardingDialogType, in: tabViewModel?.tab)
        }
        removeExistingDialog()
    }

    private func removeExistingDialog() {
        containerStackView.arrangedSubviews.filter({ $0 != webViewContainer }).forEach {
            containerStackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        presentedContextualOnboardingDialogType = nil
    }

    /// Presents the Cookie Pop-up Protection opt-in dialog centered over the window.
    /// `onConfirm` fires when the user taps Confirm, reporting the resulting Cookie Pop-up Protection preference.
    /// the dim/backdrop is a WindowDimmingBlockingView mounted on the window frame view
    /// (contentView.superview) so it covers the WHOLE window — titlebar / tab bar included — and its local
    /// event monitor blocks mouse/scroll from reaching anything behind it. The card is a sibling above the
    /// backdrop so it receives events normally (no manual forwarding).
    @discardableResult
    func showCookiePopupProtectionOptInDialog(onConfirm: ((CookiePopupPreference) -> Void)? = nil) -> Bool {
        guard cookiePopupOptInHostingController == nil else { return false }
        guard let frameView = view.window?.contentView?.superview else { return false }

        // Autoresizing (not Auto Layout): the frame view is the private NSThemeFrame, which doesn't run the
        // Auto Layout engine for views we add, so constraints against it never resolve. ColorView's init also
        // sets translatesAutoresizingMaskIntoConstraints = false, so we flip it back on for frame-based layout.
        let backdrop = WindowDimmingBlockingView()
        backdrop.translatesAutoresizingMaskIntoConstraints = true
        backdrop.backgroundColor = NSColor.black.withAlphaComponent(0.18)
        backdrop.frame = frameView.bounds
        backdrop.autoresizingMask = [.width, .height]
        // Keep the window draggable by its titlebar / tab-bar strip while the overlay is up, but lock resizing.
        if let window = view.window {
            backdrop.topDraggableHeight = window.frame.height - window.contentLayoutRect.height
        }
        backdrop.locksWindowResizing = true

        let variant: CookiePopupProtectionOptInVariant = cookiePopupProtectionPreferences.isAutoconsentEnabled ? .whenEnabled : .whenDisabled

        let hostingController = NSHostingController(rootView: CookiePopupProtectionOptInView(variant: variant, onConfirm: { [weak self] selectedOption in
            let preference = self?.applyCookiePopupProtectionOptInSelection(selectedOption)
            self?.dismissCookiePopupProtectionOptInDialog()
            if let preference {
                onConfirm?(preference)
            }
        }))
        let cardSize = hostingController.view.fittingSize
        hostingController.view.translatesAutoresizingMaskIntoConstraints = true
        hostingController.view.frame = NSRect(
            x: ((frameView.bounds.width - cardSize.width) / 2).rounded(),
            y: ((frameView.bounds.height - cardSize.height) / 2).rounded(),
            width: cardSize.width,
            height: cardSize.height
        )
        // Flexible margins on every side keep the card centered as the window resizes.
        hostingController.view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]

        // Start hidden so we can fade in.
        backdrop.alphaValue = 0
        hostingController.view.alphaValue = 0

        addChild(hostingController)
        frameView.addSubview(backdrop, positioned: .above, relativeTo: nil)
        frameView.addSubview(hostingController.view, positioned: .above, relativeTo: backdrop)
        cookiePopupOptInBackdrop = backdrop
        cookiePopupOptInHostingController = hostingController

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            backdrop.animator().alphaValue = 1
            hostingController.view.animator().alphaValue = 1
        }

        // Clear keyboard focus from whatever field was active (e.g. the address bar / search box).
        view.window?.makeFirstResponder(nil)

        return true
    }

    func dismissCookiePopupProtectionOptInDialog() {
        guard let backdrop = cookiePopupOptInBackdrop, let hostingController = cookiePopupOptInHostingController else { return }
        // Detach the references now so a re-trigger during the fade-out starts a fresh dialog.
        cookiePopupOptInBackdrop = nil
        cookiePopupOptInHostingController = nil

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            backdrop.animator().alphaValue = 0
            hostingController.view.animator().alphaValue = 0
        } completionHandler: {
            backdrop.stopListening()
            backdrop.removeFromSuperview()
            hostingController.view.removeFromSuperview()
            hostingController.removeFromParent()
        }
    }

    /// The top option turns on Cookie Pop-up Protection with the most-private handling; the bottom keeps the current setting.
    /// Returns the resulting preference (for telemetry).
    @discardableResult
    private func applyCookiePopupProtectionOptInSelection(_ option: CookiePopupProtectionOptInOption) -> CookiePopupPreference {
        if option == .optIn {
            cookiePopupProtectionPreferences.cookiePopupPreference = .max
        }
        return cookiePopupProtectionPreferences.cookiePopupPreference
    }

    /// Applies what the scheduler decided to the dialog on screen.
    private func apply(_ update: ContextualOnboardingDialogUpdate) {
        switch update {
        case .show(let dialogType, let trigger):
            guard let tab = tabViewModel?.tab else { return }
            delegate?.dismissViewHighlight()
            showContextualOnboardingDialog(dialogType, in: tab)
            if let trigger {
                onboardingPixelReporter.measureThatsDuckAITriggered(by: trigger)
            }
        case .hide:
            delegate?.dismissViewHighlight()
            removeExistingDialog()
        }
    }

    /// Draws `dialogType` in place of any dialog on screen, with its highlight.
    private func showContextualOnboardingDialog(_ dialogType: ContextualDialogType, in tab: Tab) {
        removeExistingDialog()
        presentedContextualOnboardingDialogType = dialogType

        let daxView = onboardingDialogFactory.makeView(
            for: dialogType,
            delegate: tab,
            onDismiss: { [weak self] in
                guard let self else { return }
                self.handleContextualOnboardingOnDismiss(dialogType: self.displayedDialogType(forRoot: dialogType))
            },
            onManualDismiss: { [weak self] in
                self?.handleContextualOnboardingOnManualDismiss(dialogType: dialogType)
            },
            onGotItPressed: { [weak self] in
                self?.handleContextualOnboardingOnGotItPressed(dialogType: dialogType)
            },
            onFireButtonPressed: { [weak delegate] in
                delegate?.dismissViewHighlight()
            },
            onSuggestionPressed: { [weak onboardingPixelReporter] in
                onboardingPixelReporter?.measureSuggestionPressed()
            })
        let hostingController = NSHostingController(rootView: AnyView(daxView))
        insertChild(hostingController, in: containerStackView, at: 0)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingController.view.widthAnchor.constraint(equalTo: containerStackView.widthAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: containerStackView.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: containerStackView.trailingAnchor),
        ])

        containerStackView.layoutSubtreeIfNeeded()
        webViewContainer?.layoutSubtreeIfNeeded()

        if dialogType == .tryFireButton || dialogType == .thatsDuckAI {
            delegate?.highlightFireButton()
        } else if case .trackers = dialogType {
            delegate?.highlightPrivacyShield()
        }
    }

    /// `dialogType` is captured at presentation time rather than read back off the provider, which
    /// `gotItPressed()` may already have advanced.
    private func handleContextualOnboardingOnDismiss(dialogType: ContextualDialogType) {
        delegate?.dismissViewHighlight()
        removeChild(in: containerStackView, webViewContainer: webViewContainer)
        // Kept in step with the teardown so the got-it handler can tell whether dismiss already ran.
        presentedContextualOnboardingDialogType = nil
        onboardingPixelReporter.measureDialogDismissed(dialogType: dialogType)
        // Last, so a dialog the scheduler shows next isn't removed with this one.
        contextualOnboardingScheduler.dialogDismissed(dialogType, in: tabViewModel?.tab)
    }

    private func handleContextualOnboardingOnManualDismiss(dialogType: ContextualDialogType) {
        let displayedDialogType = displayedDialogType(forRoot: dialogType)
        onboardingPixelReporter.measureDialogManuallyDismissed(dialogType: displayedDialogType)
        if displayedDialogType == .subscriptionUpsell,
           onboardingDialogTypeProvider.lastDialog == displayedDialogType {
            contextualOnboardingScheduler.gotItPressed(displayed: presentedContextualOnboardingDialogType, in: tabViewModel?.tab)
        }
        handleContextualOnboardingOnDismiss(dialogType: displayedDialogType)
    }

    private func handleContextualOnboardingOnGotItPressed(dialogType: ContextualDialogType) {
        let displayedDialogType = displayedDialogType(forRoot: dialogType)
        // Legacy dismisses before this runs, rebranded after its fade: a nil presented type means the
        // teardown already happened, so the scheduler shows the upsell now instead of on dismiss.
        contextualOnboardingScheduler.gotItPressed(displayed: presentedContextualOnboardingDialogType, in: tabViewModel?.tab)
        onboardingPixelReporter.measureGotItPressed(dialogType: displayedDialogType)
        let currentState = onboardingDialogTypeProvider.lastDialog
        delegate?.dismissViewHighlight()
        if case .tryFireButton = currentState {
            delegate?.highlightFireButton()
        }
        // The rebranded Fire dialog transitions to its ending (High Five or Try Duck.ai) in place. Remember the
        // visible content so its later callbacks remain the ending even after the manager advances to the upsell.
        if currentState == .highFive || currentState == .tryDuckAI {
            presentedContextualOnboardingDialogType = currentState
        }
    }

    private func displayedDialogType(forRoot rootDialogType: ContextualDialogType) -> ContextualDialogType {
        if let presentedContextualOnboardingDialogType,
           [.highFive, .tryDuckAI, .subscriptionUpsell].contains(presentedContextualOnboardingDialogType) {
            return presentedContextualOnboardingDialogType
        }
        switch rootDialogType {
        case .highFive, .tryDuckAI, .subscriptionUpsell:
            return rootDialogType
        default:
            return onboardingDialogTypeProvider.lastDialog ?? rootDialogType
        }
    }

    private func changeWebView(tabViewModel: TabViewModel?) {

        func cleanUpRemoteWebViewIfNeeded(_ webView: WebView) {
            if webView.containerView !== webViewContainer {
                webView.containerView?.removeFromSuperview()
            }
        }

        func displayWebView(of tabViewModel: TabViewModel) {
            let newWebView = webView(for: tabViewModel)
            // if a pinned tab displayed in another window is ⌘-clicked in a background window
            // don‘t display the web view but its snapshot instead
            if view.window?.isKeyWindow == false,
               pinnedTabsManagerProvider.pinnedTabsMode == .shared,
               let window = newWebView.window, window !== view.window,
               let mainWindowController = window.windowController as? MainWindowController,
               let tabIndex = mainWindowController.mainViewController.browserTabViewController.tabCollectionViewModel.selectionIndex,
               tabIndex.isPinnedTab, tabIndex == tabCollectionViewModel.selectionIndex {
                guard webViewSnapshot == nil else { return }

                makeWebViewSnapshot(newWebView)
                return
            }
            cleanUpRemoteWebViewIfNeeded(newWebView)
            webView = newWebView

            addWebViewToViewHierarchy(newWebView, tab: tabViewModel.tab)
            if let webViewSnapshot {
                webViewSnapshot.removeFromSuperview()
                self.webViewSnapshot = nil
            }
        }

        guard let tabViewModel else {
            removeWebViewFromHierarchy()
            return
        }

        let oldWebView = webView
        let webViewContainer = webViewContainer

        displayWebView(of: tabViewModel)

        if let oldWebView = oldWebView, let webViewContainer = webViewContainer, oldWebView !== webView {
            removeWebViewFromHierarchy(webView: oldWebView, container: webViewContainer)
        }
        adjustFirstResponderAfterAddingContentViewIfNeeded()
    }

    private func webView(for tabViewModel: TabViewModel, tabContent: Tab.TabContent? = nil) -> WebView {
        let tabContent = tabContent ?? tabViewModel.tabContent
        switch tabContent {
        case .newtab:
            return newTabPageWebViewModel.webView
        case .webExtensionUrl(let url):
            if let webView = tabViewModel.tab.webExtensionPageWebView {
                return webView
            }
            if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager,
               let context = webExtensionManager.extensionContext(for: url),
               let configuration = context.webViewConfiguration {

                // Create web view with extension's configuration
                let webView = WebView(frame: .zero,
                                      configuration: configuration,
                                      featureFlagger: featureFlagger,
                                      privacyConfig: privacyConfigurationManager.privacyConfig,
                                      sharesUserScripts: true)
                // The tab handles the page's `window.close()`, alerts and new windows, as for its own web view.
                webView.uiDelegate = tabViewModel.tab
                // Route navigation out of extension pages through the browser tab.
                if let manager = webExtensionManager as? WebExtensionManager,
                   let handler = manager.internalSiteHandler as? WebExtensionInternalSiteHandler {
                    webView.navigationDelegate = handler.navigationDelegate
                }
                let request = URLRequest(url: url)
                webView.load(request)
                tabViewModel.tab.webExtensionPageWebView = webView
                return webView
            }
            return tabViewModel.tab.webView
        default:
            return tabViewModel.tab.webView
        }
    }

    private func subscribeToTabContent(of tabViewModel: TabViewModel?) {
        tabViewModel?.tab.$content
            .dropFirst()
            .handleEvents(receiveOutput: { [weak self] _ in
                self?.closeContentOverlayPopover()
            })
            .removeDuplicates(by: { old, new in
                // no need to call showTabContent if webView stays in place and only its URL changes
                if old.displaysContentInWebView && new.displaysContentInWebView {
                    return true
                }
                return old == new
            })
            .map { [weak self, tabViewModel] tabContent -> AnyPublisher<Void, Never> in
                // For non-URL tabs, just emit an event displaying the tab content
                guard let tabViewModel, tabContent.displaysContentInWebView else {
                    return Just(()).eraseToAnyPublisher()
                }

                // Pre-set the webview frame so WebKit renders at the correct size while offscreen,
                // accounting for an open AI Chat sidebar so it doesn't render full-width and reflow
                // (or end up rendered behind the sidebar).
                if let self {
                    var bounds = self.view.bounds
                    bounds.size.width -= max(0, -(self.sidebarContainerLeadingConstraint?.constant ?? 0))
                    tabViewModel.tab.webView.frame = bounds
                }

                // If the current content is the native internal site, delay the webview presentation
                // until a website renders (or edge cases) to avoid white flash
                if [URL.newtab, URL.settings, URL.bookmarks].contains(self?.contextualOnboardingScheduler.lastURL) &&
                    self?.featureFlagger.isFeatureOn(.delayedWebviewPresentation) == true {
                    return Publishers.Merge5(
                        tabViewModel.tab.webViewDidReceiveRedirectPublisher,
                        tabViewModel.tab.webViewRenderingProgressDidChangePublisher,
                        tabViewModel.tab.webViewDidFailNavigationPublisher,
                        tabViewModel.tab.webViewDidReceiveUserInteractiveChallengePublisher,
                        tabViewModel.tab.webViewDidFinishNavigationPublisher
                        )
                    // take the first such event and move forward.
                    .prefix(1)
                    .eraseToAnyPublisher()
                } else {
                    // For URL tabs, we only want to show tab content (webView) when
                    // it has content to display (first navigation had been committed)
                    // or starts navigation.
                    return Publishers.Merge(
                        tabViewModel.tab.$hasCommittedContent
                            .filter { $0 == true }
                            .asVoid(),
                        tabViewModel.tab.navigationStatePublisher.compactMap { $0 }
                            .filter { $0 >= .started }
                            .asVoid()
                    )
                    // take the first such event and move forward.
                    .prefix(1)
                    .eraseToAnyPublisher()
                }
            }
            .switchToLatest()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak tabViewModel] in
                guard let tabViewModel else { return }
                self?.showTabContent(of: tabViewModel)
            }
            .store(in: &tabViewModelCancellables)

        tabViewModel?.tab.webViewDidFinishNavigationPublisher.sink { [weak self] in
            guard let self else { return }
            // keep the web content sized to the sidebar-adjusted bounds after navigation
            self.reconcileWebContentLayoutForSidebarIfNeeded()
            self.abandonContextualOnboardingDialog()
            self.contextualOnboardingScheduler.navigationDidFinish(in: self.tabViewModel?.tab)
        }.store(in: &tabViewModelCancellables)

        tabViewModel?.tab.aiChat?.responseReceivedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.contextualOnboardingScheduler.firstDuckAIAnswerReceived()
            }
            .store(in: &tabViewModelCancellables)

        // Same-document (SPA) navigations don't emit on webViewDidFinishNavigationPublisher,
        // so reconcile the web content layout for them here too.
        tabViewModel?.tab.webViewDidPerformSameDocumentNavigationPublisher.sink { [weak self] in
            self?.reconcileWebContentLayoutForSidebarIfNeeded()
        }.store(in: &tabViewModelCancellables)
    }

    private func subscribeToUserDialogs(of tabViewModel: TabViewModel?) {
        guard let tabViewModel else { return }

        struct CombinedArg: Equatable {
            let dialog: Tab.UserDialog?
            let isDisplayingSnapshot: Bool
        }
        // AI Chat sidebar user interaction dialog
        let aiChatSidebarUserDialog = NotificationCenter.default.publisher(for: .aiChatSidebarUserInteractionDialogChanged)
            .map { [weak self] notification in
                guard let window = self?.view.window, window.isKeyWindow == true else { return nil as Tab.UserDialog? }
                return notification.userInfo?[NSNotification.Name.UserInfoKeys.userInteractionDialog] as? Tab.UserDialog
            }
            .prepend(nil)

        Publishers.CombineLatest4(
            tabViewModel.tab.$userInteractionDialog,
            tabViewModel.tab.downloads?.savePanelDialogPublisher ?? Just(nil).eraseToAnyPublisher(),
            // when switching to a window containing a pinned tab snapshot re-display an already-presented dialog in this window
            $webViewSnapshot.map { $0 != nil },
            aiChatSidebarUserDialog
        )
        .map { userDialog, saveDialog, isDisplayingSnapshot, aiChatSidebarUserDialog in
            return CombinedArg(
                dialog: saveDialog ?? userDialog ?? aiChatSidebarUserDialog,
                isDisplayingSnapshot: isDisplayingSnapshot
            )
        }
        .removeDuplicates()
        .sink { [weak self] arg in
            self?.show(arg.dialog, isDisplayingSnapshot: arg.isDisplayingSnapshot)
        }
        .store(in: &tabViewModelCancellables)
    }

    private func updateHoveredLinkTooltip(url: URL?) {
        if hoveredLinkTooltip == nil {
            guard url != nil else { return }
            hoveredLinkTooltip = makeHoveredLinkTooltip()
        }
        hoveredLinkTooltip?.update(url: url)
    }

    private func makeHoveredLinkTooltip() -> HoveredLinkTooltipPresenter {
        let sidebarWidth: () -> CGFloat = { [weak self] in
            max(0, -(self?.sidebarContainerLeadingConstraint?.constant ?? 0))
        }
        let isWindowAccessible = featureFlagger.isFeatureOn(.hoveredLinkTooltipAccessibility)
        return HoveredLinkTooltipPresenter(hostView: view, backgroundColor: NSColor(resource: .browserTabBackground),
                                           isWindowAccessible: isWindowAccessible, trailingInset: sidebarWidth)
    }

    /// The toolbar follows the tab whose own web view the window shows: not the New Tab Page's, nor another window's.
    private func bindSelectionToolbar() {
        guard let tab = tabViewModel?.tab, let webView, webView === tab.webView else {
            selectionToolbar.bind(selectionTools: nil, webView: nil, pageTitle: { nil })
            return
        }
        selectionToolbar.bind(selectionTools: tab.selectionTools, webView: webView, pageTitle: { [weak tab] in tab?.title })
    }

    func subscribeToHoveredLink(of tabViewModel: TabViewModel?) {
        tabViewModel?.tab.hoveredLinkPublisher.sink { [weak self] in
            self?.updateHoveredLinkTooltip(url: $0)
        }.store(in: &tabViewModelCancellables)
#if DEBUG
        if case .xcPreviews = AppVersion.runType {
            self.updateHoveredLinkTooltip(url: .duckDuckGo)
        }
#endif
    }

    private func shouldMakeContentViewFirstResponder(for tabContent: Tab.TabContent) -> Bool {
        // always steal focus when first responder is not a text field
        guard view.window?.firstResponder is NSText else {
            return true
        }

        switch tabContent {
        case .newtab:
            return false
        case .url(_, _, source: .webViewUpdated):
            // prevent Address Bar deactivation when the WebView is restoring state or updates url on redirect
            return false

        case .url(_, _, source: .pendingStateRestoration),
             .url(_, _, source: .loadedByStateRestoration),
             .url(_, _, source: .userEntered),
             .url(_, _, source: .historyEntry),
             .url(_, _, source: .bookmark),
             .url(_, _, source: .ui),
             .url(_, _, source: .attributedUI),
             .url(_, _, source: .link),
             .url(_, _, source: .appOpenUrl),
             .url(_, _, source: .switchToOpenTab),
             .url(_, _, source: .reload):
            return true

        case .settings, .bookmarks, .history, .dataBrokerProtection, .subscription, .onboarding, .releaseNotes, .identityTheftRestoration, .webExtensionUrl, .aiChat:
            return true

        case .none:
            return false
        }
    }

    func adjustFirstResponder(force: Bool = false, tabViewModel: TabViewModel? = nil, tabContent: Tab.TabContent? = nil) {
        viewToMakeFirstResponderAfterAdding = nil
        guard let window = view.window, window.isVisible,
              let tabViewModel = tabViewModel ?? self.tabViewModel else { return }
        let tabContent = tabContent ?? tabViewModel.tab.content
        guard force || shouldMakeContentViewFirstResponder(for: tabContent) else { return }

        let getView: (() -> NSView?)?
        switch tabContent {
        case .newtab:
            // don‘t steal focus from the address bar at .newtab page
            return
        case .url, .subscription, .identityTheftRestoration, .onboarding, .releaseNotes, .history, .aiChat, .webExtensionUrl:
            getView = { [weak self, weak tabViewModel] in
                guard let self, let tabViewModel else { return nil }
                return webView(for: tabViewModel, tabContent: tabContent)
            }
        case .settings:
            getView = { [weak self] in self?.preferencesViewController?.view }
        case .bookmarks:
            getView = { [weak self] in self?.bookmarksViewController?.view }
        case .dataBrokerProtection:
            getView = { [weak self] in self?.dataBrokerProtectionHomeViewController?.view }
        case .none:
            getView = nil
        }

        var contentView = getView?()
        if let getView, contentView == nil || contentView?.window !== window {
            // if contentView in wrong window or not created yet - activate after adding
            viewToMakeFirstResponderAfterAdding = getView
            contentView = nil
        }

        guard window.firstResponder !== contentView ?? window else { return }
        window.makeFirstResponder(contentView)
    }

    private var viewToMakeFirstResponderAfterAdding: (() -> NSView?)?
    private func adjustFirstResponderAfterAddingContentViewIfNeeded() {
        guard let window = view.window,
              let contentView = viewToMakeFirstResponderAfterAdding?() else { return }
        guard contentView.window === window else {
            Logger.general.error("BrowserTabViewController: Content view window is \(contentView.window?.description ?? "<nil>") but expected: \(window)")
            return
        }

        viewToMakeFirstResponderAfterAdding = nil

        // if the Address Bar was activated after the initial adjustFirstResponder call -
        // don‘t steal focus from the Address Bar
        guard window.firstResponder === window else {
            self.viewToMakeFirstResponderAfterAdding = nil
            return
        }

        window.makeFirstResponder(contentView)
    }

    @discardableResult
    func openNewTab(with content: Tab.TabContent) -> Tab? {
        guard tabCollectionViewModel.selectDisplayableTabIfPresent(content) == false else {
            return nil
        }

        // shouldn't open New Tabs in PopUp window
        if isInPopUpWindow {
            // Prefer Tab's Parent
            Application.appDelegate.windowControllersManager.showTab(with: content)
            return nil
        }

        let tab = Tab(content: content,
                      shouldLoadInBackground: true,
                      burnerMode: tabCollectionViewModel.burnerMode,
                      webViewSize: view.frame.size)

        tabCollectionViewModel.insertOrAppend(tab: tab, selected: true)

        return tab
    }

    func loadURLInCurrentTab(_ url: URL) {
        tabCollectionViewModel.selectedTab?.setContent(.contentFromURL(url, source: .userEntered(url.absoluteString, downloadRequested: false)))
    }

    // MARK: - Browser Tabs

    private func removeAllTabContent(includingWebView: Bool = true) {
        transientTabContentViewController?.removeCompletely()
        preferencesViewController?.removeCompletely()
        bookmarksViewController?.removeCompletely()
        burnerHomePageViewController?.removeCompletely()
        dataBrokerProtectionHomeViewController?.removeCompletely()

        if includingWebView {
            self.removeWebViewFromHierarchy()
        }
    }

    private func showTransientTabContentController(_ vc: NSViewController) {
        transientTabContentViewController?.removeCompletely()
        addAndLayoutChild(vc)
        transientTabContentViewController = vc
    }

    private func showTabContent(of tabViewModel: TabViewModel?) {
        // window closing is handled in the MainWindowController
        guard delegate?.closeWindowIfNeeded() != true else { return }

        hoveredLinkTooltip?.reset()
        defer {
            adjustFirstResponderAfterAddingContentViewIfNeeded()
            restoreHoveredLinkTooltipIfPointerIsOverPage()
            bindSelectionToolbar()
        }

        if let tabID = tabViewModel?.tab.uuid {
            aiChatSidebarHostingDelegate?.sidebarHostDidSelectTab(with: tabID)
        }

        switch tabViewModel?.tab.content {
        case .bookmarks:
            removeAllTabContent()
            addAndLayoutChildBesideSidebar(bookmarksViewControllerCreatingIfNeeded())

        case let .settings(pane, syncSource):
            showTabContentForSettings(pane: pane, syncSource: syncSource)

        case .onboarding, .releaseNotes:
            removeAllTabContent()
            updateTabIfNeeded(tabViewModel: tabViewModel)

        case .url, .subscription, .identityTheftRestoration, .aiChat:
            updateTabIfNeeded(tabViewModel: tabViewModel)

        case .newtab:
            // We only use HTML New Tab Page in regular windows for now
            if tabCollectionViewModel.isBurner {
                removeAllTabContent()
                let burnerHomePage = burnerHomePageViewControllerCreatingIfNeeded()
                if let tab = tabViewModel?.tab {
                    burnerHomePage.updatePromoState(for: tab)
                }
                addAndLayoutChildBesideSidebar(burnerHomePage)
            } else {
                if newTabPageRemoteMessageImpressionReporter.visibleTabID != tabViewModel?.tab.uuid,
                   isWindowEligibleForRemoteMessageImpression {
                    activeRemoteMessageModel.refreshRemoteMessageForPresentation()
                    preflightedNewTabPageRemoteMessageTabID = tabViewModel?.tab.uuid
                }
                updateTabIfNeeded(tabViewModel: tabViewModel)
            }

        case .history:
            updateTabIfNeeded(tabViewModel: tabViewModel)

        case let .dataBrokerProtection(context):
            showDataBrokerProtection(freemiumEntryPoint: context.freemiumEntryPoint)

        case .webExtensionUrl:
            updateTabIfNeeded(tabViewModel: tabViewModel)
        default:
            removeAllTabContent()
        }

        reconcileNewTabPageRemoteMessagePresentation(for: tabViewModel)
    }

    private var isWindowEligibleForRemoteMessageImpression: Bool {
        if let foregroundBrowserWindowObserver {
            return foregroundBrowserWindowObserver.isEligible
        }
        guard let window = view.window else { return false }
        return ForegroundBrowserWindowObserver.isEligible(window: window)
    }

    private func reconcileNewTabPageRemoteMessagePresentation(for tabViewModel: TabViewModel?) {
        let isVisibleNewTabPage = isWindowEligibleForRemoteMessageImpression
            && !tabCollectionViewModel.isBurner
            && tabViewModel?.tabContent == .newtab
            && webView === newTabPageWebViewModel.webView
            && webView?.tabContentView.superview != nil
        let visibleTabID = isVisibleNewTabPage ? tabViewModel?.tab.uuid : nil
        if visibleTabID != nil,
           visibleTabID != newTabPageRemoteMessageImpressionReporter.visibleTabID,
           visibleTabID != preflightedNewTabPageRemoteMessageTabID {
            activeRemoteMessageModel.refreshRemoteMessageForPresentation()
        }
        if visibleTabID == preflightedNewTabPageRemoteMessageTabID {
            preflightedNewTabPageRemoteMessageTabID = nil
        }
        newTabPageRemoteMessageImpressionReporter.updateVisibleTab(
            visibleTabID,
            message: activeRemoteMessageModel.newTabPageRemoteMessage
        )
    }

    private func showDataBrokerProtection(freemiumEntryPoint: FreemiumDBPEntryPoint?) {
        removeAllTabContent()
        let dataBrokerProtectionViewController = dataBrokerProtectionHomeViewControllerCreatingIfNeeded()
        dataBrokerProtectionViewController.setFreemiumEntryPointIfKnown(freemiumEntryPoint)
        self.previouslySelectedTab = tabCollectionViewModel.selectedTab
        addAndLayoutChildBesideSidebar(dataBrokerProtectionViewController)
    }

    func updateTabIfNeeded(tabViewModel: TabViewModel?) {
        if shouldReplaceWebView(for: tabViewModel) {
            onNewTabPageWillPresent()
            removeAllTabContent(includingWebView: true)
            changeWebView(tabViewModel: tabViewModel)
            onNewTabPageDidPresent()
        } else {
            onNewTabPageAlreadyPresented()
        }
    }

    func onNewTabPageWillPresent() {
        guard tabViewModel?.tabContent == .newtab else { return }
        newTabPageLoadMetrics.onNTPWillPresent()
    }

    func onNewTabPageDidPresent() {
        guard tabViewModel?.tabContent == .newtab else { return }

        // If web view is loaded, update load metrics.
        // Otherwise NewTabPageWebViewModel's delegate callback will update load metrics when loading is finished.
        if !newTabPageWebViewModel.webView.isLoading {
            newTabPageLoadMetrics.onNTPDidPresent()
        }
    }

    func onNewTabPageAlreadyPresented() {
        guard tabViewModel?.tabContent == .newtab else { return }

        newTabPageLoadMetrics.onNTPAlreadyPresented()
    }

    func showTabContentForSettings(pane: PreferencePaneIdentifier?, syncSource: SyncSettingsLaunch? = nil) {
        let preferencesViewController = preferencesViewControllerCreatingIfNeeded()
        if preferencesViewController.parent !== self {
            removeAllTabContent()
        }
        preferencesViewController.model.syncSource = syncSource
        if let pane = pane, preferencesViewController.model.selectedPane != pane {
            preferencesViewController.model.selectPane(pane, syncSource: syncSource)
        }
        if preferencesViewController.parent !== self {
            addAndLayoutChildBesideSidebar(preferencesViewController)
        }
    }

    func navigateSettings(to destination: PreferencesDestination) {
        preferencesViewController?.model.navigate(to: destination)
    }

    private func shouldReplaceWebView(for tabViewModel: TabViewModel?) -> Bool {
        guard let tabViewModel else { return false }

        let newWebView = webView(for: tabViewModel)
        let isPinnedTab = tabCollectionViewModel.pinnedTabsCollection?.contains(tab: tabViewModel.tab) == true
        let isKeyWindow = view.window?.isKeyWindow == true

        let tabIsNotOnScreen = webView?.tabContentView.superview == nil
        let isDifferentTabDisplayed = webView !== newWebView

        let shouldReplaceWebView = isDifferentTabDisplayed
        || tabIsNotOnScreen
        || (isPinnedTab && isKeyWindow && webView?.tabContentView.window !== view.window)
        return shouldReplaceWebView
    }

    func generateNativePreviewIfNeeded() {
        guard let tabViewModel = tabViewModel, !tabViewModel.tab.content.displaysContentInWebView, !tabViewModel.isShowingErrorPage else { return }

        let containsHostingView: Bool
        switch tabViewModel.tab.content {
        case .onboarding:
            return
        case .newtab:
            guard tabCollectionViewModel.isBurner,
                  let burnerHomePage = burnerHomePageViewController else {
                return
            }
            tabViewModel.tab.tabSnapshots?.renderSnapshotSync(from: burnerHomePage.view)
            return
        case .settings:
            containsHostingView = true
        default:
            containsHostingView = false
        }

        guard let viewForRendering = browserTabView.findContentSubview(containsHostingView: containsHostingView) else {
            assertionFailure("No view for rendering of the snapshot")
            return
        }

        Task { @MainActor [weak tabViewModel, weak viewForRendering] in
            guard let tabSnapshots = tabViewModel?.tab.tabSnapshots else { return }
            await tabSnapshots.renderSnapshot { [weak viewForRendering] in viewForRendering }
        }
    }

    // MARK: - New Tab page

    var burnerHomePageViewController: BurnerHomePageViewController?
    private func burnerHomePageViewControllerCreatingIfNeeded() -> BurnerHomePageViewController {
        return burnerHomePageViewController ?? {
            var dateProvider: () -> Date = Date.init
            let buildType = StandardApplicationBuildType()
            if buildType.isDebugBuild || buildType.isReviewBuild {
                let debugStore = SubscriptionPromoDebugStore(keyValueStore: UserDefaults.standard)
                dateProvider = { debugStore.simulatedTodayDate }
            }
            let burnerHomePageViewController = BurnerHomePageViewController(
                subscriptionManager: subscriptionManager,
                promoDelegate: subscriptionPromoDelegate,
                dateProvider: dateProvider
            )
            burnerHomePageViewController.openSubscriptionPage = { [weak self] in
                self?.openSubscriptionPurchasePage()
            }
            self.burnerHomePageViewController = burnerHomePageViewController
            return burnerHomePageViewController
        }()
    }

    private func openSubscriptionPurchasePage() {
        guard let url = SubscriptionURL.purchaseURLComponentsWithOrigin(
            SubscriptionFunnelOrigin.fireWindowPromo.rawValue
        )?.url else { return }
        let tab = Tab(content: .url(url, source: .link), shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        tabCollectionViewModel.append(tab: tab)
    }

    // MARK: - DataBrokerProtection

    var dataBrokerProtectionHomeViewController: DBPHomeViewController?
    private func dataBrokerProtectionHomeViewControllerCreatingIfNeeded() -> DBPHomeViewController {
        return dataBrokerProtectionHomeViewController ?? {
            let freemiumDBPFeature = Application.appDelegate.freemiumDBPFeature
            let dataBrokerProtectionHomeViewController = DBPHomeViewController(
                dataBrokerProtectionManager: DataBrokerProtectionManager.shared,
                vpnBypassService: VPNBypassService(),
                privacyConfigurationManager: privacyConfigurationManager,
                webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                freemiumDBPFeature: freemiumDBPFeature
            )
            self.dataBrokerProtectionHomeViewController = dataBrokerProtectionHomeViewController
            return dataBrokerProtectionHomeViewController
        }()
    }

    // MARK: - Preferences

    var preferencesViewController: PreferencesViewController?
    private func preferencesViewControllerCreatingIfNeeded() -> PreferencesViewController {
        return preferencesViewController ?? {
            guard let syncService = NSApp.delegateTyped.syncService else {
                fatalError("Sync service is nil")
            }
            let preferencesViewController = PreferencesViewController(
                syncService: syncService,
                duckPlayer: duckPlayer,
                tabCollectionViewModel: tabCollectionViewModel,
                privacyConfigurationManager: privacyConfigurationManager,
                featureFlagger: featureFlagger,
                permissionManager: permissionManager,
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
                duckPlayerPreferences: duckPlayer.preferences,
                youTubeAdBlockingPreferences: YouTubeAdBlockingPreferences(duckPlayerPreferences: duckPlayer.preferences, pixelFiring: PixelKit.shared, adBlockingAvailability: adBlockingAvailability),
                subscriptionManager: subscriptionManager,
                winBackOfferVisibilityManager: winBackOfferVisibilityManager,
                pinningManager: pinningManager,
                adBlockingAvailability: adBlockingAvailability,
                webExtensionAvailability: webExtensionAvailability
            )
            preferencesViewController.delegate = self
            self.preferencesViewController = preferencesViewController
            return preferencesViewController
        }()
    }

    // MARK: - Bookmarks

    var bookmarksViewController: BookmarkManagementSplitViewController?
    private func bookmarksViewControllerCreatingIfNeeded() -> BookmarkManagementSplitViewController {
        return bookmarksViewController ?? {
            let bookmarksViewController = BookmarkManagementSplitViewController(bookmarkManager: bookmarkManager, dragDropManager: bookmarkDragDropManager, pinningManager: pinningManager)
            bookmarksViewController.delegate = self
            self.bookmarksViewController = bookmarksViewController
            return bookmarksViewController
        }()
    }

    private var contentOverlayPopover: ContentOverlayPopover?

    private func closeContentOverlayPopover() {
        guard let contentOverlayPopover else { return }
        onContentOverlayDismissalRequested()
        contentOverlayPopover.viewController.closeContentOverlayPopover()
    }

    private func subscribeToContentOverlayWindowResize() {
        guard contentOverlayWindowResizeCancellable == nil else { return }

        contentOverlayWindowResizeCancellable = NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)
            .filter { [weak self] notification in
                guard let resizedWindow = notification.object as? NSWindow else { return false }
                return resizedWindow === self?.view.window
            }
            .sink { [weak self] _ in
                self?.closeContentOverlayPopover()
            }
    }

    private func contentOverlayPopoverCreatingIfNeeded() -> ContentOverlayPopover {
        return contentOverlayPopover ?? {
            let overlayPopover = ContentOverlayPopover(
                currentTabView: self.view,
                privacyConfigurationManager: privacyConfigurationManager,
                webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                featureFlagger: featureFlagger,
                tld: tld,
                pinningManager: pinningManager
            )
            self.contentOverlayPopover = overlayPopover
            self.subscribeToContentOverlayWindowResize()
            return overlayPopover
        }()
    }

    // MARK: - Alerts

    private func showAlert(with query: JSAlertQuery) -> AnyCancellable {
        let jsAlertController = JSAlertController.create(query)
        present(jsAlertController, animator: jsAlertController)

        return AnyCancellable { [weak self] in
            self?.dismiss(jsAlertController)
        }
    }

}

extension BrowserTabViewController: NSDraggingDestination {

    func draggingEntered(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return draggingUpdated(draggingInfo)
    }

    func draggingUpdated(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        guard draggingInfo.draggingPasteboard.url != nil else { return .none }
        if let selectedTab = tabCollectionViewModel.selectedTab,
           selectedTab.isPinned {
            return .copy
        }

        return (NSApp.isCommandPressed || NSApp.isOptionPressed || !draggingInfo.draggingSourceOperationMask.contains(.move)) ? .copy : .move
    }

    func performDragOperation(_ draggingInfo: NSDraggingInfo) -> Bool {
        guard let url = draggingInfo.draggingPasteboard.url else { return false }

        guard !(NSApp.isCommandPressed || NSApp.isOptionPressed),
              let selectedTab = tabCollectionViewModel.selectedTab,
              !selectedTab.isPinned else {

            self.openNewTab(with: .url(url, source: .appOpenUrl))
            return true
        }

        selectedTab.setContent(.contentFromURL(url, source: .appOpenUrl))
        return true
    }

}

extension BrowserTabViewController: ContentOverlayUserScriptDelegate {
    public func websiteAutofillUserScriptCloseOverlay(_ websiteAutofillUserScript: WebsiteAutofillUserScript?) {
        contentOverlayPopoverCreatingIfNeeded().websiteAutofillUserScriptCloseOverlay(websiteAutofillUserScript)
    }
    public func websiteAutofillUserScript(_ websiteAutofillUserScript: WebsiteAutofillUserScript,
                                          willDisplayOverlayAtClick: NSPoint?,
                                          serializedInputContext: String,
                                          inputPosition: CGRect) {

        self.contentOverlayPopoverCreatingIfNeeded().websiteAutofillUserScript(websiteAutofillUserScript,
                                                                              willDisplayOverlayAtClick: willDisplayOverlayAtClick,
                                                                              serializedInputContext: serializedInputContext,
                                                                              inputPosition: inputPosition)

    }

}

extension BrowserTabViewController: TabDelegate {

    func tabWillStartNavigation(_ tab: Tab, isUserInitiated: Bool) {
        if isUserInitiated, isInPopUpWindow,
           let window = self.view.window,
           window.isKeyWindow == false {

            window.makeKeyAndOrderFront(nil)
        }
    }

    func tabPageDOMLoaded(_ tab: Tab) {
        // NO-OP
    }

    func tabDidStartNavigation(_ tab: Tab) {
        guard let tabViewModel, tabViewModel.tab === tab else { return }

        if !tabViewModel.isLoading,
           tabViewModel.tab.webView.isLoading {
            tabViewModel.isLoading = true
        }
    }

    func tab(_ parentTab: Tab, createdChild childTab: Tab, of kind: NewWindowPolicy) {
        switch kind {
        case .popup(origin: let origin, size: let contentSize):
            WindowsManager.openPopUpWindow(with: childTab, origin: origin, contentSize: contentSize)
        case .window(active: let active, let isBurner):
            assert(isBurner == childTab.burnerMode.isBurner)
            WindowsManager.openNewWindow(with: childTab, showWindow: active)
        case .tab(selected: let selected, _, _):
            self.tabCollectionViewModel.insert(childTab, after: parentTab, selected: selected)
        }
    }

    func closeTab(_ tab: Tab) {
        guard let index = tabCollectionViewModel.tabCollection.firstIndex(of: tab) else {
            return
        }
        tabCollectionViewModel.close(at: .unpinned(index))
    }

    func tab(_ tab: Tab,
             requestedBasicAuthenticationChallengeWith protectionSpace: URLProtectionSpace,
             completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let window = view.window else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let alert = AuthenticationAlert(host: protectionSpace.host, isEncrypted: protectionSpace.receivesCredentialSecurely)
        alert.beginSheetModal(for: window) { response in
            guard case .OK = response else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(user: alert.usernameTextField.stringValue,
                                                            password: alert.passwordTextField.stringValue,
                                                            persistence: .forSession))

        }
    }

    func windowDidBecomeKey() {
        keyWindowSelectedTabCancellable = nil
        subscribeToPinnedTabs()
        hideWebViewSnapshotIfNeeded()
        restoreHoveredLinkTooltipIfPointerIsOverPage()

        // Brings back the last contextual onboarding dialog of this tab when returning to the window.
        contextualOnboardingScheduler.windowDidBecomeKey(tab: tabViewModel?.tab,
                                                         displayed: presentedContextualOnboardingDialogType)
    }

    func windowDidResignKey() {
        pinnedTabsDelegatesCancellable = nil
        hoveredLinkTooltip?.reset()
        subscribeToTabSelectedInCurrentKeyWindow()
    }

    func tab(_ tab: Tab, requestedSaveAutofillData autofillData: AutofillData) {
        tabViewModel?.autofillDataToSave = autofillData
    }

    // MARK: - Dialogs

    fileprivate func show(_ dialog: Tab.UserDialog?, isDisplayingSnapshot: Bool) {
        // don‘t show dialogs in non-key windows displaying a pinned tab snapshot
        guard !isDisplayingSnapshot else {
            activeUserDialogCancellable = nil
            return
        }
        guard activeUserDialogCancellable == nil || dialog == nil else {
            // first hide a displayed dialog before showing another one
            activeUserDialogCancellable = nil
            DispatchQueue.main.async { [weak self] in
                self?.show(dialog, isDisplayingSnapshot: self!.webViewSnapshot != nil)
            }
            return
        }

        switch dialog?.dialog {
        case .basicAuthenticationChallenge(let query):
            activeUserDialogCancellable = showBasicAuthenticationChallenge(with: query)
        case .jsDialog(let query):
            activeUserDialogCancellable = showAlert(with: query)
        case .savePanel(let query):
            activeUserDialogCancellable = showSavePanel(with: query)
        case .openPanel(let query):
            activeUserDialogCancellable = showOpenPanel(with: query)
        case .print(let query):
            activeUserDialogCancellable = runPrintOperation(with: query)
        case .none:
            // modal sheet will close automatically (or switch to another Tab‘s dialog) when switching tabs
            activeUserDialogCancellable = nil
        }
    }

    private func showBasicAuthenticationChallenge(with request: BasicAuthDialogRequest) -> ModalSheetCancellable? {
        guard let window = view.window else { return nil }

        let alert = AuthenticationAlert(host: request.parameters.host,
                                        isEncrypted: request.parameters.receivesCredentialSecurely)
        alert.beginSheetModal(for: window) { [weak request] response in
            // don‘t submit the query when tab is switched
            if case .abort = response { return }
            guard case .OK = response else {
                request?.submit(nil)
                return
            }
            request?.submit(.credential(URLCredential(user: alert.usernameTextField.stringValue,
                                                     password: alert.passwordTextField.stringValue,
                                                     persistence: .forSession)))
        }

        // when subscribing to another Tab, the sheet will be temporarily closed with response == .abort on the cancellable deinit
        return ModalSheetCancellable(ownerWindow: window, modalSheet: alert.window, condition: !request.isComplete)
    }

    func showSavePanel(with request: SavePanelDialogRequest) -> ModalSheetCancellable? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let window = view.window else { return nil }

        let directoryURL = downloadsPreferences.lastUsedCustomDownloadLocation ?? downloadsPreferences.effectiveDownloadLocation
        let savePanel = NSSavePanel.savePanelWithFileTypeChooser(fileTypes: request.parameters.fileTypes,
                                                                 suggestedFilename: request.parameters.suggestedFilename,
                                                                 directoryURL: directoryURL)

        savePanel.beginSheetModal(for: window) { [weak request, weak self] response in
            switch response {
            case .abort:
                // panel not closed by user but by a tab switching
                return
            case .OK:
                guard let self,
                      let window = view.window,
                      let url = savePanel.url else { fallthrough }

                do {
                    // validate selected URL is writable
                    try FileManager.default.checkWritability(url)
                } catch {
                    // hide the save panel
                    self.activeUserDialogCancellable = nil
                    NSAlert(error: error).beginSheetModal(for: window) { [weak self] _ in
                        guard let self, let request else { return }
                        self.activeUserDialogCancellable = showSavePanel(with: request)
                    }
                    return
                }
                request?.submit( (url, savePanel.selectedFileType) )
            default:
                request?.submit(nil)
            }
        }

        // when subscribing to another Tab, the sheet will be temporarily closed with response == .abort on the cancellable deinit
        return ModalSheetCancellable(ownerWindow: window, modalSheet: savePanel, condition: !request.isComplete)
    }

    func showOpenPanel(with request: OpenPanelDialogRequest) -> ModalSheetCancellable? {
        guard let window = view.window else { return nil }

        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = request.parameters.allowsMultipleSelection

        openPanel.beginSheetModal(for: window) { [weak request] response in
            switch response {
            case .abort:
                // don‘t submit the query when tab is switched
                return
            case .OK:
                request?.submit(openPanel.urls)
            default:
                request?.submit(nil)
            }
        }

        // when subscribing to another Tab, the sheet will be temporarily closed with response == .abort on the cancellable deinit
        return ModalSheetCancellable(ownerWindow: window, modalSheet: openPanel, condition: !request.isComplete)
    }

    private class PrintContext {
        let request: PrintDialogRequest
        weak var printPanel: NSWindow?
        var shouldRemoveWebView = false
        init(request: PrintDialogRequest) {
            self.request = request
        }
    }
    func runPrintOperation(with request: PrintDialogRequest) -> ModalSheetCancellable? {
        guard let window = view.window,
              tabViewModel?.tab.webView != nil else { return nil }

        let printOperation = request.parameters
        // prevent running already started operation (e.g. when the same pinned tab is open in 2 windows)
        guard !printOperation.printInfo.isStarted else { return nil }
        printOperation.printInfo.isStarted = true

        let didRunSelector = #selector(printOperationDidRun(printOperation:success:contextInfo:))

        let windowSheetsBeforePrintOperation = window.sheets

        let context = PrintContext(request: request)
        let contextInfo = Unmanaged<PrintContext>.passRetained(context).toOpaque()

        printOperation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling])
        printOperation.runModal(for: window, delegate: self, didRun: didRunSelector, contextInfo: contextInfo)

        // get the Print Panel that (hopefully) was added to the window.sheets
        context.printPanel = Set(window.sheets).subtracting(windowSheetsBeforePrintOperation).first

        // when subscribing to another Tab, the print dialog will be cancelled on the cancellable deinit
        return ModalSheetCancellable(ownerWindow: window, modalSheet: context.printPanel, returnCode: .cancel, condition: {
            guard !context.request.isComplete else { return false }

            return true

        }(), cancellationHandler: { [weak self] in
            // Print operation temporarily pauses web view and window rendering
            // if the Web View is moved to another window or removed from view hierarchy
            // the WKPrintingView calls `setAutodisplay` on wrong `webView.window`
            // causing our window to fall into broken state.
            self?.view.window?.isAutodisplay = true
            self?.webView?.displayIfNeeded()
        })
    }

    @objc private func printOperationDidRun(printOperation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        guard let contextInfo else {
            assertionFailure("could not get query")
            return
        }
        let context = Unmanaged<PrintContext>.fromOpaque(contextInfo).takeRetainedValue()
        context.request.submit(success)
    }

}

extension BrowserTabViewController: TabDownloadsDelegate {

    func fileIconFlyAnimationOriginalRect(for downloadTask: WebKitDownloadTask) -> NSRect? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let window = self.view.window,
              let dockScreen = NSScreen.dockScreen
        else { return nil }

        // fly 64x64 icon from the center of Address Bar
        let size = view.bounds.size
        let rect = NSRect(x: size.width / 2 - 32, y: size.height / 2 - 32, width: 64, height: 64)
        let windowRect = view.convert(rect, to: nil)
        let globalRect = window.convertToScreen(windowRect)
        // to the Downloads folder in Dock (in DockScreen coordinates)
        let dockScreenRect = dockScreen.convert(globalRect)

        return dockScreenRect
    }

}

extension BrowserTabViewController: BrowserTabSelectionDelegate {

    func selectedTabContent(_ content: Tab.TabContent) {
        tabViewModel?.tab.setContent(content)
        showTabContent(of: tabViewModel)
    }

    func selectedPreferencePane(_ identifier: PreferencePaneIdentifier) {
        guard let selectedTab = tabViewModel?.tab else {
            return
        }

        if case .settings = selectedTab.content {
            selectedTab.setContent(.settings(pane: identifier, syncSource: preferencesViewController?.model.syncSource))
        }
    }

}

extension BrowserTabViewController {

    func addMouseMonitors() {
        // Assigning replaces (and cancels) the monitor from an earlier appearance.
        hoveredLinkMouseMonitor = NSEvent.addLocalCancellableMonitor(forEventsMatching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            // Skip hit testing unless the tooltip has something to show, hide or restore.
            guard let self, let tooltip = self.hoveredLinkTooltip, !tooltip.isIdle else { return event }
            // The pointer over another window (a popover, for instance) is not over the page.
            guard event.window === self.view.window else {
                tooltip.mouseDidExit()
                return event
            }
            if let window = event.window, self.isPointerOverWebView(atWindowPoint: event.locationInWindow, in: window) {
                tooltip.mouseDidMove()
            } else {
                tooltip.mouseDidExit()
            }
            return event
        }

        NSEvent.addLocalCancellableMonitor(forEventsMatching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.mouseDown(with: event)
        }.store(in: &cancellables)
    }

    /// Views stacked above the web view (find bar, overlays) take the pointer away from it.
    private func isPointerOverWebView(atWindowPoint windowPoint: NSPoint, in window: NSWindow) -> Bool {
        guard let webView, let contentView = window.contentView else { return false }
        let point = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
        return contentView.hitTest(point)?.isDescendant(of: webView) == true
    }

    /// Switching tabs or windows hides the tooltip, and the page reports nothing while the pointer stays still.
    /// So once the page is on screen, show the link it last reported if the pointer is over it.
    private func restoreHoveredLinkTooltipIfPointerIsOverPage() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.view.window, let url = self.tabViewModel?.tab.currentHoveredLink else { return }
            // A just added web view has no frame until layout runs, and hit testing would miss it.
            window.contentView?.layoutSubtreeIfNeeded()
            guard self.isPointerOverWebView(atWindowPoint: window.mouseLocationOutsideOfEventStream, in: window) else { return }
            self.updateHoveredLinkTooltip(url: url)
        }
    }

    func mouseDown(with event: NSEvent) -> NSEvent? {
        guard event.window === self.view.window else { return event }
        tabViewModel?.tab.autofill?.didClick(at: event.locationInWindow)
        return event
    }

}

// MARK: - Web View snapshot for Pinned Tab selected in more than 1 window

extension BrowserTabViewController {

    private func subscribeToTabSelectedInCurrentKeyWindow() {
        let lastKeyWindowOtherThanOurs = Application.appDelegate.windowControllersManager.didChangeKeyWindowController
            .map { $0 }
            .prepend(Application.appDelegate.windowControllersManager.lastKeyMainWindowController)
            .compactMap { $0 }
            .filter { [weak self] in $0.window !== self?.view.window }

        keyWindowSelectedTabCancellable = lastKeyWindowOtherThanOurs
            .flatMap(\.mainViewController.tabCollectionViewModel.$selectionIndex)
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] index in
                self?.handleTabSelectedInOtherKeyWindow(index)
            }
    }

    private func handleTabSelectedInOtherKeyWindow(_ tabIndex: TabIndex) {
        if pinnedTabsManagerProvider.pinnedTabsMode == .shared, tabIndex.isPinnedTab, tabIndex == tabCollectionViewModel.selectionIndex, webViewSnapshot == nil {
            makeWebViewSnapshot()
        } else {
            hideWebViewSnapshotIfNeeded()
        }
    }

    private func makeWebViewSnapshot(_ webView: WebView? = nil) {
        dispatchPrecondition(condition: .onQueue(.main))

        guard let webView = webView ?? self.webView else {
            Logger.general.error("BrowserTabViewController: failed to create a snapshot of webView")
            return
        }

        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = false

        showWebViewSnapshot(with: tabViewModel?.snapshot)
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self, let image,
                  // the window became key while the snapshot was prepared
                  self.view.window?.isKeyWindow == false else {
                Logger.general.error("BrowserTabViewController: failed to create a snapshot of webView")
                return
            }

            showWebViewSnapshot(with: image)
        }
    }

    private func showWebViewSnapshot(with image: NSImage?) {
        let snapshotView = if let image {
            WebViewSnapshotView(image: image, frame: view.bounds)
        } else {
            NSView(frame: view.bounds)
        }
        snapshotView.autoresizingMask = [.width, .height]
        snapshotView.translatesAutoresizingMaskIntoConstraints = true

        view.addSubview(snapshotView)
        webViewSnapshot?.removeFromSuperview()
        webViewSnapshot = snapshotView
    }

    private func hideWebViewSnapshotIfNeeded() {
        guard webViewSnapshot != nil else { return }
        DispatchQueue.main.async { [weak self, tabViewModel] in
            guard let self, self.tabViewModel === tabViewModel else { return }

            // only make web view first responder after replacing the
            // snapshot if the address bar is not the first responder
            if view.window?.firstResponder === view.window {
                viewToMakeFirstResponderAfterAdding = { [weak self] in
                    self?.webView
                }
            }
            showTabContent(of: tabViewModel)
            webViewSnapshot?.removeFromSuperview()
        }
    }
}

#if DEBUG
@available(macOS 14.0, *)
#Preview {
    BrowserTabViewController(
        tabCollectionViewModel: TabCollectionViewModel(tabCollection: TabCollection(tabs: [.init(content: .url(.duckDuckGo, source: .ui))])),
        defaultBrowserPreferences: DefaultBrowserPreferences(),
        downloadsPreferences: Application.appDelegate.downloadsPreferences,
        searchPreferences: Application.appDelegate.searchPreferences,
        tabsPreferences: Application.appDelegate.tabsPreferences,
        webTrackingProtectionPreferences: Application.appDelegate.webTrackingProtectionPreferences,
        cookiePopupProtectionPreferences: Application.appDelegate.cookiePopupProtectionPreferences,
        aiChatPreferences: Application.appDelegate.aiChatPreferences,
        aboutPreferences: Application.appDelegate.aboutPreferences,
        dockPreferences: Application.appDelegate.dockPreferences,
        accessibilityPreferences: Application.appDelegate.accessibilityPreferences,
        duckPlayer: Application.appDelegate.duckPlayer,
        permissionManager: PermissionManagerMock(),
        pinningManager: Application.appDelegate.pinningManager
    )
}
#endif

// MARK: - Tab Selection for AI Chat Sidebar

extension BrowserTabViewController {

    func selectTab(with tabID: TabIdentifier) {
        guard let tabIndex = tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == tabID }) else { return }
        tabCollectionViewModel.select(at: tabIndex)
    }
}

private extension NSViewController {

    func insertChild(_ childController: NSViewController, in stackView: NSStackView, at index: Int) {
        stackView.insertArrangedSubview(childController.view, at: index)
        animateStackViewChanges(stackView)
    }

    func removeChild(in stackView: NSStackView, webViewContainer: NSView?) {
        stackView.arrangedSubviews.filter({ $0 != webViewContainer }).forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        animateStackViewChanges(stackView)
    }

    private func animateStackViewChanges(_ stackView: NSStackView) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.allowsImplicitAnimation = true
            stackView.layoutSubtreeIfNeeded()
        }
    }

}
