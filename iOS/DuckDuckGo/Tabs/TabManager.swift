//
//  TabManager.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import Common
import FoundationExtensions
import Core
import FaviconCache
import DDGSync
import EventHub
import FeatureFlags_iOS
import WebKit
import BrowserServicesKit
import Persistence
import History
import Subscription
import os.log
import AIChat
import Combine
import PrivacyConfig
import SitePermissions
import WebExtensions
import PixelKit
import WebPageTranslation

protocol TabManaging {
    @MainActor var browserToolsService: AIChatBrowserToolsService { get }
    var currentTabsModel: TabsModelManaging { get }
    var allTabsModel: TabsModelReading { get }
    var currentBrowsingMode: BrowsingMode { get }
    func tabsModel(for mode: BrowsingMode) -> TabsModelManaging
    @MainActor func prepareAllTabsExceptCurrentForDataClearing(browsingMode: BrowsingMode?)
    @MainActor func prepareCurrentTabForDataClearing(browsingMode: BrowsingMode?)
    @MainActor func removeAll(browsingMode: BrowsingMode?) -> Result<Void, Error>
    @MainActor func viewModelForCurrentTab() -> TabViewModel?
    @MainActor func prepareTab(_ tab: Tab)
    @MainActor func isCurrentTab(_ tab: Tab) -> Bool
    @MainActor func closeTab(_ tab: Tab,
                             shouldCreateEmptyTabAtSamePosition: Bool,
                             clearTabHistory: Bool)
    func controller(for tab: Tab) -> TabViewController?
    /// Closes the tab and navigates to homepage reusing an existing homepage or creating a new one
    @MainActor func closeTabAndNavigateToHomepage(_ tab: Tab, clearTabHistory: Bool)
    @MainActor func closeTabAndOpenNewChat(_ tab: Tab, clearTabHistory: Bool)
    @MainActor func setBrowsingMode(_ mode: BrowsingMode, source: FireModeSwitchSource)
}

enum FireModeSwitchSource: String {
    case tabSelection = "tab_selection"
    case longPressTabsIcon = "long_press_tabs_icon"
    case longPressLink = "long_press_link"
    case tabSwitcherLongPress = "tab_switcher_long_press"
    case keyCommand = "key_command"
    case aiChatHeaderPlusMenu = "ai_chat_header_plus_menu"
    case recentChatsWidget = "recent_chats_widget"
}

enum TabControllerCacheEvictionReason: Equatable {
    case webContentProcessTermination
    case memoryWarning
    case lruCapacity
}

/// Receives lifecycle events for TabViewController instances managed by TabManager.
@MainActor
protocol TabControllerCacheDelegate: AnyObject {
    /// Called when a new TabViewController has been created and added to the cache for the first time.
    func tabManager(_ tabManager: TabManager, didCreateController controller: TabViewController)
    func tabManager(_ tabManager: TabManager,
                    didEvictController controller: TabViewController,
                    reason: TabControllerCacheEvictionReason)
}

@MainActor
protocol TabManagerFireModeDelegate: AnyObject {
    func tabManagerDidCloseLastFireTab()
}

protocol TrackerAnimationSuppressing {
    @MainActor func markTabAsExternalLaunch(_ tab: Tab)
    @MainActor func clearExternalLaunchFlags()
    @MainActor func setSuppressTrackerAnimationOnFirstLoad(for tab: Tab, shouldSuppress: Bool)
    @MainActor func applyTrackerAnimationSuppressionBasedOnLaunchSource()
}

class TabManager: TabManaging, TrackerAnimationSuppressing {

    private struct LongPressLinkAttachment {
        let id: UUID
        let mode: BrowsingMode
        let page: TabViewController?
        let task: Task<Void, Never>

        @MainActor
        func cancel(keeping reusedPage: TabViewController? = nil) {
            task.cancel()
            if let page, page !== reusedPage {
                page.prepareForDataClearing()
            }
        }
    }

    private let tabsModelProvider: TabsModelProviding
    private var fireModeCapability: FireModeCapable {
        FireModeCapability.create()
    }
    private var _currentBrowsingMode: BrowsingMode = .normal
    var currentBrowsingMode: BrowsingMode {
        guard fireModeCapability.isFireModeEnabled else {
            return .normal
        }
        return _currentBrowsingMode
    }
    
    var currentTabsModel: TabsModelManaging {
        switch currentBrowsingMode {
        case .fire:
            return tabsModelProvider.fireModeTabsModel
        case .normal:
            return tabsModelProvider.normalTabsModel
        }
    }
    
    var normalTabsModel: TabsModelManaging {
        tabsModelProvider.normalTabsModel
    }

    var fireModeTabsModel: TabsModelManaging {
        tabsModelProvider.fireModeTabsModel
    }
    
    var allTabsModel: TabsModelReading {
        tabsModelProvider.aggregateTabsModel
    }
    
    private var tabControllerCache = [TabViewController]()
    private var tabAttachmentReservations: [ObjectIdentifier: Set<UUID>] = [:]
    @MainActor private var longPressLinkAttachments: [ObjectIdentifier: LongPressLinkAttachment] = [:]
    /// Page-opened tabs added in the background: their web view already belongs to the page, so they can't be rebuilt.
    private var tabsAwaitingFirstSelection: Set<ObjectIdentifier> = []
    private let tabAttachmentControllerChanges = PassthroughSubject<Void, Never>()

    weak var cacheDelegate: (any TabControllerCacheDelegate)?

    private let privacyConfigurationManager: PrivacyConfigurationManaging
    private let bookmarksDatabase: CoreDataDatabase
    private let historyManager: HistoryManaging
    private let syncService: DDGSyncing
    private let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    private let contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>
    private var previewsSource: TabPreviewsSource
    private let interactionStateSource: TabInteractionStateSource?
    private var subscriptionDataReporter: SubscriptionDataReporting
    private let contextualOnboardingPresenter: ContextualOnboardingPresenting
    private let contextualOnboardingLogic: ContextualOnboardingLogic
    private let onboardingPixelReporter: OnboardingPixelReporting
    private let featureFlagger: FeatureFlagger
    private let downloadMetadataStore: DownloadMetadataStore?
    private let isFloatingUIFeatureEnabledForCurrentLaunch: Bool
    private let clearAppSwitcherSnapshots: @MainActor () async -> Void
    private let pageTranslationOfferProvider: PageTranslationOfferProvider?
    private let pageTranslator: PageTranslating?
    private let tabTerminationErrorPageDetector: any TabTerminationErrorPageDetecting
    private let tabEvictionSettings: TabEvictionSettings
    private let applicationState: @MainActor () -> UIApplication.State
    private let isPad: Bool
    private let contentScopeExperimentManager: ContentScopeExperimentsManaging
    private let textZoomCoordinatorProvider: TextZoomCoordinatorProviding
    private let autoconsentManagementProvider: AutoconsentManagementProviding
    private let fireproofing: Fireproofing
    private let favicons: FaviconManaging
    private let websiteDataManager: WebsiteDataManaging
    private let appSettings: AppSettings
    private let autoplaySettings: AutoplaySettings
    private let maliciousSiteProtectionManager: MaliciousSiteProtectionManaging
    private let maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging
    private let featureDiscovery: FeatureDiscovery
    private let keyValueStore: ThrowingKeyValueStoring
    private let daxDialogsManager: DaxDialogsManaging
    private let aiChatSettings: AIChatSettingsProvider
    private let productSurfaceTelemetry: ProductSurfaceTelemetry
    private let sharedSecureVault: (any AutofillSecureVault)?
    private let privacyStats: PrivacyStatsProviding
    private let voiceSearchHelper: VoiceSearchHelperProtocol
    private var webExtensionManager: WebExtensionManaging?
    private var webExtensionInitialLoadWaiterProvider: @MainActor () -> WebExtensionInitialLoadWaiter? = { nil }
    private let launchSourceManager: LaunchSourceManaging
    private let darkReaderFeatureSettings: DarkReaderFeatureSettings
    private let toggleModeStorage: ToggleModeStoring
    private let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    private let duckAiFireModeStorageHandler: DuckAiNativeStorageHandling?
    private let usageContextProvider: UsageContextProviding
    private weak var controllerPendingTerminationRecovery: TabViewController?
    let isSitePermissionsEnabled: Bool
    let sitePermissionsPixelHandler = SitePermissionsPixelHandler()

    @MainActor private(set) lazy var browserToolsService = AIChatBrowserToolsService(
        featureFlagger: featureFlagger,
        historyManager: historyManager,
        downloadMetadataStore: downloadMetadataStore,
        bookmarksDatabase: bookmarksDatabase,
        bookmarksDidChange: { [syncService] in syncService.scheduler.notifyDataChanged() },
        sitePermissionsStore: sitePermissionsStore,
        openBrowserAccessSettings: { [weak self] ownerTabID in
            self?.delegate?.tabDidRequestSettingsToBrowserAccess(from: ownerTabID) ?? true
        }
    )

    @MainActor
    lazy var sitePermissionsStore = SitePermissionsStore(storage: UserDefaults.app.keyedStoring())

    @MainActor
    lazy var sitePermissionsFavicons = SitePermissionsFaviconStore(
        store: sitePermissionsStore,
        isEnabled: isSitePermissionsEnabled
    )

    @MainActor
    var isSitePermissionAuthorizationInProgress: Bool {
        isSitePermissionsEnabled && sitePermissionsDependencies.systemPermissionClient.isAuthorizationRequestInProgress
    }

    @MainActor
    private lazy var sitePermissionsDependencies = SitePermissionsDependencies(
        store: sitePermissionsStore,
        systemPermissionClient: SystemPermissionClient(),
        eventHandler: { [sitePermissionsPixelHandler] event in
            sitePermissionsPixelHandler.fire(event)
        },
        revokePermissionsInOtherTabs: { [weak self] site, permissionTypes, sourceTabID in
            self?.revokeSitePermissions(permissionTypes, for: site, excluding: sourceTabID)
        }
    )

    // Save debouncing. Fires after `saveDebounceInterval` of quiet, or `saveMaxWait` since
    // the first call in the burst (whichever comes first) so sustained activity cannot push
    // the save out indefinitely.
    private static let saveDebounceInterval: DispatchTimeInterval = .milliseconds(300)
    private static let saveMaxWait: DispatchTimeInterval = .seconds(1)
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var pendingSaveBurstDeadline: DispatchTime?

    /// Single app-lifetime instance shared across all tabs, MainViewController, and SettingsViewModel.
    let adBlockingAvailability: AdBlockingAvailabilityProviding

    /// Single app-lifetime instance, handed to every tab so it can report its own web and navigation events.
    let eventHub: EventHubManaging

    weak var delegate: TabDelegate?
    weak var aiChatContentDelegate: AIChatContentHandlingDelegate?
    weak var fireModeDelegate: TabManagerFireModeDelegate?

    @UserDefaultsWrapper(key: .faviconTabsCacheNeedsCleanup, defaultValue: true)
    var tabsCacheNeedsCleanup: Bool

    @MainActor
    init(tabsModelProvider: TabsModelProviding,
         previewsSource: TabPreviewsSource,
         interactionStateSource: TabInteractionStateSource?,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         bookmarksDatabase: CoreDataDatabase,
         historyManager: HistoryManaging,
         syncService: DDGSyncing,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
         subscriptionDataReporter: SubscriptionDataReporting,
         contextualOnboardingPresenter: ContextualOnboardingPresenting,
         contextualOnboardingLogic: ContextualOnboardingLogic,
         onboardingPixelReporter: OnboardingPixelReporting,
         featureFlagger: FeatureFlagger,
         downloadMetadataStore: DownloadMetadataStore? = nil,
         isFloatingUIFeatureEnabledForCurrentLaunch: Bool? = nil,
         sitePermissionsEnabled: Bool = AppDependencyProvider.shared.isSitePermissionsEnabled,
         contentScopeExperimentManager: ContentScopeExperimentsManaging,
         appSettings: AppSettings,
         autoplaySettings: AutoplaySettings = DefaultAutoplaySettings(),
         textZoomCoordinatorProvider: TextZoomCoordinatorProviding,
         autoconsentManagementProvider: AutoconsentManagementProviding,
         websiteDataManager: WebsiteDataManaging,
         fireproofing: Fireproofing,
         favicons: FaviconManaging,
         maliciousSiteProtectionManager: MaliciousSiteProtectionManaging,
         maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging,
         featureDiscovery: FeatureDiscovery,
         keyValueStore: ThrowingKeyValueStoring,
         daxDialogsManager: DaxDialogsManaging,
         aiChatSettings: AIChatSettingsProvider,
         productSurfaceTelemetry: ProductSurfaceTelemetry,
         sharedSecureVault: (any AutofillSecureVault)? = nil,
         privacyStats: PrivacyStatsProviding,
         voiceSearchHelper: VoiceSearchHelperProtocol,
         launchSourceManager: LaunchSourceManaging,
         darkReaderFeatureSettings: DarkReaderFeatureSettings,
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
         usageContextProvider: UsageContextProviding,
         toggleModeStorage: ToggleModeStoring = ToggleModeStorage(),
         adBlockingAvailability: AdBlockingAvailabilityProviding,
         eventHub: EventHubManaging,
         tabTerminationErrorPageDetector: (any TabTerminationErrorPageDetecting)? = nil,
         applicationState: (@MainActor () -> UIApplication.State)? = nil,
         isPad: Bool? = nil,
         pageTranslationOfferProvider: PageTranslationOfferProvider? = nil,
         pageTranslator: PageTranslating? = nil,
         clearAppSwitcherSnapshots: @escaping @MainActor () async -> Void = {
             await AppSwitcherSnapshotCleaner().clearSnapshots()
         }
    ) {
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.duckAiFireModeStorageHandler = duckAiFireModeStorageHandler
        self.usageContextProvider = usageContextProvider
        self.tabsModelProvider = tabsModelProvider
        self.previewsSource = previewsSource
        self.interactionStateSource = interactionStateSource
        self.privacyConfigurationManager = privacyConfigurationManager
        self.bookmarksDatabase = bookmarksDatabase
        self.historyManager = historyManager
        self.syncService = syncService
        self.userScriptsDependencies = userScriptsDependencies
        self.contentBlockingAssetsPublisher = contentBlockingAssetsPublisher
        self.subscriptionDataReporter = subscriptionDataReporter
        self.contextualOnboardingPresenter = contextualOnboardingPresenter
        self.contextualOnboardingLogic = contextualOnboardingLogic
        self.onboardingPixelReporter = onboardingPixelReporter
        self.featureFlagger = featureFlagger
        self.downloadMetadataStore = downloadMetadataStore
        self.isFloatingUIFeatureEnabledForCurrentLaunch = isFloatingUIFeatureEnabledForCurrentLaunch
            ?? featureFlagger.isFloatingUIFeatureEnabled()
        self.isSitePermissionsEnabled = sitePermissionsEnabled
        self.clearAppSwitcherSnapshots = clearAppSwitcherSnapshots
        self.pageTranslationOfferProvider = pageTranslationOfferProvider
        self.pageTranslator = pageTranslator
        self.tabEvictionSettings = TabEvictionSettings(privacyConfigurationManager: privacyConfigurationManager)
        self.tabTerminationErrorPageDetector = tabTerminationErrorPageDetector ?? TabTerminationErrorPageDetector(
            privacyConfigurationManager: privacyConfigurationManager,
            isReducedReloadEnabled: { featureFlagger.isFeatureOn(.tabTerminationReducedReload) })
        self.applicationState = applicationState ?? { UIApplication.shared.applicationState }
        self.isPad = isPad ?? (UIDevice.current.userInterfaceIdiom == .pad)
        self.contentScopeExperimentManager = contentScopeExperimentManager
        self.appSettings = appSettings
        self.autoplaySettings = autoplaySettings
        self.textZoomCoordinatorProvider = textZoomCoordinatorProvider
        self.autoconsentManagementProvider = autoconsentManagementProvider
        self.websiteDataManager = websiteDataManager
        self.fireproofing = fireproofing
        self.favicons = favicons
        self.maliciousSiteProtectionManager = maliciousSiteProtectionManager
        self.maliciousSiteProtectionPreferencesManager = maliciousSiteProtectionPreferencesManager
        self.featureDiscovery = featureDiscovery
        self.keyValueStore = keyValueStore
        self.daxDialogsManager = daxDialogsManager
        self.aiChatSettings = aiChatSettings
        self.productSurfaceTelemetry = productSurfaceTelemetry
        self.sharedSecureVault = sharedSecureVault
        self.privacyStats = privacyStats
        self.voiceSearchHelper = voiceSearchHelper
        self.launchSourceManager = launchSourceManager
        self.toggleModeStorage = toggleModeStorage
        self.darkReaderFeatureSettings = darkReaderFeatureSettings
        self.adBlockingAvailability = adBlockingAvailability
        self.eventHub = eventHub
        registerForNotifications()
        AppDependencyProvider.shared.internalFeedbackTabCountProvider.counter = self
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }


    func setWebExtensionManager(_ manager: WebExtensionManaging?) {
        self.webExtensionManager = manager
    }

    func setWebExtensionInitialLoadWaiterProvider(_ provider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter?) {
        webExtensionInitialLoadWaiterProvider = provider
    }
    
    @MainActor
    func setBrowsingMode(_ mode: BrowsingMode, source: FireModeSwitchSource) {
        guard mode != currentBrowsingMode else {
            return
        }
        _currentBrowsingMode = mode
        PixelKit.fire(Pixel.Event.browsingModeSwitched, options: .parameters([
            PixelParameters.browsingMode: mode.pixelParamValue,
            PixelParameters.source: source.rawValue
        ]))
    }

    func tabsModel(for mode: BrowsingMode) -> TabsModelManaging {
        switch mode {
        case .fire: return tabsModelProvider.fireModeTabsModel
        case .normal: return tabsModelProvider.normalTabsModel
        }
    }

    @MainActor
    func makeBrowserToolScope(for owner: Tab) -> BrowserToolScope? {
        let mode = owner.mode
        let ownerModel = tabsModel(for: mode)
        guard ownerModel.indexOf(tab: owner) != nil else { return nil }
        return BrowserToolScope(owner: owner, source: makeTabAttachmentSource(for: owner), selectedTabID: { [weak self] in
            self?.tabsModel(for: mode).currentTab?.uid
        }, selectTab: { [weak self] target in
            guard let self, self.currentBrowsingMode == .normal, target.mode == .normal,
                  self.tabsModel(for: .normal).tabs.contains(where: { $0 === target }),
                  let mainController = self.delegate as? MainViewController else { return false }
            mainController.selectTab(target)
            return self.currentTabsModel.currentTab === target
        }, openTab: { [weak self, weak owner] url in
            guard let self, let owner, owner.mode == .normal, self.currentBrowsingMode == .normal else { return nil }
            let ownerModel = self.tabsModel(for: owner.mode)
            guard ownerModel.indexOf(tab: owner) != nil else { return nil }

            let controller = self.add(url: url, inBackground: true, inheritedAttribution: nil, in: ownerModel)
            let tab = controller.tabModel
            guard ownerModel.indexOf(tab: tab) != nil else { return nil }
            (self.delegate as? MainViewController)?.refreshTabsAfterBrowserToolOpen()
            return tab.uid
        }, resolveTabsToClose: { [weak self, weak owner] requestedIDs in
            guard let self, let owner, owner.mode == .normal,
                  self.currentBrowsingMode == .normal, self.normalTabsModel === ownerModel,
                  ownerModel.indexOf(tab: owner) != nil else {
                return .failure(.unavailable)
            }

            let tabs = requestedIDs.compactMap { id in
                ownerModel.tabs.first { $0.uid == id && Self.isEligibleForBrowserToolClose($0) }
            }
            guard tabs.count == requestedIDs.count else { return .failure(.notFound) }

            guard let mainController = self.delegate as? MainViewController else { return .failure(.unavailable) }
            return .success(CloseTabsBrowserTool.PreparedBatch(ids: tabs.map(\.uid)) {
                mainController.closeTabs(tabs, in: ownerModel) { tab in
                    self.currentBrowsingMode == .normal && self.normalTabsModel === ownerModel &&
                        owner.mode == .normal && ownerModel.indexOf(tab: owner) != nil &&
                        ownerModel.indexOf(tab: tab) != nil && Self.isEligibleForBrowserToolClose(tab)
                }
            })
        })
    }

    private static func isEligibleForBrowserToolClose(_ tab: Tab) -> Bool {
        guard tab.mode == .normal, let url = tab.link?.url, let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && !url.isDuckAIURL
    }

    @MainActor
    func startLongPressLinkAttachment(from source: Tab,
                                      page: TabViewController?,
                                      operation: @escaping @MainActor () async -> Void) {
        let sourceID = ObjectIdentifier(source)
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                if self?.longPressLinkAttachments[sourceID]?.id == id {
                    self?.longPressLinkAttachments[sourceID] = nil
                }
            }
            guard !Task.isCancelled else { return }
            await operation()
        }
        let attachment = LongPressLinkAttachment(id: id, mode: source.mode, page: page, task: task)
        longPressLinkAttachments.updateValue(attachment, forKey: sourceID)?.cancel(keeping: page)
    }

    @MainActor
    func makeTabAttachmentSource(for tab: Tab) -> MultiTabAttachmentSource {
        let mode = tab.mode
        return MultiTabAttachmentSource(currentTabID: tab.uid, mode: mode, tabsProvider: { [weak self] in
            self?.tabsModel(for: mode).tabs ?? []
        }, tabsPublisher: tabsModel(for: mode).tabsPublisher, pageProvider: { [weak self] tab in
            self?.tabAttachmentPage(for: tab)
        }, acquirePage: { [weak self] tab in
            self?.acquireTabAttachmentPage(for: tab, mode: mode)
        })
    }

    @MainActor
    private func tabAttachmentPage(for tab: Tab) -> MultiTabAttachmentPage? {
        guard let controller = controller(for: tab), let page = controller.makeMultiTabAttachmentPage() else { return nil }
        return MultiTabAttachmentPage(state: { [weak self, weak controller] in
            guard let controller, self?.controller(for: tab) === controller else { return nil }
            return page.state()
        }, changes: page.changes.merge(with: tabAttachmentControllerChanges).eraseToAnyPublisher(),
        collect: page.collect, loadIfNeeded: page.loadIfNeeded, processTerminations: page.processTerminations)
    }

    @MainActor
    private func acquireTabAttachmentPage(for tab: Tab, mode: BrowsingMode) -> MultiTabAttachmentPage.Reservation? {
        guard tab.mode == mode, tabsModel(for: mode).tabs.contains(where: { $0 === tab }),
              let url = tab.link?.url, !AIChatTabMetadata.shouldExcludeFromTabPicker(url) else { return nil }
        let identity = ObjectIdentifier(tab)
        let reservationID = UUID()
        // Reserve before creation, since inserting the controller enforces cache capacity.
        tabAttachmentReservations[identity, default: []].insert(reservationID)
        let reservation = MultiTabAttachmentPage.Reservation { [weak self] in
            guard let self, self.tabAttachmentReservations[identity]?.remove(reservationID) != nil else { return }
            if self.tabAttachmentReservations[identity]?.isEmpty == true {
                self.tabAttachmentReservations[identity] = nil
            }
            self.enforceCacheCapacityIfNeeded()
        }
        guard controller(for: tab, createIfNeeded: true) != nil,
              tabsModel(for: mode).tabs.contains(where: { $0 === tab }) else {
            reservation.release()
            return nil
        }
        return reservation
    }

    func makeSpecialErrorPageNavigationHandler() -> SpecialErrorPageManaging {
        SpecialErrorPageNavigationHandler(
            maliciousSiteProtectionNavigationHandler: MaliciousSiteProtectionNavigationHandler(
                maliciousSiteProtectionManager: maliciousSiteProtectionManager
            )
        )
    }

    @MainActor
    private func buildController(forTab tab: Tab, inheritedAttribution: AdClickAttributionLogic.State?, interactionState: Data?) -> TabViewController {
        let url = tab.link?.url
        return buildController(forTab: tab, url: url, inheritedAttribution: inheritedAttribution, interactionState: interactionState)
    }

    @MainActor
    private func buildController(forTab tab: Tab,
                                 url: URL?,
                                 inheritedAttribution: AdClickAttributionLogic.State?,
                                 interactionState: Data?) -> TabViewController {
        let configuration = WKWebViewConfiguration.persistent(fireMode: tab.fireTab)
        configuration.mediaTypesRequiringUserActionForPlayback = autoplaySettings.currentAutoplayBlockingMode.mediaTypesRequiringUserAction

        // iPad tabs always get the Fullscreen API, matching iPad Safari. iPhone tabs get it only in
        // desktop mode (see `TabViewController.updateContentMode()`), so mobile sites keep the native player.
        // iOS 16 is the floor because the layout restore observes `fullscreenState`, which is iOS 16+.
        if #available(iOS 16.0, *), isPad, featureFlagger.isFeatureOn(.elementFullscreen) {
            configuration.preferences.isElementFullscreenEnabled = true
        }

        if #available(iOS 18.4, *), let webExtensionManager = webExtensionManager {
            configuration.attachWebExtensions(of: webExtensionManager)
        }

        let textZoomCoordinator = textZoomCoordinatorProvider.coordinator(for: tab.textZoomContext)
        let autoconsentManagement = autoconsentManagementProvider.management(for: tab.autoconsentContext)
        let controller = TabViewController.loadFromStoryboard(model: tab,
                                                              privacyConfigurationManager: privacyConfigurationManager,
                                                              bookmarksDatabase: bookmarksDatabase,
                                                              historyManager: historyManager,
                                                              syncService: syncService,
                                                              userScriptsDependencies: userScriptsDependencies,
                                                              contentBlockingAssetsPublisher: contentBlockingAssetsPublisher,
                                                              subscriptionDataReporter: subscriptionDataReporter,
                                                              contextualOnboardingPresenter: contextualOnboardingPresenter,
                                                              contextualOnboardingLogic: contextualOnboardingLogic,
                                                              onboardingPixelReporter: onboardingPixelReporter,
                                                              featureFlagger: featureFlagger,
                                                              isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                                              contentScopeExperimentManager: contentScopeExperimentManager,
                                                              textZoomCoordinator: textZoomCoordinator,
                                                              autoconsentManagement: autoconsentManagement,
                                                              websiteDataManager: websiteDataManager,
                                                              fireproofing: fireproofing,
                                                              favicons: favicons,
                                                              tabInteractionStateSource: interactionStateSource,
                                                              specialErrorPageNavigationHandler: makeSpecialErrorPageNavigationHandler(),
                                                              featureDiscovery: featureDiscovery,
                                                              keyValueStore: keyValueStore,
                                                              daxDialogsManager: daxDialogsManager,
                                                              aiChatSettings: aiChatSettings,
                                                              productSurfaceTelemetry: productSurfaceTelemetry,
                                                              sharedSecureVault: sharedSecureVault,
                                                              privacyStats: privacyStats,
                                                              voiceSearchHelper: voiceSearchHelper,
                                                              darkReaderFeatureSettings: darkReaderFeatureSettings,
                                                              autoplaySettings: autoplaySettings,
                                                              duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                              duckAiFireModeStorageHandler: duckAiFireModeStorageHandler,
                                                              usageContextProvider: usageContextProvider,
                                                              adBlockingAvailability: adBlockingAvailability,
                                                              eventHub: eventHub,
                                                              webExtensionManagerProvider: { [weak self] in self?.webExtensionManager },
                                                              webExtensionInitialLoadWaiterProvider: { [weak self] in
                                                                  self?.webExtensionInitialLoadWaiterProvider()
                                                              },
                                                              sitePermissionsEnabled: isSitePermissionsEnabled,
                                                              sitePermissionsDependenciesProvider: { [weak self] in
                                                                  self?.sitePermissionsDependencies
                                                              })
        controller.browserToolsService = browserToolsService
        controller.downloadMetadataStore = downloadMetadataStore
        controller.pageTranslationOfferProvider = pageTranslationOfferProvider
        controller.pageTranslator = pageTranslator
        controller.browserToolScopeFactory = { [weak self, weak tab] in
            guard let self, let tab else { return nil }
            return self.makeBrowserToolScope(for: tab)
        }
        controller.tabAttachmentSource = makeTabAttachmentSource(for: tab)
        controller.applyInheritedAttribution(inheritedAttribution)
        controller.attachWebView(configuration: configuration,
                                 interactionStateData: interactionState,
                                 andLoadRequest: url == nil ? nil : URLRequest.userInitiated(url!),
                                 consumeCookies: !currentTabsModel.hasActiveTabs)
        controller.delegate = delegate
        controller.aiChatContentHandlingDelegate = aiChatContentDelegate
        controller.loadViewIfNeeded()
        return controller
    }

    @MainActor
    func current(createIfNeeded: Bool = false) -> TabViewController? {
        guard let tab = currentTabsModel.currentTab else { return nil }

        if let controller = controller(for: tab) {
            return controller
        } else if createIfNeeded {
            Logger.general.debug("Tab not in cache, creating")
            let tabInteractionState = interactionStateSource?.popLastStateForTab(tab)
            let controller = buildController(forTab: tab, inheritedAttribution: nil, interactionState: tabInteractionState)
            addToCache(controller)
            return controller
        } else {
            return nil
        }
    }
    
    func controller(for tab: Tab) -> TabViewController? {
        return tabControllerCache.first { $0.tabModel === tab }
    }

    func revokeSitePermissions(_ permissionTypes: Set<SitePermissionType>,
                               for site: SitePermissionKey,
                               excluding excludedTabID: String? = nil) {
        for tab in allTabsModel.tabs where tab.uid != excludedTabID {
            controller(for: tab)?.revokeSitePermissions(permissionTypes, for: site)
        }
    }

    @MainActor
    func controller(for tab: Tab, createIfNeeded: Bool) -> TabViewController? {
        if let controller = controller(for: tab) {
            return controller
        }
        guard createIfNeeded, tab.link != nil else { return nil }

        let tabInteractionState = interactionStateSource?.popLastStateForTab(tab)
        let controller = buildController(forTab: tab, inheritedAttribution: nil, interactionState: tabInteractionState)
        addToCache(controller)
        return controller
    }

    func controller(forWebView webView: WKWebView) -> TabViewController? {
        return tabControllerCache.first { $0.webView === webView }
    }

    @MainActor
    func viewModel(for tab: Tab) -> TabViewModel {
        if let controller = controller(for: tab) {
            return controller.viewModel
        } else {
            return TabViewModel(tab: tab, historyManager: historyManager)
        }
    }

    @MainActor
    func viewModelForCurrentTab() -> TabViewModel? {
        guard let tab = currentTabsModel.currentTab else { return nil }
        return viewModel(for: tab)
    }

    @MainActor
    func addURLRequest(_ request: URLRequest?,
                       with configuration: WKWebViewConfiguration,
                       inheritedAttribution: AdClickAttributionLogic.State?,
                       inBackground: Bool = false,
                       in tabsModel: TabsModelManaging? = nil) -> TabViewController {

        let model = tabsModel ?? currentTabsModel
        guard let configCopy = configuration.copy() as? WKWebViewConfiguration else {
            fatalError("Failed to copy configuration")
        }

        let shouldCreateFireTab = model.shouldCreateFireTabs
        if #available(iOS 18.4, *), let webExtensionManager = webExtensionManager {
            configCopy.attachWebExtensions(of: webExtensionManager)
        }

        let tab: Tab
        if let request {
            tab = Tab(link: request.url == nil ? nil : Link(title: nil, url: request.url!), fireTab: shouldCreateFireTab)
        } else {
            tab = Tab(fireTab: shouldCreateFireTab)
        }
        model.insert(tab: tab, placement: .afterCurrentTab, selectNewTab: !inBackground)
        if inBackground {
            tabsAwaitingFirstSelection.insert(ObjectIdentifier(tab))
        }

        let textZoomCoordinator = textZoomCoordinatorProvider.coordinator(for: tab.textZoomContext)
        let autoconsentManagement = autoconsentManagementProvider.management(for: tab.autoconsentContext)
        let controller = TabViewController.loadFromStoryboard(model: tab,
                                                              privacyConfigurationManager: privacyConfigurationManager,
                                                              bookmarksDatabase: bookmarksDatabase,
                                                              historyManager: historyManager,
                                                              syncService: syncService,
                                                              userScriptsDependencies: userScriptsDependencies,
                                                              contentBlockingAssetsPublisher: contentBlockingAssetsPublisher,
                                                              subscriptionDataReporter: subscriptionDataReporter,
                                                              contextualOnboardingPresenter: contextualOnboardingPresenter,
                                                              contextualOnboardingLogic: contextualOnboardingLogic,
                                                              onboardingPixelReporter: onboardingPixelReporter,
                                                              featureFlagger: featureFlagger,
                                                              isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                                              contentScopeExperimentManager: contentScopeExperimentManager,
                                                              textZoomCoordinator: textZoomCoordinator,
                                                              autoconsentManagement: autoconsentManagement,
                                                              websiteDataManager: websiteDataManager,
                                                              fireproofing: fireproofing,
                                                              favicons: favicons,
                                                              tabInteractionStateSource: interactionStateSource,
                                                              specialErrorPageNavigationHandler: makeSpecialErrorPageNavigationHandler(),
                                                              featureDiscovery: featureDiscovery,
                                                              keyValueStore: keyValueStore,
                                                              daxDialogsManager: daxDialogsManager,
                                                              aiChatSettings: aiChatSettings,
                                                              productSurfaceTelemetry: productSurfaceTelemetry,
                                                              sharedSecureVault: sharedSecureVault,
                                                              privacyStats: privacyStats,
                                                              voiceSearchHelper: voiceSearchHelper,
                                                              darkReaderFeatureSettings: darkReaderFeatureSettings,
                                                              autoplaySettings: autoplaySettings,
                                                              duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                              duckAiFireModeStorageHandler: duckAiFireModeStorageHandler,
                                                              usageContextProvider: usageContextProvider,
                                                              adBlockingAvailability: adBlockingAvailability,
                                                              eventHub: eventHub,
                                                              webExtensionManagerProvider: { [weak self] in self?.webExtensionManager },
                                                              webExtensionInitialLoadWaiterProvider: { [weak self] in
                                                                  self?.webExtensionInitialLoadWaiterProvider()
                                                              },
                                                              sitePermissionsEnabled: isSitePermissionsEnabled,
                                                              sitePermissionsDependenciesProvider: { [weak self] in
                                                                  self?.sitePermissionsDependencies
                                                              })
        controller.browserToolsService = browserToolsService
        controller.downloadMetadataStore = downloadMetadataStore
        controller.pageTranslationOfferProvider = pageTranslationOfferProvider
        controller.pageTranslator = pageTranslator
        let owner = controller.tabModel
        controller.browserToolScopeFactory = { [weak self, weak owner] in
            guard let self, let owner else { return nil }
            return self.makeBrowserToolScope(for: owner)
        }
        controller.tabAttachmentSource = makeTabAttachmentSource(for: controller.tabModel)
        controller.attachWebView(configuration: configCopy,
                                 andLoadRequest: request,
                                 consumeCookies: !currentTabsModel.hasActiveTabs,
                                 loadingInitiatedByParentTab: true)
        controller.delegate = delegate
        controller.loadViewIfNeeded()
        controller.applyInheritedAttribution(inheritedAttribution)
        addToCache(controller)

        save()
        return controller
    }

    @MainActor
    func addHomeTab(in tabsModel: TabsModelManaging? = nil, placement: TabsModel.TabPlacement = .atEnd) {
        let model = tabsModel ?? currentTabsModel
        let tab = Tab(fireTab: model.shouldCreateFireTabs)
        model.insert(tab: tab, placement: placement, selectNewTab: true)
        save()
    }

    @MainActor
    func duplicate(_ source: TabViewController) -> TabViewController {
        let model = source.tabModel.fireTab ? fireModeTabsModel : normalTabsModel
        let tab = Tab(link: source.tabModel.link, desktop: source.tabModel.isDesktop, fireTab: source.tabModel.fireTab)
        let controller = buildController(forTab: tab, url: source.url, inheritedAttribution: nil,
                                         interactionState: source.webView.interactionState as? Data)
        current()?.dismiss()
        model.insert(tab: tab, placement: .afterCurrentTab, selectNewTab: false)
        tab.viewed = true
        addToCache(controller)
        save()
        return controller
    }

    func firstHomeTab(in tabsModel: TabsModelManaging? = nil) -> Tab? {
        let model = tabsModel ?? currentTabsModel
        // A New Tab Page opened with Home still leads back to its pages, so it is not an empty tab to reuse.
        return model.tabs.first(where: { $0.link == nil && $0.homeButtonHistory.isEmpty })
    }

    func first(withId id: String, in tabsModel: TabsModelManaging? = nil) -> Tab? {
        let model = tabsModel ?? currentTabsModel
        return model.tabs.first { $0.uid == id }
    }

    func first(withUrl url: URL, in tabsModel: TabsModelManaging? = nil) -> Tab? {
        let model = tabsModel ?? currentTabsModel
        return model.tabs.first(where: {
            guard let linkUrl = $0.link?.url else { return false }

            if linkUrl == url {
                return true
            }

            if linkUrl.scheme == "https" && url.scheme == "http" {
                var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                components?.scheme = "https"
                return components?.url == linkUrl
            }

            return false
        })
    }

    @MainActor
    @discardableResult
    func select(_ tab: Tab, dismissCurrent: Bool = true, in tabsModel: TabsModelManaging? = nil) -> TabViewController? {
        setBrowsingMode(tab.mode, source: .tabSelection)
        let model = tabsModel ?? currentTabsModel
        if dismissCurrent {
            current()?.dismiss()
        }
        model.select(tab: tab)
        tabsAwaitingFirstSelection.remove(ObjectIdentifier(tab))
        save()
        let controller = current(createIfNeeded: true)
        markAsMostRecentlyViewed(controller)
        return controller
    }

    @MainActor
    func add(url: URL?,
             inBackground: Bool = false,
             inheritedAttribution: AdClickAttributionLogic.State?,
             in tabsModel: TabsModelManaging? = nil,
             prepareBeforeCaching: ((TabViewController) -> Void)? = nil) -> TabViewController {

        let model = tabsModel ?? currentTabsModel
        if !inBackground {
            current()?.dismiss()
        }

        let link = url == nil ? nil : Link(title: nil, url: url!)
        let tab = Tab(link: link, fireTab: model.shouldCreateFireTabs)
        let controller = buildController(forTab: tab, url: url, inheritedAttribution: inheritedAttribution, interactionState: nil)
        model.insert(tab: tab, placement: .afterCurrentTab, selectNewTab: !inBackground)
        if !inBackground {
            tab.viewed = true
        }

        // Inserting the controller enforces cache capacity, so state that protects it from eviction goes first.
        prepareBeforeCaching?(controller)
        addToCache(controller)

        save()
        return controller
    }

    /// Warning! This will leave the underlying tabs empty.  This is intentional so that the the
    ///  Tab Switcher's UICollectionView 'delete items' function doesn't complain about mis-matching
    ///   number of items.
    @MainActor
    func bulkRemoveTabs(_ tabs: [Tab], in tabsModel: TabsModelManaging? = nil) {
        let model = tabsModel ?? currentTabsModel
        model.removeTabs(tabs)
        clean(tabs: tabs, clearTabHistory: true)
        save()
        notifyIfLastFireTabClosed(removedTabs: tabs)
    }

    /// The tabs in `mode`, other than the selected one, that show one of `chatIDs`.
    /// The selected tab starts a new chat instead, through the code that deleted the chats.
    @MainActor
    func backgroundTabs(showingChatIDs chatIDs: Set<String>, in mode: BrowsingMode) -> [Tab] {
        let model = tabsModel(for: mode)
        return model.tabs.filter { tab in
            guard tab !== model.currentTab, tab.isAITab,
                  let chatID = (controller(for: tab)?.url ?? tab.link?.url)?.duckAIChatID else { return false }
            return chatIDs.contains(chatID)
        }
    }

    @MainActor
    func remove(tab: Tab, clearTabHistory: Bool = true, in tabsModel: TabsModelManaging? = nil) {
        // Always ensure we're removing the Tab from its owner. This allows us to remove Fire Tabs, while in normal mode
        let model = tabsModel ?? self.tabsModel(for: tab.mode)
        model.remove(tab: tab)
        clean(tabs: [tab], clearTabHistory: clearTabHistory)
        save()
        notifyIfLastFireTabClosed(removedTabs: [tab])
    }

    @MainActor
    func replace(tab: Tab, withNewTab newTab: Tab, clearTabHistory: Bool = true, in tabsModel: TabsModelManaging? = nil) {
        let model = tabsModel ?? currentTabsModel
        // In normal mode, removing the last tab auto-inserts a blank tab, so we skip
        // inserting newTab (the auto-created tab serves the same purpose).
        // In fire mode (allowsEmpty), no auto-insert happens, so we must always insert newTab.
        if model.tabs.count == 1 && !model.allowsEmpty && newTab.link == nil {
            // Since we're not re-inserting we should use the proper removal to ensure
            //  things are cleaned up properly.
            remove(tab: tab, clearTabHistory: clearTabHistory, in: model)
        } else if model.tabs.count == 1 && !model.allowsEmpty {
            // newTab has content (e.g. AI chat URL) so the auto-created blank won't suffice.
            // Use removeTabs (no auto-insert) to avoid ending up with both newTab and an
            // auto-created blank tab.
            model.removeTabs([tab])
            model.insert(tab: newTab, placement: .atEnd, selectNewTab: false)
            clean(tabs: [tab], clearTabHistory: clearTabHistory)
        } else {
            model.insert(tab: newTab, placement: .replacing(tab), selectNewTab: false)
            clean(tabs: [tab], clearTabHistory: clearTabHistory)
        }
        save()
    }

    @MainActor
    private func notifyIfLastFireTabClosed(removedTabs: [Tab]) {
        guard removedTabs.contains(where: { $0.fireTab }),
              tabsModel(for: .fire).tabs.isEmpty else { return }
        fireModeDelegate?.tabManagerDidCloseLastFireTab()
    }

    @MainActor
    private func removeFromCache(_ controller: TabViewController) {
        longPressLinkAttachments.removeValue(forKey: ObjectIdentifier(controller.tabModel))?.cancel()
        controller.imageLongPressMenu?.cancelPhotoSaves()
        controller.detachBrowserTools()
        if controllerPendingTerminationRecovery === controller {
            controllerPendingTerminationRecovery = nil
        }
        if let index = tabControllerCache.firstIndex(of: controller) {
            tabControllerCache.remove(at: index)
            tabAttachmentReservations[ObjectIdentifier(controller.tabModel)] = nil
            tabsAwaitingFirstSelection.remove(ObjectIdentifier(controller.tabModel))
            tabAttachmentControllerChanges.send()
        }
        tabTerminationErrorPageDetector.removeHistory(forTabID: controller.tabModel.uid)
        controller.cancelPendingAIChatTabAttachmentPrompt()
        controller.aiChatContextualSheetCoordinator.closeSurfaceAwayWithTab()
        controller.closeSitePermissions()
        controller.dismiss()
    }

    @MainActor
    private func addToCache(_ controller: TabViewController) {
        tabControllerCache.append(controller)
        cacheDelegate?.tabManager(self, didCreateController: controller)
        enforceCacheCapacityIfNeeded()
    }

    @MainActor
    private func markAsMostRecentlyViewed(_ controller: TabViewController?) {
        guard let controller,
              let index = tabControllerCache.firstIndex(of: controller) else { return }
        if index != tabControllerCache.count - 1 {
            tabControllerCache.remove(at: index)
            tabControllerCache.append(controller)
        }
        enforceCacheCapacityIfNeeded()
    }

    @MainActor
    private func enforceCacheCapacityIfNeeded() {
        guard featureFlagger.isFeatureOn(.tabLRUEviction) else { return }
        let maximumCapacity = tabEvictionSettings.maximumCapacity(isPad: isPad)
        let currentController = current()
        let currentControllerIsNewTabPage = currentController.map { $0.tabModel.link == nil } ?? false
        let effectiveMaximumCapacity = maximumCapacity + (currentControllerIsNewTabPage ? 1 : 0)
        while tabControllerCache.count > effectiveMaximumCapacity {
            let evictionCandidates = tabControllerCache.filter { $0 !== currentController && canEvict($0) }
            guard let controller = evictionCandidates.first(where: { $0.tabModel.link == nil }) ?? evictionCandidates.first else { return }
            evictFromCache(controller, reason: .lruCapacity)
        }
    }

    /// Tabs holding state that a rebuild would lose stay cached.
    @MainActor
    private func canEvict(_ controller: TabViewController) -> Bool {
        let identity = ObjectIdentifier(controller.tabModel)
        return !controller.isProtectedFromCacheEviction
            && tabAttachmentReservations[identity] == nil
            && !tabsAwaitingFirstSelection.contains(identity)
    }

    @MainActor
    private func evictFromCache(_ controller: TabViewController, reason: TabControllerCacheEvictionReason) {
        if reason != .webContentProcessTermination {
            interactionStateSource?.saveState(controller.webView.interactionState, for: controller.tabModel)
        }
        removeFromCache(controller)
        cacheDelegate?.tabManager(self, didEvictController: controller, reason: reason)
    }

    func removeLeftoverInteractionStates() {
        _ = interactionStateSource?.removeAll(excluding: allTabsModel.tabs)
    }

    @MainActor
    func invalidateCache(forController controller: TabViewController,
                         reloadCurrent: Bool,
                         recovery: TerminationReloadMonitor.Recovery = .immediate) {
        if current() === controller {
            // A kill in the background is recorded when the app becomes active.
            guard reloadCurrent else {
                controllerPendingTerminationRecovery = controller
                return
            }
            // Records this kill and picks normal reload, reduced reload or error page.
            let outcome = tabTerminationErrorPageDetector.recordTermination(forTabID: controller.tabModel.uid)
            controller.recoverFromTermination(outcome, recovery: recovery)
        } else {
            evictFromCache(controller, reason: .webContentProcessTermination)
        }
    }

    /// Schedules a debounced save. Returns immediately; the write is async. Callers that need
    /// the write on disk before returning, or that need the real write `Result`, must use
    /// `flushPendingSave()` instead.
    @MainActor
    func save() {
        scheduleDebouncedSave()
    }

    /// Cancels any pending debounced save and persists synchronously, blocking until the write
    /// lands on disk. Used at lifecycle boundaries and the data-clearing path. Must run on the
    /// main actor: the inner `persistQueue.sync` would deadlock if invoked from a queue waiting
    /// on main.
    @MainActor
    @discardableResult
    func flushPendingSave() -> Result<Void, Error> {
        cancelPendingSave()
        return tabsModelProvider.flushPendingSave()
    }

    private func scheduleDebouncedSave() {
        // Debouncer state is main-queue only. Callers may invoke `save()` from any thread.
        let perform = { [weak self] in
            guard let self else { return }
            self.pendingSaveWorkItem?.cancel()
            let now = DispatchTime.now()
            let burstDeadline = self.pendingSaveBurstDeadline ?? (now + Self.saveMaxWait)
            self.pendingSaveBurstDeadline = burstDeadline
            let fireAt = min(now + Self.saveDebounceInterval, burstDeadline)
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingSaveWorkItem = nil
                self.pendingSaveBurstDeadline = nil
                _ = self.tabsModelProvider.save()
            }
            self.pendingSaveWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: fireAt, execute: workItem)
        }
        if Thread.isMainThread {
            perform()
        } else {
            DispatchQueue.main.async(execute: perform)
        }
    }

    private func cancelPendingSave() {
        let perform = { [weak self] in
            guard let self else { return }
            self.pendingSaveWorkItem?.cancel()
            self.pendingSaveWorkItem = nil
            self.pendingSaveBurstDeadline = nil
        }
        if Thread.isMainThread {
            perform()
        } else {
            DispatchQueue.main.sync(execute: perform)
        }
    }

    @MainActor
    func cancelLongPressLinkAttachments(for scope: FireRequest.Scope) {
        let mode: BrowsingMode?
        switch scope {
        case .all:
            mode = nil
        case .normalMode:
            mode = .normal
        case .fireMode:
            mode = .fire
        case .tab(let viewModel):
            // Link pages in the same mode use the same website data store.
            mode = viewModel.tab.mode
        }
        for (sourceID, attachment) in longPressLinkAttachments where mode == nil || attachment.mode == mode {
            longPressLinkAttachments.removeValue(forKey: sourceID)?.cancel()
        }
    }

    /// Prepares all tabs for upcoming data clearing, skipping the current tab
    /// - Parameter browsingMode: If provided, only prepares tabs matching the given mode. Otherwise, prepares all tabs.
    @MainActor
    func prepareAllTabsExceptCurrentForDataClearing(browsingMode: BrowsingMode? = nil) {
        tabControllerCache
            .filter { $0 !== current() && (browsingMode == nil || $0.tabModel.mode == browsingMode) }
            .forEach { $0.prepareForDataClearing() }
    }
    
    @MainActor
    func prepareCurrentTabForDataClearing(browsingMode: BrowsingMode? = nil) {
        guard let current = current(),
              browsingMode == nil || current.tabModel.mode == browsingMode else { return }
        current.prepareForDataClearing()
    }
    
    @MainActor
    func prepareTab(_ tab: Tab) {
        controller(for: tab)?.prepareForDataClearing()
    }
    
    @MainActor
    func isCurrentTab(_ tab: Tab) -> Bool {
        currentTabsModel.currentTab === tab
    }
    
    @MainActor
    func closeTab(_ tab: Tab, shouldCreateEmptyTabAtSamePosition: Bool, clearTabHistory: Bool) {
        let behavior: TabClosingBehavior = shouldCreateEmptyTabAtSamePosition ? .createEmptyTabAtSamePosition : .onlyClose
        delegate?.tabDidRequestClose(tab,
                                     behavior: behavior,
                                     clearTabHistory: clearTabHistory)
    }

    @MainActor
    func closeTabAndNavigateToHomepage(_ tab: Tab, clearTabHistory: Bool) {
        // Close the tab and create or reuse an empty tab
        delegate?.tabDidRequestClose(tab,
                                     behavior: .createOrReuseEmptyTab,
                                     clearTabHistory: clearTabHistory)
    }
    
    @MainActor
    func closeTabAndOpenNewChat(_ tab: Tab, clearTabHistory: Bool) {
        // Close the tab and create or reuse an empty tab
        delegate?.tabDidRequestClose(tab,
                                     behavior: .createNewChat,
                                     clearTabHistory: clearTabHistory)
    }

    /// Replaces the tab's page with the New Tab Page and returns the page, with its back and forward list, to restore later.
    @MainActor
    func replacePageWithNewTabPage(in tab: Tab) -> HomeButtonHistory.Page? {
        guard let controller = controller(for: tab), let link = controller.link else { return nil }
        let page = HomeButtonHistory.Page(link: link,
                                          interactionState: controller.webView.interactionState as? Data,
                                          lastItem: controller.webView.backForwardList.lastItemPosition,
                                          openingTab: controller.openingTab,
                                          reopenableClosedTabURL: controller.reopenableClosedTabURL)
        removeFromCache(controller)
        interactionStateSource?.removeStateForTab(tab)
        tab.link = nil
        save()
        return page
    }

    @MainActor
    @discardableResult
    func restorePage(_ page: HomeButtonHistory.Page, in tab: Tab) -> TabViewController {
        // A controller built while the New Tab Page was showing holds no page.
        if let blankController = controller(for: tab) {
            removeFromCache(blankController)
        }
        tab.link = page.link
        let controller = buildController(forTab: tab, inheritedAttribution: nil, interactionState: page.interactionState)
        controller.openingTab = page.openingTab
        controller.reopenableClosedTabURL = page.reopenableClosedTabURL
        addToCache(controller)
        save()
        return controller
    }

    func cleanupTabsFaviconCache() {
        guard tabsCacheNeedsCleanup else { return }

        DispatchQueue.global(qos: .background).async { [weak self] in
            guard let self = self,
                  let cacheUrl = FaviconsCacheType.tabs.cacheLocation(bookmarksGroupID: BookmarksDatabase.Constants.bookmarksGroupID) else { return }

            let tabsCacheUrl = cacheUrl.appendingPathComponent(Favicons.Constants.tabsCachePath)
            guard let contents = try? FileManager.default.contentsOfDirectory(at: tabsCacheUrl, includingPropertiesForKeys: nil, options: []),
                  !contents.isEmpty else { return }

            let imageDomainURLs = contents.compactMap({ $0.filename })

            // create a Set of all unique hosts in case there are hundreds of tabs with many duplicate hosts
            let tabLink = Set(self.allTabsModel.tabs.compactMap { tab in
                if let host = tab.link?.url.host {
                    return host
                }

                return nil
            })

            // hash the unique tab hosts
            let tabLinksHashed = tabLink.map { FaviconHasher.createHash(ofDomain: $0) }

            // filter images that don't have a corresponding tab
            let toDelete = imageDomainURLs.filter { !tabLinksHashed.contains($0) }
            toDelete.forEach {
                self.favicons.removeTabFavicon(forCacheKey: $0)
            }

            self.tabsCacheNeedsCleanup = false
        }
    }

    // MARK: - Tab Cleanup
    
    @MainActor
    private func clean(tabs: [Tab], clearTabHistory: Bool) {
        let tabIDs = tabs.map { $0.uid }
        tabs.forEach { tab in
            browserToolsService.detachSources(ownerTabID: tab.uid)
            tab.iPadOmnibarDraft.invalidate()
            previewsSource.removePreview(forTab: tab)
            if let controller = controller(for: tab) {
                removeFromCache(controller)
            }
            interactionStateSource?.removeStateForTab(tab)
        }
        if clearTabHistory {
            removeTabHistory(for: tabIDs)
        }

        Task {
            await clearAppSwitcherSnapshots()
        }

        tabsCacheNeedsCleanup = true
    }

    private func removeTabHistory(for tabIDs: [String]) {
        guard !tabIDs.isEmpty else { return }
        Task {
            await historyManager.removeTabHistory(for: tabIDs)
        }
    }
}

// MARK: - Tabs Removal

extension TabManager {
    
    private struct TabsRemovalData {
        let tabsToDelete: [Tab]
        let tabsToPreserve: [Tab]
        let tabControllersToDelete: [TabViewController]
        let tabIDsToDelete: Set<String>
        let tabIDsToPreserve: Set<String>
        
        init(tabsToDelete: [Tab], tabsToPreserve: [Tab], tabControllersToDelete: [TabViewController]) {
            self.tabsToDelete = tabsToDelete
            self.tabsToPreserve = tabsToPreserve
            self.tabControllersToDelete = tabControllersToDelete
            self.tabIDsToDelete = Set(tabsToDelete.map { $0.uid })
            self.tabIDsToPreserve = Set(tabsToPreserve.map { $0.uid })
        }
    }
    
    @MainActor
    func removeAll(browsingMode: BrowsingMode? = nil) -> Result<Void, Error> {
        let tabsData = tabsRemovalData(browsingMode: browsingMode)

        tabsData.tabsToDelete.forEach { $0.iPadOmnibarDraft.invalidate() }

        let previewsResult = previewsSource.removePreviewsWithIdNotIn(tabsData.tabIDsToPreserve)
        tabsModelProvider.clearTabs(for: browsingMode)

        for controller in tabsData.tabControllersToDelete {
            removeFromCache(controller)
        }

        let interactionResult = interactionStateSource?.removeAll(excluding: tabsData.tabsToPreserve)
        removeTabHistory(for: Array(tabsData.tabIDsToDelete))
        // Data-clearing must land on disk before returning; debounced save is not sufficient here.
        let saveResult = flushPendingSave()

        if case .failure(let error) = previewsResult {
            return .failure(error)
        }
        if let interactionResult = interactionResult, case .failure(let error) = interactionResult {
            return .failure(error)
        }
        if case .failure(let error) = saveResult {
            return .failure(error)
        }
        return .success(())
    }
    
    private func tabsRemovalData(browsingMode: BrowsingMode?) -> TabsRemovalData {
        let tabsToDelete: [Tab]
        let tabsToPreserve: [Tab]
        let tabControllersToDelete: [TabViewController]
        switch browsingMode {
        case .fire:
            tabsToDelete = tabsModel(for: .fire).tabs
            tabControllersToDelete = tabControllerCache.filter { $0.tabModel.mode == .fire }
            tabsToPreserve = tabsModel(for: .normal).tabs
        case .normal:
            tabsToDelete = tabsModel(for: .normal).tabs
            tabControllersToDelete = tabControllerCache.filter { $0.tabModel.mode == .normal }
            tabsToPreserve = tabsModel(for: .fire).tabs
        case nil:
            tabsToDelete = allTabsModel.tabs
            tabControllersToDelete = tabControllerCache
            tabsToPreserve = []
        }
        return .init(tabsToDelete: tabsToDelete,
                     tabsToPreserve: tabsToPreserve,
                     tabControllersToDelete: tabControllersToDelete)
    }
}


// MARK: - Internal Feedback

extension TabManager: InternalFeedbackTabCounting {

    @MainActor
    var openTabCount: Int {
        allTabsModel.tabs.count
    }

    @MainActor
    var activeTabCount: Int {
        tabControllerCache.count
    }

}

// MARK: - Debugging Pixels

extension TabManager {

    fileprivate func registerForNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onApplicationBecameActive),
                                               name: UIApplication.didBecomeActiveNotification,
                                               object: nil)
        // Force-flush at lifecycle boundaries so a debounced save is not lost on suspend.
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onApplicationWillResignActive),
                                               name: UIApplication.willResignActiveNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onApplicationWillTerminate),
                                               name: UIApplication.willTerminateNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onMemoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil)
    }

    @MainActor
    @objc
    private func onApplicationBecameActive(_ notification: NSNotification) {
        if let controllerPendingTerminationRecovery {
            self.controllerPendingTerminationRecovery = nil
            invalidateCache(forController: controllerPendingTerminationRecovery, reloadCurrent: true, recovery: .deferred)
        }
        assertTabPreviewCount()
    }

    @MainActor
    @objc
    private func onApplicationWillResignActive(_ notification: NSNotification) {
        flushPendingSave()
    }

    @MainActor
    @objc
    private func onApplicationWillTerminate(_ notification: NSNotification) {
        flushPendingSave()
    }

    @MainActor
    @objc
    private func onMemoryWarning(_ notification: NSNotification) {
        if featureFlagger.isFeatureOn(.tabEvictionOnMemoryWarning), applicationState() == .background {
            let currentController = current()
            tabControllerCache
                .filter { $0 !== currentController && canEvict($0) }
                .forEach { evictFromCache($0, reason: .memoryWarning) }
        }
        flushPendingSave()
    }

    private func assertTabPreviewCount() {
        let totalStoredPreviews = previewsSource.totalStoredPreviews()
        let totalTabs = allTabsModel.tabs.count

        if let storedPreviews = totalStoredPreviews, storedPreviews > totalTabs {
            PixelKit.fire(Pixel.Event.cachedTabPreviewsExceedsTabCount, options: .parameters([
                PixelParameters.tabPreviewCountDelta: "\(storedPreviews - totalTabs)"
            ]))
            let validTabIDs = Set(allTabsModel.tabs.map { $0.uid })
            let previewsSourceForCleanup = previewsSource
            Task(priority: .utility) {
                _ = previewsSourceForCleanup.removePreviewsWithIdNotIn(validTabIDs)
            }
        }
    }

    // MARK: - External Launch Management

    /// Clears all external launch flags. Should be called on app relaunch
    /// to ensure existing tabs are not treated as external launches.
    @MainActor
    func clearExternalLaunchFlags() {
        Logger.general.debug("Clearing external launch flags for all tabs")
        for tab in allTabsModel.tabs {
            tab.isExternalLaunch = false
        }
    }

    @MainActor
    func markTabAsExternalLaunch(_ tab: Tab) {
        guard !tab.isExternalLaunch else {
            return
        }
        Logger.general.debug("Marking tab \(tab.uid) as external launch")
        tab.isExternalLaunch = true
    }

    @MainActor
    func setSuppressTrackerAnimationOnFirstLoad(for tab: Tab, shouldSuppress: Bool) {
        guard tab.shouldSuppressTrackerAnimationOnFirstLoad != shouldSuppress else {
            return
        }
        Logger.general.debug("Setting suppressTrackerAnimation=\(shouldSuppress) for tab \(tab.uid)")
        tab.shouldSuppressTrackerAnimationOnFirstLoad = shouldSuppress
    }

    @MainActor
    func applyTrackerAnimationSuppressionBasedOnLaunchSource() {
        let source = launchSourceManager.source
        Logger.general.debug("Applying tracker animation suppression for launch source: \(source.rawValue)")

        switch source {
        case .standard:
            // On cold start with standard launch, suppress tracker animations for existing tabs with content
            for tab in allTabsModel.tabs {
                // Only suppress for tabs with non-DDG URLs (not NTP, not DDG search)
                guard let url = tab.link?.url, !url.isDuckDuckGoSearch else {
                    continue
                }

                tab.shouldSuppressTrackerAnimationOnFirstLoad = true

                // Also set on TabViewController if it exists
                if let controller = controller(for: tab) {
                    controller.shouldSuppressTrackerAnimationOnFirstLoad = true
                }
            }
        case .URL, .shortcut:
            // For external launches, only the newly created tab (marked via markTabAsExternalLaunch)
            // should have tracker animations, all other tabs must have animations suppressed (which is handled elsewhere)
            break
        }
    }

}

// MARK: - AutoplayBlockingMode + WebKit

private extension AutoplayBlockingMode {

    var mediaTypesRequiringUserAction: WKAudiovisualMediaTypes {
        switch self {
        case .allowAll:
            return []
        case .blockAudio:
            return .audio
        case .blockAll:
            return .all
        }
    }
}

extension Tab {
    var mode: BrowsingMode {
        return fireTab ? .fire : .normal
    }
}
