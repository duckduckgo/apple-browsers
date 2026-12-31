//
//  AppDelegate.swift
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
import AppKitExtensions
import AppUpdaterShared
import AttributedMetric
import AutoconsentStats
import Bookmarks
import BrokenSitePrompt
import BrowserServicesKit
import BWManagementShared
import Cocoa
import Combine
import CombineExtensions
import Common
import ConcurrencyExtensions
import Configuration
import ContentScopeScripts
import CoreData
import Crashes
import CryptoKit
import CrashReportingShared
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import DDGSync
import DuckAiDataStore
import EventHub
import FeatureFlags_macOS
import FoundationExtensions
import Freemium
import History
import HistoryView
import Lottie
import MetricKit
import HangMetrics
import Network
import Networking
import NetworkProtectionIPC
import NewTabPage
import Onboarding
import os.log
import Persistence
import PixelExperimentKit
import PixelKit
import WideEvent
import SERPSettings
import PrivacyConfig
import PrivacyDashboard
import PrivacyStats
import RemoteMessaging
import ScreenTimeDataCleaner
import SegmentSkipPrefixList
import ServiceManagement
import Subscription
import SyncDataProviders
import UserNotifications
import Utilities
import VPN
import VPNAppState
import WebExtensions
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    /// Where the app keeps its key-value store files.
    /// Integration tests use their own directory, emptied on launch (see `prepareIntegrationTestsKeyValueStoresLocation`),
    /// so they neither read nor change the developer's app data.
    static var keyValueStoresLocation: URL {
#if DEBUG
        if AppVersion.runType == .integrationTests {
            return URL.sandboxApplicationSupportURL.appendingPathComponent("IntegrationTestsKeyValueStores", isDirectory: true)
        }
#endif
        return URL.sandboxApplicationSupportURL
    }

#if DEBUG
    /// Called before the key-value stores are created: `URL.sandboxApplicationSupportURL` needs `NSApp`.
    private static func prepareIntegrationTestsKeyValueStoresLocation() {
        guard AppVersion.runType == .integrationTests else { return }
        let location = keyValueStoresLocation
        try? FileManager.default.removeItem(at: location)
        do {
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        } catch {
            fatalError("Could not prepare the integration tests key value stores location: \(error)")
        }
    }

    let disableCVDisplayLinkLogs: Void = {
        // Disable noisy CVDisplayLink logs
        CFPreferencesSetValue("cv_note" as CFString,
                              0 as CFPropertyList,
                              "com.apple.corevideo" as CFString,
                              kCFPreferencesCurrentUser,
                              kCFPreferencesAnyHost)
        CFPreferencesSynchronize("com.apple.corevideo" as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }()
#endif

    let urlEventHandler = URLEventHandler()

    private let keyStore: EncryptionKeyStoring
    /// Error code of the first failed launch-time Keychain read, when a retry later succeeded.
    /// Carried by the launch pixel; nil when the first read succeeded.
    private let keychainReadErrorStatus: OSStatus?
    let fileStore: FileStore

    private let crashReporting: any CrashReporting

    let watchdog: Watchdog
    private let watchdogSleepMonitor: WatchdogSleepMonitor
    private var hangReportingFeatureMonitor: HangReportingFeatureMonitor?
    private let hangMetricsService: HangMetricsService

    let keyValueStore: ThrowingKeyValueStoring
    private let startupFailureInstrumentation: any StartupFailureInstrumentation

    let faviconManager: FaviconManager
    /// The only favicon rasterizer: one web view and web content process for the whole app, shared by the favicon
    /// managers (the burner windows' too) and the data importers.
    let faviconRasterizer: FaviconRasterizer
    let pinnedTabsManager = PinnedTabsManager()
    let pinningManager = LocalPinningManager()
    let tabDragAndDropManager: TabDragAndDropManager
    let pinnedTabsManagerProvider: PinnedTabsManagerProvider
    private(set) var stateRestorationManager: AppStateRestorationManager!
    let applicationUpdateDetector: ApplicationUpdateDetector
    private(set) var uncleanExitRestartSourceResolver: UncleanExitRestartSourceResolver!
    private var grammarFeaturesManager = GrammarFeaturesManager()
    let internalUserDecider: InternalUserDecider
    private var isInternalUserSharingCancellable: AnyCancellable?
    let featureFlagger: FeatureFlagger
    private(set) lazy var adBlockingAvailability: AdBlockingAvailabilityProviding = AdBlockingAvailability(
        featureFlagger: featureFlagger,
        isEnabledByUserProvider: { [featureFlagger] in
            UserDefaults.standard.object(forKey: UserDefaultsKeys.youTubeAdBlockingEnabled.rawValue) as? Bool
                ?? featureFlagger.isFeatureOn(.adBlockingExtensionEnabledByDefault)
        }
    )
    let visualizeFireSettingsDecider: VisualizeFireSettingsDecider
    let contentScopeExperimentsManager: ContentScopeExperimentsManaging
    let contentScopePreferences: ContentScopePreferences
    private(set) lazy var segmentSkipPreferences = SegmentSkipPreferences(store: keyValueStore)
    /// One instance for the app, so every tab shares the segments cache.
    let segmentSkipSegmentsProvider = SegmentSkipSegmentsProvider()
    /// Local hash-prefix list checked before every segment lookup.
    private(set) lazy var segmentSkipPrefixList = SegmentSkipPrefixListManager(
        directory: FileManager.default.configurationDirectory(),
        keyValueStore: keyValueStore,
        isEnabled: { [featureFlagger, segmentSkipPreferences] in
            featureFlagger.isFeatureOn(.segmentSkip) && segmentSkipPreferences.setting != .off
        })
    private var segmentSkipPrefixListCancellables = Set<AnyCancellable>()
    let featureFlagOverridesPublishingHandler = FeatureFlagOverridesPublishingHandler<FeatureFlag>()
    private var appIconChanger: AppIconChanger!
    private var autoClearHandler: AutoClearHandler!
    private(set) var autofillPixelReporter: AutofillPixelReporter?
    private var passwordsStatusBarMenu: PasswordsStatusBarMenu?
    private var passwordsMenuBarCancellable: AnyCancellable?
    private var promptBarMenuBarController: PromptBarMenuBarController?
    private var promptBarMenuBarCancellable: AnyCancellable?
    private var promptBarLauncherIntroductionCancellable: AnyCancellable?
    private var promptBarCoordinator: PromptBarCoordinator?

    private(set) var syncDataProviders: SyncDataProvidersSource?
    private(set) var syncService: DDGSyncing?
    private(set) var syncErrorHandler = SyncErrorHandler()
    private(set) var aiChatSyncCleaner: AIChatSyncCleaning?
    private var isSyncInProgressCancellable: AnyCancellable?
    private var syncFeatureFlagsCancellable: AnyCancellable?
    private(set) var auditLogBackgroundScheduler: SyncAuditLogBackgroundScheduler?
    private var screenLockedCancellable: AnyCancellable?
    private var emailCancellables = Set<AnyCancellable>()
    private(set) var promoService: PromoService?
    private(set) weak var subscriptionPromoDelegate: FireWindowSubscriptionPromoDelegate?
    var privacyDashboardWindow: NSWindow?

    @MainActor
    private(set) lazy var cookiePopupsBlockedPromoDelegate: CookiePopupsBlockedPromoDelegate = { // swiftlint:disable:this weak_delegate
        CookiePopupsBlockedPromoDelegate(
            keyValueStore: keyValueStore,
            windowControllersManager: windowControllersManager,
            cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
            appearancePreferences: appearancePreferences,
            onboardingStateUpdater: onboardingContextualDialogsManager,
            autoconsentStats: autoconsentStats
        )
    }()

    @MainActor
    private(set) lazy var quitSurveyPromoObserver = QuitSurveyPromoObserver()

    @MainActor
    private(set) lazy var autofillImportPromoObserver = AutofillImportPromoObserver(
        loginImportStateProvider: AutofillLoginImportState(featureFlagger: featureFlagger)
    )

    @MainActor
    private(set) lazy var duckPlayerOverlayObserver: DuckPlayerOverlayObserver = {
        DuckPlayerOverlayObserver(
            duckPlayer: duckPlayer,
            windowControllersManager: windowControllersManager
        )
    }()

    private(set) lazy var syncSetupBookmarksPromoManager = makeSyncSetupPromoManager(.bookmarks) { [bookmarkManager] in
        bookmarkManager.bookmarksCount()
    }

    private(set) lazy var syncSetupAutofillPromoManager = makeSyncSetupPromoManager(.autofill) {
        guard let vault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter.shared) else { return 0 }
        return ((try? vault.accountsCount()) ?? 0) + ((try? vault.creditCardsCount()) ?? 0) + ((try? vault.identitiesCount()) ?? 0)
    }

    private func makeSyncSetupPromoManager(_ content: SyncPromoContent, contentCount: @escaping () -> Int) -> SyncPromoManager {
        SyncPromoManager(
            content: content,
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            syncService: syncService,
            contentCountProvider: contentCount,
            // App Store builds only offer DuckDuckGo; skipping the getter there avoids its main-thread web extension check.
            isDuckDuckGoPasswordManager: { AppVersion.isAppStoreBuild || AutofillPreferences().passwordManager == .duckduckgo },
            legacyStorage: KeyedStorage(storage: UserDefaults.standard),
            openSyncSettings: { [weak self] in
                self?.windowControllersManager.showPreferencesTab(withSelectedPane: .sync)
            },
            recordResult: { [weak self] in
                self?.promoService?.dismiss(promoId: $0, result: $1)
            }
        )
    }

    @MainActor private(set) lazy var quickFeedbackDiagnosticsCollector = QuickFeedbackDiagnosticsCollector(
        tabAndWindowCountProvider: windowControllersManager,
        memoryUsageMonitor: memoryUsageMonitor,
        launchDate: appLaunchDate
    )

    @MainActor private(set) lazy var internalFeedbackDeviceInfoProvider: InternalFeedbackDeviceInfoProviding =
        InternalFeedbackDeviceInfoProvider(diagnosticsCollector: quickFeedbackDiagnosticsCollector)

    @MainActor private(set) lazy var internalFeedbackAttachmentsProvider = InternalFeedbackAttachmentsProvider()

    @MainActor private(set) lazy var quickFeedbackService = QuickFeedbackService(
        attachmentsProvider: internalFeedbackAttachmentsProvider,
        firePublisher: fireCoordinator.fireViewModel.fire.burningDataPublisher
    )

    let tabCrashAggregator = TabCrashAggregator()
    let windowControllersManager: WindowControllersManager
    private let fireWindowOpenPixelReporter: FireWindowOpenPixelReporter
    private var onboardingDuckAIPathWindowRestorer: OnboardingDuckAIPathWindowRestorer?
    let tabSuspensionService: TabSuspensionService
    let subscriptionNavigationCoordinator: SubscriptionNavigationCoordinator

    let appearancePreferences: AppearancePreferences
    let dataClearingPreferences: DataClearingPreferences
    let startupPreferences: StartupPreferences
    let defaultBrowserPreferences: DefaultBrowserPreferences
    let downloadsPreferences: DownloadsPreferences
    let searchPreferences: SearchPreferences
    let tabsPreferences: TabsPreferences
    let autoplayPreferences: AutoplayPreferences
    let webTrackingProtectionPreferences: WebTrackingProtectionPreferences
    let cookiePopupProtectionPreferences: CookiePopupProtectionPreferences
    let aboutPreferences: AboutPreferences
    let dockPreferences: DockPreferencesModel
    let accessibilityPreferences: AccessibilityPreferences
    let duckPlayer: DuckPlayer

    let database: Database!
    let bookmarkDatabase: BookmarkDatabase
    let bookmarkManager: LocalBookmarkManager
    let bookmarkDragDropManager: BookmarkDragDropManager
    let historyCoordinator: HistoryCoordinator
    let fireproofDomains: FireproofDomains
    let bitwardenManager: BWManagement?
    let passwordManagerCoordinator: PasswordManagerCoordinator
    let webCacheManager: WebCacheManager
    let tld = TLD()
    let privacyFeatures: AnyPrivacyFeatures
    let brokenSitePromptLimiter: BrokenSitePromptLimiter
    let fireCoordinator: FireCoordinator
    let permissionManager: PermissionManager
    let websitePermissionDefaults: WebsitePermissionDefaults
    let notificationService: UserNotificationAuthorizationServicing
    let recentlyClosedCoordinator: RecentlyClosedCoordinating
    let downloadManager: FileDownloadManagerProtocol
    let downloadListCoordinator: DownloadListCoordinator
    let autoconsentManagement = AutoconsentManagement()
    let attributedMetricManager: AttributedMetricManager
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    let burnerDuckAiStorageRegistry: BurnerDuckAiStorageRegistry?
    let attachmentPrivacyDisclosureStore: AttachmentPrivacyDisclosureStoring = AttachmentPrivacyDisclosureStore()
    private let duckAiTermsOfServiceChatsObserver: DuckAiTermsOfServiceChatsObserver?

    private var updateProgressCancellable: AnyCancellable?

    @MainActor
    private(set) lazy var duckAiLauncherPromo = DuckAiLauncherPromo(featureFlagger: featureFlagger, keyValueStore: keyValueStore)

    /// Shared by every Duck.ai omnibar and the New Tab Page, so the chats table is observed once.
    @MainActor
    private(set) lazy var aiChatPromptSuggestionsProvider = AIChatPromptSuggestionsProvider(
        keyValueStore: keyValueStore,
        featureFlagger: featureFlagger,
        chatsObserver: duckAiNativeStorageHandler as? DuckAiNativeChatsObserving
    )

    @MainActor
    private(set) lazy var localModelAccessPrompt = LocalModelAccessPrompt(themeManager: themeManager,
                                                                            translateOffers: aiChatBrowserToolsService.permissionPrompts)

    @MainActor
    private(set) lazy var aiChatScreenshotCaptureService = AIChatScreenshotCaptureService()

    @MainActor
    private(set) lazy var newTabPageCoordinator: NewTabPageCoordinator = NewTabPageCoordinator(
        appearancePreferences: appearancePreferences,
        customizationModel: newTabPageCustomizationModel,
        bookmarkManager: bookmarkManager,
        faviconManager: faviconManager,
        duckPlayerHistoryEntryTitleProvider: duckPlayer,
        activeRemoteMessageModel: activeRemoteMessageModel,
        historyCoordinator: historyCoordinator,
        contentBlocking: privacyFeatures.contentBlocking,
        fireproofDomains: fireproofDomains,
        privacyStats: privacyStats,
        autoconsentStats: autoconsentStats,
        cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
        freemiumDBPPromotionViewCoordinator: freemiumDBPPromotionViewCoordinator,
        tld: tld,
        fireCoordinator: fireCoordinator,
        keyValueStore: keyValueStore,
        visualizeFireAnimationDecider: visualizeFireSettingsDecider,
        featureFlagger: featureFlagger,
        windowControllersManager: windowControllersManager,
        tabsPreferences: tabsPreferences,
        newTabPageAIChatShortcutSettingProvider: NewTabPageAIChatShortcutSettingProvider(aiChatMenuConfiguration: aiChatMenuConfiguration),
        winBackOfferPromotionViewCoordinator: winBackOfferPromotionViewCoordinator,
        subscriptionCardVisibilityManager: homePageSetUpDependencies.subscriptionCardVisibilityManager,
        protectionsReportModel: newTabPageProtectionsReportModel,
        homePageContinueSetUpModelPersistor: homePageSetUpDependencies.continueSetUpModelPersistor,
        nextStepsCardsPersistor: homePageSetUpDependencies.nextStepsCardsPersistor,
        subscriptionCardPersistor: homePageSetUpDependencies.subscriptionCardPersistor,
        duckPlayerPreferences: DuckPlayerPreferencesUserDefaultsPersistor(),
        syncService: syncService,
        pinningManager: pinningManager,
        promoService: promoService,
        dockCustomization: dockCustomization,
        addToDockVideoPresenter: addToDockVideoPresenter
    )

    private(set) lazy var aiChatTabOpener: AIChatTabOpening = AIChatTabOpener(
        promptHandler: AIChatPromptHandler.shared,
        aiChatTabManaging: windowControllersManager,
        entryPointReporter: AIChatEntryPointReporter(sourceHandler: aiChatConversationSourceHandler)
    )
    /// The one action every chat import entry point calls.
    private(set) lazy var aiChatImportAction: AIChatImportOpening = AIChatImportAction(
        featureFlagger: featureFlagger,
        aiChatMenuConfiguration: aiChatMenuConfiguration,
        tabOpener: aiChatTabOpener
    )
    /// App-scoped mailbox that carries the surface that opened a Duck.ai chat to the conversation pixels.
    /// Open surfaces stamp it via `NSApp.delegateTyped.aiChatConversationSourceHandler`; the user-script
    /// handler is injected the same instance.
    let aiChatConversationSourceHandler = AIChatConversationSourceHandler()
    /// The app's single owner of the Duck.ai bonus record, shared by every consumer.
    let aiChatBonusService = AIChatBonusService()
    /// The bonus offer bridge handler and message log, shared by every Duck.ai tab.
    let aiChatBonusOffer: AIChatBonusOfferDependencies
    let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    /// Runs only while `aiChatSidebarSkills` is on; otherwise it serves the bundled skills and leaves the folder alone.
    let aiChatSkillStore: AIChatSkillStore
    let selectionSkillActions: SelectionSkillActions
    let selectionToolsConfigs: SelectionToolsConfigs
    let aiChatSessionStore: AIChatSessionStoring

    let aiChatBrowserToolsService: AIChatBrowserToolsService
    let localModelService: AIChatLocalModelService
    let aiChatPreferences: AIChatPreferences
    let promptBarPreferences: PromptBarPreferences
    private(set) var aiChatHistoryCleaner: AIChatHistoryCleaning!

    /// Shared across the native address-bar omnibar and the New Tab Page omnibar so that model-selection
    /// changes in either propagate through `selectedModelIdPublisher` to the other.
    let aiChatPreferencesPersistor: AIChatPreferencesPersisting = AIChatPreferencesPersistor()

    private(set) lazy var aiChatSuggestionsReader: AIChatSuggestionsReading = MainActor.assumeMainThread {
        AIChatSuggestionsReader(
            suggestionsReader: SuggestionsReader(
                featureFlagger: featureFlagger,
                privacyConfig: privacyFeatures.contentBlocking.privacyConfigurationManager,
                nativeStorageHandler: duckAiNativeStorageHandler,
                featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger)
            ),
            historySettings: AIChatHistorySettings(
                privacyConfig: privacyFeatures.contentBlocking.privacyConfigurationManager
            )
        )
    }

    let privacyStats: PrivacyStatsCollecting
    let autoconsentStats: AutoconsentStatsCollecting
    private var autoconsentEventCoordinator: AutoconsentEventCoordinator?
    let activeRemoteMessageModel: ActiveRemoteMessageModel
    let newTabPageCustomizationModel: NewTabPageCustomizationModel
    private(set) lazy var newTabPageProtectionsReportModel: NewTabPageProtectionsReportModel = NewTabPageProtectionsReportModel(
        privacyStats: privacyStats,
        autoconsentStats: autoconsentStats,
        keyValueStore: keyValueStore,
        burnAnimationSettingChanges: visualizeFireSettingsDecider.shouldShowFireAnimationPublisher,
        showBurnAnimation: visualizeFireSettingsDecider.shouldShowFireAnimation,
        isAutoconsentEnabled: { self.cookiePopupProtectionPreferences.isAutoconsentEnabled },
        getLegacyIsViewExpandedSetting: settingsMigrator.isViewExpanded,
        getLegacyActiveFeedSetting: settingsMigrator.activeFeed
    )
    private let settingsMigrator = NewTabPageProtectionsReportSettingsMigrator(legacyKeyValueStore: UserDefaultsWrapper<Any>.sharedDefaults)

    let remoteMessagingClient: RemoteMessagingClient!
    let onboardingContextualDialogsManager: ContextualOnboardingDialogTypeProviding & ContextualOnboardingStateUpdater & ContextualOnboardingPathStarting
    let onboardingAIModelsPrefetcher: OnboardingAIModelsPrefetching

    @MainActor
    var isOnboardingReadyForPrompts: Bool {
        OnboardingActionsManager.isOnboardingFinished && onboardingContextualDialogsManager.state == .onboardingCompleted
    }

    let defaultBrowserAndDockPromptService: DefaultBrowserAndDockPromptService
    let eventHubIntegration: MacOSEventHubIntegration
    private lazy var webNotificationClickHandler = WebNotificationClickHandler(tabFinder: windowControllersManager)
    @MainActor private lazy var syncLoginNotificationClickHandler = SyncLoginNotificationClickHandler(
        featureFlagger: featureFlagger,
        syncService: { [weak self] in self?.syncService },
        windowControllers: windowControllersManager
    )
    let userChurnService: UserChurnService
    let userChurnScheduler: UserChurnBackgroundActivityScheduler
    let defaultBrowserWinBackConfirmationMonitor: DefaultBrowserConfirmationMonitor
    lazy var vpnUpsellPopoverPresenter = DefaultVPNUpsellPopoverPresenter(
        subscriptionManager: subscriptionManager,
        buttonDelegate: vpnUpsellToolbarButtonPromoDelegate
    )
    let themeManager: ThemeManager

    let wideEvent: WideEventManaging
    let freeTrialConversionService: FreeTrialConversionInstrumentationService
    let subscriptionManager: any SubscriptionManager

    public let subscriptionUIHandler: SubscriptionUIHandling

    private(set) lazy var sessionRestorePromptCoordinator = SessionRestorePromptCoordinator(pixelFiring: PixelKit.shared)
    let brokenSitePromptPresentationCoordinator = BrokenSitePromptPresentationCoordinator()

    // MARK: - Automation Server
    private var automationServer: AutomationServer?
    private let launchOptionsHandler = LaunchOptionsHandler()

    // MARK: - Freemium DBP
    public let freemiumDBPFeature: FreemiumDBPFeature
    public let freemiumDBPPromotionViewCoordinator: FreemiumDBPPromotionViewCoordinator
    private var freemiumDBPScanResultPolling: FreemiumDBPScanResultPolling?

    var configurationStore = ConfigurationStore()
    var configurationManager: ConfigurationManager
    var configurationURLProvider: CustomConfigurationURLProviding

    // MARK: - VPN

    public let vpnSettings = VPNSettings(defaults: .netP)
    let networkSignalsProvider: NetworkSignalsProviding
    let memoryPressureProvider: MemoryPressureProviding

    private lazy var vpnAppEventsHandler = VPNAppEventsHandler(
        featureGatekeeper: DefaultVPNFeatureGatekeeper(vpnUninstaller: VPNUninstaller(pinningManager: pinningManager), subscriptionManager: subscriptionManager),
        featureFlagOverridesPublisher: featureFlagOverridesPublishingHandler.flagDidChangePublisher,
        loginItemsManager: LoginItemsManager(),
        defaults: .netP)
    private var vpnSubscriptionEventHandler: VPNSubscriptionEventsHandler?

    private var vpnXPCClient: VPNControllerXPCClient {
        VPNControllerXPCClient.shared
    }

    lazy var vpnUpsellVisibilityManager: VPNUpsellVisibilityManager = {
        return VPNUpsellVisibilityManager(
            isNewUser: AppDelegate.isNewUser,
            subscriptionManager: subscriptionManager,
            defaultBrowserProvider: SystemDefaultBrowserProvider(),
            contextualOnboardingPublisher: onboardingContextualDialogsManager.isContextualOnboardingCompletedPublisher.eraseToAnyPublisher(),
            timerDuration: vpnUpsellUserDefaultsPersistor.expectedUpsellTimeInterval
        )
    }()

    lazy var vpnUpsellToolbarButtonPromoDelegate = VPNUpsellToolbarButtonPromoDelegate( // swiftlint:disable:this weak_delegate
        visibilityManager: vpnUpsellVisibilityManager,
        persistor: vpnUpsellUserDefaultsPersistor
    )

    lazy var vpnUpsellDotBadgePromoDelegate = VPNUpsellDotBadgePromoDelegate( // swiftlint:disable:this weak_delegate
        visibilityManager: vpnUpsellVisibilityManager,
        persistor: vpnUpsellUserDefaultsPersistor
    )

    lazy var bookmarksBarSyncPromoDelegate: BookmarksBarSyncPromoDelegate = { // swiftlint:disable:this weak_delegate
        BookmarksBarSyncPromoDelegate(
            featureFlagger: featureFlagger,
            syncService: syncService,
            isBookmarksBarSettingOn: { [keyValueStore] in
                AppearancePreferencesUserDefaultsPersistor(keyValueStore: keyValueStore).showBookmarksBar
            },
            legacyStorage: KeyedStorage(storage: UserDefaults.standard),
            recordResult: { [weak self] in
                self?.promoService?.dismiss(promoId: $0, result: $1)
            }
        )
    }()

    lazy var bookmarkAddedSyncPromoDelegate: BookmarkAddedSyncPromoDelegate = { // swiftlint:disable:this weak_delegate
        BookmarkAddedSyncPromoDelegate(
            featureFlagger: featureFlagger,
            syncService: syncService,
            storage: KeyedStorage(storage: UserDefaults.standard),
            recordResult: { [weak self] in
                self?.promoService?.dismiss(promoId: $0, result: $1)
            }
        )
    }()

    lazy var bookmarksEmptyStatePromoDelegate: BookmarksEmptyStatePromoDelegate = { // swiftlint:disable:this weak_delegate
        BookmarksEmptyStatePromoDelegate(
            hasTopLevelEntitiesProvider: { [bookmarkManager] in
                bookmarkManager.hasTopLevelEntities()
            },
            bookmarksChangedPublisher: bookmarkManager.listPublisher.map { _ in }.eraseToAnyPublisher(),
            dataImportCompletedPublisher: NotificationCenter.default.publisher(for: .dataImportComplete).map { _ in }.eraseToAnyPublisher(),
            syncService: syncService,
            recordResult: { [weak self] in
                self?.promoService?.dismiss(promoId: $0, result: $1)
            }
        )
    }()

    lazy var autofillEmptyStatePromoDelegate: AutofillEmptyStatePromoDelegate = { // swiftlint:disable:this weak_delegate
        AutofillEmptyStatePromoDelegate(
            isAnyCategoryEmptyProvider: {
                guard let vault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter.shared) else { return false }
                return (try? vault.accountsCount()) == 0 || (try? vault.identitiesCount()) == 0 || (try? vault.creditCardsCount()) == 0
            },
            dataImportCompletedPublisher: NotificationCenter.default.publisher(for: .dataImportComplete).map { _ in }.eraseToAnyPublisher(),
            syncService: syncService,
            recordResult: { [weak self] in
                self?.promoService?.dismiss(promoId: $0, result: $1)
            }
        )
    }()

    @MainActor
    private(set) lazy var extensionsPasswordSettingsPromoDelegate = makeExtensionsPromoDelegate(source: .settings) // swiftlint:disable:this weak_delegate

    @MainActor
    private(set) lazy var extensionsImportFlowPromoDelegate = makeExtensionsPromoDelegate(source: .importSummary, offersDiscovery: false) // swiftlint:disable:this weak_delegate

    @MainActor
    private(set) lazy var extensionsPasswordsEmptyStatePromoDelegate = makeExtensionsPromoDelegate(source: .passwordsEmptyState) // swiftlint:disable:this weak_delegate

    @MainActor
    private(set) lazy var extensionsAddressBarPromoDelegate = makeExtensionsPromoDelegate(source: .addressBarSuggestions) // swiftlint:disable:this weak_delegate

    @MainActor
    private(set) lazy var extensionsAutofillDropdownPromoDelegate = makeExtensionsPromoDelegate(source: .autofillDropdown) // swiftlint:disable:this weak_delegate

    /// Each extensions promo needs its own: an instance tracks a single showing.
    @MainActor
    private func makeExtensionsPromoDelegate(source: ExtensionsPromoSource, offersDiscovery: Bool = true) -> ExtensionsPromoDelegate {
        ExtensionsPromoDelegate(
            decider: makePasswordManagerPromoOfferDecider(),
            offersDiscovery: offersDiscovery,
            offerChanges: passwordManagerPromoOfferChanges,
            source: source
        )
    }

    @MainActor
    func makePasswordManagerPromoOfferDecider() -> PasswordManagerPromoOfferDecider {
        PasswordManagerPromoOfferDecider(
            availability: webExtensionAvailability,
            featureFlagger: featureFlagger,
            webExtensionManager: { [weak self] in self?.webExtensionManager },
            detectedExtensions: DetectedPasswordManagerExtensionsStore(keyValueStore: keyValueStore, featureFlagger: featureFlagger)
        )
    }

    /// Fires when the password manager offer may have changed.
    var passwordManagerPromoOfferChanges: AnyPublisher<Void, Never> {
        featureFlagger.updatesPublisher
            .merge(with: NotificationCenter.default.publisher(for: .chromeWebStoreExtensionChanged).asVoid())
            .merge(with: NotificationCenter.default.publisher(for: .dataImportComplete).asVoid())
            .merge(with: NotificationCenter.default.publisher(for: .dataImportStarted).asVoid())
            .eraseToAnyPublisher()
    }

    lazy var vpnUpsellUserDefaultsPersistor: VPNUpsellUserDefaultsPersistor = {
        return VPNUpsellUserDefaultsPersistor(keyValueStore: keyValueStore)
    }()

    // MARK: - Home Page Continue Set Up Model

    // Note: Using UserDefaultsWrapper as legacy store here because the pre-existed code used it.
    lazy var homePageSetUpDependencies: HomePageSetUpDependencies = {
        return HomePageSetUpDependencies(subscriptionManager: subscriptionManager,
                                         keyValueStore: keyValueStore,
                                         legacyKeyValueStore: UserDefaultsWrapper<Any>.sharedDefaults)
    }()

    // MARK: - DBP

    private lazy var dataBrokerProtectionSubscriptionEventHandler: DataBrokerProtectionSubscriptionEventHandler = {
        let authManager = DataBrokerAuthenticationManagerBuilder.buildAuthenticationManager(subscriptionManager: subscriptionManager)
        return DataBrokerProtectionSubscriptionEventHandler(featureDisabler: DataBrokerProtectionFeatureDisabler(),
                                                            authenticationManager: authManager,
                                                            pixelHandler: DataBrokerProtectionMacOSPixelsHandler())
    }()

    /// The fake subscription state set from the debug menu, which replaces the real one in Settings for internal users.
    lazy var subscriptionStateSimulator: SubscriptionStateSimulating = SubscriptionStateSimulator(
        keyValueStore: keyValueStore,
        isAllowed: { [internalUserDecider] in internalUserDecider.isInternalUser }
    )

    // MARK: - Win-back Campaign
    lazy var winBackOfferVisibilityManager: WinBackOfferVisibilityManaging = {
        let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging
        let buildType = StandardApplicationBuildType()
        if buildType.isDebugBuild || buildType.isReviewBuild {
            let winBackOfferDebugStore = WinBackOfferDebugStore(keyValueStore: keyValueStore)
            let dateProvider: () -> Date = { winBackOfferDebugStore.simulatedTodayDate }
            winBackOfferVisibilityManager = WinBackOfferVisibilityManager(subscriptionManager: subscriptionManager,
                                                                        winbackOfferStore: winbackOfferStore,
                                                                        winbackOfferFeatureFlagProvider: winbackOfferFeatureFlagProvider,
                                                                        dateProvider: dateProvider,
                                                                        timeBeforeOfferAvailability: .seconds(5))
        } else {
            winBackOfferVisibilityManager = WinBackOfferVisibilityManager(subscriptionManager: subscriptionManager,
                                                                          winbackOfferStore: winbackOfferStore,
                                                                          winbackOfferFeatureFlagProvider: winbackOfferFeatureFlagProvider)
        }
        return winBackOfferVisibilityManager
    }()

    lazy var winbackOfferStore: WinbackOfferStoring = {
        return WinbackOfferStore(keyValueStore: keyValueStore)
    }()

    private lazy var winbackOfferFeatureFlagProvider: WinBackOfferFeatureFlagProvider = {
        return WinBackOfferFeatureFlagger(featureFlagger: featureFlagger)
    }()

    lazy var winBackOfferPromptPresenter: WinBackOfferPromptPresenting = {
        return WinBackOfferPromptPresenter(visibilityManager: winBackOfferVisibilityManager,
                                          subscriptionManager: subscriptionManager)
    }()

    lazy var winBackOfferPromotionViewCoordinator: WinBackOfferPromotionViewCoordinator = {
        return WinBackOfferPromotionViewCoordinator(winBackOfferVisibilityManager: winBackOfferVisibilityManager)
    }()

    let blackFridayCampaignProvider: BlackFridayCampaignProviding

    // MARK: - Wide Event Service

    @MainActor lazy var syncSetupAttemptTracker = SyncSetupAttemptTracker(
        wideEvent: wideEvent,
        isEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.sendSyncSetupWideEvent) }
    )

    private lazy var wideEventService: WideEventService = {
        return WideEventService(
            wideEvent: wideEvent,
            subscriptionManager: subscriptionManager,
            isSyncSetupWideEventEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.sendSyncSetupWideEvent) }
        )
    }()

    private(set) var webExtensionManager: WebExtensionManaging?
    /// Whether a password manager extension has taken autofill over from DuckDuckGo.
    let webExtensionAutofillTakeover: WebExtensionAutofillTakeover
    private var nativeBitwardenRetirement: AnyObject?
    private(set) var webExtensionAvailability: WebExtensionAvailabilityProviding
    private let webExtensionManagerHolder = WebExtensionManagerHolder()
    private var webExtensionFeatureFlagHandler: AnyObject?
    private var webExtensionLifecycleCoordinatorStorage: Any?

    @available(macOS 15.4, *)
    var webExtensionLifecycleCoordinator: WebExtensionLifecycleCoordinator? {
        get { webExtensionLifecycleCoordinatorStorage as? WebExtensionLifecycleCoordinator }
        set { webExtensionLifecycleCoordinatorStorage = newValue }
    }
    private var youTubeAdBlockingCancellable: AnyCancellable?

    /// Holder class that allows `WebExtensionAvailability` to be created before `super.init()`,
    /// while still providing access to `webExtensionManager` which is set on `self` after `super.init()`.
    private final class WebExtensionManagerHolder {
        weak var appDelegate: AppDelegate?
        var manager: WebExtensionManaging? {
            appDelegate?.webExtensionManager
        }
    }

    private var didFinishLaunching = false

    var updateController: UpdateController?
    private var updateNotificationPromoBridge: UpdateNotificationPromoBridge?
    let dockCustomization: DockCustomization
    let addToDockVideoPresenter: AddToDockVideoPresenting

    @UserDefaultsWrapper(key: .firstLaunchDate, defaultValue: Date.monthAgo)
    static var firstLaunchDate: Date

    @UserDefaultsWrapper
    private var didCrashDuringCrashHandlersSetUp: Bool

    static var isNewUser: Bool {
        return firstLaunchDate >= Date.weekAgo
    }

    static var twoDaysPassedSinceFirstLaunch: Bool {
        return firstLaunchDate.daysSinceNow() >= 2
    }

    let memoryUsageMonitor: MemoryUsageMonitor
    /// Optional `var` because its `syncServiceProvider` closure captures `self`,
    /// which is unavailable before `super.init()`. Initialized immediately after `super.init()`.
    var memoryPressureReporter: MemoryPressureReporter?
    let memoryUsageThresholdReporter: MemoryUsageThresholdReporter
    /// Optional `var` because its `syncServiceProvider` closure captures `self`,
    /// which is unavailable before `super.init()`. Initialized immediately after `super.init()`.
    var memoryUsageIntervalReporter: MemoryUsageIntervalReporter?

    let startupProfiler: StartupProfiler
    private var startupMetricsReporter: PerformanceMetricsReporter?

    /// The date this app instance was launched, used for computing uptime in memory pixels.
    private let appLaunchDate = Date()

    @MainActor
    // swiftlint:disable cyclomatic_complexity
    override init() {
        // NordPass loads under `safari-web-extension:`. Registered before any web view configuration exists.
        if #available(macOS 15.4, *) {
            WKWebExtension.MatchPattern.registerCustomURLScheme(URL.NavigationalScheme.safariWebExtension.rawValue)
        }
        let startupProfiler = StartupProfiler()
        let profilerToken = startupProfiler.startMeasuring(.appDelegateInit)
        defer {
            profilerToken.stop()
        }

        self.startupProfiler = startupProfiler

        if [.unitTests, .integrationTests].contains(AppVersion.runType) {
            keyStore = (NSClassFromString("MockEncryptionKeyStore") as? EncryptionKeyStoring.Type)!.init()
        } else {
            keyStore = EncryptionKeyStore()
        }

        // will not add crash handlers and will fire pixel on applicationDidFinishLaunching if didCrashDuringCrashHandlersSetUp == true
        let didCrashDuringCrashHandlersSetUp = UserDefaultsWrapper(key: .didCrashDuringCrashHandlersSetUp, defaultValue: false)
        _didCrashDuringCrashHandlersSetUp = didCrashDuringCrashHandlersSetUp
        if case .normal = AppVersion.runType,
           !didCrashDuringCrashHandlersSetUp.wrappedValue {

            didCrashDuringCrashHandlersSetUp.wrappedValue = true
            CrashLogMessageExtractor.setUp(swapCxaThrow: false)
            didCrashDuringCrashHandlersSetUp.wrappedValue = false
        }

        if AppVersion.runType.requiresEnvironment {
            let keyRead = Self.readEncryptionKeyRetryingKeychainAccess(keyStore: keyStore,
                                                                      startupProfiler: startupProfiler)
            keychainReadErrorStatus = keyRead.firstFailureStatus
            fileStore = EncryptedFileStore(encryptionKey: keyRead.key)
        } else {
            keychainReadErrorStatus = nil
            fileStore = EncryptedFileStore()
        }

        let internalUserDeciderStore = InternalUserDeciderStore(fileStore: fileStore)
        if LaunchOptionsHandler().isInternalUserRequested {
            internalUserDeciderStore.isInternalUser = true
        }
        internalUserDecider = DefaultInternalUserDecider(store: internalUserDeciderStore)

        if AppVersion.runType.requiresEnvironment {
            Self.configurePixelKit(isInternalUser: internalUserDecider.isInternalUser)
        }

        let startupFailureInstrumentation = StartupFailureMetrics()
        self.startupFailureInstrumentation = startupFailureInstrumentation
        if AppVersion.runType.requiresEnvironment {
            startupFailureInstrumentation.recordUserReturnedToApp()
        }

#if DEBUG
        Self.prepareIntegrationTestsKeyValueStoresLocation()
#endif
        do {
            keyValueStore = try KeyValueFileStore(location: Self.keyValueStoresLocation, name: "AppKeyValueStore")
            // perform a dummy read to ensure that KVS is accessible
            _ = try keyValueStore.object(forKey: AppearancePreferencesUserDefaultsPersistor.Key.newTabPageIsProtectionsReportVisible.rawValue)
        } catch {
            PixelKit.fire(DebugEvent(GeneralPixel.keyValueFileStoreInitError, error: error))
            startupFailureInstrumentation.recordFailure()
            Thread.sleep(forTimeInterval: 1)
            fatalError("Could not prepare key value store: \(error.localizedDescription)")
        }

        bookmarkDatabase = BookmarkDatabase()

        if AppVersion.runType.requiresEnvironment {
            let commonDatabase = Database(onStartupFailure: startupFailureInstrumentation.recordFailure)
            database = commonDatabase

            database.db.loadStore { _, error in
                guard let error = error else { return }

                switch error {
                case CoreDataDatabase.Error.containerLocationCouldNotBePrepared(let underlyingError):
                    PixelKit.fire(DebugEvent(GeneralPixel.dbContainerInitializationError(error: underlyingError)))
                default:
                    PixelKit.fire(DebugEvent(GeneralPixel.dbInitializationError(error: error)))
                }

                startupFailureInstrumentation.recordFailure()
                // Give Pixel a chance to be sent, but not too long
                Thread.sleep(forTimeInterval: 1)
                fatalError("Could not load DB: \(error.localizedDescription)")
            }

            do {
                let formFactorFavMigration = BookmarkFormFactorFavoritesMigration()
                let favoritesOrder = try formFactorFavMigration.getFavoritesOrderFromPreV4Model(dbContainerLocation: BookmarkDatabase.defaultDBLocation,
                                                                                                dbFileURL: BookmarkDatabase.defaultDBFileURL)
                bookmarkDatabase.preFormFactorSpecificFavoritesFolderOrder = favoritesOrder
            } catch {
                PixelKit.fire(DebugEvent(GeneralPixel.bookmarksCouldNotLoadDatabase(error: error)))
                startupFailureInstrumentation.recordFailure()
                Thread.sleep(forTimeInterval: 1)
                fatalError("Could not create Bookmarks database stack: \(error.localizedDescription)")
            }

            bookmarkDatabase.db.loadStore { context, error in
                guard let context = context else {
                    PixelKit.fire(DebugEvent(GeneralPixel.bookmarksCouldNotLoadDatabase(error: error)))
                    startupFailureInstrumentation.recordFailure()
                    Thread.sleep(forTimeInterval: 1)
                    fatalError("Could not create Bookmarks database stack: \(error?.localizedDescription ?? "err")")
                }

                let legacyDB = commonDatabase.db.makeContext(concurrencyType: .privateQueueConcurrencyType)
                legacyDB.performAndWait {
                    LegacyBookmarksStoreMigration.setupAndMigrate(from: legacyDB, to: context)
                }
            }
        } else {
            database = nil
        }

        let privacyConfigurationManager: PrivacyConfigurationManager
        let buildType = StandardApplicationBuildType()

        // When TEST_PRIVACY_CONFIG_PATH is set, skip cached config to use the test config from embedded data provider
        let useTestConfig = (buildType.isDebugBuild || buildType.isReviewBuild) && ProcessInfo.processInfo.environment[AppPrivacyConfigurationDataProvider.EnvironmentKeys.testPrivacyConfigPath] != nil

        // Clear cached config before loading it when the override source changes or is no longer eligible.
        let overrideMarker = PrivacyConfigurationOverrideMarker(defaults: UserDefaults.appConfiguration)
        overrideMarker.resetIfNeeded(userDefaults: .standard, isInternalUser: internalUserDecider.isInternalUser) { [configurationStore] in
            configurationStore.removeStoredPrivacyConfiguration()
        }

        let fetchedEtag: String? = useTestConfig ? nil : configurationStore.loadEtag(for: .privacyConfiguration)
        let fetchedData: Data? = useTestConfig ? nil : configurationStore.loadData(for: .privacyConfiguration)

        if useTestConfig {
            Logger.general.log("[DDG-TEST-CONFIG] Skipping cached privacy config to use TEST_PRIVACY_CONFIG_PATH")
        }

        if AppVersion.runType.requiresEnvironment {
            privacyConfigurationManager = PrivacyConfigurationManager(
                fetchedETag: fetchedEtag,
                fetchedData: fetchedData,
                embeddedDataProvider: AppPrivacyConfigurationDataProvider(),
                localProtection: LocalUnprotectedDomains(database: database.db),
                errorReporting: AppContentBlocking.debugEvents,
                internalUserDecider: internalUserDecider
            )
        } else {
            privacyConfigurationManager = PrivacyConfigurationManager(
                fetchedETag: fetchedEtag,
                fetchedData: fetchedData,
                embeddedDataProvider: AppPrivacyConfigurationDataProvider(),
                localProtection: LocalUnprotectedDomains(database: nil),
                errorReporting: AppContentBlocking.debugEvents,
                internalUserDecider: internalUserDecider
            )
        }

        let onboardingAIModelsPrefetcher = OnboardingAIModelsPrefetcher.make(privacyConfigurationManager: privacyConfigurationManager)
        self.onboardingAIModelsPrefetcher = onboardingAIModelsPrefetcher

        let featureFlagger: FeatureFlagger
        if [.unitTests, .integrationTests, .xcPreviews].contains(AppVersion.runType)  {
            featureFlagger = MockFeatureFlagger()
            self.contentScopeExperimentsManager = MockContentScopeExperimentManager()

        } else {
            let featureFlagOverrides = FeatureFlagLocalOverrides(
                keyValueStore: UserDefaults.appConfiguration,
                actionHandler: featureFlagOverridesPublishingHandler
            )
            let defaultFeatureFlagger = DefaultFeatureFlagger(
                internalUserDecider: internalUserDecider,
                privacyConfigManager: privacyConfigurationManager,
                localOverrides: featureFlagOverrides,
                allowOverrides: { [internalUserDecider, isRunningUITests=[.uiTests, .uiTestsOnboarding].contains(AppVersion.runType)] in
                    internalUserDecider.isInternalUser || isRunningUITests
                },
                experimentManager: ExperimentCohortsManager(
                    store: ExperimentsDataStore(),
                    fireCohortAssigned: PixelKit.fireExperimentEnrollmentPixel(subfeatureID:experiment:)
                ),
                for: FeatureFlag.self,
                clearOverridesForNonInternalUser: true
            )
            featureFlagger = defaultFeatureFlagger
            self.contentScopeExperimentsManager = defaultFeatureFlagger

            featureFlagOverrides.applyUITestsFeatureFlagsIfNeeded()
        }
        self.featureFlagger = featureFlagger
        startupFailureInstrumentation.configure(featureFlagger: featureFlagger, feature: FeatureFlag.startupFailureMetrics)
        if AppVersion.runType.requiresEnvironment {
            startupFailureInstrumentation.recordUserReturnedToApp()
        }
        self.dockCustomization = DockCustomizer(featureFlagger: featureFlagger)
        self.addToDockVideoPresenter = AddToDockVideoPresenter()
        webExtensionAutofillTakeover = WebExtensionAutofillTakeover()

        // Created at launch so the VPN issues observer catches notifications before the first report
        networkSignalsProvider = NetworkSignalsProvider(
            pathProvider: NetworkPathMonitor(),
            vpnConnectivityIssuesProvider: ConnectivityIssueObserverThroughDistributedNotifications(),
            pingQualityProvider: HostnamePinger(host: NetworkSignalsProvider.pingHost, timeout: NetworkSignalsProvider.lookupTimeout))

        memoryPressureProvider = MemoryPressureMonitor()

        webExtensionAvailability = WebExtensionAvailability(
            featureFlagger: featureFlagger,
            webExtensionManagerProvider: { [webExtensionManagerHolder] in
                webExtensionManagerHolder.manager
            }
        )

        wideEvent = WideEvent(
            isDevMode: !BuildFlags.isProductionBuild,
            featureFlagProvider: WideEventFeatureFlagAdapter(featureFlagger: featureFlagger)
        )

        aiChatSessionStore = AIChatSessionStore(featureFlagger: featureFlagger)
        aiChatMenuConfiguration = AIChatMenuConfiguration(
            storage: DefaultAIChatPreferencesStorage(),
            remoteSettings: AIChatRemoteSettings(
                privacyConfigurationManager: privacyConfigurationManager
            ),
            featureFlagger: featureFlagger
        )
        aiChatSkillStore = AIChatSkillStore(
            userFolder: AIChatUserSkillFolder(root: URL.sandboxApplicationSupportURL.appendingPathComponent("Skills", isDirectory: true))
        )
        aiChatSkillStore.run(isEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatSidebarSkills) },
                             changes: featureFlagger.updatesPublisher)
        selectionSkillActions = SelectionSkillActions(userSkills: { [aiChatSkillStore] in aiChatSkillStore.currentUserSkills },
                                                      aiChatMenuConfiguration: aiChatMenuConfiguration)
        selectionToolsConfigs = SelectionToolsConfigs(
            featureFlagger: featureFlagger,
            aiChatMenuConfiguration: aiChatMenuConfiguration,
            preferences: DefaultAIChatPreferencesStorage(),
            privacyConfigurationManager: privacyConfigurationManager,
            skillActions: selectionSkillActions
        )

        appearancePreferences = AppearancePreferences(
            keyValueStore: keyValueStore,
            privacyConfigurationManager: privacyConfigurationManager,
            pixelFiring: PixelKit.shared,
            featureFlagger: featureFlagger,
            aiChatMenuConfig: aiChatMenuConfiguration
        )

#if DEBUG
        if AppVersion.runType.requiresEnvironment {
            bookmarkManager = LocalBookmarkManager(
                bookmarkStore: LocalBookmarkStore(
                    bookmarkDatabase: bookmarkDatabase,
                    favoritesDisplayMode: appearancePreferences.favoritesDisplayMode
                ),
                appearancePreferences: appearancePreferences
            )
            historyCoordinator = HistoryCoordinator(
                historyStoring: EncryptedHistoryStore(
                    context: self.database.db.makeContext(concurrencyType: .privateQueueConcurrencyType, name: "History")
                )
            )
        } else {
            bookmarkManager = LocalBookmarkManager(bookmarkStore: BookmarkStoreMock(), appearancePreferences: appearancePreferences)
            historyCoordinator = HistoryCoordinator(historyStoring: MockHistoryStore())
        }
#else
        bookmarkManager = LocalBookmarkManager(
            bookmarkStore: LocalBookmarkStore(
                bookmarkDatabase: bookmarkDatabase,
                favoritesDisplayMode: appearancePreferences.favoritesDisplayMode
            ),
            appearancePreferences: appearancePreferences
        )
        historyCoordinator = HistoryCoordinator(
            historyStoring: EncryptedHistoryStore(
                context: self.database.db.makeContext(concurrencyType: .privateQueueConcurrencyType, name: "History")
            )
        )
#endif
        bookmarkDragDropManager = BookmarkDragDropManager(bookmarkManager: bookmarkManager)

        // MARK: - Subscription configuration

        subscriptionUIHandler = SubscriptionUIHandler(windowControllersManagerProvider: {
            return Application.appDelegate.windowControllersManager
        })

        let subscriptionAppGroup = Bundle.main.appGroup(bundle: .subs)
        let subscriptionUserDefaults = UserDefaults(suiteName: subscriptionAppGroup)!
        let subscriptionEnvironment = DefaultSubscriptionManager.getSavedOrDefaultEnvironment(userDefaults: subscriptionUserDefaults)

        // Configuring V2 for migration
        let pixelHandler: SubscriptionPixelHandling = SubscriptionPixelHandler(source: .mainApp, pixelKit: PixelKit.shared)
        let keychainType = KeychainType.dataProtection(.named(subscriptionAppGroup))
        let keychainManager = KeychainManager(attributes: SubscriptionTokenKeychainStorage.defaultAttributes(keychainType: keychainType), pixelHandler: pixelHandler)
        let authService = DefaultOAuthService(baseURL: subscriptionEnvironment.authEnvironment.url,
                                              apiService: APIServiceFactory.makeAPIServiceForAuthV2(withUserAgent: UserAgent.duckDuckGoUserAgent()))
        let tokenStorage = SubscriptionTokenKeychainStorage(keychainManager: keychainManager, userDefaults: .subs) { accessType, error in
            PixelKit.fire(SubscriptionErrorPixel.subscriptionKeychainAccessError(accessType: accessType,
                                                                                 accessError: error,
                                                                                 source: KeychainErrorSource.browser),
                          frequency: .legacyDailyAndCount)
        }
        let backupTokenStorage = SubscriptionTokenKeychainStorage(keychainManager: keychainManager,
                                                                  userDefaults: .subs,
                                                                  field: .backupTokenContainer,
                                                                  errorEventsHandler: pixelHandler.backupKeychainErrorHandler())

        let isAuthV2WideEventEnabled = {
#if DEBUG
            return true
#else
            return subscriptionEnvironment.serviceEnvironment == .production
#endif
        }
        let authV2RefreshInstrumentation = DefaultAuthV2TokenRefreshInstrumentation(wideEvent: wideEvent,
                                                                                    isFeatureEnabled: isAuthV2WideEventEnabled)
        let authClient = DefaultOAuthClient(tokensStorage: tokenStorage,
                                            authService: authService,
                                            refreshEventMapping: authV2RefreshInstrumentation.eventMapping,
                                            backupStorage: backupTokenStorage,
                                            isBackupEnabled: { featureFlagger.isFeatureOn(.authBackupToken) },
                                            backupUserDefaults: subscriptionUserDefaults,
                                            backupEventMapping: pixelHandler.backupEventMapping())
        Logger.general.log("Configuring Subscription")
        var apiServiceForSubscription = APIServiceFactory.makeAPIServiceForSubscription(withUserAgent: UserAgent.duckDuckGoUserAgent())
        let subscriptionEndpointService = DefaultSubscriptionEndpointService(apiService: apiServiceForSubscription,
                                                                               baseURL: subscriptionEnvironment.serviceEnvironment.url)
        apiServiceForSubscription.authorizationRefresherCallback = { _ in

            guard let tokenContainer = try? tokenStorage.getTokenContainer() else {
                Logger.subscriptionTokensManagement.error("Unauthorized response, but no current token can be read to refresh")
                throw OAuthClientError.internalError("Missing refresh token")
            }

            if tokenContainer.decodedAccessToken.isExpired() {
                Logger.subscriptionTokensManagement.log("Unauthorized response with an expired access token, refreshing it")
                let tokens = try await authClient.getTokens(policy: .localForceRefresh, trigger: .backend)
                return tokens.accessToken
            } else {
                Logger.subscriptionTokensManagement.log("Unauthorized response with an unexpired access token, retrying with it")
                return tokenContainer.accessToken
            }
        }
        let subscriptionFeatureFlagger: FeatureFlaggerMapping<SubscriptionFeatureFlags> = FeatureFlaggerMapping { feature in
            switch feature {
            case .useSubscriptionUSARegionOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        subscriptionEnvironment.serviceEnvironment == .staging &&
                        subscriptionUserDefaults.storefrontRegionOverride == .usa)
            case .useSubscriptionROWRegionOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        subscriptionEnvironment.serviceEnvironment == .staging &&
                        subscriptionUserDefaults.storefrontRegionOverride == .restOfWorld)
            case .useSubscriptionNoProductsOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        subscriptionEnvironment.serviceEnvironment == .staging &&
                        subscriptionUserDefaults.noSubscriptionProductsOverride)
            }
        }

        let isInternalUserEnabled = { featureFlagger.internalUserDecider.isInternalUser }
        let pendingTransactionHandler = DefaultPendingTransactionHandler(userDefaults: subscriptionUserDefaults,
                                                                         pixelHandler: pixelHandler)
        let defaultSubscriptionManager = DefaultSubscriptionManager(storePurchaseManager: DefaultStorePurchaseManager(subscriptionFeatureMappingCache: subscriptionEndpointService,
                                                                                                                      subscriptionFeatureFlagger: subscriptionFeatureFlagger,
                                                                                                                      pendingTransactionHandler: pendingTransactionHandler),
                                                                    oAuthClient: authClient,
                                                                    userDefaults: subscriptionUserDefaults,
                                                                    subscriptionEndpointService: subscriptionEndpointService,
                                                                    subscriptionEnvironment: subscriptionEnvironment,
                                                                    pixelHandler: pixelHandler,
                                                                    isInternalUserEnabled: isInternalUserEnabled,
                                                                    wideEvent: wideEvent,
                                                                    isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                                                                    authV2TokenRefreshInstrumentation: authV2RefreshInstrumentation,
                                                                    isStripeProductsByPlanCountryEnabled: {
            featureFlagger.isFeatureOn(.stripeProductsByPlanCountry)
                                                                    })

        // Expired refresh token recovery
        let restoreFlow = DefaultAppStoreRestoreFlow(subscriptionManager: defaultSubscriptionManager,
                                                     storePurchaseManager: defaultSubscriptionManager.storePurchaseManager(),
                                                     pendingTransactionHandler: pendingTransactionHandler)
        let backupRecovery = BackupTokenRecovery(oAuthClient: authClient, pixelHandler: pixelHandler)
        let appStoreRecovery = AppStoreTokenRecovery(purchasePlatform: defaultSubscriptionManager.currentEnvironment.purchasePlatform,
                                                     restoreFlow: restoreFlow)
        defaultSubscriptionManager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [backupRecovery, appStoreRecovery],
                                                                                       missingTokenStrategies: [backupRecovery])

        subscriptionManager = defaultSubscriptionManager
        freeTrialConversionService = DefaultFreeTrialConversionInstrumentationService(
            wideEvent: wideEvent,
            pixelHandler: FreeTrialPixelHandler(),
            subscriptionFetcher: { try? await defaultSubscriptionManager.getSubscription() },
            isFeatureEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.freeTrialConversionWideEvent) }
        )
        freeTrialConversionService.startObservingSubscriptionChanges()

        pinnedTabsManagerProvider = PinnedTabsManagerProvider(sharedPinnedTabsManager: pinnedTabsManager)

        let windowControllersManager = WindowControllersManager(
            pinnedTabsManagerProvider: pinnedTabsManagerProvider,
            subscriptionFeatureAvailability: DefaultSubscriptionFeatureAvailability(
                privacyConfigurationManager: privacyConfigurationManager,
                purchasePlatform: defaultSubscriptionManager.currentEnvironment.purchasePlatform,
                featureFlagProvider: SubscriptionPageFeatureFlagAdapter(featureFlagger: featureFlagger)
            ),
            internalUserDecider: internalUserDecider,
            pinningManager: pinningManager,
            featureFlagger: featureFlagger
        )
        tabsPreferences = TabsPreferences(
            persistor: TabsPreferencesUserDefaultsPersistor(keyValueStore: UserDefaults.standard),
            windowControllersManager: windowControllersManager
        )
        autoplayPreferences = AutoplayPreferences()
        windowControllersManager.tabsPreferences = tabsPreferences
        self.windowControllersManager = windowControllersManager
        self.fireWindowOpenPixelReporter = FireWindowOpenPixelReporter(
            didRegisterWindowController: windowControllersManager.didRegisterWindowController.eraseToAnyPublisher()
        )

        pinnedTabsManagerProvider.tabsPreferences = tabsPreferences
        pinnedTabsManagerProvider.windowControllersManager = windowControllersManager

        // The flag also gates Apple Intelligence, so remote config could turn it on for everyone. The
        // downloadable model stays internal either way. Decided at launch: a change in internal status
        // applies after a relaunch.
        let downloadableModel: AIChatDownloadableLocalModel? = internalUserDecider.isInternalUser
            ? .llamaCpp(privacyConfigurationManager: privacyConfigurationManager)
            : nil
        localModelService = AIChatLocalModelService(featureFlagger: featureFlagger,
                                                     downloadableModel: downloadableModel,
                                                     autoOptInDefaults: .standard,
                                                     isAIFeaturesOn: { [aiChatMenuConfiguration] in aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature },
                                                     aiFeaturesUpdates: aiChatMenuConfiguration.valuesChangedPublisher.eraseToAnyPublisher())

        contentScopePreferences = ContentScopePreferences(windowControllersManager: windowControllersManager)
        webTrackingProtectionPreferences = WebTrackingProtectionPreferences(persistor: WebTrackingProtectionPreferencesUserDefaultsPersistor(), windowControllersManager: windowControllersManager)
        cookiePopupProtectionPreferences = CookiePopupProtectionPreferences(persistor: CookiePopupProtectionPreferencesUserDefaultsPersistor(), windowControllersManager: windowControllersManager)
        promptBarPreferences = PromptBarPreferences(persistor: PromptBarPreferencesUserDefaultsPersistor(keyValueStore: keyValueStore),
                                                    aiChatMenuConfiguration: aiChatMenuConfiguration)
        aiChatPreferences = AIChatPreferences(
            storage: DefaultAIChatPreferencesStorage(),
            aiChatMenuConfiguration: aiChatMenuConfiguration,
            windowControllersManager: windowControllersManager,
            featureFlagger: featureFlagger,
            promptBarPreferences: promptBarPreferences,
            localModelService: localModelService
        )

        let subscriptionNavigationCoordinator = SubscriptionNavigationCoordinator(
            tabShower: windowControllersManager,
            subscriptionManager: subscriptionManager
        )
        self.subscriptionNavigationCoordinator = subscriptionNavigationCoordinator

        themeManager = ThemeManager(appearancePreferences: appearancePreferences)

        let voiceChatPermissionOverride = DuckAiVoiceChatPermissionOverride()
        let websitePermissionDefaults = WebsitePermissionDefaults(
            storage: WebsitePermissionDefaultsUserDefaultsStorage(keyValueStore: keyValueStore),
            autoplayPreferences: autoplayPreferences
        )
        self.websitePermissionDefaults = websitePermissionDefaults
        let faviconRasterizer = FaviconRasterizer(featureFlagger: featureFlagger)
        self.faviconRasterizer = faviconRasterizer
#if DEBUG
        if AppVersion.runType.requiresEnvironment {
            fireproofDomains = FireproofDomains(store: FireproofDomainsStore(database: database.db, tableName: "FireproofDomains"), tld: tld)
            faviconManager = FaviconManager(cacheType: .standard(database.db), bookmarkManager: bookmarkManager, fireproofDomains: fireproofDomains, privacyConfigurationManager: privacyConfigurationManager, featureFlagger: featureFlagger, faviconRasterizer: faviconRasterizer)
            permissionManager = PermissionManager(store: LocalPermissionStore(database: database.db), decisionOverride: voiceChatPermissionOverride, defaults: websitePermissionDefaults)
        } else {
            fireproofDomains = FireproofDomains(store: FireproofDomainsStore(context: nil), tld: tld)
            faviconManager = FaviconManager(cacheType: .inMemory, bookmarkManager: bookmarkManager, fireproofDomains: fireproofDomains, privacyConfigurationManager: privacyConfigurationManager, featureFlagger: featureFlagger, faviconRasterizer: faviconRasterizer)
            permissionManager = PermissionManager(store: LocalPermissionStore(database: nil), decisionOverride: voiceChatPermissionOverride, defaults: websitePermissionDefaults)
        }
#else
        fireproofDomains = FireproofDomains(store: FireproofDomainsStore(database: database.db, tableName: "FireproofDomains"), tld: tld)
        faviconManager = FaviconManager(cacheType: .standard(database.db), bookmarkManager: bookmarkManager, fireproofDomains: fireproofDomains, privacyConfigurationManager: privacyConfigurationManager, featureFlagger: featureFlagger, faviconRasterizer: faviconRasterizer)
        permissionManager = PermissionManager(store: LocalPermissionStore(database: database.db), decisionOverride: voiceChatPermissionOverride, defaults: websitePermissionDefaults)
#endif
        aiChatBrowserToolsService = AIChatBrowserToolsService(featureFlagger: featureFlagger,
                                                              windowControllersManager: windowControllersManager,
                                                              historyCoordinator: historyCoordinator,
                                                              bookmarkManager: bookmarkManager,
                                                              permissionManager: permissionManager,
                                                              skillStore: aiChatSkillStore)
        notificationService = UserNotificationAuthorizationService()

        webCacheManager = WebCacheManager(fireproofDomains: fireproofDomains,
                                          isOfflineGamesEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.offlineGames) })

        if featureFlagger.isFeatureOn(.aiChatNativeStorage),
           let appSupportURL = Self.duckAiNativeStorageBaseURL() {
            let nativeStorageContainerURL = appSupportURL.appendingPathComponent(DuckAiNativeStorageHandler.defaultDirectoryName)
            do {
                duckAiNativeStorageHandler = try DuckAiNativeStorageHandler(
                    .disk(path: nativeStorageContainerURL,
                          keyStoreProvider: DuckAiKeyStoreProvider(),
                          pixelFiring: DuckAiNativeStoragePixelAdapter())
                )
            } catch {
                Logger.aiChat.error("[NativeStorage] Handler init failed: \(error)")
                duckAiNativeStorageHandler = nil
            }
            burnerDuckAiStorageRegistry = BurnerDuckAiStorageRegistry(diskHandler: duckAiNativeStorageHandler)
        } else {
            duckAiNativeStorageHandler = nil
            burnerDuckAiStorageRegistry = nil
        }

        duckAiTermsOfServiceChatsObserver = DuckAiTermsOfServiceChatsObserver(storageHandler: duckAiNativeStorageHandler,
                                                                              featureFlagger: featureFlagger)
        duckAiTermsOfServiceChatsObserver?.start()

        // Runs independently of `aiChatNativeStorage`. The native-storage handler is an optional
        // dependency used to clear the legacy in-app voice-mode consent for users who had a
        // persisted `.deny`; the cleanup nil-checks it internally. The override is already
        // installed above — the cleanup just reconciles the FE-side stale flag.
        DuckAiVoiceChatLegacyConsentCleanup(
            permissionManager: permissionManager,
            storageHandler: duckAiNativeStorageHandler
        ).runIfNeeded()

        aiChatHistoryCleaner = AIChatHistoryCleaner(featureFlagger: featureFlagger,
                                                        aiChatMenuConfiguration: aiChatMenuConfiguration,
                                                        featureDiscovery: DefaultFeatureDiscovery(),
                                                        privacyConfig: privacyConfigurationManager,
                                                        nativeStorageHandler: duckAiNativeStorageHandler)
        dataClearingPreferences = DataClearingPreferences(
            fireproofDomains: fireproofDomains,
            faviconManager: faviconManager,
            windowControllersManager: windowControllersManager,
            featureFlagger: featureFlagger,
            pixelFiring: PixelKit.shared,
            aiChatHistoryCleaner: aiChatHistoryCleaner
        )
        visualizeFireSettingsDecider = DefaultVisualizeFireSettingsDecider(featureFlagger: featureFlagger, dataClearingPreferences: dataClearingPreferences)
        startupPreferences = StartupPreferences(
            pinningManager: pinningManager,
            persistor: StartupPreferencesUserDefaultsPersistor(keyValueStore: keyValueStore),
            appearancePreferences: appearancePreferences
        )
        defaultBrowserPreferences = DefaultBrowserPreferences()
        searchPreferences = SearchPreferences(persistor: SearchPreferencesUserDefaultsPersistor(), windowControllersManager: windowControllersManager)
        aboutPreferences = AboutPreferences(
            internalUserDecider: internalUserDecider,
            featureFlagger: featureFlagger,
            windowControllersManager: windowControllersManager,
            keyValueStore: UserDefaults.standard
        )
        dockPreferences = DockPreferencesModel(
            dockCustomizer: dockCustomization,
            pixelFiring: PixelKit.shared
        )
        accessibilityPreferences = AccessibilityPreferences()
        duckPlayer = DuckPlayer(
            preferencesPersistor: DuckPlayerPreferencesUserDefaultsPersistor(),
            privacyConfigurationManager: privacyConfigurationManager,
            internalUserDecider: internalUserDecider
        )
        newTabPageCustomizationModel = NewTabPageCustomizationModel(appearancePreferences: appearancePreferences)

        fireCoordinator = FireCoordinator(tld: tld,
                                          featureFlagger: featureFlagger,
                                          historyCoordinating: historyCoordinator,
                                          visualizeFireAnimationDecider: visualizeFireSettingsDecider,
                                          onboardingContextualDialogsManager: { Application.appDelegate.onboardingContextualDialogsManager },
                                          fireproofDomains: fireproofDomains,
                                          faviconManagement: faviconManager,
                                          windowControllersManager: windowControllersManager,
                                          dataClearingPreferences: dataClearingPreferences,
                                          pixelFiring: PixelKit.shared,
                                          wideEventManaging: wideEvent,
                                          aiChatSyncCleaner: { Application.appDelegate.aiChatSyncCleaner })

        aiChatBonusOffer = AIChatBonusOfferDependencies(
            handler: AIChatBonusHandler(service: aiChatBonusService, factsProvider: AIChatBonusFactsProvider()),
            messageLog: AIChatBonusMessageLog()
        )

        var appContentBlocking: AppContentBlocking?
#if DEBUG
        if AppVersion.runType.requiresEnvironment {
            let contentBlocking = AppContentBlocking(
                privacyConfigurationManager: privacyConfigurationManager,
                internalUserDecider: internalUserDecider,
                featureFlagger: featureFlagger,
                configurationStore: configurationStore,
                contentScopeExperimentsManager: self.contentScopeExperimentsManager,
                onboardingNavigationDelegate: windowControllersManager,
                onboardingPathStarter: { Application.appDelegate.onboardingContextualDialogsManager },
                onboardingAIModelsPrefetcher: onboardingAIModelsPrefetcher,
                appearancePreferences: appearancePreferences,
                themeManager: themeManager,
                startupPreferences: startupPreferences,
                webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
                duckPlayer: duckPlayer,
                windowControllersManager: windowControllersManager,
                bookmarkManager: bookmarkManager,
                pinningManager: pinningManager,
                historyCoordinator: historyCoordinator,
                fireproofDomains: fireproofDomains,
                fireCoordinator: fireCoordinator,
                tld: tld,
                autoconsentManagement: autoconsentManagement,
                contentScopePreferences: contentScopePreferences,
                syncErrorHandler: syncErrorHandler,
                aiChatBonusOffer: aiChatBonusOffer,
                webExtensionAvailability: webExtensionAvailability,
                dockCustomization: dockCustomization,
                reinstallUserDetection: DefaultReinstallUserDetection(keyValueStore: keyValueStore),
                installDateProvider: { AppDelegate.firstLaunchDate },
                topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeeder(faviconStore: faviconManager),
                selectionToolsAvailability: selectionToolsConfigs.availabilityPublisher
            )
            privacyFeatures = AppPrivacyFeatures(contentBlocking: contentBlocking, database: database.db)
            appContentBlocking = contentBlocking
        } else {
            // runtime mock-replacement for Unit Tests, to be redone when we‘ll be doing Dependency Injection
            privacyFeatures = AppPrivacyFeatures(contentBlocking: ContentBlockingMock(), httpsUpgradeStore: HTTPSUpgradeStoreMock())
        }
#else
        let contentBlocking = AppContentBlocking(
            privacyConfigurationManager: privacyConfigurationManager,
            internalUserDecider: internalUserDecider,
            featureFlagger: featureFlagger,
            configurationStore: configurationStore,
            contentScopeExperimentsManager: self.contentScopeExperimentsManager,
            onboardingNavigationDelegate: windowControllersManager,
            onboardingPathStarter: { Application.appDelegate.onboardingContextualDialogsManager },
            onboardingAIModelsPrefetcher: onboardingAIModelsPrefetcher,
            appearancePreferences: appearancePreferences,
            themeManager: themeManager,
            startupPreferences: startupPreferences,
            webTrackingProtectionPreferences: webTrackingProtectionPreferences,
            cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
            duckPlayer: duckPlayer,
            windowControllersManager: windowControllersManager,
            bookmarkManager: bookmarkManager,
            pinningManager: pinningManager,
            historyCoordinator: historyCoordinator,
            fireproofDomains: fireproofDomains,
            fireCoordinator: fireCoordinator,
            tld: tld,
            autoconsentManagement: autoconsentManagement,
            contentScopePreferences: contentScopePreferences,
            syncErrorHandler: syncErrorHandler,
            aiChatBonusOffer: aiChatBonusOffer,
            webExtensionAvailability: webExtensionAvailability,
            dockCustomization: dockCustomization,
            reinstallUserDetection: DefaultReinstallUserDetection(keyValueStore: keyValueStore),
            installDateProvider: { AppDelegate.firstLaunchDate },
            topSitesPickerFaviconSeeder: TopSitesPickerFaviconSeeder(faviconStore: faviconManager),
            selectionToolsAvailability: selectionToolsConfigs.availabilityPublisher
        )
        privacyFeatures = AppPrivacyFeatures(
            contentBlocking: contentBlocking,
            database: database.db
        )
        appContentBlocking = contentBlocking
#endif
        configurationURLProvider = ConfigurationURLProvider(defaultProvider: AppConfigurationURLProvider(privacyConfigurationManager: privacyConfigurationManager, featureFlagger: featureFlagger), internalUserDecider: internalUserDecider, store: CustomConfigurationURLStorage(defaults: UserDefaults.appConfiguration))
        configurationManager = ConfigurationManager(
            fetcher: ConfigurationFetcher(store: configurationStore, configurationURLProvider: configurationURLProvider, eventMapping: ConfigurationManager.configurationDebugEvents),
            store: configurationStore,
            trackerDataManager: privacyFeatures.contentBlocking.trackerDataManager,
            privacyConfigurationManager: privacyConfigurationManager,
            contentBlockingManager: privacyFeatures.contentBlocking.contentBlockingManager,
            httpsUpgrade: privacyFeatures.httpsUpgrade
        )

        let contextualDialogsManager = ContextualDialogsManager(
            trackerMessageProvider: TrackerMessageProvider(
                entityProviding: privacyFeatures.contentBlocking.contentBlockingManager
            ),
            subscriptionManager: subscriptionManager,
            settings: keyValueStore.throwingKeyedStoring(),
            uiLocker: windowControllersManager,
            aiChatMenuConfig: aiChatMenuConfiguration
        )
        onboardingContextualDialogsManager = contextualDialogsManager
        onboardingDuckAIPathWindowRestorer = OnboardingDuckAIPathWindowRestorer(
            windowDidOpen: windowControllersManager.didRegisterWindowController.map { $0 as DuckAIOnboardingWindow }.eraseToAnyPublisher(),
            onboarding: contextualDialogsManager,
            isDuckAIAvailable: { [aiChatMenuConfiguration] in aiChatMenuConfiguration.shouldDisplayAnyAIChatFeature },
            clearDuckAIChats: { [aiChatHistoryCleaner] in _ = await aiChatHistoryCleaner?.cleanAIChatHistory() },
            aiChatURL: { AIChatRemoteSettings().aiChatURL },
            pixelReporter: OnboardingPixelReporter(onboardingStateProvider: contextualDialogsManager)
        )

        let onboardingManager = onboardingContextualDialogsManager
        let notificationPresenter = DefaultBrowserAndDockPromptNotificationPresenter(reportABrowserProblemPresenter: Self.openReportABrowserProblem)
        defaultBrowserAndDockPromptService = DefaultBrowserAndDockPromptService(privacyConfigManager: privacyConfigurationManager,
                                                                                keyValueStore: keyValueStore,
                                                                                notificationPresenter: notificationPresenter,
                                                                                uiHosting: { windowControllersManager.activeViewController },
                                                                                isOnboardingCompletedProvider: { onboardingManager.state == .onboardingCompleted },
                                                                                dockCustomization: dockCustomization,
                                                                                addToDockVideoFeatureFlagger: featureFlagger,
                                                                                addToDockVideoPresenter: addToDockVideoPresenter)
        // Dedicated store: EventHub flushes often and `KeyValueFileStore.set` rewrites the whole file.
        // `try?` — telemetry runs in memory rather than failing launch.
        eventHubIntegration = MacOSEventHubIntegration(
            privacyConfigurationManager: privacyConfigurationManager,
            keyValueStore: try? KeyValueFileStore(location: Self.keyValueStoresLocation, name: "EventHubKeyValueStore"),
            // Not the lazy `segmentSkipPreferences`, which needs `self`; instances on the same store share every write.
            segmentSkipPreferences: SegmentSkipPreferences(store: keyValueStore))
        autoconsentManagement.eventHub = eventHubIntegration.eventHub
        autoconsentManagement.pixelFiring = PixelKit.shared

        if AppVersion.runType.requiresEnvironment {
            let reinstallUserDetection = DefaultReinstallUserDetection(keyValueStore: keyValueStore)
            let isSparkleBuild = StandardApplicationBuildType().isSparkleBuild
            remoteMessagingClient = RemoteMessagingClient(
                remoteMessagingDatabase: RemoteMessagingDatabase().db,
                bookmarksDatabase: bookmarkDatabase.db,
                database: database.db,
                appearancePreferences: appearancePreferences,
                startupPreferences: startupPreferences,
                pinnedTabsManagerProvider: pinnedTabsManagerProvider,
                internalUserDecider: internalUserDecider,
                configurationStore: configurationStore,
                remoteMessagingAvailabilityProvider: PrivacyConfigurationRemoteMessagingAvailabilityProvider(
                    privacyConfigurationManager: privacyConfigurationManager
                ),
                remoteMessagingSurfacesProvider: DefaultRemoteMessagingSurfacesProvider(),
                subscriptionManager: subscriptionManager,
                featureFlagger: self.featureFlagger,
                configurationURLProvider: configurationURLProvider,
                themeManager: themeManager,
                dbpDataManagerProvider: { DataBrokerProtectionManager.shared.dataManager },
                // App Store builds can't detect reinstalls, so rules using it fail there rather than treating everyone as new.
                isReturningUser: { isSparkleBuild ? reinstallUserDetection.isReinstallingUser : nil },
                aiChatBonusStateProvider: aiChatBonusService,
                isWebExtensionsInstalled: { [webExtensionManagerHolder] in
                    guard #available(macOS 15.4, *) else { return false }
                    return webExtensionManagerHolder.manager?.hasUserInstalledExtensions ?? false
                }
            )
            let subscriptionManagerForPIR = subscriptionManager
            activeRemoteMessageModel = ActiveRemoteMessageModel(remoteMessagingClient: remoteMessagingClient, openURLHandler: { url in
                windowControllersManager.showTab(with: .contentFromURL(url, source: .appOpenUrl))
            }, navigateToFeedbackHandler: {
                windowControllersManager.showFeedbackModal(preselectedFormOption: .feedback(feedbackCategory: .other))
            }, navigateToPIRHandler: {
                let hasEntitlement = (try? await subscriptionManagerForPIR.isFeatureEnabled(.dataBrokerProtection)) ?? false
                await MainActor.run {
                    if hasEntitlement {
                        windowControllersManager.showTab(with: .dataBrokerProtection(.subscribed))
                    } else {
                        let url = subscriptionManagerForPIR.url(for: .purchase)
                        windowControllersManager.showTab(with: .subscription(url))
                    }
                }
            }, navigateToSoftwareUpdateHandler: {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
            })
        } else {
            // As long as remoteMessagingClient is private to App Delegate and activeRemoteMessageModel
            // is used only by HomePage RootView as environment object,
            // it's safe to not initialize the client for unit tests to avoid side effects.
            remoteMessagingClient = nil
            activeRemoteMessageModel = ActiveRemoteMessageModel(
                remoteMessagingStore: nil,
                remoteMessagingAvailabilityProvider: nil,
                openURLHandler: { _ in },
                navigateToFeedbackHandler: { },
                navigateToPIRHandler: { },
                navigateToSoftwareUpdateHandler: { }
            )
        }

        // Update VPN environment and match the Subscription environment
        vpnSettings.alignTo(subscriptionEnvironment: subscriptionManager.currentEnvironment)

        // Update DBP environment and match the Subscription environment
        let dbpSettings = DataBrokerProtectionSettings(defaults: .dbp)
        dbpSettings.alignTo(subscriptionEnvironment: subscriptionManager.currentEnvironment)

        // Also update the stored run type so the login item knows if tests are running
        dbpSettings.updateStoredRunType()

        // Freemium DBP
        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(userDefaults: .dbp)

        freemiumDBPFeature = DefaultFreemiumDBPFeature(privacyConfigurationManager: privacyConfigurationManager,
                                                       subscriptionManager: subscriptionManager,
                                                       freemiumDBPUserStateManager: freemiumDBPUserStateManager)
        freemiumDBPPromotionViewCoordinator = FreemiumDBPPromotionViewCoordinator(freemiumDBPUserStateManager: freemiumDBPUserStateManager,
                                                                                  freemiumDBPFeature: freemiumDBPFeature,
                                                                                  contextualOnboardingPublisher: onboardingContextualDialogsManager.isContextualOnboardingCompletedPublisher.eraseToAnyPublisher())

        brokenSitePromptLimiter = BrokenSitePromptLimiter(privacyConfigManager: privacyConfigurationManager, store: BrokenSitePromptLimiterStore())
#if DEBUG
        if AppVersion.runType.requiresEnvironment {
            privacyStats = PrivacyStats(databaseProvider: PrivacyStatsDatabase(), errorEvents: PrivacyStatsErrorHandler())
        } else {
            privacyStats = MockPrivacyStats()
        }
#else
        privacyStats = PrivacyStats(databaseProvider: PrivacyStatsDatabase())
#endif
        autoconsentStats = AutoconsentStats(keyValueStore: keyValueStore)
        autoconsentEventCoordinator = AutoconsentEventCoordinator(
            autoconsentStats: autoconsentStats,
            historyCoordinating: historyCoordinator,
            webExtensionAvailability: webExtensionAvailability
        )
        PixelKit.configureExperimentKit(featureFlagger: featureFlagger, eventTracker: ExperimentEventTracker(store: UserDefaults.appConfiguration))

        crashReporting = CrashReportingFactory.makeCrashReporting(internalUserDecider: internalUserDecider,
                                                                  keyValueStore: UserDefaults.standard)

        let watchdogDiagnosticProvider = MacWatchdogDiagnosticProvider(windowControllersManager: windowControllersManager)
        let eventMapper = WatchdogEventMapper(diagnosticProvider: watchdogDiagnosticProvider)
        watchdog = Watchdog(eventMapper: eventMapper)
        watchdogSleepMonitor = WatchdogSleepMonitor(watchdog: watchdog)

        hangMetricsService = HangMetricsService()

#if !DEBUG
        if AppVersion.runType == .normal {
            hangReportingFeatureMonitor = HangReportingFeatureMonitor(
                privacyConfigurationManager: privacyConfigurationManager,
                featureFlagger: featureFlagger,
                watchdog: watchdog
            )
        }
#endif

        recentlyClosedCoordinator = RecentlyClosedCoordinator(windowControllersManager: windowControllersManager, pinnedTabsManagerProvider: pinnedTabsManagerProvider)
        downloadsPreferences = DownloadsPreferences(persistor: DownloadsPreferencesUserDefaultsPersistor())
        downloadManager = FileDownloadManager(preferences: downloadsPreferences)
#if DEBUG
        if AppVersion.runType.requiresEnvironment {
            downloadListCoordinator = DownloadListCoordinator(
                store: DownloadListStore(database: database.db),
                downloadManager: downloadManager,
                windowControllersManager: windowControllersManager
            )
        } else {
            downloadListCoordinator = DownloadListCoordinator(
                store: DownloadListStore(database: nil),
                downloadManager: downloadManager,
                windowControllersManager: windowControllersManager
            )
        }
#else
        downloadListCoordinator = DownloadListCoordinator(
            store: DownloadListStore(database: database.db),
            downloadManager: downloadManager,
            windowControllersManager: windowControllersManager
        )
#endif

        tabDragAndDropManager = TabDragAndDropManager()

        blackFridayCampaignProvider = DefaultBlackFridayCampaignProvider(
            privacyConfigurationManager: privacyConfigurationManager,
            isFeatureEnabled: { [weak featureFlagger] in
                featureFlagger?.isFeatureOn(.blackFridayCampaign) ?? false
            }
        )

        userChurnService = UserChurnService(
            defaultBrowserProvider: SystemDefaultBrowserProvider(),
            keyValueStore: keyValueStore,
            pixelFiring: PixelKit.shared,
            atbProvider: { LocalStatisticsStore().atb }
        )
        userChurnScheduler = UserChurnBackgroundActivityScheduler(userChurnService: userChurnService)

        defaultBrowserWinBackConfirmationMonitor = DefaultBrowserConfirmationMonitor(
            source: .winBack,
            store: DefaultBrowserConfirmationStore(source: .winBack, keyValueStore: keyValueStore),
            defaultBrowserProvider: SystemDefaultBrowserProvider(),
            dateProvider: DebugSimulatedDateStore.makeDateProvider(keyValueStore: keyValueStore)
        )
        defaultBrowserWinBackConfirmationMonitor.resume()

        bitwardenManager = BWManagerProvider.makeManager()
        passwordManagerCoordinator = PasswordManagerCoordinator(bitwardenManagement: bitwardenManager)

        // AttributedMetric initialisation

        let errorHandler = AttributedMetricErrorHandler(pixelKit: PixelKit.shared)
        let attributedMetricDataStorage = AttributedMetricDataStorage(userDefaults: .appConfiguration,
                                                                      errorHandler: errorHandler)
        let settingsProvider = DefaultAttributedMetricSettingsProvider(privacyConfig: privacyConfigurationManager.privacyConfig)
        let subscriptionStateProvider = DefaultSubscriptionStateProvider(subscriptionManager: subscriptionManager)
        let defaultBrowserProvider = SystemDefaultBrowserProvider()
        let returningUserProvider = AttributedMetricReturningUserProvider(
            reinstallUserDetection: DefaultReinstallUserDetection(keyValueStore: keyValueStore)
        )
        let installDateProvider = AttributedMetricATBInstallDateProvider()
        self.attributedMetricManager = AttributedMetricManager(pixelKit: PixelKit.shared,
                                                               dataStoring: attributedMetricDataStorage,
                                                               featureFlagger: featureFlagger,
                                                               originProvider: DefaultAttributedMetricOriginProvider(loadOrigin: {
                                                                   getXattr(named: AttributionXattr.origin, from: Bundle.main.bundlePath)
                                                               }),
                                                               defaultBrowserProviding: defaultBrowserProvider,
                                                               subscriptionStateProvider: subscriptionStateProvider,
                                                               returningUserProvider: returningUserProvider,
                                                               installDateProvider: installDateProvider,
                                                               settingsProvider: settingsProvider)
        self.attributedMetricManager.addNotificationsObserver()

        memoryUsageMonitor = MemoryUsageMonitor(internalUserDecider: internalUserDecider, logger: .memory)
        memoryUsageThresholdReporter = MemoryUsageThresholdReporter(
            memoryUsageMonitor: memoryUsageMonitor,
            featureFlagger: featureFlagger,
            pixelFiring: PixelKit.shared,
            launchDate: appLaunchDate,
            logger: .memory
        )

        tabSuspensionService = TabSuspensionService(
            windowControllersManager: windowControllersManager,
            featureFlagger: featureFlagger,
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            pixelFiring: PixelKit.shared,
            keyValueStore: keyValueStore,
            memoryProvider: MemoryUsageMonitor.residentMemorySize(forPID:)
        )

        applicationUpdateDetector = ApplicationUpdateDetector(settings: UserDefaults.standard.throwingKeyedStoring())

        super.init()

        webExtensionManagerHolder.appDelegate = self

        memoryPressureReporter = MemoryPressureReporter(
            pixelFiring: PixelKit.shared,
            memoryUsageMonitor: memoryUsageMonitor,
            windowContext: WindowContext(windowControllersManager: windowControllersManager),
            isSyncEnabled: { [weak self] in
                guard let syncService = self?.syncService else { return nil }

                return syncService.authState == .active
            },
            launchDate: appLaunchDate,
            logger: .memory
        )

        memoryUsageIntervalReporter = MemoryUsageIntervalReporter(
            memoryUsageMonitor: memoryUsageMonitor,
            featureFlagger: featureFlagger,
            pixelFiring: PixelKit.shared,
            windowContext: WindowContext(windowControllersManager: windowControllersManager),
            isSyncEnabled: { [weak self] in
                guard let syncService = self?.syncService else { return nil }

                return syncService.authState == .active
            },
            launchDate: appLaunchDate,
            logger: .memory
        )

        let metricsReporter = PerformanceMetricsReporter(
            pixelFiring: PixelKit.shared,
            previousSessionRestored: startupPreferences.restorePreviousSession,
            windowContext: WindowContext(windowControllersManager: windowControllersManager)
        )
        startupProfiler.delegate = metricsReporter
        startupMetricsReporter = metricsReporter

        appContentBlocking?.userContentUpdating.userScriptDependenciesProvider = self
    }
    // swiftlint:enable cyclomatic_complexity

    func applicationWillFinishLaunching(_ notification: Notification) {
        let profilerToken = startupProfiler.startMeasuring(.appWillFinishLaunching)
        defer {
            profilerToken.stop()
        }

        /// Check for reinstalling user by comparing bundle creation dates.
        /// Stores the bundle's creation date in the KeyValueStore and compares
        /// on subsequent launches. If the date changes and it's not a Sparkle update,
        /// the user has reinstalled the app.
        ///
        /// This needs to run before the SparkleUpdateController is run to avoid having the user defaults resetted after an update restart.
        do {
            try DefaultReinstallUserDetection(keyValueStore: keyValueStore).checkForReinstallingUser()
        } catch {
            Logger.general.error("Problem when checking for reinstalling user: \(error.localizedDescription)")
        }
        OnboardingActionsManager.migrateRetiredNonBlockingOnboarding(keyValueStore: keyValueStore)

        APIRequest.Headers.setUserAgent(UserAgent.duckDuckGoUserAgent())

        let buildType = StandardApplicationBuildType()
        uncleanExitRestartSourceResolver = UncleanExitRestartSourceResolver(
            updateControllerSettings: UserDefaults.standard.throwingKeyedStoring(),
            crashReportDetecting: MainBrowserCrashReportDetector(
                settings: UserDefaults.standard.throwingKeyedStoring(),
                buildType: buildType
            ),
            buildType: buildType
        )

        stateRestorationManager = AppStateRestorationManager(fileStore: fileStore,
                                                             startupPreferences: startupPreferences,
                                                             tabsPreferences: tabsPreferences,
                                                             keyValueStore: keyValueStore,
                                                             sessionRestorePromptCoordinator: sessionRestorePromptCoordinator,
                                                             applicationUpdateDetecting: applicationUpdateDetector,
                                                             restartSourceResolver: uncleanExitRestartSourceResolver,
                                                             pixelFiring: PixelKit.shared)

        uncleanExitRestartSourceResolver.captureSparklePendingUpdateSnapshot()

        initializeUpdateController()

        appIconChanger = AppIconChanger(internalUserDecider: internalUserDecider, appearancePreferences: appearancePreferences)

        if AppVersion.runType.requiresEnvironment {
            // Configure Event handlers
            let vpnUninstaller = VPNUninstaller(pinningManager: pinningManager, ipcClient: vpnXPCClient)
            let featureGatekeeper = DefaultVPNFeatureGatekeeper(vpnUninstaller: vpnUninstaller, subscriptionManager: subscriptionManager)
            let tunnelController = NetworkProtectionIPCTunnelController(featureGatekeeper: featureGatekeeper, ipcClient: vpnXPCClient)

            vpnSubscriptionEventHandler = VPNSubscriptionEventsHandler(subscriptionManager: subscriptionManager,
                                                                       tunnelController: tunnelController,
                                                                       vpnUninstaller: vpnUninstaller)

            // Freemium DBP
            freemiumDBPFeature.subscribeToDependencyUpdates()
        }

        // ignore popovers shown from a view not in view hierarchy
        // https://app.asana.com/0/1201037661562251/1206407295280737/f
        _ = NSPopover.swizzleShowRelativeToRectOnce
        // disable macOS system-wide window tabbing
        NSWindow.allowsAutomaticWindowTabbing = false
        // Fix SwifUI context menus and its owner View leaking
        SwiftUIContextMenuRetainCycleFix.setUp()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard AppVersion.runType.requiresEnvironment else { return }
        defer {
            didFinishLaunching = true
            startupFailureInstrumentation.recordSuccessfulStartup()
        }

        let profilerToken = startupProfiler.measureSequence(initialStep: .appDidFinishLaunchingBeforeRestoration)

        // Not in init: creating the Fire view model reads `NSApp.delegate`, which isn't set yet.
        aiChatBrowserToolsService.revokeChatGrants(whenBurning: fireCoordinator.fireViewModel.fire.burningDataPublisher)

        Task {
            await subscriptionManager.loadInitialData()

            vpnAppEventsHandler.applicationDidFinishLaunching()
        }

        historyCoordinator.loadHistory {
            self.historyCoordinator.migrateModelV5toV6IfNeeded()
        }

        privacyFeatures.httpsUpgrade.loadDataAsync()
        bookmarkManager.loadBookmarks()

        // Force use of .mainThread to prevent high WindowServer Usage
        // Pending Fix with newer Lottie versions
        // https://app.asana.com/0/1177771139624306/1207024603216659/f
        LottieConfiguration.shared.renderingEngine = .mainThread

        // Must run before the first web view is created, as WebKit caches its text
        // checking state – updating later would only take effect on next launch
        grammarFeaturesManager.manage()

        // Must run before the first web view starts a passkey request
        if featureFlagger.isFeatureOn(.passkeyRequestCancellation) {
            WebKitPasskeyRequestCanceller.install()
        }

        startConfigurationManager()

        let isFirstLaunch = LocalStatisticsStore().atb == nil

        if isFirstLaunch {
            AppDelegate.firstLaunchDate = Date()
            if let build = Int(AppVersion.shared.buildNumber) {
                let store: any ThrowingKeyedStoring<UpdateControllerSettings> = keyValueStore.throwingKeyedStoring()
                try? store.set(build, for: \.installBuild)
            }
        }
        dockCustomization.synchronizeNotificationVisibilityWithFirstLaunchDate()

        setupWebExtensions()

        vpnUpsellVisibilityManager.setup(isFirstLaunch: isFirstLaunch, isOnboardingFinished: OnboardingActionsManager.isOnboardingFinished)

        AtbAndVariantCleanup.cleanup()
        DefaultVariantManager().assignVariantIfNeeded { _ in
            // MARK: perform first time launch logic here
        }

        DuckAIFirstPromptNewInstallCohort.assignIfNeeded(statisticsStore: LocalStatisticsStore())

        let statisticsLoader = AppVersion.runType.requiresEnvironment ? StatisticsLoader.shared : nil
        statisticsLoader?.load()

        startupSync()

        profilerToken.advance(to: .appStateRestoration)

        if AppVersion.runType.stateRestorationAllowed {
            stateRestorationManager.applicationDidFinishLaunching()
        }

        profilerToken.advance(to: .appDidFinishLaunchingAfterRestoration)

        let urlEventHandlerResult = urlEventHandler.applicationDidFinishLaunching()

        let subscriptionPromoDelegate = FireWindowSubscriptionPromoDelegate()
        self.subscriptionPromoDelegate = subscriptionPromoDelegate
        let dependencies = PromoDependencies(
            keyValueStore: keyValueStore,
            isExternallyActivated: urlEventHandlerResult.willOpenWindows,
            isNewUserProvider: { AppDelegate.isNewUser },
            isOnboardingCompletedProvider: { OnboardingActionsManager.isOnboardingFinished },
            activeRemoteMessageModel: activeRemoteMessageModel,
            defaultBrowserAndDockPromptService: defaultBrowserAndDockPromptService,
            userChurnService: userChurnService,
            defaultBrowserWinBackConfirmationMonitor: defaultBrowserWinBackConfirmationMonitor,
            sessionRestoreCoordinator: sessionRestorePromptCoordinator,
            subscriptionPromoDelegate: subscriptionPromoDelegate,
            featureFlagger: featureFlagger,
            cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
            windowControllersManager: windowControllersManager,
            syncService: syncService,
            syncBookmarksAdapter: syncDataProviders?.bookmarksAdapter,
            pinningManager: pinningManager,
            cookiePopupsBlockedPromoDelegate: cookiePopupsBlockedPromoDelegate,
            duckPlayerOverlayObserver: duckPlayerOverlayObserver,
            updateController: updateController,
            updateNotificationBridge: updateNotificationPromoBridge,
            brokenSitePromptPresentationCoordinator: brokenSitePromptPresentationCoordinator,
            quitSurveyPromoObserver: quitSurveyPromoObserver,
            vpnUpsellToolbarButtonPromoDelegate: vpnUpsellToolbarButtonPromoDelegate,
            vpnUpsellDotBadgePromoDelegate: vpnUpsellDotBadgePromoDelegate,
            autofillImportPromoObserver: autofillImportPromoObserver,
            syncSetupBookmarksPromoManager: syncSetupBookmarksPromoManager,
            syncSetupAutofillPromoManager: syncSetupAutofillPromoManager,
            bookmarksBarSyncPromoDelegate: bookmarksBarSyncPromoDelegate,
            bookmarkAddedSyncPromoDelegate: bookmarkAddedSyncPromoDelegate,
            bookmarksEmptyStatePromoDelegate: bookmarksEmptyStatePromoDelegate,
            autofillEmptyStatePromoDelegate: autofillEmptyStatePromoDelegate,
            extensionsPasswordSettingsPromoDelegate: extensionsPasswordSettingsPromoDelegate,
            extensionsImportFlowPromoDelegate: extensionsImportFlowPromoDelegate,
            extensionsPasswordsEmptyStatePromoDelegate: extensionsPasswordsEmptyStatePromoDelegate,
            extensionsAddressBarPromoDelegate: extensionsAddressBarPromoDelegate,
            extensionsAutofillDropdownPromoDelegate: extensionsAutofillDropdownPromoDelegate
        )
        promoService = PromoServiceFactory.makePromoService(dependencies: dependencies)
        NotificationCenter.default.post(name: .promoServiceAppLaunched, object: nil)

        setUpAutoClearHandler()
        bitwardenManager?.initCommunication()

        if AppVersion.runType.opensWindowOnStartupIfNeeded,
           !urlEventHandlerResult.willOpenWindows && WindowsManager.windows.first(where: { $0 is MainWindow }) == nil {
            // Use startup window preferences if not restoring previous session
            if !startupPreferences.restorePreviousSession {
                let burnerMode = startupPreferences.startupBurnerMode()
                WindowsManager.openNewWindow(burnerMode: burnerMode, isOpenedAutomatically: true, lazyLoadTabs: true)
            } else {
                WindowsManager.openNewWindow(isOpenedAutomatically: true, lazyLoadTabs: true)
            }
        }

        applyPreferredTheme()

        if case .normal = AppVersion.runType {
            Task {
                await crashReporting.start()
            }
        }

        startSegmentSkipPrefixListUpdates()
        subscribeToEmailProtectionStatusNotifications()
        subscribeToDataImportCompleteNotification()
        subscribeToInternalUserChanges()
        subscribeToUpdateControllerChanges()

        fireFailedCompilationsPixelIfNeeded()

        UserDefaultsWrapper<Any>.clearRemovedKeys()

        vpnSubscriptionEventHandler?.startMonitoring()

        UNUserNotificationCenter.current().delegate = self

        dataBrokerProtectionSubscriptionEventHandler.registerForSubscriptionAccountManagerEvents()

        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(userDefaults: .dbp)
        let pirGatekeeper = DefaultDataBrokerProtectionFeatureGatekeeper(
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            subscriptionManager: subscriptionManager,
            freemiumDBPUserStateManager: freemiumDBPUserStateManager
        )

        DataBrokerProtectionAppEvents(featureGatekeeper: pirGatekeeper).applicationDidFinishLaunching()

        TipKitAppEventHandler(featureFlagger: featureFlagger).appDidFinishLaunching()

        setUpAutofillPixelReporter()
        setUpPasswordsMenuBarVisibility()
        setUpPromptBar()
        setUpPromptBarMenuBarVisibility()

        remoteMessagingClient?.startRefreshingRemoteMessages()

        if SupportedOSChecker().showsSupportWarning {
            BigSurEndOfSupportNoticePresenter(keyValueStore: keyValueStore).showIfNeeded()
        }

        // This messaging system has been replaced by RMF, but we need to clean up the message manifest for any users who had it stored.
        let deprecatedRemoteMessagingStorage = DefaultSurveyRemoteMessagingStorage.surveys()
        deprecatedRemoteMessagingStorage.removeStoredMessagesIfNecessary()

        if didCrashDuringCrashHandlersSetUp {
            PixelKit.fire(GeneralPixel.crashOnCrashHandlersSetUp)
            didCrashDuringCrashHandlersSetUp = false
        }

        freemiumDBPScanResultPolling = DefaultFreemiumDBPScanResultPolling(dataManager: DataBrokerProtectionManager.shared.dataManager, freemiumDBPUserStateManager: freemiumDBPUserStateManager)
        freemiumDBPScanResultPolling?.startPollingOrObserving()

        Task(priority: .utility) {
            await wideEventService.sendPendingEvents()
        }

        userChurnScheduler.start()
        auditLogBackgroundScheduler?.start(isApplicationActive: NSApp.isActive)

        memoryUsageMonitor.enableIfNeeded(featureFlagger: featureFlagger)

        startAutomationServerIfNeeded()

        // This is also called in applicationDidBecomeActive, but we're also calling it here, since
        // applicationDidBecomeActive returns early on `didFinishLaunching` when it's delivered during
        // startup (e.g. if a modal alert is shown first). EventHub cannot start any measurement period
        // until it has been foregrounded at least once, so missing that first activation would leave it
        // silently inert. Calling it twice is harmless — it re-checks already-settled state.
        eventHubIntegration.applicationDidBecomeActive()

        fireLaunchPixel()
        profilerToken.stop()
    }

    func applicationDidResignActive(_ notification: Notification) {
        cleanScreenTimeDataOnMacOS26()
        eventHubIntegration.applicationDidResignActive()
    }

    private func cleanScreenTimeDataOnMacOS26() {
        guard featureFlagger.isFeatureOn(.screenTimeCleaning) else { return }
        guard #available(macOS 26, *) else { return }
        Task {
            await ScreenTimeDataCleaner().removeScreenTimeData()
        }
    }

    /// Handles `-privacyConfigURL` before starting scheduled refreshes, so they use the override URL.
    private func startConfigurationManager() {
        let handler = PrivacyConfigurationOverrideHandler(
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            urlProvider: configurationURLProvider,
            overrideMarker: PrivacyConfigurationOverrideMarker(defaults: UserDefaults.appConfiguration)
        )
        let configurationManager = configurationManager
        let argument = UserDefaults.standard.string(forKey: PrivacyConfigurationOverrideArgument.launchArgumentKey)
        let overrideTask = handler.handle(argument: argument) {
            try await configurationManager.fetchPrivacyConfiguration(isDebug: true)
        }
        if let overrideTask {
            Task { @MainActor in
                await overrideTask.value
                configurationManager.start()
            }
        } else {
            configurationManager.start()
        }
    }

    private func fireFailedCompilationsPixelIfNeeded() {
        let store = FailedCompilationsStore()
        if store.hasAnyFailures {
            PixelKit.fire(DebugEvent(GeneralPixel.compilationFailed),
                          frequency: .legacyDaily,
                          withAdditionalParameters: store.summary,
                          includeAppVersionParameter: true) { didFire, _ in
                if !didFire {
                    store.cleanup()
                }
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard didFinishLaunching else { return }

        // Touch coordinator so Next Steps delegate is registered before promo service starts (1s fallback).
        _ = newTabPageCoordinator
        promoService?.applicationDidBecomeActive()

        hangMetricsService.resume()
        Task { [segmentSkipPrefixList] in await segmentSkipPrefixList.appDidBecomeActive() }

        // Reads and writes end an expired boost too, but neither may happen soon after the app becomes active.
        try? aiChatBonusService.endBoostIfExpired()

        Task { [subscriptionManager] in
            await subscriptionManager.restoreMissingTokenIfPossible()
        }

        // Fire quit survey return user pixel if the user completed the survey and returned within 8-14 day window
        let quitSurveyPersistor = QuitSurveyUserDefaultsPersistor(keyValueStore: keyValueStore)
        QuitSurveyReturnUserHandler(
            persistor: quitSurveyPersistor,
            installDate: AppDelegate.firstLaunchDate
        ).fireReturnUserPixelIfNeeded()

        fireDailyActiveUserPixels()
        fireDailyFireWindowConfigurationPixels()
        fireDailyAIChatEnabledPixel()
        fireDailyAIChatSettingsStatePixel()
        fireDailyAIFeaturesStatePixel()
        fireDailyPromptBarStatePixel()
        aiChatScreenshotCaptureService.reportPermissionGrantIfNeeded()
        fireDailyAdBlockingPixel()
        fireDailyAutoClearOnExitEnabledPixel()

        fireAutoconsentDailyPixel()
        recordThemeMetricsOnActivation()
        fireDailyTabSidebarInUsePixel()

        initializeSync()
        auditLogBackgroundScheduler?.confirmScreenUnlockedIfUnknown()

        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(userDefaults: .dbp)
        let pirGatekeeper = DefaultDataBrokerProtectionFeatureGatekeeper(
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            subscriptionManager: subscriptionManager,
            freemiumDBPUserStateManager: freemiumDBPUserStateManager
        )

        DataBrokerProtectionAppEvents(featureGatekeeper: pirGatekeeper).applicationDidBecomeActive()

        Task { @MainActor in
            vpnAppEventsHandler.applicationDidBecomeActive()
        }

        defaultBrowserAndDockPromptService.applicationDidBecomeActive()
        eventHubIntegration.applicationDidBecomeActive()
    }

    private func fireDailyActiveUserPixels() {
        PixelKit.fire(GeneralPixel.dailyActiveUser, frequency: .legacyDaily)
        PixelKit.fire(GeneralPixel.dailyDefaultBrowser(isDefault: defaultBrowserPreferences.isDefault), frequency: .daily)
        PixelKit.fire(GeneralPixel.dailyAddedToDock(isAddedToDock: dockCustomization.isAddedToDock), frequency: .daily)
        OtherDistributionInstalledPixelReporter().fireDailyPixel()
    }

    private func fireDailyFireWindowConfigurationPixels() {
        PixelKit.fire(GeneralPixel.dailyFireWindowConfigurationStartupFireWindowEnabled(
            startupFireWindow: startupPreferences.startupWindowType == .fireWindow
        ), frequency: .daily)

        PixelKit.fire(GeneralPixel.dailyFireWindowConfigurationOpenFireWindowByDefaultEnabled(
            openFireWindowByDefault: dataClearingPreferences.shouldOpenFireWindowByDefault
        ), frequency: .daily)

        PixelKit.fire(GeneralPixel.dailyFireWindowConfigurationFireAnimationEnabled(
            fireAnimationEnabled: dataClearingPreferences.isFireAnimationEnabled
        ), frequency: .daily)
    }

    private func fireDailyAIChatEnabledPixel() {
        PixelKit.fire(AIChatPixel.aiChatIsEnabled(isEnabled: aiChatPreferences.isAIFeaturesEnabled), frequency: .daily)
    }

    private func fireDailyAIChatSettingsStatePixel() {
        AIChatSettingsStatePixelSender(
            preferencesStorage: DefaultAIChatPreferencesStorage(),
            menuConfiguration: aiChatMenuConfiguration,
            chromeButtonsVisibilityManager: LocalDuckAIChromeButtonsVisibilityManager(),
            featureFlagger: featureFlagger,
            isGlobalShortcutEnabled: { [promptBarPreferences] in promptBarPreferences.isKeyboardShortcutEnabled },
            isMenuBarIconVisible: { [promptBarPreferences] in promptBarPreferences.isMenuBarIconVisible },
            isNewTabPageSearchBoxVisible: { [appearancePreferences] in appearancePreferences.isOmnibarVisible },
            newTabPageOmnibarMode: { [keyValueStore] in NewTabPageOmnibarModeStore(keyValueStore: keyValueStore).mode }
        ).firePixel()
    }

    /// The settings toggles only cover users who touch a setting; this sizes the enabled base.
    @MainActor
    private func fireDailyPromptBarStatePixel() {
        PixelKit.fire(PromptBarPixel.state(shortcutEnabled: promptBarPreferences.isKeyboardShortcutEnabled,
                                           menuBarIconEnabled: promptBarPreferences.isMenuBarIconVisible),
                      frequency: .daily)
    }

    /// Once-daily snapshot of the three AI settings + the derived "no AI" state, across the active base.
    private func fireDailyAIFeaturesStatePixel() {
        let serpSettings = SERPSettingsProvider()
        let duckAIEnabled = aiChatPreferences.isAIFeaturesEnabled
        let searchAssist = serpSettings.searchAssistFrequency
        let hideAIImages = serpSettings.hideAIGeneratedImages
        let noAI = !duckAIEnabled && searchAssist == .never && hideAIImages

        PixelKit.fire(AIChatPixel.aiFeaturesState(duckAI: duckAIEnabled,
                                                  searchAssist: searchAssist.rawValue,
                                                  hideAIImages: hideAIImages,
                                                  noAI: noAI),
                      frequency: .daily,
                      includeAppVersionParameter: true)
    }

    private func fireDailyAutoClearOnExitEnabledPixel() {
        guard dataClearingPreferences.isAutoClearEnabled else { return }
        PixelKit.fire(GeneralPixel.dailyAutoClearOnExitEnabled, frequency: .daily)
    }

    private func fireDailyAdBlockingPixel() {
        let isEnabled = adBlockingAvailability.isEnabled
        let storage: any KeyedStoring<YouTubeAdBlockingSettings> = UserDefaults.standard.keyedStoring()
        let analyticsEnabled = isEnabled && (storage.youTubeAnalyticsEnabled ?? false)
        let isSegmentSkipOn = featureFlagger.isFeatureOn(.segmentSkip)
        PixelKit.fire(
            WebExtensionPixel.dailyAdBlockingState(
                isEnabled: isEnabled,
                analyticsEnabled: analyticsEnabled,
                segmentSkipStatus: segmentSkipPreferences.pixelStatus(isFeatureOn: isSegmentSkipOn),
                segmentSkipAnalyticsEnabled: segmentSkipPreferences.pixelAnalyticsEnabled(isFeatureOn: isSegmentSkipOn)
            ),
            frequency: .daily
        )
    }

    private func fireAutoconsentDailyPixel() {
        Task {
            let dailyStats = await autoconsentStats.fetchAutoconsentDailyUsagePack().asPixelParameters()
            PixelKit.fire(AutoconsentPixel.usageStats(stats: dailyStats), frequency: .daily)
        }
    }

    private func recordThemeMetricsOnActivation() {
        let themeName = themeManager.theme.name
        PixelKit.fire(ThemePixels.themeNameDaily(themeName: themeName), frequency: .daily)
        ThemeVariantExperiment(featureFlagger: featureFlagger, keyValueStore: keyValueStore)
            .record(.appBecameActive(currentThemeVariant: themeName.rawValue))
    }

    private func fireDailyTabSidebarInUsePixel() {
        guard appearancePreferences.isTabSidebarAvailable, appearancePreferences.showTabsInSidebar else { return }
        DefaultTabSidebarInstrumentation().sidebarInUse(layout: appearancePreferences.isTabSidebarCompact ? .rail : .expanded)
    }

    private func initializeSync() {
        guard let syncService else { return }
        syncService.initializeIfNeeded()
        syncService.scheduler.notifyAppLifecycleEvent()
        SyncDiagnosisHelper(syncService: syncService).diagnoseAccountStatus()
    }

    @MainActor
    private func initializeUpdateController() {
        guard AppVersion.runType.allowsUpdates else { return }

        let buildType = StandardApplicationBuildType()
        let notificationPresenter = UpdateNotificationPromoBridge()
        self.updateNotificationPromoBridge = notificationPresenter

        if buildType.isAppStoreBuild {
            guard let appStoreFactory = UpdateControllerFactory.self as? any AppStoreUpdateControllerFactory.Type else {
                assertionFailure("Failed to instantiate app store update controller")
                return
            }

            self.updateController = appStoreFactory.instantiate(
                internalUserDecider: internalUserDecider,
                featureFlagger: featureFlagger,
                privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
                pixelFiring: PixelKit.shared,
                notificationPresenter: notificationPresenter,
                keyValueStore: UserDefaults.standard,
                applicationUpdateDetector: applicationUpdateDetector,
                isOnboardingFinished: { OnboardingActionsManager.isOnboardingFinished }
            )
        } else {
            assert(buildType.isSparkleBuild)

            guard let sparkleFactory = UpdateControllerFactory.self as? any SparkleUpdateControllerFactory.Type else {
                assertionFailure("Failed to instantiate sparkle update controller")
                return
            }

            let allowCustomUpdateFeed = buildType.isDebugBuild || buildType.isReviewBuild

            let sparkleUpdateController = sparkleFactory.instantiate(
                internalUserDecider: internalUserDecider,
                featureFlagger: featureFlagger,
                privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
                pixelFiring: PixelKit.shared,
                notificationPresenter: notificationPresenter,
                keyValueStore: UserDefaults.standard,
                applicationUpdateDetector: applicationUpdateDetector,
                allowCustomUpdateFeed: allowCustomUpdateFeed,
                isAutoUpdatePaused: { [featureFlagger] in
                    if buildType.isDebugBuild {
                        return !featureFlagger.isFeatureOn(.autoUpdateInDEBUG)
                    } else if buildType.isReviewBuild {
                        return !featureFlagger.isFeatureOn(.autoUpdateInREVIEW)
                    } else {
                        return false
                    }
                },
                wideEvent: wideEvent,
                isOnboardingFinished: { OnboardingActionsManager.isOnboardingFinished },
                openUpdatesPage: { [windowControllersManager] in
                    windowControllersManager.showTab(with: .releaseNotes)
                }
            )
            stateRestorationManager.subscribeToAutomaticAppRelaunching(using: sparkleUpdateController.willRelaunchAppPublisher)
            self.updateController = sparkleUpdateController
        }
    }

    private var terminationHandler: TerminationDeciderHandler?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Already running — the in-flight handler will reply() when done
        if terminationHandler != nil {
            return .terminateLater
        }

        let handler = TerminationDeciderHandler(
            deciders: createTerminationDeciders(),
            replyToApplicationShouldTerminate: { [weak self] shouldTerminate in
                // Keep terminationHandler set after successful completion so the
                // guard in applicationShouldTerminate blocks any subsequent calls.
                // During Sparkle updates the system can fire a second terminate
                // request right after reply:YES. If we cleared the handler, the
                // decider chain would re-run against already-closed windows and
                // overwrite the saved state with empty data.
                if !shouldTerminate {
                    self?.terminationHandler = nil
                }
                NSApp.reply(toApplicationShouldTerminate: shouldTerminate)
            }
        )
        terminationHandler = handler
        let reply = handler.executeTerminationDeciders()

        if reply == .terminateCancel {
            // Synchronous cancellation — discard handler
            terminationHandler = nil
        }
        return reply
    }

    @MainActor
    private func createTerminationDeciders() -> [ApplicationTerminationDecider] {
        let persistor = QuitSurveyUserDefaultsPersistor(keyValueStore: keyValueStore)

        let deciders: [ApplicationTerminationDecider?] = [
            // 1. Quit survey (for new users within first 3 days)
            QuitSurveyAppTerminationDecider(
                featureFlagger: featureFlagger,
                dataClearingPreferences: dataClearingPreferences,
                downloadManager: downloadManager,
                installDate: AppDelegate.firstLaunchDate,
                persistor: persistor,
                reinstallUserDetection: DefaultReinstallUserDetection(keyValueStore: keyValueStore),
                isAppRelaunchingForUpdate: { [weak self] in
                    self?.stateRestorationManager?.isRelaunchingAutomatically ?? false
                },
                isSystemQuitting: {
                    NSAppleEventManager.shared().isQuittingForSystemEvent
                },
                resetRelaunchFlagOnCancel: { [weak self] in
                    guard let stateRestorationManager = self?.stateRestorationManager,
                          stateRestorationManager.isRelaunchingAutomatically else { return }
                    stateRestorationManager.resetRelaunchFlag()
                },
                showQuitSurvey: { [weak self] in
                    guard let self else { return }
                    let presenter = QuitSurveyPresenter(
                        windowControllersManager: windowControllersManager,
                        persistor: persistor,
                        featureFlagger: featureFlagger,
                        historyCoordinating: historyCoordinator,
                        faviconManaging: faviconManager
                    )

                    guard promoService != nil else {
                        await presenter.showSurvey()
                        return
                    }

                    await quitSurveyPromoObserver.reportVisible()
                    await presenter.showSurvey()
                    await quitSurveyPromoObserver.reportHidden()
                }
            ),

            // 2. Active downloads check
            ActiveDownloadsAppTerminationDecider(
                downloadManager: downloadManager,
                downloadListCoordinator: downloadListCoordinator
            ),

            // 3. Warn before quit confirmation
            makeWarnBeforeQuitDecider(),

            // 4. Update controller cleanup
            .perform { [updateController] in
                updateController?.handleAppTermination()
            },

            // 5. State restoration
            .perform { [stateRestorationManager] in
                stateRestorationManager?.applicationWillTerminate()
            },

            // 6. EventHub pending telemetry flush
            .perform { [eventHubIntegration] in
                eventHubIntegration.applicationWillTerminate()
            },

            // 7. Auto-clear (burn on quit)
            autoClearHandler,

            // 8. Privacy stats cleanup
            .terminationDecider { [privacyStats] _ in
                .async(Task {
                    await privacyStats.handleAppTermination()
                    return .next
                })
            },

            // 9. Free the downloadable local model, or llama.cpp aborts the app as it exits
            .terminationDecider { [localModelService] _ in
                .async(Task {
                    await localModelService.prepareForTermination()
                    return .next
                })
            },

            // 10. Close windows before quitting while waiting for ⌘Q release
            .perform {
                NSApp.visibleWindows.forEach { $0.close() }
            }
        ]

        return deciders.compactMap { $0 }
    }

    @MainActor
    private func makeWarnBeforeQuitDecider() -> ApplicationTerminationDecider? {
        // Don't show "warn before quit" if autoclear warning will be shown
        let willShowAutoClearWarning = dataClearingPreferences.isAutoClearEnabled && dataClearingPreferences.isWarnBeforeClearingEnabled

        // Don't show if no window is open
        let hasWindow = windowControllersManager.lastKeyMainWindowController?.window != nil

        guard featureFlagger.isFeatureOn(.warnBeforeQuit),
              !willShowAutoClearWarning,
              hasWindow,
              let currentEvent = NSApp.currentEvent else { return nil }

        guard let manager = WarnBeforeQuitManager(
            currentEvent: currentEvent,
            action: .quit,
            isWarningEnabled: { [tabsPreferences] in
                tabsPreferences.warnBeforeQuitting
            },
            isPhysicalKeyPress: WarnBeforeQuitManager.makePhysicalKeyPressCheck(for: currentEvent)
        ) else { return nil }

        let presenter = WarnBeforeQuitOverlayPresenter(
            startupPreferences: startupPreferences,
            buttonHandlers: [.dontShowAgain: { [tabsPreferences] in
                PixelKit.fire(GeneralPixel.warnBeforeQuitDontShowAgain, frequency: .standard)
                tabsPreferences.warnBeforeQuitting = false
            }],
            onHoverChange: { [weak manager] isHovering in
                manager?.setMouseHovering(isHovering)
            }
        )

        // Subscribe to state stream (the Task keeps presenter alive)
        presenter.subscribe(to: manager.stateStream)
        return manager
    }

    // MARK: - Automation Server

    private func startAutomationServerIfNeeded() {
        let buildType = StandardApplicationBuildType()
        guard buildType.isDebugBuild || buildType.isReviewBuild,
              let port = launchOptionsHandler.automationPort else {
            return
        }
        Task { @MainActor in
            automationServer = AutomationServer(
                windowControllersManager: windowControllersManager,
                contentBlockingManager: privacyFeatures.contentBlocking.contentBlockingManager,
                port: port
            )
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if Application.appDelegate.windowControllersManager.mainWindowControllers.isEmpty,
           case .normal = AppVersion.runType {
            // Use startup window preferences when reopening from dock
            let burnerMode = startupPreferences.startupBurnerMode()
            WindowsManager.openNewWindow(burnerMode: burnerMode, isOpenedAutomatically: true)
            return true
        }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        // No new windows while onboarding locks the UI.
        guard !windowControllersManager.userInteractionLock.isLocked else { return nil }
        return ApplicationDockMenu(internalUserDecider: internalUserDecider, isFireWindowDefault: visualizeFireSettingsDecider.isOpenFireWindowByDefaultEnabled)
    }

    func application(_ sender: NSApplication, openFiles files: [String]) {
        urlEventHandler.handleFiles(files)
    }

    func application(_ application: NSApplication,
                     continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        urlEventHandler.handleUserActivity(userActivity)
    }

    // MARK: - Web Extensions

    @MainActor
    private func setupWebExtensions() {
        guard #available(macOS 15.4, *) else { return }

        let embeddedExtensionPublisher = featureFlagger.updatesPublisher
            .compactMap { [weak featureFlagger] in
                featureFlagger?.isFeatureOn(.embeddedExtension)
            }
            .removeDuplicates()
            .eraseToAnyPublisher()

        let adBlockingExtensionPublisher = featureFlagger.updatesPublisher
            .compactMap { [weak featureFlagger] in
                featureFlagger?.isFeatureOn(.adBlockingExtension)
            }
            .removeDuplicates()
            .eraseToAnyPublisher()

        let adBlockingDefaultsPublisher = featureFlagger.updatesPublisher
            .compactMap { [weak featureFlagger] in
                featureFlagger?.isFeatureOn(.adBlockingExtensionEnabledByDefault)
            }
            .removeDuplicates()
            .eraseToAnyPublisher()

        youTubeAdBlockingCancellable = NotificationCenter.default
            .publisher(for: YouTubeAdBlockingPreferences.youTubeAdBlockingEnabledDidChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.syncEmbeddedExtensions()
                }
            }

        webExtensionFeatureFlagHandler = WebExtensionFeatureFlagHandler(
            webExtensionManagerProvider: { [weak self] in self?.webExtensionManager },
            embeddedExtensionFlagPublisher: embeddedExtensionPublisher,
            adBlockingExtensionFlagPublisher: adBlockingExtensionPublisher,
            adBlockingDefaultsFlagPublisher: adBlockingDefaultsPublisher,
            onEmbeddedExtensionFlagEnabled: { [weak self] in
                await self?.syncEmbeddedExtensions()
            },
            onAdBlockingExtensionFlagEnabled: { [weak self] in
                await self?.syncEmbeddedExtensions()
            },
            onAdBlockingDefaultsFlagChanged: { [weak self] in
                await self?.syncEmbeddedExtensions()
            }
        )

        // Create manager synchronously so it's available during state restoration.
        // Tabs restored before the manager exists won't have webExtensionController attached.
        let webExtensionManager = WebExtensionManagerFactory.makeManager(
            keyValueStore: keyValueStore,
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            autoconsentPreferences: cookiePopupProtectionPreferences,
            themeManager: themeManager,
            scriptletConfiguration: makeScriptletConfiguration(),
            eventHub: eventHubIntegration.eventHub,
            isAppleSurrogateRedirectionEnabled: { [webExtensionAvailability] in webExtensionAvailability.isAppleSurrogateRedirectionEnabled }
        )
        self.webExtensionManager = webExtensionManager
        webExtensionAutofillTakeover.manager = webExtensionManager
        webExtensionManager.installRemoteDisableEnforcer(
            configurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            featureFlagger: featureFlagger
        )
        webExtensionManager.installUserAllowlistNotifier(
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager
        )
        let nativeBitwardenRetirement = NativeBitwardenRetirement(
            isBitwardenExtensionInstalled: { [weak webExtensionManager] in
                webExtensionManager?.isBitwardenExtensionInstalled ?? false
            },
            disableNativeIntegration: { [passwordManagerCoordinator] in
                passwordManagerCoordinator.setEnabled(false)
            }
        )
        self.nativeBitwardenRetirement = nativeBitwardenRetirement

        let coordinator = WebExtensionLifecycleCoordinator(
            manager: webExtensionManager,
            initialLoadGateEnabledProvider: { [weak self] in
                self?.featureFlagger.isFeatureOn(.webExtensionStateRestorationGate) == true
            },
            pixelFiring: MacOSWebExtensionPixelFiring()
        ) { [weak self] in
            self?.enabledEmbeddedExtensionTypes() ?? []
        }
        self.webExtensionLifecycleCoordinator = coordinator

        // Load extensions asynchronously - the controller is already attached to tabs
        let initialLoad = coordinator.loadAndSync()
        Task { @MainActor [weak self, weak nativeBitwardenRetirement] in
            await initialLoad.value
            self?.startRemoteDisableEnforcer(for: webExtensionManager)
            nativeBitwardenRetirement?.retireIfNeeded()
        }
    }

    /// Call it after the initial load, so an enforcement pass can't race it.
    @available(macOS 15.4, *)
    @MainActor
    private func startRemoteDisableEnforcer(for webExtensionManager: WebExtensionManager) {
        guard self.webExtensionManager === webExtensionManager else { return }
        webExtensionManager.startRemoteDisableEnforcer()
    }

    @available(macOS 15.4, *)
    @MainActor
    private func syncEmbeddedExtensions() async {
        await webExtensionLifecycleCoordinator?.sync().value
    }

    @available(macOS 15.4, *)
    private func enabledEmbeddedExtensionTypes() -> Set<DuckDuckGoWebExtensionType> {
        var enabledTypes: Set<DuckDuckGoWebExtensionType> = []
        if featureFlagger.isFeatureOn(.embeddedExtension) {
            enabledTypes.insert(.embedded)
        }
        if adBlockingAvailability.isEnabled {
            enabledTypes.insert(.adBlockingExtension)
        }
        return enabledTypes
    }

    @available(macOS 15.4, *)
    @MainActor
    private func makeScriptletConfiguration() -> ScriptletConfiguration {
        let scriptletsDirectory = URL.sandboxApplicationSupportURL
            .appendingPathComponent("Scriptlets", isDirectory: true)

        return ScriptletManagerFactory.makeConfiguration(
            privacyConfigManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            apiService: DefaultAPIService(),
            baseDirectory: scriptletsDirectory,
            pixelFiring: MacOSWebExtensionPixelFiring(),
            isProduction: !StandardApplicationBuildType().isDebugBuild
        )
    }

    // MARK: - Duck.ai native storage

    /// Production keeps `~/Library/Application Support`; other unsandboxed bundles get a per-bundle container so DMG variants don't share chats.
    static func duckAiNativeStorageBaseURL(isSandboxed: Bool = NSApp.isSandboxed,
                                           bundleID: String? = Bundle.main.bundleIdentifier) -> URL? {
        guard !isSandboxed, bundleID != productionBundleID else {
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        }
        return URL.sandboxApplicationSupportURL
    }

    private static let productionBundleID = "com.duckduckgo.macos.browser"

    // MARK: - PixelKit

    static func configurePixelKit(isInternalUser: Bool) {
        Self.setUpPixelKit(dryRun: PixelKitConfig.isDryRun(isProductionBuild: BuildFlags.isProductionBuild),
                           isInternalUser: isInternalUser)
    }

    private static func setUpPixelKit(dryRun: Bool, isInternalUser: Bool) {
        let source = NSApp.isSandboxed ? "browser-appstore" : "browser-dmg"
        let channel = StandardApplicationBuildType().channelName(isInternalUser: isInternalUser)
        let userAgent = UserAgent.duckDuckGoUserAgent()

        PixelKit.setUp(dryRun: dryRun,
                       appVersion: AppVersion.shared.versionNumber,
                       source: source,
                       session: "macos-browser",
                       channel: channel,
                       defaultHeaders: [:],
                       defaults: UserDefaults.netP) { (pixelName: String, headers: [String: String], parameters: [String: String], _, _, onComplete: @escaping PixelKit.CompletionBlock) in

            let url = URL.pixelUrl(forPixelNamed: pixelName)
            let apiHeaders = APIRequest.Headers(userAgent: userAgent, additionalHeaders: headers)
            let configuration = APIRequest.Configuration(url: url, method: .get, queryParameters: parameters, headers: apiHeaders)
            let request = APIRequest(configuration: configuration)

            request.fetch { _, error in
                onComplete(error == nil, error)
            }
        }
    }

    // MARK: - Theme

    private func applyPreferredTheme() {
        appearancePreferences.updateUserInterfaceStyle()
    }

    // MARK: - Sync

    @MainActor private func startupSync() {
#if DEBUG
        let defaultEnvironment = ServerEnvironment.development
#else
        let defaultEnvironment = ServerEnvironment.production
#endif

        let environment: ServerEnvironment
        let buildType = StandardApplicationBuildType()
        if buildType.isDebugBuild || buildType.isReviewBuild {
            environment = ServerEnvironment(
                UserDefaultsWrapper(key: .syncEnvironment, defaultValue: defaultEnvironment.description).wrappedValue
            ) ?? defaultEnvironment
        } else {
            environment = defaultEnvironment
        }
        let syncDataProviders = SyncDataProvidersSource(
            bookmarksDatabase: bookmarkDatabase.db,
            bookmarkManager: bookmarkManager,
            appearancePreferences: appearancePreferences,
            keyValueStore: keyValueStore,
            syncErrorHandler: syncErrorHandler
        )
        let syncService = DDGSync(
            dataProvidersSource: syncDataProviders,
            errorEvents: SyncErrorHandler(),
            unifiedDeviceListEvents: UnifiedDeviceListPixelHandler(),
            auditLogEvents: SyncAuditLogPixelHandler(),
            privacyConfigurationManager: privacyFeatures.contentBlocking.privacyConfigurationManager,
            keyValueStore: keyValueStore,
            environment: environment,
            syncFeatureFlags: SyncFeatureFlagProvider(
                isScopedAccessCredentialsEnabled: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncScopedAccessCredentials)
                },
                isPairingV2ScanningEnabled: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanUseV2ConnectFlow)
                },
                isPairingV2CodeEnabled: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanShowV2ConnectCode)
                },
                canUseExchangeV2Point1: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanUseExchangeV2Point1)
                },
                canSendExchangeChannelSecret: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanSendExchangeChannelSecret)
                },
                canWriteUnifiedDeviceList: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanWriteUnifiedDeviceList)
                },
                canReadUnifiedDeviceList: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncCanReadUnifiedDeviceList)
                },
                isLoginAuditLogEnabled: { [featureFlagger] in
                    featureFlagger.isFeatureOn(.syncLoginAuditLog)
                }
            )
        )
        let aiChatSyncCleaner = AIChatSyncCleaner(
            sync: syncService,
            keyValueStore: keyValueStore,
            featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger),
            httpRequestErrorHandler: syncErrorHandler.handleAiChatsError
        )
        let notificationSettings = SyncNotificationSettings(featureFlagger: featureFlagger, authorizationService: notificationService)
        let notificationPermissionReporter = SyncNotificationPermissionReporter(settings: notificationSettings) { [weak syncService] in
            guard let syncService, syncService.authState == .active || syncService.authState == .addingNewDevice else { return nil }
            return syncService.account?.userId
        }
        syncService.setCustomOperations([
            AIChatDeleteOperation(cleaner: aiChatSyncCleaner),
            notificationPermissionReporter
        ])

        let syncLoginNotifications = SyncLoginNotificationService(settings: notificationSettings)
        syncService.loginNotificationHandler = { [weak syncService] notification in
            guard let syncService else { return }
            await syncLoginNotifications.deliver(notification, using: syncService)
        }
        syncService.initializeIfNeeded()
        syncDataProviders.setUpDatabaseCleaners(syncService: syncService)

        // This is also called in applicationDidBecomeActive, but we're also calling it here, since
        // syncService can be nil when applicationDidBecomeActive is called during startup, if a modal
        // alert is shown before it's instantiated.  In any case it should be safe to call this here,
        // since the scheduler debounces calls to notifyAppLifecycleEvent().
        //
        syncService.scheduler.notifyAppLifecycleEvent()

        self.syncDataProviders = syncDataProviders
        self.syncService = syncService
        self.aiChatSyncCleaner = aiChatSyncCleaner

        isSyncInProgressCancellable = syncService.isSyncInProgressPublisher
            .filter { $0 }
            .asVoid()
            .sink { [weak syncService] in
                PixelKit.fire(GeneralPixel.syncDaily, frequency: .legacyDailyNoSuffix)
                syncService?.syncDailyStats.sendStatsIfNeeded(handler: { params in
                    PixelKit.fire(GeneralPixel.syncSuccessRateDaily, withAdditionalParameters: params)
                })
            }

        auditLogBackgroundScheduler = SyncAuditLogBackgroundScheduler(
            syncService: syncService,
            featureFlagger: featureFlagger,
            notificationSettings: notificationSettings
        )
        subscribeToSyncScreenLockChanges()
        subscribeToSyncFeatureFlags(syncService)
    }

    @UserDefaultsWrapper(key: .syncDidShowSyncPausedByFeatureFlagAlert, defaultValue: false)
    private var syncDidShowSyncPausedByFeatureFlagAlert: Bool

    private func subscribeToSyncFeatureFlags(_ syncService: DDGSync) {
        syncFeatureFlagsCancellable = syncService.featureFlagsPublisher
            .dropFirst()
            .map { $0.contains(.dataSyncing) }
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak syncService] isDataSyncingAvailable in
                if isDataSyncingAvailable {
                    self?.syncDidShowSyncPausedByFeatureFlagAlert = false
                } else if syncService?.authState == .active, self?.syncDidShowSyncPausedByFeatureFlagAlert == false {
                    let isSyncUIVisible = syncService?.featureFlags.contains(.userInterface) == true
                    let alert = NSAlert.dataSyncingDisabledByFeatureFlag(showLearnMore: isSyncUIVisible)
                    let response = alert.runModal()
                    self?.syncDidShowSyncPausedByFeatureFlagAlert = true

                    switch response {
                    case .alertSecondButtonReturn:
                        alert.window.sheetParent?.endSheet(alert.window)
                        DispatchQueue.main.async {
                            Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .sync)
                        }
                    default:
                        break
                    }
                }
            }
    }

    @MainActor
    private func subscribeToSyncScreenLockChanges() {
        let screenIsLockedPublisher = DistributedNotificationCenter.default
            .publisher(for: .init(rawValue: "com.apple.screenIsLocked"))
            .map { _ in true }
        let screenIsUnlockedPublisher = DistributedNotificationCenter.default
            .publisher(for: .init(rawValue: "com.apple.screenIsUnlocked"))
            .map { _ in false }

        screenLockedCancellable = Publishers.Merge(screenIsLockedPublisher, screenIsUnlockedPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isLocked in
                self?.auditLogBackgroundScheduler?.setScreenLocked(isLocked)
                guard let syncService = self?.syncService, syncService.authState != .inactive else {
                    return
                }
                if isLocked {
                    Logger.sync.debug("Screen is locked")
                    syncService.scheduler.cancelSyncAndSuspendSyncQueue()
                } else {
                    Logger.sync.debug("Screen is unlocked")
                    syncService.scheduler.resumeSyncQueue()
                }
            }
    }

    private func startSegmentSkipPrefixListUpdates() {
        Task { [segmentSkipPrefixList] in await segmentSkipPrefixList.start() }

        let enabledStateDidChange: () -> Void = { [segmentSkipPrefixList] in
            Task { await segmentSkipPrefixList.enabledStateDidChange() }
        }
        segmentSkipPreferences.updates
            .sink { enabledStateDidChange() }
            .store(in: &segmentSkipPrefixListCancellables)
        featureFlagOverridesPublishingHandler.flagDidChangePublisher
            .filter { $0.0 == .segmentSkip }
            .sink { _ in enabledStateDidChange() }
            .store(in: &segmentSkipPrefixListCancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [segmentSkipPrefixList] _ in
                Task { await segmentSkipPrefixList.systemDidWake() }
            }
            .store(in: &segmentSkipPrefixListCancellables)
    }

    private func subscribeToEmailProtectionStatusNotifications() {
        NotificationCenter.default.publisher(for: .emailDidSignIn)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.emailDidSignInNotification(notification)
            }
            .store(in: &emailCancellables)

        NotificationCenter.default.publisher(for: .emailDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.emailDidSignOutNotification(notification)
            }
            .store(in: &emailCancellables)
    }

    private func subscribeToDataImportCompleteNotification() {
        NotificationCenter.default.addObserver(self, selector: #selector(dataImportCompleteNotification(_:)), name: .dataImportComplete, object: nil)
    }

    private func subscribeToInternalUserChanges() {
        UserDefaults.appConfiguration.isInternalUser = internalUserDecider.isInternalUser

        isInternalUserSharingCancellable = internalUserDecider.isInternalUserPublisher
            .assign(to: \.isInternalUser, onWeaklyHeld: UserDefaults.appConfiguration)
    }

    private func subscribeToUpdateControllerChanges() {
        guard AppVersion.runType.allowsUpdates,
              let sparkleUpdateController = updateController as? any SparkleUpdateControlling else { return }

        updateProgressCancellable = sparkleUpdateController.updateProgressPublisher
            .sink { [weak sparkleUpdateController] progress in
                sparkleUpdateController?.checkNewApplicationVersionIfNeeded(updateProgress: progress)
            }
    }

    private func emailDidSignInNotification(_ notification: Notification) {
        PixelKit.fire(NonStandardPixel.emailEnabled)
        if AppDelegate.isNewUser {
            PixelKit.fire(GeneralPixel.emailEnabledInitial, frequency: .legacyInitial)
        }

        if let object = notification.object as? EmailManager, let emailManager = syncDataProviders?.settingsAdapter.emailManager, object !== emailManager {
            syncService?.scheduler.notifyDataChanged()
        }
    }

    private func emailDidSignOutNotification(_ notification: Notification) {
        PixelKit.fire(NonStandardPixel.emailDisabled)
        if let object = notification.object as? EmailManager, let emailManager = syncDataProviders?.settingsAdapter.emailManager, object !== emailManager {
            syncService?.scheduler.notifyDataChanged()
        }
    }

    @objc private func dataImportCompleteNotification(_ notification: Notification) {
        if AppDelegate.isNewUser {
            PixelKit.fire(GeneralPixel.importDataInitial, frequency: .legacyInitial)
        }
    }

    @MainActor
    private func setUpAutoClearHandler() {
        let autoClearHandler = AutoClearHandler(dataClearingPreferences: dataClearingPreferences,
                                                startupPreferences: startupPreferences,
                                                fireViewModel: fireCoordinator.fireViewModel,
                                                stateRestorationManager: self.stateRestorationManager,
                                                aiChatSyncCleaner: aiChatSyncCleaner,
                                                wideEvent: wideEvent,
                                                pixelFiring: PixelKit.shared)
        self.autoClearHandler = autoClearHandler
        DispatchQueue.main.async {
            autoClearHandler.handleAppLaunch()
        }
    }

    private func setUpAutofillPixelReporter() {
        autofillPixelReporter = AutofillPixelReporter(
            usageStore: AutofillUsageStore(standardUserDefaults: .standard, appGroupUserDefaults: nil),
            autofillEnabled: AutofillPreferences().askToSaveUsernamesAndPasswords,
            eventMapping: EventMapping<AutofillPixelEvent> {event, _, params, _ in
                switch event {
                case .autofillActiveUser:
                    PixelKit.fire(GeneralPixel.autofillActiveUser, withAdditionalParameters: params)
                case .autofillEnabledUser:
                    PixelKit.fire(GeneralPixel.autofillEnabledUser)
                case .autofillOnboardedUser:
                    PixelKit.fire(GeneralPixel.autofillOnboardedUser)
                case .autofillToggledOn:
                    PixelKit.fire(GeneralPixel.autofillToggledOn, withAdditionalParameters: params)
                case .autofillToggledOff:
                    PixelKit.fire(GeneralPixel.autofillToggledOff, withAdditionalParameters: params)
                case .autofillLoginsStacked:
                    PixelKit.fire(GeneralPixel.autofillLoginsStacked, withAdditionalParameters: params)
                case .autofillCreditCardsStacked:
                    PixelKit.fire(GeneralPixel.autofillCreditCardsStacked, withAdditionalParameters: params)
                case .autofillIdentitiesStacked:
                    PixelKit.fire(GeneralPixel.autofillIdentitiesStacked, withAdditionalParameters: params)
                }
            },
            passwordManager: passwordManagerCoordinator,
            installDate: AppDelegate.firstLaunchDate)

        _ = NotificationCenter.default.addObserver(forName: .autofillUserSettingsDidChange,
                                                   object: nil,
                                                   queue: nil) { [weak self] _ in
            self?.autofillPixelReporter?.updateAutofillEnabledStatus(AutofillPreferences().askToSaveUsernamesAndPasswords)
        }
    }

    @MainActor
    private func setUpPasswordsMenuBarVisibility() {
        guard featureFlagger.isFeatureOn(.autofillPasswordsStatusBar) else {
            passwordsStatusBarMenu?.hide()
            passwordsStatusBarMenu = nil
            passwordsMenuBarCancellable = nil
            return
        }

        let preferences = AutofillPreferences()
        if passwordsStatusBarMenu == nil {
            passwordsStatusBarMenu = PasswordsStatusBarMenu(preferences: preferences, pinningManager: pinningManager)
        }

        if preferences.showInMenuBar {
            passwordsStatusBarMenu?.show()
        } else {
            passwordsStatusBarMenu?.hide()
        }

        passwordsMenuBarCancellable = NotificationCenter.default.publisher(for: .autofillShowInMenuBarDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    let showInMenuBar = AutofillPreferences().showInMenuBar
                    if showInMenuBar {
                        self?.passwordsStatusBarMenu?.show()
                    } else {
                        self?.passwordsStatusBarMenu?.hide()
                    }
                }
            }
    }

    /// Must run before `setUpPromptBarMenuBarVisibility()`, which hands the icon's click to the coordinator.
    @MainActor
    private func setUpPromptBar() {
        let promptSubmitter = PromptBarPromptSubmitter(aiChatTabOpener: aiChatTabOpener,
                                                       windowControllersManager: windowControllersManager)
        let content = PromptBarContentFactory.makeContent(promptSubmitter: promptSubmitter,
                                                          themeManager: themeManager,
                                                          aiChatTabOpener: aiChatTabOpener,
                                                          duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                          preferences: aiChatPreferencesPersistor,
                                                          promptSuggestionsProvider: aiChatPromptSuggestionsProvider)
        let positionStore = PromptBarPreferencesUserDefaultsPersistor(keyValueStore: keyValueStore)
        let coordinator = PromptBarCoordinator(
            preferences: promptBarPreferences,
            shortcutRegistrar: CarbonGlobalShortcutRegistrar(),
            presenter: PromptBarPresenter(content: content,
                                          presentationEffectsEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatLauncherPromo) },
                                          promoOutcome: { [keyValueStore] in DuckAiLauncherPromo.storedOutcome(in: keyValueStore) },
                                          loadRelativePosition: { positionStore.relativePosition },
                                          saveRelativePosition: { positionStore.relativePosition = $0 })
        )
        coordinator.start()
        promptBarCoordinator = coordinator
    }

    @MainActor
    private func setUpPromptBarMenuBarVisibility() {
        if promptBarMenuBarController == nil {
            promptBarMenuBarController = PromptBarMenuBarController()
        }
        promptBarMenuBarController?.onClick = { [weak self] in
            self?.promptBarCoordinator?.togglePromptBar(source: .menuBarIcon)
        }

        // Applied synchronously: a deferred first update lets the icon appear at
        // launch before a hide lands.
        promptBarMenuBarCancellable = promptBarPreferences.isMenuBarIconEffectivelyVisiblePublisher
            .sink { [weak self] isVisible in
                if isVisible {
                    self?.promptBarMenuBarController?.show()
                } else {
                    self?.promptBarMenuBarController?.hide()
                }
            }
        promptBarLauncherIntroductionCancellable = promptBarPreferences.$pendingLauncherIntroduction
            .receive(on: DispatchQueue.main)
            .filter { $0 }
            .sink { [weak self] _ in
                guard let self else { return }
                promptBarPreferences.pendingLauncherIntroduction = false
                promptBarCoordinator?.showPromptBarForLauncherPromo()
            }
    }

    // MARK: - Keychain availability

    /// Fires the launch pixel. When the launch-time Keychain read failed before a retry
    /// succeeded, the pixel carries the first failure's error code — reported here rather
    /// than from the retry loop, which runs before PixelKit is set up.
    private func fireLaunchPixel() {
        guard let keychainReadErrorStatus else {
            PixelKit.fire(GeneralPixel.launch)
            return
        }

        PixelKit.fire(GeneralPixel.launch,
                      options: .parameters([PixelKit.Parameters.keychainErrorCode: "\(keychainReadErrorStatus)"]))
    }

    /// When launched as a login item the Keychain may not be unlocked yet.
    /// Retry for up to 60 s to give loginwindow time to unlock it.
    ///
    /// Waiting here is also what keeps `Database()` from crashing further down: it reads
    /// the same Keychain item through `registerValueTransformers`, so by the time it runs
    /// the Keychain has had the full window to become available.
    private static func readEncryptionKeyRetryingKeychainAccess(
        keyStore: EncryptionKeyStoring,
        startupProfiler: StartupProfiler
    ) -> (key: SymmetricKey?, firstFailureStatus: OSStatus?) {
        let retryInterval: TimeInterval = 6
        let deadline = Date().addingTimeInterval(60)
        var firstFailureStatus: OSStatus?

        while true {
            do {
                return (try keyStore.readKey(), firstFailureStatus)
            } catch {
                let status = (error as? EncryptionKeyStoreError)?.status
                if firstFailureStatus == nil {
                    firstFailureStatus = status
                }

                // The user dismissed the Keychain prompt. Retrying would only present it
                // again, and this is their decision rather than a failure, so quit quietly.
                if status == errSecUserCanceled {
                    exit(0)
                }

                // A read can block while a Keychain prompt is up, so bound the total wait
                // rather than the number of attempts.
                guard Date() < deadline else {
                    // Carry on without a key, as this has always done. This is not a
                    // supported degraded mode: `Database()` reads the same item moments
                    // later and terminates there, reporting the failure.
                    Logger.general.error("App Encryption Key could not be read: \(error.localizedDescription)")
                    return (nil, firstFailureStatus)
                }
                startupProfiler.invalidate()
                Thread.sleep(forTimeInterval: retryInterval)
            }
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension AppDelegate: UNUserNotificationCenterDelegate {

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.categoryIdentifier == SyncLoginNotificationService.categoryIdentifier {
            return [.banner, .list, .sound]
        }
        return .banner
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        if content.categoryIdentifier == SyncLoginNotificationService.categoryIdentifier {
            await syncLoginNotificationClickHandler.handle(response)
            return
        }

        if let notificationIdentifier = DefaultBrowserAndDockPromptNotificationIdentifier(rawValue: response.notification.request.identifier) {
            await defaultBrowserAndDockPromptService.handleNotificationResponse(notificationIdentifier)
            return
        }

        // Handle web notification clicks
        let userInfo = content.userInfo
        if let tabUUID = userInfo[WebNotificationsHandler.UserInfoKey.tabUUID] as? String,
           let notificationId = userInfo[WebNotificationsHandler.UserInfoKey.notificationId] as? String {
            await webNotificationClickHandler.handleClick(tabUUID: tabUUID, notificationId: notificationId)
        }
    }

}

extension AppDelegate: UserScriptDependenciesProviding {}

private extension FeatureFlagLocalOverrides {

    func applyUITestsFeatureFlagsIfNeeded() {
        guard [.uiTests, .uiTestsOnboarding].contains(AppVersion.runType) else { return }

        for item in ProcessInfo().environment["FEATURE_FLAGS", default: ""].split(separator: " ") {
            let keyValue = item.split(separator: "=")
            let key = String(keyValue[0])
            guard let value = Bool(keyValue[safe: 1]?.lowercased() ?? "true") else {
                fatalError("Only true/false values are supported for feature flag values (or none)")
            }
            guard let featureFlag = FeatureFlag(rawValue: key) else {
                fatalError("Unrecognized feature flag: \(key)")
            }
            guard featureFlag.supportsLocalOverriding else {
                fatalError("Feature flag \(key) does not support local overriding")
            }
            if currentValue(for: featureFlag)! != value {
                toggleOverride(for: featureFlag)
            }
        }
    }

}

struct DuckAiNativeStoragePixelAdapter: DuckAiNativeStoragePixelFiring {

    func fire(_ event: DuckAiNativeStorageEvent) {
        switch event {
        case .initSuccess:
            PixelKit.fire(GeneralPixel.duckAiNativeStorageInitSuccess)
        case .initError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageInitError, error: error), frequency: .dailyAndStandard)
        case .migrationDone(let key):
            PixelKit.fire(GeneralPixel.duckAiNativeStorageMigrationDoneUnique(key: key), frequency: .uniqueByName)
            PixelKit.fire(GeneralPixel.duckAiNativeStorageMigrationDoneCount(key: key))
        case .migrationDoneBlankKey:
            PixelKit.fire(GeneralPixel.duckAiNativeStorageMigrationDoneBlankCount)
        case .migrationStarted:
            PixelKit.fire(GeneralPixel.duckAiNativeStorageMigrationStarted)
        case .migrationAlreadyDone:
            PixelKit.fire(GeneralPixel.duckAiNativeStorageMigrationAlreadyDone)
        case .migrationError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageMigrationError, error: error))
        case .settingsPutError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageSettingsPutError, error: error), frequency: .dailyAndStandard)
        case .settingsGetError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageSettingsGetError, error: error), frequency: .dailyAndStandard)
        case .settingsDeleteError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageSettingsDeleteError, error: error), frequency: .dailyAndStandard)
        case .chatPutError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageChatPutError, error: error), frequency: .dailyAndStandard)
        case .chatGetError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageChatGetError, error: error), frequency: .dailyAndStandard)
        case .chatDeleteError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageChatDeleteError, error: error), frequency: .dailyAndStandard)
        case .filePutError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageFilePutError, error: error), frequency: .dailyAndStandard)
        case .fileGetError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageFileGetError, error: error), frequency: .dailyAndStandard)
        case .fileListError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageFileListError, error: error), frequency: .dailyAndStandard)
        case .fileDeleteError(let error):
            PixelKit.fire(DebugEvent(GeneralPixel.duckAiNativeStorageFileDeleteError, error: error), frequency: .dailyAndStandard)
        case .lastUsedModelParseError:
            break
        case .lastUsedReasoningModeParseError:
            break
        case .invalidValue(let invalidValue):
            PixelKit.fire(DuckAiNativeStorageInvalidValuePixel(parameters: invalidValue.parameters), frequency: .dailyAndCount)
        }
    }
}

struct DuckAiNativeStorageInvalidValuePixel: PixelKit.Event {
    let parameters: [String: String]?
    var name: String { DuckAiNativeStorageInvalidValue.pixelName + "_macos" }
    var namePrefix: PixelKitNamePrefix { .none }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}
