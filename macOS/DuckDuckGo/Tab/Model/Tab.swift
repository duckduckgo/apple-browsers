//
//  Tab.swift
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
import AutoconsentStats
import BrowserServicesKit
import Combine
import CombineExtensions
import Common
import ConcurrencyExtensions
import EventHub
import FeatureFlags_macOS
import Foundation
import FoundationExtensions
import History
import MaliciousSiteProtection
import DDGNavigation
import Onboarding
import os.log
import PageRefreshMonitor
import PixelKit
import PrivacyConfig
import SERPSettings
import SpecialErrorPages
import UserScript
import WebExtensions
import WebKit

protocol TabDelegate: ContentOverlayUserScriptDelegate {
    var isInPopUpWindow: Bool { get }

    func tabWillStartNavigation(_ tab: Tab, isUserInitiated: Bool)
    func tabDidStartNavigation(_ tab: Tab)
    func tab(_ tab: Tab, createdChild childTab: Tab, of kind: NewWindowPolicy)

    func tabPageDOMLoaded(_ tab: Tab)
    func closeTab(_ tab: Tab)
}

@dynamicMemberLookup final class Tab: NSObject, Identifiable, ObservableObject {

    private struct ExtensionDependencies: TabExtensionDependencies {
        let privacyFeatures: PrivacyFeaturesProtocol
        let historyCoordinating: HistoryCoordinating
        var workspace: Workspace
        var cbaTimeReporter: ContentBlockingAssetsCompilationTimeReporter?
        let duckPlayer: DuckPlayer
        var downloadManager: FileDownloadManagerProtocol
        var downloadsPreferences: DownloadsPreferences
        var certificateTrustEvaluator: CertificateTrustEvaluating
        var tunnelController: NetworkProtectionIPCTunnelController?
        var maliciousSiteDetector: MaliciousSiteDetecting
        var faviconManagement: FaviconManagement
        var featureFlagger: FeatureFlagger
        var contentScopeExperimentsManager: ContentScopeExperimentsManaging
        var aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
        var aiChatSessionStore: AIChatSessionStoring
        let selectionToolsAvailability: AnyPublisher<SelectionToolsAvailability, Never>
        var tabCrashAggregator: TabCrashAggregator
        var tabsPreferences: TabsPreferences
        var autoplayPreferences: AutoplayPreferences
        var permissionManager: PermissionManagerProtocol
        var webTrackingProtectionPreferences: WebTrackingProtectionPreferences
        let eventHub: EventHubManaging
        let webExtensionManagerProvider: @MainActor () -> WebExtensionManaging?
        let webExtensionInitialLoadWaiterProvider: @MainActor () -> WebExtensionInitialLoadWaiter?
        let extensionsAutofillDropdownPromoDelegate: ExtensionsPromoDelegate
    }

    fileprivate weak var delegate: TabDelegate?
    func setDelegate(_ delegate: TabDelegate) { self.delegate = delegate }

    private let navigationDelegate: DistributedNavigationDelegate // swiftlint:disable:this weak_delegate
    private var newWindowPolicyDecisionMakers: [NewWindowPolicyDecisionMaking]?

    private let statisticsLoader: StatisticsLoader?
    private let onboardingPixelReporter: OnboardingAddressBarReporting
    private let internalUserDecider: InternalUserDecider?
    private let pageRefreshMonitor: PageRefreshMonitoring
    private let webExtensionManagerProvider: @MainActor () -> WebExtensionManaging?
    let featureFlagger: FeatureFlagger
    private let privacyFeatures: AnyPrivacyFeatures
    private let fireproofDomains: FireproofDomains
    let crashIndicatorModel = TabCrashIndicatorModel()
    let pinnedTabsManagerProvider: PinnedTabsManagerProviding

    /// Per-tab Duck.ai omnibar state (prompt text, selection, mode, tool, attachments).
    /// Owned by Tab so it survives TabViewModel recreation when the tab moves to a new window.
    let addressBarSharedTextState = AddressBarSharedTextState()

    private let webViewConfiguration: WKWebViewConfiguration

    let startupPreferences: StartupPreferences
    let tabsPreferences: TabsPreferences
    let reloadPublisher = PassthroughSubject<Void, Never>()
    let navigationDidEndPublisher = PassthroughSubject<Tab, Never>()

    private let themeManager: ThemeManaging
    private var themeCancellable: AnyCancellable?

    private var extensions: TabExtensions
    // accesing TabExtensions‘ Public Protocols projecting tab.extensions.extensionName to tab.extensionName
    // allows extending Tab functionality while maintaining encapsulation
    subscript<Extension>(dynamicMember keyPath: KeyPath<TabExtensions, Extension?>) -> Extension? {
        self.extensions[keyPath: keyPath]
    }

    private(set) var userContentController: UserContentController?
    private(set) var specialPagesUserScript: SpecialPagesUserScript?

    @MainActor
    convenience init(id: String? = nil,
                     uuid: String? = nil,
                     content: TabContent,
                     faviconManagement: FaviconManagement? = nil,
                     webCacheManager: WebCacheManager? = nil,
                     webViewConfiguration: WKWebViewConfiguration? = nil,
                     historyCoordinating: HistoryCoordinating? = nil,
                     fireproofDomains: FireproofDomains? = nil,
                     pinnedTabsManagerProvider: PinnedTabsManagerProviding? = nil,
                     workspace: Workspace = NSWorkspace.shared,
                     privacyFeatures: AnyPrivacyFeatures? = nil,
                     duckPlayer: DuckPlayer? = nil,
                     downloadManager: FileDownloadManagerProtocol? = nil,
                     downloadsPreferences: DownloadsPreferences? = nil,
                     permissionManager: PermissionManagerProtocol? = nil,
                     geolocationService: GeolocationServiceProtocol = GeolocationService.shared,
                     notificationService: UserNotificationAuthorizationServicing? = nil,
                     cbaTimeReporter: ContentBlockingAssetsCompilationTimeReporter? = ContentBlockingAssetsCompilationTimeReporter.shared,
                     statisticsLoader: StatisticsLoader? = nil,
                     extensionsBuilder: TabExtensionsBuilderProtocol = TabExtensionsBuilder.default,
                     featureFlagger: FeatureFlagger? = nil,
                     contentScopeExperimentsManager: ContentScopeExperimentsManaging? = nil,
                     title: String? = nil,
                     favicon: NSImage? = nil,
                     interactionStateData: Data? = nil,
                     parentTab: Tab? = nil,
                     securityOrigin: SecurityOrigin? = nil,
                     shouldLoadInBackground: Bool = false,
                     burnerMode: BurnerMode = .regular,
                     isLoadedInSidebar: Bool = false,
                     canBeClosedWithBack: Bool = false,
                     lastSelectedAt: Date? = nil,
                     webViewSize: CGSize = CGSize(width: 1024, height: 768),
                     startupPreferences: StartupPreferences? = nil,
                     certificateTrustEvaluator: CertificateTrustEvaluating = CertificateTrustEvaluator(),
                     tunnelController: NetworkProtectionIPCTunnelController? = TunnelControllerProvider.shared.tunnelController,
                     maliciousSiteDetector: MaliciousSiteDetecting = MaliciousSiteProtectionManager.shared,
                     tabsPreferences: TabsPreferences? = nil,
                     autoplayPreferences: AutoplayPreferences? = nil,
                     webTrackingProtectionPreferences: WebTrackingProtectionPreferences? = nil,
                     onboardingPixelReporter: OnboardingAddressBarReporting = OnboardingPixelReporter(),
                     pageRefreshMonitor: PageRefreshMonitoring = PageRefreshMonitor(onDidDetectRefreshPattern: PageRefreshMonitor.onDidDetectRefreshPattern),
                     aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable? = nil,
                     aiChatSessionStore: AIChatSessionStoring? = nil,
                     selectionToolsAvailability: AnyPublisher<SelectionToolsAvailability, Never>? = nil,
                     tabCrashAggregator: TabCrashAggregator? = nil,
                     themeManager: ThemeManaging? = nil,
                     eventHub: EventHubManaging? = nil,
                     webExtensionManagerProvider: @escaping @MainActor () -> WebExtensionManaging? = { NSApp.delegateTyped.webExtensionManager },
                     webExtensionInitialLoadWaiterProvider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter? = {
                         guard #available(macOS 15.4, *) else { return nil }
                         return NSApp.delegateTyped.webExtensionLifecycleCoordinator?.initialLoadWaiter
                     },
                     extensionsAutofillDropdownPromoDelegate: ExtensionsPromoDelegate? = nil
    ) {

        let duckPlayer = duckPlayer
        ?? (AppVersion.runType.requiresEnvironment ? NSApp.delegateTyped.duckPlayer : DuckPlayer.mock(withMode: .enabled))
        let statisticsLoader = statisticsLoader
        ?? (AppVersion.runType.requiresEnvironment ? StatisticsLoader.shared : nil)
        let privacyFeatures = privacyFeatures ?? NSApp.delegateTyped.privacyFeatures
        let internalUserDecider = NSApp.delegateTyped.internalUserDecider
        let fireproofDomains = fireproofDomains ?? NSApp.delegateTyped.fireproofDomains

        var faviconManager = faviconManagement
        if burnerMode.isBurner {
            faviconManager = FaviconManager(
                cacheType: .inMemory,
                bookmarkManager: NSApp.delegateTyped.bookmarkManager,
                fireproofDomains: fireproofDomains,
                privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
                featureFlagger: featureFlagger ?? NSApp.delegateTyped.featureFlagger,
                faviconRasterizer: NSApp.delegateTyped.faviconRasterizer)
        }

        self.init(id: id,
                  uuid: uuid,
                  content: content,
                  faviconManagement: faviconManager ?? NSApp.delegateTyped.faviconManager,
                  webCacheManager: webCacheManager ?? NSApp.delegateTyped.webCacheManager,
                  webViewConfiguration: webViewConfiguration,
                  historyCoordinating: historyCoordinating ?? NSApp.delegateTyped.historyCoordinator,
                  fireproofDomains: fireproofDomains,
                  pinnedTabsManagerProvider: pinnedTabsManagerProvider ?? Application.appDelegate.pinnedTabsManagerProvider,
                  workspace: workspace,
                  privacyFeatures: privacyFeatures,
                  duckPlayer: duckPlayer,
                  downloadManager: downloadManager ?? NSApp.delegateTyped.downloadManager,
                  downloadsPreferences: downloadsPreferences ?? NSApp.delegateTyped.downloadsPreferences,
                  permissionManager: permissionManager ?? NSApp.delegateTyped.permissionManager,
                  geolocationService: geolocationService,
                  notificationService: notificationService ?? NSApp.delegateTyped.notificationService,
                  extensionsBuilder: extensionsBuilder,
                  featureFlagger: featureFlagger ?? NSApp.delegateTyped.featureFlagger,
                  contentScopeExperimentsManager: contentScopeExperimentsManager ?? NSApp.delegateTyped.contentScopeExperimentsManager,
                  cbaTimeReporter: cbaTimeReporter,
                  statisticsLoader: statisticsLoader,
                  internalUserDecider: internalUserDecider,
                  title: title,
                  favicon: favicon,
                  interactionStateData: interactionStateData,
                  parentTab: parentTab,
                  securityOrigin: securityOrigin,
                  shouldLoadInBackground: shouldLoadInBackground,
                  burnerMode: burnerMode,
                  isLoadedInSidebar: isLoadedInSidebar,
                  canBeClosedWithBack: canBeClosedWithBack,
                  lastSelectedAt: lastSelectedAt,
                  webViewSize: webViewSize,
                  startupPreferences: startupPreferences ?? NSApp.delegateTyped.startupPreferences,
                  certificateTrustEvaluator: certificateTrustEvaluator,
                  tunnelController: tunnelController,
                  maliciousSiteDetector: maliciousSiteDetector,
                  tabsPreferences: tabsPreferences ?? NSApp.delegateTyped.tabsPreferences,
                  autoplayPreferences: autoplayPreferences ?? NSApp.delegateTyped.autoplayPreferences,
                  webTrackingProtectionPreferences: webTrackingProtectionPreferences ?? NSApp.delegateTyped.webTrackingProtectionPreferences,
                  onboardingPixelReporter: onboardingPixelReporter,
                  pageRefreshMonitor: pageRefreshMonitor,
                  aiChatMenuConfiguration: aiChatMenuConfiguration ?? NSApp.delegateTyped.aiChatMenuConfiguration,
                  aiChatSessionStore: aiChatSessionStore ?? NSApp.delegateTyped.aiChatSessionStore,
                  selectionToolsAvailability: selectionToolsAvailability ?? NSApp.delegateTyped.selectionToolsConfigs.availabilityPublisher,
                  tabCrashAggregator: tabCrashAggregator ?? NSApp.delegateTyped.tabCrashAggregator,
                  themeManager: themeManager ?? NSApp.delegateTyped.themeManager,
                  eventHub: eventHub ?? NSApp.delegateTyped.eventHubIntegration.eventHub,
                  webExtensionManagerProvider: webExtensionManagerProvider,
                  webExtensionInitialLoadWaiterProvider: webExtensionInitialLoadWaiterProvider,
                  extensionsAutofillDropdownPromoDelegate: extensionsAutofillDropdownPromoDelegate ?? NSApp.delegateTyped.extensionsAutofillDropdownPromoDelegate
        )
    }

    @MainActor
    init(id: String? = nil,
         uuid: String? = nil,
         content: TabContent,
         faviconManagement: FaviconManagement,
         webCacheManager: WebCacheManager,
         webViewConfiguration: WKWebViewConfiguration?,
         historyCoordinating: HistoryCoordinating,
         fireproofDomains: FireproofDomains,
         pinnedTabsManagerProvider: PinnedTabsManagerProviding,
         workspace: Workspace,
         privacyFeatures: AnyPrivacyFeatures,
         duckPlayer: DuckPlayer,
         downloadManager: FileDownloadManagerProtocol,
         downloadsPreferences: DownloadsPreferences,
         permissionManager: PermissionManagerProtocol,
         geolocationService: GeolocationServiceProtocol,
         notificationService: UserNotificationAuthorizationServicing,
         extensionsBuilder: TabExtensionsBuilderProtocol,
         featureFlagger: FeatureFlagger,
         contentScopeExperimentsManager: ContentScopeExperimentsManaging,
         cbaTimeReporter: ContentBlockingAssetsCompilationTimeReporter?,
         statisticsLoader: StatisticsLoader?,
         internalUserDecider: InternalUserDecider?,
         title: String?,
         favicon: NSImage?,
         interactionStateData: Data?,
         parentTab: Tab?,
         securityOrigin: SecurityOrigin? = nil,
         shouldLoadInBackground: Bool,
         burnerMode: BurnerMode,
         isLoadedInSidebar: Bool,
         canBeClosedWithBack: Bool,
         lastSelectedAt: Date?,
         webViewSize: CGSize,
         startupPreferences: StartupPreferences,
         certificateTrustEvaluator: CertificateTrustEvaluating,
         tunnelController: NetworkProtectionIPCTunnelController?,
         maliciousSiteDetector: MaliciousSiteDetecting,
         tabsPreferences: TabsPreferences,
         autoplayPreferences: AutoplayPreferences,
         webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
         onboardingPixelReporter: OnboardingAddressBarReporting,
         pageRefreshMonitor: PageRefreshMonitoring,
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         aiChatSessionStore: AIChatSessionStoring,
         selectionToolsAvailability: AnyPublisher<SelectionToolsAvailability, Never>,
         tabCrashAggregator: TabCrashAggregator,
         themeManager: ThemeManaging,
         eventHub: EventHubManaging,
         webExtensionManagerProvider: @escaping @MainActor () -> WebExtensionManaging?,
         webExtensionInitialLoadWaiterProvider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter?,
         extensionsAutofillDropdownPromoDelegate: ExtensionsPromoDelegate
    ) {
        self._id = id
        self.uuid = uuid ?? UUID().uuidString
        self.content = content
        self.fireproofDomains = fireproofDomains
        self.pinnedTabsManagerProvider = pinnedTabsManagerProvider
        self.featureFlagger = featureFlagger
        self.navigationDelegate = DistributedNavigationDelegate()
        self.statisticsLoader = statisticsLoader
        self.internalUserDecider = internalUserDecider
        self.privacyFeatures = privacyFeatures
        self.title = title
        self.favicon = favicon
        self.parentTab = parentTab
        self.parentTabID = parentTab?.uuid
        self.securityOrigin = securityOrigin ?? .empty
        self.burnerMode = burnerMode
        self._canBeClosedWithBack = canBeClosedWithBack
        self.interactionState = interactionStateData.map(InteractionState.loadCachedFromTabContent) ?? .none
        self.lastSelectedAt = lastSelectedAt
        self.startupPreferences = startupPreferences
        self.tabsPreferences = tabsPreferences
        self.themeManager = themeManager
        self.webExtensionManagerProvider = webExtensionManagerProvider

        self.specialPagesUserScript = SpecialPagesUserScript()
        specialPagesUserScript?.withAllSubfeatures()
        let configuration = webViewConfiguration ?? WKWebViewConfiguration()
        configuration.applyStandardConfiguration(featureFlagger: featureFlagger,
                                                 contentBlocking: privacyFeatures.contentBlocking,
                                                 burnerMode: burnerMode,
                                                 earlyAccessHandlers: specialPagesUserScript.map { [$0] } ?? [])
        self.webViewConfiguration = configuration
        let userContentController = configuration.userContentController as? UserContentController
        assert(userContentController != nil)
        self.userContentController = userContentController
        self.onboardingPixelReporter = onboardingPixelReporter
        self.pageRefreshMonitor = pageRefreshMonitor

        webView = WebView(frame: CGRect(origin: .zero, size: webViewSize),
                          configuration: configuration,
                          featureFlagger: featureFlagger,
                          privacyConfig: privacyFeatures.contentBlocking.privacyConfigurationManager.privacyConfig)
        // The feature flag enables private API based control over quick actions to allow all actions (e.g. lookup)
        // other than link preview. To be on a safe side, disable quick actions here entirely if the feature flag is disabled.
        webView.allowsLinkPreview = featureFlagger.isFeatureOn(.webViewLookUpAction)
        webView.addsVisitedLinks = true
        webView.setAccessibilityIdentifier("WebView")

        permissions = PermissionModel(permissionManager: permissionManager,
                                      geolocationService: geolocationService,
                                      featureFlagger: featureFlagger)

        let userContentControllerPromise = Future<UserContentController, Never>.promise()
        let userScriptsPublisher = userContentControllerPromise.future
            .compactMap { $0.$contentBlockingAssets }
            .switchToLatest()
            .map { $0?.userScripts as? UserScripts }
            .eraseToAnyPublisher()

        let webViewPromise = Future<WKWebView, Never>.promise()
        let interactionEventsPublisher = webViewPromise.future
            .compactMap { $0 as? WebView }
            .flatMap { $0.interactionEventsPublisher }
            .eraseToAnyPublisher()
        var tabGetter: () -> Tab? = { nil }
        let extensionDependencies = ExtensionDependencies(privacyFeatures: privacyFeatures,
                                                          historyCoordinating: historyCoordinating,
                                                          workspace: workspace,
                                                          cbaTimeReporter: cbaTimeReporter,
                                                          duckPlayer: duckPlayer,
                                                          downloadManager: downloadManager,
                                                          downloadsPreferences: downloadsPreferences,
                                                          certificateTrustEvaluator: certificateTrustEvaluator,
                                                          tunnelController: tunnelController,
                                                          maliciousSiteDetector: maliciousSiteDetector,
                                                          faviconManagement: faviconManagement,
                                                          featureFlagger: featureFlagger,
                                                          contentScopeExperimentsManager: contentScopeExperimentsManager,
                                                          aiChatMenuConfiguration: aiChatMenuConfiguration,
                                                          aiChatSessionStore: aiChatSessionStore,
                                                          selectionToolsAvailability: selectionToolsAvailability,
                                                          tabCrashAggregator: tabCrashAggregator,
                                                          tabsPreferences: tabsPreferences,
                                                          autoplayPreferences: autoplayPreferences,
                                                          permissionManager: permissionManager,
                                                          webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                                                          eventHub: eventHub,
                                                          webExtensionManagerProvider: webExtensionManagerProvider,
                                                          webExtensionInitialLoadWaiterProvider: webExtensionInitialLoadWaiterProvider,
                                                          extensionsAutofillDropdownPromoDelegate: extensionsAutofillDropdownPromoDelegate)
        let tabExtensionsBuilderArguments: TabExtensionsBuilderArguments = (tabIdentifier: instrumentation.currentTabIdentifier,
                                                                            tabID: self.uuid,
                                                                            isTabPinned: { tabGetter().map { tab in pinnedTabsManagerProvider.pinnedTabsManager(for: tab)?.isTabPinned(tab) ?? false } ?? false },
                                                                            isTabBurner: burnerMode.isBurner,
                                                                            isTabLoadedInSidebar: isLoadedInSidebar,
                                                                            isInPopUpWindow: { tabGetter()?.delegate?.isInPopUpWindow ?? false },
                                                                            contentPublisher: _content.projectedValue.eraseToAnyPublisher(),
                                                                            setContent: { tabGetter()?.setContent($0) },
                                                                            closeTab: { tabGetter().map { $0.delegate?.closeTab($0) } },
                                                                            reportBrokenSite: { sourceWindow in
                                                                                Application.appDelegate.openReportBrokenSite(entryPoint: .webKitTerminationErrorPage, in: sourceWindow)
                                                                            },
                                                                            titlePublisher: _title.projectedValue.eraseToAnyPublisher(),
                                                                            errorPublisher: _error.projectedValue.eraseToAnyPublisher(),
                                                                            userScriptsPublisher: userScriptsPublisher,
                                                                            updateController: Application.appDelegate.updateController,
                                                                            inheritedAttribution: parentTab?.adClickAttribution?.currentAttributionState,
                                                                            userContentControllerFuture: userContentControllerPromise.future,
                                                                            permissionModel: permissions,
                                                                            webViewFuture: webViewPromise.future,
                                                                            interactionEventsPublisher: interactionEventsPublisher,
                                                                            tabsPreferences: tabsPreferences,
                                                                            burnerMode: burnerMode,
                                                                            urlProvider: { tabGetter()?.url },
                                                                            createChildTab: { tabGetter()?.createChildTab(with: $0, securityOrigin: $1, of: $2) },
                                                                            presentTab: { childTab, kind in tabGetter().map { $0.delegate?.tab($0, createdChild: childTab, of: kind) } },
                                                                            newWindowPolicyDecisionMakers: { tabGetter()?.newWindowPolicyDecisionMakers })
        self.extensions = extensionsBuilder
            .build(with: tabExtensionsBuilderArguments, dependencies: extensionDependencies)
        super.init()
        tabGetter = { [weak self] in self }
        userContentController.map(userContentControllerPromise.fulfill)

        setupNavigationDelegate(navigationDelegate: navigationDelegate,
                                newWindowPolicyDecisionMakers: &newWindowPolicyDecisionMakers,
                                args: tabExtensionsBuilderArguments)
        userContentController?.delegate = self
        setupWebView(shouldLoadInBackground: shouldLoadInBackground)
        webViewPromise.fulfill(webView)

        faviconCancellable = extensions.favicons?.faviconPublisher.assign(to: \.favicon, onWeaklyHeld: self)
        if favicon == nil {
            extensions.favicons?.loadCachedFavicon(oldValue: nil, isBurner: burnerMode.isBurner, error: error)
        }

        emailDidSignOutCancellable = NotificationCenter.default.publisher(for: .emailDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onDuckDuckGoEmailSignOut(notification)
            }

        addDeallocationChecks(for: webView)

        if let crashRecoveryExtension = extensions.tabCrashRecovery {
            tabCrashRecoveryCancellable = crashRecoveryExtension.tabCrashErrorPayloadPublisher
                .sink { [weak self] errorPayload in
                    guard let self else {
                        return
                    }
                    error = errorPayload.error
                    loadErrorHTML(errorPayload.error, header: UserText.webProcessCrashPageHeader, forUnreachableURL: errorPayload.url, alternate: true)
                }

            crashIndicatorModel.setUp(with: crashRecoveryExtension.tabDidCrashPublisher)
        }

        themeCancellable = themeManager.themePublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] theme in
                self?.refreshErrorHTMLIfNeeded(themeName: theme.name)
            }

        if let autoplayPolicy = extensions.autoplayPolicy {
            autoplayCancellable = Publishers.CombineLatest(autoplayPolicy.videoPlaybackDetectedPublisher, autoplayPolicy.videoAutoplayDetectedPublisher)
                .removeDuplicates { $0 == $1 }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] videoPlaybackDetected, videoAutoplayDetected in
                    self?.refreshAutoplayState(videoPlaybackDetected: videoPlaybackDetected, videoAutoplayDetected: videoAutoplayDetected)
                }
        }
    }

#if DEBUG
    func addDeallocationChecks(for webView: WKWebView) {
        let processPool = webView.configuration.processPool
        let webViewValue = NSValue(nonretainedObject: webView)

        webView.onDeinit { [weak self] in
            // Tab should deallocate with the WebView
            self?.ensureObjectDeallocated(after: 1.0, do: .interrupt)

            // unregister WebView from the ProcessPool
            processPool.webViewsUsingProcessPool.remove(webViewValue)

            if processPool.webViewsUsingProcessPool.isEmpty {
                // when the last WebView is deallocated the ProcessPool should be deallocated
                processPool.ensureObjectDeallocated(after: 1, do: .log)
                // by the moment the ProcessPool is dead all the UserContentControllers that were using it should be deallocated
                let knownUserContentControllers = processPool.knownUserContentControllers
                processPool.onDeinit {
                    for controller in knownUserContentControllers {
                        controller.userContentController?.ensureObjectDeallocated(after: 1, do: .assert)
                    }
                }
            }
        }
        // ProcessPool will be alive while there are WebViews using it
        processPool.webViewsUsingProcessPool.insert(webViewValue)
        processPool.knownUserContentControllers.insert(.init(userContentController: webView.configuration.userContentController))
    }
#else
    @inlinable func addDeallocationChecks(for webView: WKWebView) {}
#endif

    override func awakeAfter(using decoder: NSCoder) -> Any? {
        for tabExtension in self.extensions {
            (tabExtension as? (any NSCodingExtension))?.awakeAfter(using: decoder)
        }
        return self
    }

    @MainActor
    @objc func onDuckDuckGoEmailSignOut(_ notification: Notification) {
        guard let url = webView.url else { return }
        if EmailUrls().isDuckDuckGoEmailProtection(url: url) {
            webView.evaluateJavaScript("window.postMessage({ emailProtectionSignedOut: true }, window.origin);")
        }
    }

    deinit {
        DispatchQueue.main.asyncOrNow { [webView, userContentController] in
            // WebKit objects must be deallocated on the main thread
            webView.stopAllMedia(shouldStopLoading: true)

            userContentController?.cleanUpBeforeClosing()
#if DEBUG
            if case .normal = AppVersion.runType {
                webView.assertObjectDeallocated(after: 4.0)
            }
#endif
        }
    }

    func stopAllMediaAndLoading() {
        webView.stopAllMedia(shouldStopLoading: true)
    }

#if DEBUG
    /// set this to true when Navigation-related decision making is expected to take significant time to avoid assertions
    /// used by BSK: DDGNavigation.DistributedNavigationDelegate
    var shouldDisableLongDecisionMakingChecks: Bool = false
    func disableLongDecisionMakingChecks() { shouldDisableLongDecisionMakingChecks = true }
    func enableLongDecisionMakingChecks() { shouldDisableLongDecisionMakingChecks = false }
#else
    func disableLongDecisionMakingChecks() {}
    func enableLongDecisionMakingChecks() {}
#endif

    /// Ensures `WKUIDelegate` createWebView callbacks are ordered behind any in-flight `decidePolicyForNavigationAction` evaluation.
    @MainActor
    func dispatchCreateWebView(_ callback: @Sendable @escaping @MainActor () -> Void) { navigationDelegate.dispatchCreateWebView(callback) }
    var isCreateWebViewGatingFailsafeEnabled: Bool {
        privacyFeatures.contentBlocking.privacyConfigurationManager.privacyConfig.isSubfeatureEnabled(
            PopupBlockingSubfeature.createWebViewGatingFailsafe,
            defaultValue: true)
    }

    // MARK: - Event Publishers

    /// Publishes currently active main frame Navigation state
    var navigationStatePublisher: some Publisher<NavigationState?, Never> {
        navigationDelegate.$currentNavigation.map { currentNavigation -> AnyPublisher<NavigationState?, Never> in
            MainActor.assumeMainThread {
                currentNavigation?.$state.map { $0 }.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher()
            }
        }.switchToLatest()
    }

    var webViewDidStartNavigationPublisher: some Publisher<Void, Never> {
        navigationStatePublisher
            .compactMap { $0 }
            .filter { $0 == .started }
            .asVoid()
    }

    var webViewDidFinishNavigationPublisher: some Publisher<Void, Never> {
        navigationStatePublisher
            .combineLatest(navigationDelegate.$currentNavigation)
            .filter { navigationState, currentNavigation in
                guard let navigationState = navigationState, navigationState.isFinished else {
                    return false
                }
                guard let currentNavigation = currentNavigation else {
                    return false
                }
                return MainActor.assumeMainThread {
                    let isSameDocumentNavigation = (currentNavigation.redirectHistory.first ?? currentNavigation.navigationAction).navigationType.isSameDocumentNavigation
                    return !isSameDocumentNavigation
                }
            }
            .map { _ in () }
            .eraseToAnyPublisher()
    }
    let webViewDidReceiveUserInteractiveChallengePublisher = PassthroughSubject<Void, Never>()
    let webViewDidReceiveRedirectPublisher = PassthroughSubject<Void, Never>()
    let webViewDidFailNavigationPublisher = PassthroughSubject<Void, Never>()
    let webViewRenderingProgressDidChangePublisher = PassthroughSubject<Void, Never>()
    private let firstVisuallyNonEmptyLayoutPublisher = PassthroughSubject<Void, Never>()
    /// Fires on same-document (SPA) navigations, which `webViewDidFinishNavigationPublisher` filters out.
    let webViewDidPerformSameDocumentNavigationPublisher = PassthroughSubject<Void, Never>()

    // MARK: - Properties

    let webView: WebView

    /// The web view showing the tab's `webkit-extension:` page. The page needs its extension's
    /// configuration, so it can't load in `webView`. WebKit finds the page's tab through this web
    /// view, which extensions read as `sender.tab`.
    var webExtensionPageWebView: WebView?

    var audioState: WebView.AudioState {
        webView.audioState
    }

    @Published private(set) var audioStateTest: WebView.AudioState = .unmuted(isPlayingAudio: false)
    @Published private(set) var mustDisplayAutoplayPolicy: Bool = false
    @Published private(set) var detectedVideoAutoplay: Bool = false

    // MARK: - Tab Suspension

    var audioStatePublisher: AnyPublisher<WebView.AudioState, Never> {
        webView.audioStatePublisher
    }

    var contentChangeEnabled = true

    var isLazyLoadingInProgress = false

    let burnerMode: BurnerMode

    @PublishedAfter private(set) var content: TabContent {
        didSet {
            if !content.displaysContentInWebView && oldValue.displaysContentInWebView {
                webView.stopAllMedia(shouldStopLoading: false)
            }
            if content != oldValue {
                webExtensionPageWebView = nil
            }
            Task { @MainActor in
                extensions.favicons?.loadCachedFavicon(oldValue: oldValue, isBurner: burnerMode.isBurner, error: error)
            }
            if navigationDelegate.currentNavigation == nil {
                updateCanGoBackForward(withCurrentNavigation: nil)
            }
            if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
                webExtensionManager.eventsListener.didChangeTabProperties([.URL], for: self)
            }
        }
    }

    /// Used to trigger a separator update in the PinnedTabsViewModel
    @Published var needsSeparatorUpdate: Bool = false

    /// Currently committed page security origin (protocol, host, port).
    ///
    /// Set to the opener location security origin for popup Tabs.
    /// Used to safely update the Address Bar displayed URL to protect from spoofing attacks
    ///
    /// see https://github.com/mozilla-mobile/firefox-ios/wiki/WKWebView-navigation-and-security-considerations
    @Published private(set) var securityOrigin: SecurityOrigin = .empty

    /// Set to true when the Tab‘s first navigation is committed
    @Published var hasCommittedContent = false

    @discardableResult
    func setContent(_ newContent: TabContent, request: URLRequest? = nil) -> ExpectedNavigation? {
        guard contentChangeEnabled else { return nil }

        let oldContent = self.content
        let newContent: TabContent = {
            if case .settings(pane: .some(let pane), syncSource: _) = oldContent,
               case .settings(pane: nil, syncSource: let source) = newContent {
                // prevent clearing currently selected pane (for state persistence purposes)
                return .settings(pane: pane, syncSource: source)
            }
            return newContent
        }()

        if let request, request.url != newContent.urlForWebView { return nil }

        // The same chat differs only by the source of the navigation that opened it; reopening it must not reload.
        if request == nil, case .aiChat(let newURL, source: _) = newContent, case .aiChat(let oldURL, source: _) = self.content, newURL == oldURL {
            return nil
        }

        // reload if content differs or user-entered
        guard request != nil || newContent != self.content || newContent.isUserEnteredUrl else { return nil }

        self.content = newContent

        // Set the Title, even if it's nil: prevent stale UI!
        self.title = newContent.title

        dismissPresentedAlert()

        if error != nil { error = nil }

        return reloadIfNeeded(source: .contentUpdated, request: request)
    }

    @discardableResult
    func setUrl(_ url: URL?, source: TabContent.URLSource) -> ExpectedNavigation? {
        return self.setContent(.contentFromURL(url, source: source))
    }

    private func handleUrlDidChange() {
        if let url = webView.url {
            let content = TabContent.contentFromURL(url, source: .webViewUpdated)

            if self.content.displaysContentInWebView, self.content.urlForWebView == url {
                // ignore content updates when tab.content has userEntered or credential set but equal url as it comes from the WebView url updated event
            } else if content != self.content {
                self.content = content
            }
        } else if self.content.isExternalUrl,
                  // DuckURLSchemeHandler redirects duck:// address to a simulated request
                  // ignore webView.url temporarily switching to `nil`
                  self.content.urlForWebView?.isDuckPlayer != true {
            // when e.g. opening a download in new tab - web view restores `nil` after the navigation is interrupted
            // maybe it worths adding another content type like .interruptedLoad(URL) to display a URL in the address bar
            self.content = .none
        }

        // We're no longer updating the `title` property here, as we may be end up rendering the `window.title` of the (previous) document.
        // Such update will take place whenever the `webView.title` property is updated.
    }

    var lastSelectedAt: Date?

    @Published var title: String? {
        didSet {
            if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
                webExtensionManager.eventsListener.didChangeTabProperties([.title], for: self)
            }
        }
    }

    private func updateTitle() {
        if let error {
            if error.code != .webContentProcessTerminated {
                self.title = nil
            }
            return
        }

        self.title = webView.title?.trimmingWhitespace()

        if let wkBackForwardListItem = webView.backForwardList.currentItem,
           let itemURL = wkBackForwardListItem.safeURL,
           content.urlForWebView == itemURL,
           !webView.isLoading,
           title?.isEmpty == false {
            wkBackForwardListItem.tabTitle = title
        }
    }

    @PublishedAfter var error: WKError? {
        didSet {
            updateTitle()
        }
    }
    let permissions: PermissionModel

    @Published private(set) var isLoading: Bool = false {
        didSet {
            if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
                webExtensionManager.eventsListener.didChangeTabProperties([.loading], for: self)
            }
        }
    }
    @Published private(set) var loadingProgress: Double = 0.0

    let loadedPageDOMPublisher = PassthroughSubject<Void, Never>()

    /// an Interactive Dialog request (alert/open/save/print) made by a page to be published and presented asynchronously
    @Published
    var userInteractionDialog: UserDialog? {
        didSet {
            guard let request = userInteractionDialog?.request else { return }
            request.addCompletionHandler { [weak self, weak request] _ in
                if let self, let request, self.userInteractionDialog?.request === request {
                    self.userInteractionDialog = nil
                }
            }
        }
    }

    weak private(set) var parentTab: Tab?
    private(set) var parentTabID: String?
    private var _canBeClosedWithBack: Bool
    var canBeClosedWithBack: Bool {
        // Reset canBeClosedWithBack on any WebView navigation
        _canBeClosedWithBack = _canBeClosedWithBack && parentTab != nil && !webView.canGoBack && !webView.canGoForward
        return _canBeClosedWithBack
    }

    private enum InteractionState {
        case none
        case loadCachedFromTabContent(Data)
        case webViewProvided(Data)

        var data: Data? {
            switch self {
            case .none:
                return nil
            case .loadCachedFromTabContent(let data):
                return data
            case .webViewProvided(let data):
                return data
            }
        }
    }
    private var interactionState: InteractionState

    func invalidateInteractionStateData() {
        interactionState = .none
    }

    func getActualInteractionStateData() -> Data? {
        if let pinnedTabsManager = pinnedTabsManagerProvider.pinnedTabsManager(for: self),
           pinnedTabsManager.isTabPinned(self) {
            // To optimize the performance, don't save interaction state data for pinned tabs
            return nil
        }

        if let interactionStateData = interactionState.data {
            return interactionStateData
        }

        guard webView.url != nil else { return nil }

        self.interactionState = (webView.interactionState as? Data).map { .webViewProvided($0) } ?? .none

        return self.interactionState.data
    }

    private let instrumentation = TabInstrumentation()

    private let _id: String?
    var id: String {
        _id ?? String(instrumentation.currentTabIdentifier)
    }

    let uuid: String

    @Published private(set) var canGoForward: Bool = false
    @Published private(set) var canGoBack: Bool = false
    @Published private(set) var canReload: Bool = false

    /// Whether the current tab content is a real web page that can be reported as broken.
    /// `.url` and `.aiChat` tabs are eligible — internal pages such as History and Settings are not.
    var canReportBrokenSite: Bool {
        switch content {
        case .url, .aiChat: return true
        default: return false
        }
    }

    @MainActor
    var backHistoryItems: [BackForwardListItem] {
        [BackForwardListItem](webView.backForwardList.backList)
        + (canBeClosedWithBack ? [BackForwardListItem(kind: .goBackToClose(parentTab?.url), title: parentTab?.title, identity: nil)] : [])
    }
    @MainActor
    var currentHistoryItem: BackForwardListItem? {
        webView.backForwardList.currentItem.map(BackForwardListItem.init)
        ?? (content.urlForWebView ?? navigationDelegate.currentNavigation?.url).map { url in
            BackForwardListItem(kind: .url(url), title: webView.title ?? title, identity: nil)
        }
    }
    @MainActor
    var forwardHistoryItems: [BackForwardListItem] {
        [BackForwardListItem](webView.backForwardList.forwardList)
    }

    private func updateCanGoBackForward() {
        updateCanGoBackForward(withCurrentNavigation: navigationDelegate.currentNavigation)
    }

    // published $currentNavigation emits nil before actual currentNavigation property is set to nil, that‘s why default `= nil` argument can‘t be used here
    @MainActor(unsafe)
    private func updateCanGoBackForward(withCurrentNavigation currentNavigation: Navigation?) {
        dispatchPrecondition(condition: .onQueue(.main))

        // “freeze” back-forward buttons updates when current backForwardListItem is being popped..
        if webView.canGoForward
            // coming back to the same backForwardList item from where started
            && (webView.backForwardList.currentItem?.identity == currentNavigation?.navigationAction.fromHistoryItemIdentity
                // ..or during the following developer-redirect navigation
                || currentNavigation?.navigationAction.navigationType == .redirect(.developer)) {
            return
        }

        let canGoBack = webView.canGoBack
        let canGoForward = webView.canGoForward
        let canReload = {
            switch content {
            case .url, .history, .aiChat:
                return true
            default:
                return false
            }
        }()

        if canGoBack != self.canGoBack {
            self.canGoBack = canGoBack
        }
        if canGoForward != self.canGoForward {
            self.canGoForward = canGoForward
        }
        if canReload != self.canReload {
            self.canReload = canReload
        }
    }

    @MainActor
    @discardableResult
    func goBack() -> ExpectedNavigation? {
        guard canGoBack, let backItem = webView.backForwardList.backItem else {
            if canBeClosedWithBack {
                delegate?.closeTab(self)
            }
            return nil
        }

        userInteractionDialog = nil
        let navigation = webView.navigator()?.go(to: backItem, withExpectedNavigationType: .backForward(distance: -1))
        // update TabContent source to .historyEntry on navigation
        navigation?.appendResponder(willStart: { [weak self] navigation in
            guard let self,
                  case .url(let url, credential: let credential, .webViewUpdated) = self.content,
                  url == navigation.url else { return }
            self.content = .url(url, credential: credential, source: .historyEntry)
        })
        return navigation
    }

    @MainActor
    @discardableResult
    func goForward() -> ExpectedNavigation? {
        guard canGoForward, let forwardItem = webView.backForwardList.forwardItem else { return nil }

        userInteractionDialog = nil
        let navigation = webView.navigator()?.go(to: forwardItem, withExpectedNavigationType: .backForward(distance: 1))
        // update TabContent source to .historyEntry on navigation
        navigation?.appendResponder(willStart: { [weak self] navigation in
            guard let self,
                  case .url(let url, credential: let credential, _) = self.content,
                  url == navigation.url else { return }
            self.content = .url(url, credential: credential, source: .historyEntry)
        })
        return navigation
    }

    @MainActor
    @discardableResult
    func go(to item: BackForwardListItem) -> ExpectedNavigation? {
        userInteractionDialog = nil

        switch item.kind {
        case .goBackToClose:
            delegate?.closeTab(self)
            return nil

        case .url: break
        }

        var backForwardNavigation: (distance: Int, item: WKBackForwardListItem)? {
            guard let identity = item.identity else { return nil }

            let backForwardList = webView.backForwardList
            if let backItem = backForwardList.backItem, backItem.identity == identity {
                return (-1, backItem)
            } else if let forwardItem = backForwardList.forwardItem, forwardItem.identity == identity {
                return (1, forwardItem)
            } else if backForwardList.currentItem?.identity == identity {
                return nil
            }

            let forwardList = backForwardList.forwardList
            if let forwardIndex = forwardList.firstIndex(where: { $0.identity == identity }) {
                return (forwardIndex + 1, forwardList[forwardIndex]) // going forward, adding 1 to zero based index
            }

            let backList = backForwardList.backList
            if let backIndex = backList.lastIndex(where: { $0.identity == identity }) {
                return (-(backList.count - backIndex), backList[backIndex]) // item is in _reversed_ backList
            }

            return nil

        }

        guard let backForwardNavigation else {
            Logger.navigation.error("item `\(item.title ?? "") – \(item.url?.shortDescription ?? "")` is not in the backForwardList")
            return nil
        }

        let navigation = webView.navigator()?.go(to: backForwardNavigation.item,
                                                 withExpectedNavigationType: .backForward(distance: backForwardNavigation.distance))
        // update TabContent source to .historyEntry on navigation
        navigation?.appendResponder(willStart: { [weak self] navigation in
            guard let self,
                  case .url(let url, credential: let credential, _) = self.content,
                  url == navigation.url else { return }
            self.content = .url(url, credential: credential, source: .historyEntry)
        })
        return navigation
    }

    func openHomePage() {
        userInteractionDialog = nil

        if startupPreferences.launchToCustomHomePage,
           let customURL = URL(string: startupPreferences.formattedCustomHomePageURL) {
            setContent(.contentFromURL(customURL, source: .ui))
        } else {
            setContent(.newtab)
        }
    }

    @MainActor
    func startOnboarding() {
        userInteractionDialog = nil

        if AppVersion.runType == .uiTestsOnboarding {
            setContent(.onboarding)
            return
        }

        Application.appDelegate.onboardingContextualDialogsManager.state = .notStarted
        setContent(.onboarding)
    }

    @MainActor(unsafe)
    @discardableResult
    func reload() -> ExpectedNavigation? {
        userInteractionDialog = nil

        self.brokenSiteInfo?.tabReloadRequested()
        reloadPublisher.send()
        if let url = webView.url {
            pageRefreshMonitor.register(for: url)
        }

        // In the case of an error only reload web URLs to prevent uxss attacks via redirecting to javascript://
        if let error = error,
           let failingUrl = error.failingUrl ?? content.urlForWebView,
           // treat debug:// URLs as valid hypertext URLs for reloading (used in UI tests to simulate connection errors)
           failingUrl.isHttp || failingUrl.isHttps || (featureFlagger.isFeatureOn(.debugURLScheme) && failingUrl.isDebugURLScheme) {

            // Use location.replace to retry the failed URL in-place without adding a back/forward
            // entry. Invoke without user gesture so the resulting navigation arrives at the policy
            // chain as user-initiated=false .other — PopupHandlingTabExtension would otherwise
            // classify a user-initiated .other as a link activation and (for pinned, cross-origin
            // navigations) cancel it.
            let script = "location.replace('\(failingUrl.absoluteString.escapedJavaScriptString())')"
            self.content = .url(failingUrl, credential: nil, source: .reload)
            if webView.evaluateJavaScriptWithoutUserGesture(script) {
                return nil
            }
            // Fall back to the legacy `javascript:` URL trampoline if the SPI is unavailable.
            if let redirectUrl = URL(string: "javascript:\(script)") {
                webView.load(URLRequest(url: redirectUrl))
            }
            return nil
        }

        self.content = content.forceReload()
        if webView.url == nil, content.displaysContentInWebView {
            // load from cache or interactionStateData when called by lazy loader
            return reloadIfNeeded(source: .lazyLoad)
        } else {
            return webView.navigator(distributedNavigationDelegate: navigationDelegate).reload(withExpectedNavigationType: .reload)
        }
    }

    func muteUnmuteTab() {
        webView.audioState.toggle()
        objectWillChange.send()

        if #available(macOS 15.4, *), let webExtensionManager = NSApp.delegateTyped.webExtensionManager {
            webExtensionManager.eventsListener.didChangeTabProperties([.muted], for: self)
        }
    }

    private enum ReloadIfNeededSource {
        case contentUpdated
        case webViewDisplayed
        case loadInBackgroundIfNeeded(shouldLoadInBackground: Bool)
        case lazyLoad
    }
    @MainActor(unsafe)
    @discardableResult
    private func reloadIfNeeded(source reloadIfNeededSource: ReloadIfNeededSource, request originalRequest: URLRequest? = nil) -> ExpectedNavigation? {
        guard let url = content.urlForWebView,
              shouldReload(url, source: reloadIfNeededSource) else { return nil }

        // An explicit request must keep its method and body instead of reloading or restoring an older navigation.
        if originalRequest == nil {
            if case .settings = content, case .settings = webView.url.flatMap({ TabContent.contentFromURL($0, source: .ui) }) {
                // replace WebView URL without adding a new history item if switching settings panes
                webView.evaluateJavaScript("location.replace('\(url.absoluteString.escapedJavaScriptString())')", in: nil, in: .defaultClient)
                return nil
            }

            if webView.url == url, webView.backForwardList.currentItem?.safeURL == url, !webView.isLoading, !content.isUserRequestedPageDownload {
                return reload()
            }
            if restoreInteractionStateIfNeeded() { return nil /* session restored */ }
        }
        invalidateInteractionStateData()

        let source = content.source
        // Pages of loaded extensions show in `webExtensionPageWebView`; `webView` loads an empty stand-in to keep the page in its history.
        // Others load here to show the error page.
        if isLoadedWebExtensionPage(url) {
            return webView.navigator(distributedNavigationDelegate: navigationDelegate)
                .loadSimulatedRequest(URLRequest(url: url), responseHTML: "", withExpectedNavigationType: source.navigationType)
        }
        if url.isFileURL {
            // WebKit won‘t load local page‘s external resouces even with `allowingReadAccessTo` provided
            // this could be fixed using a custom scheme handler loading local resources in future.
            let readAccessScopeURL = url
            return webView.navigator(distributedNavigationDelegate: navigationDelegate)
                .loadFileURL(url, allowingReadAccessTo: readAccessScopeURL, withExpectedNavigationType: source.navigationType)
        }

        var request = originalRequest ?? URLRequest(url: url, cachePolicy: content.cachePolicy)
        if originalRequest == nil, content.isUserEnteredUrl {
            request.attribution = .user
        }

        return webView.navigator(distributedNavigationDelegate: navigationDelegate)
            .load(request, withExpectedNavigationType: source.navigationType)
    }

    @MainActor
    private func shouldReload(_ url: URL, source: ReloadIfNeededSource) -> Bool {
        guard URL.addressBarURL(from: url.absoluteString) != nil
                // treat debug:// URLs as valid hypertext URLs for reloading (used in UI tests to simulate connection errors)
                || (featureFlagger.isFeatureOn(.debugURLScheme) && url.isDebugURLScheme) else { return false }

        switch source {
        // should load when Web View is displayed?
        case .webViewDisplayed:
            // yes if not loaded yet
            if webView.url == nil {
                return true
            }

            switch error {
            case .some(URLError.notConnectedToInternet),
                 .some(URLError.networkConnectionLost):
                guard !webView.isLoading else { return false }
                // reload when showing error due to connection failure
                return true
            default:
                // don‘t autoreload on other kinds of errors
                return false
            }

        // should load on Web View instantiation?
        case .loadInBackgroundIfNeeded(shouldLoadInBackground: let shouldLoadInBackground):
#if DEBUG
            // Prevent background auto-loading when running unit tests, as this can stress out the CI runner.
            guard AppVersion.runType.requiresEnvironment else { return false }
#endif
            switch content {
            case .newtab, .bookmarks, .settings:
                return webView.url == nil // navigate to empty pages loaded for duck:// urls
            default:
                return shouldLoadInBackground
            }

        // lazy loading triggered
        case .lazyLoad:
            return webView.url == nil

        // `.setContent()` called - always load
        case .contentUpdated:
            return true
        }
    }

    @MainActor
    private func isLoadedWebExtensionPage(_ url: URL) -> Bool {
        guard #available(macOS 15.4, *), url.isWebExtensionUrl else {
            return false
        }

        return webExtensionManagerProvider()?.extensionContext(for: url)?.webViewConfiguration != nil
    }

    @MainActor
    private func restoreInteractionStateIfNeeded() -> Bool {
        // only restore session from interactionStateData passed to Tab.init
        guard case .loadCachedFromTabContent(let interactionStateData) = self.interactionState else { return false }

        switch content.urlForWebView {
        case .some(let url) where url.isFileURL:
            guard !NSApp.isSandboxed || url.isWritableLocation() else { fallthrough }

            // request file system access before restoration
            webView.navigator(distributedNavigationDelegate: navigationDelegate)
                .loadFileURL(url, allowingReadAccessTo: url)?
                .overrideResponders(navigationDidFinish: { [weak self] _ in
                    self?.restoreInteractionState(with: interactionStateData)
                }, navigationDidFail: { [weak self] _, _ in
                    self?.restoreInteractionState(with: interactionStateData)
                })

        default:
            restoreInteractionState(with: interactionStateData)
        }

        invalidateInteractionStateData()

        return true
    }

    private func restoreInteractionState(with interactionStateData: Data) {
        webView.interactionState = interactionStateData
    }

    func stopLoading() {
        webView.stopLoading()
    }

    func requestFireproofToggle() {
        guard case .url(let url, _, _) = content,
              url.navigationalScheme?.isHypertextScheme == true,
              !url.isDuckPlayer,
              let host = url.host else { return }

        _ = fireproofDomains.toggle(domain: host)
    }

    /// Clears WebKit back/forward list and invalidates saved interaction state for session restoration.
    @MainActor
    func clearNavigationHistory(keepingCurrent: Bool) {
        webView.backForwardList.removeAllItems(includingCurrent: !keepingCurrent)
        invalidateInteractionStateData()

        self.history?.clearNavigationHistory(keepingCurrent: keepingCurrent)
        self.pageContext?.linkedPageDomains = []
    }

    private var webViewCancellables = Set<AnyCancellable>()
    private var emailDidSignOutCancellable: AnyCancellable?
    private var faviconCancellable: AnyCancellable?
    private var tabCrashRecoveryCancellable: AnyCancellable?
    private var autoplayCancellable: AnyCancellable?

    private func setupWebView(shouldLoadInBackground: Bool) {
        webView.navigationDelegate = navigationDelegate
        webView.uiDelegate = self
        webView.inspectorDelegate = self
        webView.contextMenuDelegate = self.contextMenuManager
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true

        permissions.webView = webView

        webViewCancellables.removeAll()

        if featureFlagger.isFeatureOn(.transparentWebViewUntilFirstPaint) {
            // WebKit paints a web view white until its page's first frame, which flashes in dark mode.
            // Turn that off before any navigation starts: once one has, WebKit keeps showing the old
            // frame and the change only lands with the new page's first paint.
            webView.setValue(false, forKey: "drawsBackground")
            // Restore the default once the page's first frame is on screen, so pages without a background of
            // their own get white early. Restoring before that frame paints white for a frame or two, and a web
            // view outside a window gets a fresh frame when it's added, so wait for that too.
            firstVisuallyNonEmptyLayoutPublisher
                .first()
                .flatMap { [weak webView] _ -> AnyPublisher<Void, Never> in
                    guard let webView else { return Empty().eraseToAnyPublisher() }
                    return webView.publisher(for: \.superview).compactMap { $0 }.first().asVoid().eraseToAnyPublisher()
                }
                .sink { [weak webView] _ in
                    webView?.doAfterNextPresentationUpdate {
                        webView?.setValue(true, forKey: "drawsBackground")
                    }
                }
                .store(in: &webViewCancellables)
        }

        webView.observe(\.superview, options: .old) { [weak self] _, change in
            // if the webView is being added to superview - reload if needed
            guard case .some(.none) = change.oldValue else { return }

            self?.reloadIfNeeded(source: .webViewDisplayed)
        }.store(in: &webViewCancellables)

        webView.publisher(for: \.url)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleUrlDidChange()
            }.store(in: &webViewCancellables)

        webView.observe(\.title) { [weak self] _, _ in
            self?.updateTitle()
        }.store(in: &webViewCancellables)

        webView.observe(\.canGoBack) { [weak self] _, _ in
            self?.updateCanGoBackForward()
        }.store(in: &webViewCancellables)

        webView.observe(\.canGoForward) { [weak self] _, _ in
            self?.updateCanGoBackForward()
        }.store(in: &webViewCancellables)

        webView.publisher(for: \.isLoading)
            .assign(to: \.isLoading, onWeaklyHeld: self)
            .store(in: &webViewCancellables)

        webView.publisher(for: \.estimatedProgress)
            .assign(to: \.loadingProgress, onWeaklyHeld: self)
            .store(in: &webViewCancellables)

        navigationDelegate.$currentNavigation.sink { [weak self] navigation in
            self?.updateCanGoBackForward(withCurrentNavigation: navigation)
        }.store(in: &webViewCancellables)

        audioStatePublisher
            .assign(to: \.audioStateTest, onWeaklyHeld: self)
            .store(in: &webViewCancellables)

        // background tab loading should start immediately
        DispatchQueue.main.async { [weak self] in
            self?.reloadIfNeeded(source: .loadInBackgroundIfNeeded(shouldLoadInBackground: shouldLoadInBackground))
        }
    }

    private func dismissPresentedAlert() {
        if let userInteractionDialog {
            switch userInteractionDialog.dialog {
            case .jsDialog: self.userInteractionDialog = nil
            default: break
            }
        }
    }

    // MARK: - Favicon

    @Published var favicon: NSImage?
}

// MARK: - Forcing Tab Crash

extension Tab {
    static let crashTabMenuOptionTitle = "Crash Tab"
    static let crashTabMenuOptionTitleMultipleTimes = "Crash Tab Multiple Times in a Row"

    private enum Selector {
        static let killWebContentProcessAndResetState = NSSelectorFromString("_killWebContentProcessAndResetState")
    }

    var canKillWebContentProcess: Bool {
        featureFlagger.isFeatureOn(.tabCrashDebugging)
    }

    func killWebContentProcess() {
        if webView.responds(to: Selector.killWebContentProcessAndResetState) {
            webView.perform(Selector.killWebContentProcessAndResetState)
        }
    }

    func killWebContentProcessMultipleTimes() {
        if webView.responds(to: Selector.killWebContentProcessAndResetState) {
            Task { @MainActor [weak self] in
                for _ in 0..<50 {
                    guard let self else { return }
                    self.webView.perform(Selector.killWebContentProcessAndResetState)
                    try await Task.sleep(nanoseconds: 20 * NSEC_PER_MSEC)
                }
            }
        }
    }
}

// MARK: - Autoplay

private extension Tab {

    func refreshAutoplayState(videoPlaybackDetected: Bool, videoAutoplayDetected: Bool) {
        let isEligible = content.urlForWebView?.isHttpOrHttps == true

        // Please do note that both conditions (`PlaybackDetected` + `AutoplayDetected`) may not necessarily be both true simultaneously
        // Our Autoplay Policy may prevent Playback, but we might detect Videos with Autoplay.
        //
        mustDisplayAutoplayPolicy = isEligible && (videoPlaybackDetected || videoAutoplayDetected)
        detectedVideoAutoplay = isEligible && videoAutoplayDetected
    }
}

// MARK: -

extension Tab: UserContentControllerDelegate {

    @MainActor
    func userContentController(_ userContentController: UserContentController, didInstallContentRuleLists contentRuleLists: [String: WKContentRuleList], userScripts: UserScriptsProvider, updateEvent: ContentBlockerRulesManager.UpdateEvent) {
        Logger.contentBlocking.info("didInstallContentRuleLists")
        guard let userScripts = userScripts as? UserScripts else { fatalError("Unexpected UserScripts") }

        userScripts.pageObserverScript.delegate = self
        userScripts.serpSettingsUserScript?.delegate = self
        userScripts.serpSettingsUserScript?.webView = self.webView
        specialPagesUserScript = nil
    }

}

extension Tab: PageObserverUserScriptDelegate {

    @MainActor
    func pageDOMLoaded() {
        loadedPageDOMPublisher.send()
        delegate?.tabPageDOMLoaded(self)
    }

}

extension Tab: SERPSettingsUserScriptDelegate {

    func serpSettingsUserScriptDidRequestToCloseTab(_ userScript: SERPSettingsUserScript) {
        delegate?.closeTab(self)
    }

    @MainActor
    func serpSettingsUserScriptDidRequestToOpenAIFeaturesSettings(_ userScript: SERPSettingsUserScript) {
        PixelKit.fire(GeneralPixel.openDuckAIButtonClick, frequency: .dailyAndStandard)
        guard let tabCollection = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel
        else {
            assertionFailure("could not access shared tabCollectionViewModel")
            return
        }

        tabCollection.appendNewTab(with: .settings(pane: .aiChat), selected: true)
    }
}

extension Tab/*: NavigationResponder*/ { // to be moved to Tab+Navigation.swift

    @MainActor
    func didReceive(_ challenge: URLAuthenticationChallenge, for navigation: Navigation?) async -> AuthChallengeDisposition? {
        let supportedMethods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard supportedMethods.contains(challenge.protectionSpace.authenticationMethod) else { return nil }

        // send this event only when we're interrupting loading and showing extra UI to the user
        webViewDidReceiveUserInteractiveChallengePublisher.send()

        // when navigating to a URL with basic auth username/password, cache it and redirect to a trimmed URL
        if case .url(let url, credential: .some(let credential), source: let source) = content,
           url.matches(challenge.protectionSpace),
           challenge.previousFailureCount == 0 {

            self.content = .url(url, source: source)
            return .credential(credential)
        }

        let (request, future) = BasicAuthDialogRequest.future(with: challenge.protectionSpace)
        self.userInteractionDialog = UserDialog(sender: .page(domain: challenge.protectionSpace.host), dialog: .basicAuthenticationChallenge(request))
        do {
            disableLongDecisionMakingChecks()
            defer {
                enableLongDecisionMakingChecks()
            }

            return try await future.get()
        } catch {
            return .cancel
        }
    }

    func didReceiveRedirect(_ navigationAction: NavigationAction, for navigation: Navigation) {
        webViewDidReceiveRedirectPublisher.send()
    }

    @MainActor
    func didCommit(_ navigation: Navigation) {
        let securityOrigin = if !navigation.url.securityOrigin.isEmpty {
            navigation.url.securityOrigin
        } else {
            navigation.navigationAction.sourceFrame.securityOrigin
        }
        if !securityOrigin.isEmpty || self.hasCommittedContent {
            // don't reset the initially passed parent tab SecurityOrigin to an empty one for "about:blank" page
            self.securityOrigin = securityOrigin
        }

        hasCommittedContent = true
    }

    @MainActor
    func decidePolicy(for navigationAction: NavigationAction, preferences: inout NavigationPreferences) async -> NavigationActionPolicy? {
        // allow local file navigations
        if navigationAction.url.isFileURL || navigationAction.url == .blankPage { return .allow }

        // when navigating to a URL with basic auth username/password, cache it and redirect to a trimmed URL
        if let mainFrame = navigationAction.mainFrameTarget,
           let credential = navigationAction.url.basicAuthCredential {

            return .redirect(mainFrame) { navigator in
                var request = navigationAction.request
                // credential is removed from the URL and set to TabContent to be used on next Challenge
                self.content = .url(navigationAction.url.removingBasicAuthCredential(), credential: credential, source: .webViewUpdated)
                // reload URL without credentialss
                request.url = self.content.urlForWebView!
                navigator.load(request)
            }
        }

        if navigationAction.isForMainFrame {
            let userAgent = UserAgent.for(navigationAction.url)
            if case .redirect(.server) = navigationAction.navigationType,
               featureFlagger.isFeatureOn(.userAgentRedirectReissue),
               // reissuing a back or forward navigation would drop the forward history
               navigationAction.redirectHistory?.first?.navigationType.isBackForward != true,
               let mainFrame = navigationAction.mainFrameTarget,
               let request = UserAgentRedirectPolicy.requestToReissue(for: navigationAction.request,
                                                                      currentUserAgent: webView.customUserAgent,
                                                                      newUserAgent: userAgent,
                                                                      previousReissues: navigationAction.developerRedirectCount) {
                return .redirect(mainFrame) { $0.load(request) }
            }
            preferences.userAgent = userAgent
        }
        guard navigationAction.url.scheme != nil else { return .allow }

        if navigationAction.url.isDuckDuckGoSearch && !navigationAction.url.isDuckAIURL {
            NotificationCenter.default.post(name: .userDidPerformDDGSearch, object: self)
        }

        return .next
    }

    @MainActor
    func willStart(_ navigation: Navigation) {
#if DEBUG
        // prevent real navigation actions when running Unit Tests
        if [.unitTests, .integrationTests].contains(AppVersion.runType),
           [.http, .https].contains(navigation.url.navigationalScheme),
           self.webView.configuration.urlSchemeHandler(forURLScheme: navigation.url.scheme!) == nil {
            fatalError("The test is causing a real navigation action to \(navigation.url.absoluteString)")
        }
#endif

        if error != nil { error = nil }

        /*
         From a certain point, WebKit no longer supports loading any URL with the "about:" scheme, except for "about:blank".
         Although "about:" requests are approved without waiting for the `decidePolicyForNavigationAction:` decision, we will only receive the `willBegin` delegate call.
         If we receive an "about:" request pointing to an internal page like "about:preferences" or others, we should redirect to a "duck://" address by directly setting the Tab Content.
         Other "about:" URLs will fail to load and display an error page.
         */
        if navigation.url.navigationalScheme == .about, navigation.url != .blankPage {
            let tabContent = TabContent.contentFromURL(navigation.url, source: .webViewUpdated)
            guard case .url = tabContent else {
                setContent(tabContent)
                return
            }
        }

        delegate?.tabWillStartNavigation(self, isUserInitiated: navigation.navigationAction.isUserInitiated)
    }

    @MainActor
    func decidePolicy(for navigationResponse: NavigationResponse) async -> NavigationResponsePolicy? {
        internalUserDecider?.markUserAsInternalIfNeeded(forUrl: webView.url,
                                                        response: navigationResponse.response as? HTTPURLResponse)

        return .next
    }

    @MainActor
    func didStart(_ navigation: Navigation) {
        delegate?.tabDidStartNavigation(self)
        permissions.tabDidStartNavigation()
        userInteractionDialog = nil

        // Unnecessary assignment triggers publishing
        if error != nil,
           navigation.navigationAction.navigationType != .alternateHtmlLoad { // error page navigation
            error = nil
        }

        invalidateInteractionStateData()
    }

    @MainActor
    func navigationDidFinish(_ navigation: Navigation) {
        invalidateInteractionStateData()
        statisticsLoader?.refreshRetentionAtbOnNavigation(isSearch: navigation.url.isDuckDuckGoSearch,
                                                          isDuckAI: navigation.url.isDuckAIURL)
        if !navigation.url.isDuckDuckGoSearch {
            onboardingPixelReporter.measureSiteVisited()
        }
        navigationDidEndPublisher.send(self)
    }

    @MainActor
    func navigation(_ navigation: Navigation, didSameDocumentNavigationOf navigationType: WKSameDocumentNavigationType) {
        guard navigation.isCurrent else { return }

        invalidateInteractionStateData()
        webViewDidPerformSameDocumentNavigationPublisher.send()
    }

    @MainActor
    func navigation(_ navigation: Navigation, didFailWith error: WKError) {
        guard !error.isWebContentProcessTerminated else {
            return
        }
        let url = error.failingUrl ?? navigation.url
        guard navigation.isCurrent else { return }
        invalidateInteractionStateData()

        guard !error.isNavigationCancelled, /* user stopped loading */
              !error.isFrameLoadInterrupted /* navigation cancelled by a Navigation Responder or Content Blocker */ else {
            // Update tab content to the current URL to avoid race conditions with
            // WebView.url publisher that may cause `reloadIfNeeded` to reload the same URL again.
            handleUrlDidChange()
            return
        }

        // don‘t show an error page if the error was already handled
        // (by SearchNonexistentDomainNavigationResponder) or another navigation was triggered by `setContent`.
        // When comparing URL, also try removing text fragment, because WebKit may drop it from the URL on failed loads.
        guard self.content.urlForWebView == url || self.content.urlForWebView?.removingTextFragment() == url
                || self.content == .none /* when navigation fails instantly we may have no content set yet */
                // navigation failure with MaliciousSiteError is achieved by redirecting to a special token-protected
                // duck://error?.. URL performed in SpecialErrorPageTabExtension.swift
                || error as NSError is MaliciousSiteError else { return }

        // `webView` can't load a loaded extension's page for real (on reload or uncached history): restore its stand-in.
        guard !isLoadedWebExtensionPage(url) else {
            webView.loadAlternateHTML("", baseURL: url, forUnreachableURL: url)
            return
        }

        self.error = error

        // when already displaying the error page and reload navigation fails again: don‘t navigate, just update page HTML
        let shouldPerformAlternateNavigation = navigation.url != webView.url || navigation.navigationAction.targetFrame?.url != .error
        loadErrorHTML(error, header: UserText.errorPageHeader, forUnreachableURL: url, alternate: shouldPerformAlternateNavigation)
    }

    @MainActor
    private func loadErrorHTML(_ error: WKError, header: String, forUnreachableURL url: URL, alternate: Bool) {
        let offersGames = featureFlagger.isFeatureOn(.offlineGames)
        let html = ErrorPageHTMLFactory.html(for: error, header: header, themeName: themeManager.theme.name, offersGames: offersGames)

        // Fire error page shown pixel when error page is actually loaded
        if error.code == WKError.Code.webContentProcessTerminated {
            PixelKit.fire(ErrorPagePixel.errorPageShownWebkitTermination, frequency: .dailyAndStandard)
        } else {
            PixelKit.fire(ErrorPagePixel.errorPageShownOther(error: error), frequency: .dailyAndStandard)
        }

        if alternate {
            webView.loadAlternateHTML(html, baseURL: .error, forUnreachableURL: url)
        } else {
            // this should be updated using an error page update script call when (if) we have a dynamic error page content implemented
            webView.setDocumentHtml(html)
        }
    }

    @MainActor
    private func refreshErrorHTMLIfNeeded(themeName: ThemeName) {
        // No need to reload the HTML for `Special Errors` as `SpecialErrorPageUserScript` will relay an `onThemeUpdate` JS message
        guard let error, error.requiresSpecialErrorHTMLPage == false else {
            return
        }

        let processDidCrash = error.userInfo[WKProcessTerminationReason.userInfoKey] != nil
        let header = processDidCrash ? UserText.webProcessCrashPageHeader : UserText.errorPageHeader
        let html = ErrorPageHTMLFactory.html(for: error, header: header, themeName: themeName,
                                             offersGames: featureFlagger.isFeatureOn(.offlineGames))

        webView.setDocumentHtml(html)
    }

    func renderingProgressDidChange(progressEvents: UInt) {
        if progressEvents & _WKRenderingProgressEvents.firstVisuallyNonEmptyLayout.rawValue != 0 {
            firstVisuallyNonEmptyLayoutPublisher.send()
        }
        // Emit only after first paint event, when the white background content is not visible anymore
        if progressEvents >= _WKRenderingProgressEvents.firstVisuallyNonEmptyLayout.rawValue {
            webViewRenderingProgressDidChangePublisher.send()
        }
    }

    /// Factory method to create a child Tab
    @MainActor
    func createChildTab(with configuration: WKWebViewConfiguration?,
                        securityOrigin: SecurityOrigin?,
                        of kind: NewWindowPolicy) -> Tab? {

        let tab = Tab(content: .none,
                      webViewConfiguration: configuration,
                      parentTab: self,
                      securityOrigin: securityOrigin,
                      burnerMode: burnerMode,
                      canBeClosedWithBack: kind.isSelectedTab,
                      webViewSize: webView.superview?.bounds.size ?? .zero)
        return tab
    }

}

extension Tab: TabDataClearing {
    @MainActor
    func prepareForDataClearing(caller: TabCleanupPreparer) {
        webViewCancellables.removeAll()

        self.stopAllMediaAndLoading()
        (webView.configuration.userContentController as? UserContentController)?.cleanUpBeforeClosing()

        webView.navigationDelegate = caller
        webView.load(URLRequest(url: .blankPage))
    }
}

// MARK: - Tab Suspension

extension Tab {

    /// Creates an UnloadedTab to hold the slot. Because it never navigates,
    /// no web content process is spawned. The old Tab (and its WKWebView) is released
    /// when replaceTab assigns the new one, letting the OS reclaim the process memory.
    func makeSuspendedTab() -> UnloadedTab {
        let unloadedTab = UnloadedTab(from: self.makeRestorationData(), isFromSessionRestore: false)
        unloadedTab.isSuspended = true

        if let snapshotsExtension = self.tabSnapshots {
            snapshotsExtension.shouldClearSnapshotOnDeinit = false
        }

        return unloadedTab
    }
}

// "protected" properties meant to access otherwise private properties from Tab extensions
extension Tab {

    static var objcDelegateKeyPath: String { #keyPath(objcDelegate) }
    @objc private var objcDelegate: Any? { delegate }

}

private extension WKWebView {

    /// Runs `block` once WebKit has put the web view's next frame on screen, or right away without the SPI.
    func doAfterNextPresentationUpdate(_ block: @escaping () -> Void) {
        let selector = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard responds(to: selector) else {
            block()
            return
        }
        let objcBlock: @convention(block) () -> Void = block
        perform(selector, with: objcBlock)
    }
}
