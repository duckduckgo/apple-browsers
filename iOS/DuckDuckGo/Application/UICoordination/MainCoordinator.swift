//
//  MainCoordinator.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import UIKit
import AppExtensionTelemetry
import Foundation
import AppEnvironment
import AppRouting
import AppStatistics
import AppTelemetry
import BrowserDataMigration
import BrowserPrivacy
import Combine
import BrowserServicesKit
import PixelKit
import WideEvent
import PrivacyConfig
import Subscription
import Persistence
import DDGSync
import Configuration
import EventHub
import SetDefaultBrowserUI
import SystemSettingsPiPTutorial
import DataBrokerProtection_iOS
import Networking
import WebExtensions
import Onboarding
import FeatureFlags_iOS
import WebPageTranslation

@MainActor
protocol URLHandling: AnyObject {

    func handleURL(_ url: URL)
    func shouldProcessDeepLink(_ url: URL) -> Bool

}

@MainActor
protocol ShortcutItemHandling {

    func handleShortcutItem(_ item: UIApplicationShortcutItem)

}

@MainActor
protocol UserActivityHandling {

    @discardableResult
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool

}

@MainActor
final class MainCoordinator {

    let controller: MainViewController

    private(set) var tabManager: TabManager
    private(set) var interactionStateSource: TabInteractionStateSource?

    private let subscriptionManager: any SubscriptionManager
    private let featureFlagger: FeatureFlagger
    private let promoCoordinationService: PromoCoordinationService
    private let declaredAgePrompt: DeclaredAgePrompt
    private let crashReportPrompt: CrashReportPrompt
    let promptExposureReporter: PromptExposureReporting
    private let homePageConfiguration: HomePageConfiguration
    private let launchSourceManager: LaunchSourceManaging
    private let keyValueStore: ThrowingKeyValueStoring
    private let onboardingSearchExperienceSelectionHandler: OnboardingSearchExperienceSelectionHandler
    private let privacyStats: PrivacyStatsProviding
    private let daxGreetingActivity: DaxGreetingActivityStore
    private let daxDialogs: DaxDialogs
    private let wideEvent: WideEventManaging
    private let subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling
    private let eventHub: EventHubManaging
    private let voiceSessionStateManager: VoiceSessionStateProviding

    private(set) var webExtensionManager: WebExtensionManaging?
    private(set) var webExtensionEventsCoordinator: WebExtensionEventsCoordinator?
    private var webExtensionFeatureFlagHandler: AnyObject?
    private var webExtensionLifecycleCoordinatorStorage: Any?

    @available(iOS 18.4, *)
    var webExtensionLifecycleCoordinator: WebExtensionLifecycleCoordinator? {
        get { webExtensionLifecycleCoordinatorStorage as? WebExtensionLifecycleCoordinator }
        set { webExtensionLifecycleCoordinatorStorage = newValue }
    }
    private var dataImportUserActivityHandler: DataImportUserActivityHandling?
    private let darkReaderFeatureSettings: DarkReaderFeatureSettings
    private var darkReaderCancellables = Set<AnyCancellable>()
    private var youTubeAdBlockingCancellable: AnyCancellable?
    private let nativeMessagingSupport = NativeMessagingSupport()
    private let webExtensionAvailability: WebExtensionAvailabilityProviding?
    private let isBlankFrameOptimizationEnabled: Bool
    private var webExtensionLoadTask: Task<Void, Never>?
    private var isWebExtensionLoadPending = false
    private var protectedDataCancellable: AnyCancellable?
    private var onboardingTimeLimitCancellable: AnyCancellable?
    private var pendingProtectedDataWork: [() -> Void] = []
    private var privacyConfigurationManager: PrivacyConfigurationManaging?
    private let onboardingManager: OnboardingFlowManaging
    let isFloatingUIFeatureEnabledForCurrentLaunch: Bool

    private var hasPresentedOnboarding = false
    private var isReadyForLaunchPrompts = false
    private var idleReturnForegroundScreen = IdleReturnForegroundScreen(presented: nil, wasOnNewTabPage: false, isProtectionEnabled: false)

    init(privacyConfigurationManager: PrivacyConfigurationManaging,
         syncService: SyncService,
         contentBlockingService: ContentBlockingService,
         bookmarksDatabase: CoreDataDatabase,
         remoteMessagingService: RemoteMessagingService,
         daxDialogs: DaxDialogs,
         idleReturnEligibilityManager: IdleReturnEligibilityManaging,
         reportingService: ReportingService,
         variantManager: DefaultVariantManager,
         subscriptionService: SubscriptionService,
         voiceSearchHelper: VoiceSearchHelper,
         featureFlagger: FeatureFlagger,
         downloadManager: DownloadManager,
         downloadMetadataStore: DownloadMetadataStore,
         contentScopeExperimentManager: ContentScopeExperimentsManaging,
         aiChatSettings: AIChatSettings,
         fireproofing: Fireproofing,
         favicons: FaviconManaging,
         subscriptionManager: any SubscriptionManager = AppDependencyProvider.shared.subscriptionManager,
         maliciousSiteProtectionService: MaliciousSiteProtectionService,
         customConfigurationURLProvider: CustomConfigurationURLProviding,
         keyValueStore: ThrowingKeyValueStoring,
         systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
         daxDialogsManager: DaxDialogsManaging,
         dbpIOSPublicInterface: DBPIOSInterface.PublicInterface?,
         launchSourceManager: LaunchSourceManaging,
         winBackOfferService: WinBackOfferService,
         freemiumPIREligibilityChecker: FreemiumPIREligibilityChecking,
         freemiumPIRDebugSettings: FreemiumPIRDebugSettings,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
         profileStateManager: DBPProfileStateManaging,
         promoCoordinationService: PromoCoordinationService,
         crashReportPrompt: CrashReportPrompt,
         mobileCustomization: MobileCustomization,
         productSurfaceTelemetry: ProductSurfaceTelemetry,
         whatsNewRepository: WhatsNewMessageRepository,
         sharedSecureVault: (any AutofillSecureVault)? = nil,
         syncAutoRestoreDecisionManager: SyncAutoRestoreDecisionManaging = AppDependencyProvider.shared.syncAutoRestoreDecisionManager,
         wideEvent: WideEventManaging,
         subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling,
         onboardingManager: OnboardingManaging,
         eventHub: EventHubManaging,
         usageContextProvider: UsageContextProviding,
         promptExposureReporter: PromptExposureReporting,
         translationModels: TranslationModels?,
         atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport? = nil
    ) throws {
        self.subscriptionManager = subscriptionManager
        self.featureFlagger = featureFlagger
        self.webExtensionAvailability = contentBlockingService.userScriptsDependencies.webExtensionAvailability
        self.isBlankFrameOptimizationEnabled = contentBlockingService.userScriptsDependencies.isBlankFrameOptimizationEnabled
        self.daxDialogs = daxDialogs
        self.isFloatingUIFeatureEnabledForCurrentLaunch = featureFlagger.isFloatingUIFeatureEnabled()
        self.keyValueStore = keyValueStore
        self.darkReaderFeatureSettings = AppDarkReaderFeatureSettings(featureFlagger: featureFlagger,
                                                                      privacyConfigurationManager: privacyConfigurationManager)
        self.promoCoordinationService = promoCoordinationService
        self.crashReportPrompt = crashReportPrompt
        self.declaredAgePrompt = DeclaredAgePrompt(
            requester: DeclaredAgeRequester(service: DefaultDeclaredAgeService(), storage: keyValueStore.throwingKeyedStoring()),
            featureFlagger: featureFlagger
        )
        self.promptExposureReporter = promptExposureReporter
        self.wideEvent = wideEvent
        self.subscriptionExpirationReminderScheduler = subscriptionExpirationReminderScheduler
        self.eventHub = eventHub
        self.onboardingManager = onboardingManager
        self.voiceSessionStateManager = VoiceSessionStateManager()
        FireModeCapability.resolve()
        UnifiedToggleInputFeature.resolve(using: featureFlagger)
        BrowserToolbarView.usesCompactBottomSpacing = featureFlagger.isFeatureOn(.compactBottomAddressBarSpacing)
        let fireModeCapability = FireModeCapability.create()
        let homePageConfiguration = HomePageConfiguration(variantManager: AppDependencyProvider.shared.variantManager,
                                                          remoteMessagingStore: remoteMessagingService.remoteMessagingClient.store,
                                                          subscriptionDataReporter: reportingService.subscriptionDataReporter,
                                                          isStillOnboarding: { daxDialogsManager.isStillOnboarding() },
                                                          promoGate: promoCoordinationService,
                                                          isRMFAdmissionEnabled: false,
                                                          promptExposureReporter: promptExposureReporter)
        self.homePageConfiguration = homePageConfiguration
        let previewsSource = DefaultTabPreviewsSource()
        let tabsPersistence = try TabsModelPersistence()
        let tabsModelProvider = try Self.prepareTabsModel(previewsSource: previewsSource, tabsPersistence: tabsPersistence)
        let historyManager = try Self.makeHistoryManager(tabsModel: tabsModelProvider.aggregateTabsModel)
        reportingService.subscriptionDataReporter.injectTabsModel(tabsModelProvider.aggregateTabsModel)
        let daxDialogsFactory = ContextualDaxDialogFactory(
            contextualOnboardingLogic: daxDialogs,
            contextualOnboardingPixelReporter: reportingService.onboardingPixelReporter
        )
        let contextualOnboardingPresenter = ContextualOnboardingPresenter(variantManager: variantManager, daxDialogsFactory: daxDialogsFactory)
        let textZoomCoordinatorProvider = Self.makeTextZoomCoordinatorProvider()
        let autoconsentManagementProvider = AutoconsentManagementProvider(eventHub: eventHub)
        let websiteDataManager = Self.makeWebsiteDataManager(fireproofing: fireproofing, featureFlagger: featureFlagger)
        interactionStateSource = TabInteractionStateDiskSource()
        self.launchSourceManager = launchSourceManager
        let onboardingSearchExperienceProvider = OnboardingSearchExperience()
        onboardingSearchExperienceSelectionHandler = OnboardingSearchExperienceSelectionHandler(
            daxDialogs: daxDialogs,
            aiChatSettings: aiChatSettings,
            onboardingSearchExperienceProvider: onboardingSearchExperienceProvider
        )
        let onboardingSearchExperienceSettingsResolver = OnboardingSearchExperienceSettingsResolver(
            onboardingProvider: onboardingSearchExperienceProvider,
            daxDialogsStatusProvider: daxDialogs
        )
        let dailyActivityStore = DefaultBrowserPromptUserActivityKeyValueFilesStore(keyValueFilesStore: keyValueStore)
        let daxGreetingActivity = DaxGreetingActivityStore(
            readLastActiveDate: { dailyActivityStore.currentActivity().lastActiveDate },
            isEnabled: { NewTabPageRedesignFeature(featureFlagger: featureFlagger, keyValueStore: keyValueStore).isAvailable })
        self.daxGreetingActivity = daxGreetingActivity
        self.privacyStats = DeferredPrivacyStats()
        let toggleModeStorage: ToggleModeStoring = ToggleModeStorage()
        let appSwitcherSnapshotCleaner = AppSwitcherSnapshotCleaner()
        let clearAppSwitcherSnapshots: @MainActor () async -> Void = {
            await appSwitcherSnapshotCleaner.clearSnapshots()
        }
        WebContentFreezeMonitor.reportFreezeEndedWithApp(featureFlagger: featureFlagger)
        let appSettings = AppDependencyProvider.shared.appSettings
        let translationOfferProvider = Self.makeTranslationOfferProvider(translationModels: translationModels,
                                                                         featureFlagger: featureFlagger,
                                                                         privacyConfig: privacyConfigurationManager,
                                                                         appSettings: appSettings)
        // One translator for every tab, so only one model is ever in memory.
        let translationInstrumentation = WebPageTranslationInstrumentation()
        let pageTranslator = translationModels.map {
            PageTranslator(modelsProvider: $0, report: { translationInstrumentation.report($0) })
        }

        tabManager = TabManager(tabsModelProvider: tabsModelProvider,
                                previewsSource: previewsSource,
                                interactionStateSource: interactionStateSource,
                                privacyConfigurationManager: privacyConfigurationManager,
                                bookmarksDatabase: bookmarksDatabase,
                                historyManager: historyManager,
                                syncService: syncService.sync,
                                userScriptsDependencies: contentBlockingService.userScriptsDependencies,
                                contentBlockingAssetsPublisher: contentBlockingService.updating.userContentBlockingAssets,
                                subscriptionDataReporter: reportingService.subscriptionDataReporter,
                                contextualOnboardingPresenter: contextualOnboardingPresenter,
                                contextualOnboardingLogic: daxDialogs,
                                onboardingPixelReporter: reportingService.onboardingPixelReporter,
                                featureFlagger: featureFlagger,
                                downloadMetadataStore: downloadMetadataStore,
                                isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                contentScopeExperimentManager: contentScopeExperimentManager,
                                appSettings: appSettings,
                                textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                                autoconsentManagementProvider: autoconsentManagementProvider,
                                websiteDataManager: websiteDataManager,
                                fireproofing: fireproofing,
                                favicons: favicons,
                                maliciousSiteProtectionManager: maliciousSiteProtectionService.manager,
                                maliciousSiteProtectionPreferencesManager: maliciousSiteProtectionService.preferencesManager,
                                featureDiscovery: DefaultFeatureDiscovery(wasUsedBeforeStorage: UserDefaults.standard),
                                keyValueStore: keyValueStore,
                                daxDialogsManager: daxDialogsManager,
                                aiChatSettings: aiChatSettings,
                                productSurfaceTelemetry: productSurfaceTelemetry,
                                sharedSecureVault: sharedSecureVault,
                                privacyStats: privacyStats,
                                voiceSearchHelper: voiceSearchHelper,
                                launchSourceManager: launchSourceManager,
                                darkReaderFeatureSettings: darkReaderFeatureSettings,
                                duckAiNativeStorageHandler: contentBlockingService.duckAiNativeStorageHandler,
                                duckAiFireModeStorageHandler: contentBlockingService.duckAiFireModeStorageHandler,
                                usageContextProvider: usageContextProvider,
                                toggleModeStorage: toggleModeStorage,
                                adBlockingAvailability: contentBlockingService.adBlockingAvailability,
                                eventHub: eventHub,
                                pageTranslationOfferProvider: translationOfferProvider,
                                pageTranslator: pageTranslator,
                                clearAppSwitcherSnapshots: clearAppSwitcherSnapshots)
        // Start before any tab saves a decision, so each saved site keeps its favicon.
        _ = tabManager.sitePermissionsFavicons
        let fireExecutor = FireExecutor(tabManager: tabManager,
                                        downloadManager: downloadManager,
                                        downloadMetadataStore: downloadMetadataStore,
                                        websiteDataManager: websiteDataManager,
                                        daxDialogsManager: daxDialogsManager,
                                        syncService: syncService.sync,
                                        bookmarksDatabaseCleaner: syncService.syncDataProviders.bookmarksAdapter.databaseCleaner,
                                        fireproofing: fireproofing,
                                        favicons: favicons,
                                        textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                                        autoconsentManagementProvider: autoconsentManagementProvider,
                                        historyManager: historyManager,
                                        featureFlagger: featureFlagger,
                                        privacyConfigurationManager: privacyConfigurationManager,
                                        appSettings: AppDependencyProvider.shared.appSettings,
                                        privacyStats: privacyStats,
                                        sitePermissionsStore: tabManager.sitePermissionsStore,
                                        aiChatSyncCleaner: syncService.aiChatSyncCleaner,
                                        duckAiNativeStorageHandler: contentBlockingService.duckAiNativeStorageHandler,
                                        fireModeStorageController: contentBlockingService.fireModeStorageController,
                                        wideEvent: wideEvent,
                                        clearAppSwitcherSnapshots: clearAppSwitcherSnapshots)
        let syncSetupAttemptTracker = SyncSetupAttemptTracker(
            wideEvent: wideEvent,
            isEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.sendSyncSetupWideEvent) }
        )
        let syncAutoRestoreHandler = SyncAutoRestoreHandler(
            decisionManager: syncAutoRestoreDecisionManager,
            syncService: syncService.sync,
            syncSetupAttemptTracker: syncSetupAttemptTracker,
            featureFlagger: featureFlagger
        )
        let aiChatAddressBarExperience = AIChatAddressBarExperience(
            aiChatSettings: aiChatSettings,
            pendingOnboardingSearchInputChoice: { onboardingSearchExperienceSettingsResolver.deferredValue }
        )
        let afterInactivityOptionAdapter = AfterInactivityOptionAdapter(
            keyValueStore: keyValueStore,
            idleReturnEligibilityManager: idleReturnEligibilityManager
        )
        let lastTabShortcutAdapter = LastTabShortcutAdapter(keyValueStore: keyValueStore)
        controller = MainViewController(privacyConfigurationManager: privacyConfigurationManager,
                                        bookmarksDatabase: bookmarksDatabase,
                                        historyManager: historyManager,
                                        homePageConfiguration: homePageConfiguration,
                                        syncService: syncService.sync,
                                        syncDataProviders: syncService.syncDataProviders,
                                        userScriptsDependencies: contentBlockingService.userScriptsDependencies,
                                        contentBlockingAssetsPublisher: contentBlockingService.updating.userContentBlockingAssets,
                                        duckAiNativeStorageHandler: contentBlockingService.duckAiNativeStorageHandler,
                                        duckAiFireModeStorageHandler: contentBlockingService.duckAiFireModeStorageHandler,
                                        appSettings: AppDependencyProvider.shared.appSettings,
                                        previewsSource: previewsSource,
                                        tabManager: tabManager,
                                        downloadManager: downloadManager,
                                        downloadMetadataStore: downloadMetadataStore,
                                        syncPausedStateManager: syncService.syncErrorHandler,
                                        subscriptionDataReporter: reportingService.subscriptionDataReporter,
                                        contextualOnboardingLogic: daxDialogs,
                                        contextualOnboardingPixelReporter: reportingService.onboardingPixelReporter,
                                        subscriptionFeatureAvailability: subscriptionService.subscriptionFeatureAvailability,
                                        voiceSearchHelper: voiceSearchHelper,
                                        featureFlagger: featureFlagger,
                                        isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                        idleReturnEligibilityManager: idleReturnEligibilityManager,
                                        afterInactivityOptionAdapter: afterInactivityOptionAdapter,
                                        lastTabShortcutAdapter: lastTabShortcutAdapter,
                                        syncAutoRestoreHandler: syncAutoRestoreHandler,
                                        syncSetupAttemptTracker: syncSetupAttemptTracker,
                                        contentScopeExperimentsManager: contentScopeExperimentManager,
                                        fireproofing: fireproofing,
                                        favicons: favicons,
                                        textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                                        websiteDataManager: websiteDataManager,
                                        maliciousSiteProtectionPreferencesManager: maliciousSiteProtectionService.preferencesManager,
                                        aiChatSettings: aiChatSettings,
                                        aiChatSyncCleaner: syncService.aiChatSyncCleaner,
                                        aiChatAddressBarExperience: aiChatAddressBarExperience,
                                        themeManager: ThemeManager.shared,
                                        keyValueStore: keyValueStore,
                                        customConfigurationURLProvider: customConfigurationURLProvider,
                                        systemSettingsPiPTutorialManager: systemSettingsPiPTutorialManager,
                                        daxDialogsManager: daxDialogsManager,
                                        onboardingSearchExperienceSettingsResolver: onboardingSearchExperienceSettingsResolver,
                                        dbpIOSPublicInterface: dbpIOSPublicInterface,
                                        freemiumPIREligibilityChecker: freemiumPIREligibilityChecker,
                                        freemiumPIRDebugSettings: freemiumPIRDebugSettings,
                                        freemiumDBPUserStateManager: freemiumDBPUserStateManager,
                                        profileStateManager: profileStateManager,
                                        launchSourceManager: launchSourceManager,
                                        winBackOfferVisibilityManager: winBackOfferService.visibilityManager,
                                        mobileCustomization: mobileCustomization,
                                        remoteMessagingActionHandler: remoteMessagingService.remoteMessagingActionHandler,
                                        remoteMessagingImageLoader: remoteMessagingService.remoteMessagingImageLoader,
                                        remoteMessagingPixelReporter: remoteMessagingService.pixelReporter,
                                        productSurfaceTelemetry: productSurfaceTelemetry,
                                        fireExecutor: fireExecutor,
                                        remoteMessagingDebugHandler: remoteMessagingService,
                                        privacyStats: privacyStats,
                                        daxGreetingActivity: daxGreetingActivity,
                                        whatsNewRepository: whatsNewRepository,
                                        darkReaderFeatureSettings: darkReaderFeatureSettings,
                                        toggleModeStorage: toggleModeStorage,
                                        onboardingManager: onboardingManager,
                                        promoCoordinationService: promoCoordinationService,
                                        usageContextProvider: usageContextProvider,
                                        promptExposureReporter: promptExposureReporter,
                                        wideEvent: wideEvent,
                                        subscriptionExpirationReminderScheduler: subscriptionExpirationReminderScheduler,
                                        translationModels: translationModels,
                                        atRiskSegmentDebugSupport: atRiskSegmentDebugSupport)

        onboardingTimeLimitCancellable = daxDialogs.isDismissedPublisher
            .filter { [weak daxDialogs] isDismissed in
                isDismissed && daxDialogs?.timeLimit.endedByTimeLimit == true
            }
            .sink { [weak controller] _ in
                controller?.endContextualOnboardingAfterTimeLimit()
            }

        setupWebExtensions(privacyConfigurationManager: privacyConfigurationManager)

        // Apply tracker animation suppression early for cold starts
        // This must happen before tabs load their URLs
        if launchSourceManager.source == .standard {
            tabManager.applyTrackerAnimationSuppressionBasedOnLaunchSource()
        }

        declaredAgePrompt.anchorProvider = { [weak self] in
            self?.declaredAgeAnchor()
        }
        crashReportPrompt.anchorProvider = { [weak self] in
            self?.crashReportAnchor()
        }
    }

    func start(drawsIdleReturnNewTabPage: Bool, hasLaunchAction: Bool) {
        controller.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: drawsIdleReturnNewTabPage, hasLaunchAction: hasLaunchAction)
    }

    /// Whether a warm return puts up the after-idle New Tab Page before its first frame, given the UI it's returning to.
    func drawsNewTabPageForIdleReturnOnForeground(outcome: IdleReturnOutcome,
                                                  isFeatureOn: Bool,
                                                  hasLaunchAction: Bool,
                                                  isTabClearingEnabled: Bool) -> Bool {
        outcome.drawsNewTabPageOnForeground(isFeatureOn: isFeatureOn,
                                            hasLaunchAction: hasLaunchAction,
                                            isClearingTabs: isTabClearingEnabled || controller.autoClearInProgress,
                                            isVoiceSessionActive: voiceSessionStateManager.isVoiceSessionActive,
                                            hasPageToReplace: tabManager.currentTabsModel.currentTab?.link != nil,
                                            isScreenPresented: controller.presentedViewController != nil)
    }

    /// Before a warm return's first frame, so the previous page isn't drawn again first.
    func drawNewTabPageForIdleReturnOnForeground() {
        controller.openNewTabPageAfterIdleReturn()
    }

    private func subscribeToDarkReaderChanges() {
        darkReaderFeatureSettings.forceDarkModeChangedPublisher
            .sink { [weak self] _ in
                guard #available(iOS 18.4, *) else { return }
                Task { @MainActor in
                    await self?.syncEmbeddedExtensions()
                }
            }
            .store(in: &darkReaderCancellables)
    }

    private func setupWebExtensions(privacyConfigurationManager: PrivacyConfigurationManaging) {
        self.privacyConfigurationManager = privacyConfigurationManager

        guard #available(iOS 18.4, *) else { return }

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
            .publisher(for: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification)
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

        initializeWebExtensions()
    }

    @available(iOS 18.4, *)
    private func initializeWebExtensions() {
        guard let privacyConfigurationManager else { return }

        let webExtensionManager = WebExtensionManagerFactory.makeManager(
            mainViewController: controller,
            featureFlagger: featureFlagger,
            privacyConfigurationManager: privacyConfigurationManager,
            autoconsentPreferences: AppUserDefaults(),
            darkReaderExcludedDomainsProvider: darkReaderFeatureSettings,
            scriptletConfiguration: makeScriptletConfiguration(),
            eventHub: eventHub,
            isAppleSurrogateRedirectionEnabled: { [webExtensionAvailability] in
                webExtensionAvailability?.isAppleSurrogateRedirectionEnabled == true
            },
            isBlankFrameOptimizationEnabled: isBlankFrameOptimizationEnabled
        )
        self.webExtensionManager = webExtensionManager
        webExtensionManager.installUserAllowlistNotifier(privacyConfigurationManager: privacyConfigurationManager)
        webExtensionManager.installSurrogateRedirectionObserver(
            isEnabled: { [webExtensionAvailability] in webExtensionAvailability?.isAppleSurrogateRedirectionEnabled == true },
            featureFlagChanges: featureFlagger.updatesPublisher,
            onChange: { enabled in ContentBlocking.shared.setUnblockSurrogateRules(enabled) }
        )

        let lifecycleCoordinator = WebExtensionLifecycleCoordinator(
            manager: webExtensionManager,
            initialLoadGateEnabledProvider: { [weak self] in
                self?.featureFlagger.isFeatureOn(.webExtensionStateRestorationGate) == true
            },
            pixelFiring: iOSWebExtensionPixelFiring()
        ) { [weak self] in
            self?.enabledEmbeddedExtensionTypes() ?? []
        }
        self.webExtensionLifecycleCoordinator = lifecycleCoordinator

        self.webExtensionEventsCoordinator = WebExtensionEventsCoordinator(
            webExtensionManager: webExtensionManager,
            mainViewController: controller
        )

        tabManager.setWebExtensionManager(webExtensionManager)
        tabManager.setWebExtensionInitialLoadWaiterProvider { [weak lifecycleCoordinator] in
            lifecycleCoordinator?.initialLoadWaiter
        }
        controller.setWebExtensionEventsCoordinator(webExtensionEventsCoordinator)
        controller.setWebExtensionManager(webExtensionManager)
        controller.setWebExtensionLifecycleCoordinator(lifecycleCoordinator)
        subscribeToDarkReaderChanges()

        // Defer extension loading until onAppReadyForInteractions to ensure
        // the WebKit process, protected data, and UI are fully available.
        // Loading too early blocks the main thread with WKWebExtension file I/O,
        // risking a watchdog kill (0x8badf00d) during launch.
        isWebExtensionLoadPending = true
        if UIApplication.shared.applicationState == .active {
            loadWebExtensionsIfPending()
        }
    }

    @available(iOS 18.4, *)
    func loadWebExtensionsIfPending() {
        guard isWebExtensionLoadPending else { return }
        scheduleExtensionLoad()
    }

    @available(iOS 18.4, *)
    private func scheduleExtensionLoad() {
        // Reading the extension archive from Application Support while protected data is
        // unavailable (device locked / before first unlock) makes WKWebExtension fail with
        // WKWebExtensionErrorInvalidArchive (domain code 9). Stay pending and retry on unlock.
        // Failsafe-disableable via .webExtensionProtectedDataLoadGate (off → load immediately).
        let timing = WebExtensionLoadTiming.resolve(
            applicationState: UIApplication.shared.applicationState,
            isProtectedDataAvailable: UIApplication.shared.isProtectedDataAvailable,
            isProtectedDataGateEnabled: featureFlagger.isFeatureOn(.webExtensionProtectedDataLoadGate)
        )
        switch timing {
        case .now:
            break
        case .nextForeground:
            // The protected-data retry and the foreground callback can both arrive in the background.
            isWebExtensionLoadPending = true
            return
        case .protectedDataAvailable:
            isWebExtensionLoadPending = true
            deferUntilProtectedDataAvailable { [weak self] in
                self?.loadWebExtensionsIfPending()
            }
            return
        }

        isWebExtensionLoadPending = false
        webExtensionLoadTask?.cancel()
        guard let coordinator = webExtensionLifecycleCoordinator else { return }
        let loadAndSyncTask = coordinator.loadAndSync()
        webExtensionLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await loadAndSyncTask.value
            guard !Task.isCancelled else { return }
            self.webExtensionEventsCoordinator?.registerExistingTabsAndWindow()
        }
    }

    /// Runs `operation` when protected data becomes available. Web extension loading and
    /// embedded-extension installing read the extension archive from Application Support, which
    /// fails with WKWebExtensionErrorInvalidArchive (domain code 9) while protected data is
    /// unavailable (device locked). Deferred work is coalesced and run once on the next
    /// `protectedDataDidBecomeAvailable`.
    @available(iOS 18.4, *)
    private func deferUntilProtectedDataAvailable(_ operation: @escaping () -> Void) {
        pendingProtectedDataWork.append(operation)

        guard protectedDataCancellable == nil else { return }
        protectedDataCancellable = NotificationCenter.default
            .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.protectedDataCancellable = nil
                    let pendingWork = self.pendingProtectedDataWork
                    self.pendingProtectedDataWork.removeAll()
                    guard !pendingWork.isEmpty else { return }
                    pendingWork.forEach { $0() }
                }
            }
    }

    @available(iOS 18.4, *)
    private func makeScriptletConfiguration() -> ScriptletConfiguration {
        let scriptletsDirectory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Scriptlets", isDirectory: true)

        return ScriptletManagerFactory.makeConfiguration(
            privacyConfigManager: ContentBlocking.shared.privacyConfigurationManager,
            apiService: DefaultAPIService(),
            baseDirectory: scriptletsDirectory,
            pixelFiring: iOSWebExtensionPixelFiring(),
            isProduction: !isDebugBuild
        )
    }

    @available(iOS 18.4, *)
    private func syncEmbeddedExtensions() async {
        guard let coordinator = webExtensionLifecycleCoordinator else { return }

        // Installing copies/loads the extension archive from Application Support; like the load
        // path this fails with WKWebExtensionErrorInvalidArchive (code 9) while protected data is
        // unavailable. Defer the sync until protected data becomes available.
        // Failsafe-disableable via .webExtensionProtectedDataLoadGate (off → install immediately).
        if featureFlagger.isFeatureOn(.webExtensionProtectedDataLoadGate),
           !UIApplication.shared.isProtectedDataAvailable {
            deferUntilProtectedDataAvailable { [weak self] in
                Task { @MainActor in await self?.syncEmbeddedExtensions() }
            }
            return
        }

        await coordinator.sync().value
    }

    @available(iOS 18.4, *)
    private func enabledEmbeddedExtensionTypes() -> Set<DuckDuckGoWebExtensionType> {
        var enabledTypes: Set<DuckDuckGoWebExtensionType> = []
        if featureFlagger.isFeatureOn(.embeddedExtension), nativeMessagingSupport.isSupported {
            enabledTypes.insert(.embedded)
        }
        if darkReaderFeatureSettings.isForceDarkModeEnabled == true {
            enabledTypes.insert(.darkReader)
        }
        if controller.adBlockingAvailability.isEnabled {
            enabledTypes.insert(.adBlockingExtension)
        }
        return enabledTypes
    }

    private static func makeHistoryManager(tabsModel: TabsModelReading) throws -> HistoryManaging {
        let provider = AppDependencyProvider.shared
        switch HistoryManager.make(isAutocompleteEnabledByUser: provider.appSettings.autocomplete,
                                   isRecentlyVisitedSitesEnabledByUser: provider.appSettings.recentlyVisitedSites,
                                   openTabIDsProvider: { tabsModel.tabs.map { $0.uid } },
                                   tld: provider.storageCache.tld) {
        case .failure(let error):
            throw TerminationError.historyDatabase(error)
        case .success(let historyManager):
            return historyManager
        }
    }

    private static func prepareTabsModel(previewsSource: TabPreviewsSource = DefaultTabPreviewsSource(),
                                         tabsPersistence: TabsModelPersisting,
                                         appSettings: AppSettings = AppDependencyProvider.shared.appSettings) throws -> TabsModelProviding {
        let isPadDevice = UIDevice.current.userInterfaceIdiom == .pad
        let normalModel: TabsModel
        let fireModel: TabsModel

        if let autoClearSettings = AutoClearSettingsModel(settings: appSettings),
           autoClearSettings.action.contains(.tabs) {
            normalModel = TabsModel(desktop: isPadDevice, mode: .normal)
            fireModel = TabsModel(desktop: isPadDevice, mode: .fire)
            tabsPersistence.clearAll()
            _ = tabsPersistence.save(model: normalModel, for: .normal)
            _ = tabsPersistence.save(model: fireModel, for: .fire)
            _ = previewsSource.removeAllPreviews()
        } else {
            normalModel = try tabsPersistence.getTabsModel(for: .normal)
                ?? TabsModel(desktop: isPadDevice, mode: .normal)
            fireModel = try tabsPersistence.getTabsModel(for: .fire)
                ?? TabsModel(desktop: isPadDevice, mode: .fire)
        }
        return TabsModelProvider(normalTabsModel: normalModel,
                                 fireModeTabsModel: fireModel,
                                 persistence: tabsPersistence)
    }

    private static func makeTextZoomCoordinatorProvider() -> TextZoomCoordinatorProvider {
        TextZoomCoordinatorProvider(appSettings: AppDependencyProvider.shared.appSettings)
    }

    private static func makeWebsiteDataManager(fireproofing: Fireproofing,
                                               featureFlagger: FeatureFlagger,
                                               dataStoreIDManager: DataStoreIDManaging = DataStoreIDManager.shared) -> WebsiteDataManaging {
        WebCacheManager(cookieStorage: MigratableCookieStorage(),
                        fireproofing: fireproofing,
                        dataStoreIDManager: dataStoreIDManager,
                        featureFlagger: featureFlagger,
                        memoryCacheCleaner: MemoryCacheCleaner(dataStoreProvider: { DDGWebsiteDataStoreProvider.current(fireMode: false) }),
                        fireModeMemoryCacheCleaner: MemoryCacheCleaner(dataStoreProvider: { DDGWebsiteDataStoreProvider.current(fireMode: true) }))
    }

    /// One detector shared by every tab, so detection never sets up TranslateKit per page.
    private static func makeTranslationOfferProvider(translationModels: TranslationModels?,
                                                     featureFlagger: FeatureFlagger,
                                                     privacyConfig: PrivacyConfigurationManaging,
                                                     appSettings: AppSettings) -> PageTranslationOfferProvider? {
        guard let translationModels else {
            return nil
        }
        let capability = WebPageTranslationCapability.create(featureFlagger: featureFlagger)
        let settings = WebPageTranslationSettings(privacyConfigurationManager: privacyConfig)
        let instrumentation = WebPageTranslationInstrumentation()
        return PageTranslationOfferProvider(detector: PageLanguageDetector(report: { instrumentation.report($0) }),
                                            manifest: { translationModels.manifest },
                                            capability: capability,
                                            settings: settings,
                                            asksToTranslate: { appSettings.askToTranslatePages },
                                            instrumentation: instrumentation)
    }

    // MARK: - Public API

    func segueToDuckDuckGoSubscription(origin: String?) {
        controller.segueToDuckDuckGoSubscription(origin: origin)
    }

    func segueToSubscriptionWelcome() {
        controller.segueToSubscriptionWelcome()
    }

    func presentNetworkProtectionStatusSettingsModal(entryPoint: VPNEntryPoint, scrollToStrictRouting: Bool = false) {
        controller.presentNetworkProtectionStatusSettingsModal(entryPoint: entryPoint, scrollToStrictRouting: scrollToStrictRouting)
    }

    func presentDataBrokerProtectionDashboard(freeScanEntryPoint: FreemiumDBPEntryPoint? = nil) {
        controller.presentDataBrokerProtectionDashboard(freeScanEntryPoint: freeScanEntryPoint)
    }

    func presentLaunchPromptsIfNeeded(in foreground: ForegroundID) {
        isReadyForLaunchPrompts = true

        // A crash report waiting since launch goes first; the other launch prompts retry on the next foreground.
        if crashReportPrompt.presentIfNeeded() {
            return
        }

        // The age request takes the whole foreground, so a modal prompt never shares the screen with it.
        if declaredAgePrompt.presentIfNeeded() {
            return
        }

        presentModalPromptIfNeeded(in: foreground)
    }

    private func declaredAgeAnchor() -> UIViewController? {
        // Widget, shortcut and link launches are skipped, and a pending modal prompt goes first: the next foreground retries.
        guard isReadyForLaunchPrompts,
              launchSourceManager.source == .standard,
              !promoCoordinationService.isModalPromptPending else { return nil }

        // Apple never shows its sheet, nor returns, when asked from the background or from a view controller being dismissed.
        let anchor = controller.topPresentedViewController
        let isInBackground = controller.view.window?.windowScene?.activationState == .background

        guard !isInBackground, !anchor.isBeingDismissed else { return nil }

        return anchor
    }

    private func crashReportAnchor() -> UIViewController? {
        // After launch handling, so the sheet opens over wherever an idle return lands, and never over another launch prompt.
        guard isReadyForLaunchPrompts,
              !promoCoordinationService.isModalPromptPending,
              !declaredAgePrompt.isPresenting else { return nil }

        let anchor = controller.topPresentedViewController
        let isInBackground = controller.view.window?.windowScene?.activationState == .background

        guard !isInBackground, !anchor.isBeingDismissed else { return nil }

        return anchor
    }

    private func presentModalPromptIfNeeded(in foreground: ForegroundID) {
        promoCoordinationService.presentModalPromptIfNeeded(from: controller, in: foreground)
        _ = runOnceModalPromptCloses {}
    }

    /// Runs `handler` once the launch prompt on screen, or on its way, has closed. Returns `false` when there is none.
    func runOnceLaunchPromptCloses(while shouldWait: @escaping @MainActor () -> Bool, _ handler: @escaping @MainActor () -> Void) -> Bool {
        let runHandler: @MainActor () -> Void = { if shouldWait() { handler() } }

        if crashReportPrompt.runOnceClosed(runHandler) {
            return true
        }

        if runOnceModalPromptCloses(runHandler) {
            return true
        }

        return declaredAgePrompt.runOnceRequestFinishes(runHandler)
    }

    private func runOnceModalPromptCloses(_ handler: @escaping @MainActor () -> Void) -> Bool {
        // Presentation analytics still need the dismissal when the keyboard is disabled or cancelled.
        promoCoordinationService.runOnceModalPromptCloses(while: { true }) { [weak self] in
            self?.controller.recordPendingNewTabPagePresentationIfVisible()
            handler()
        }
    }

    func prepareHomePageMessagesForForegroundIfNeeded() {
        controller.prepareHomePageMessagesForForegroundIfNeeded()
    }

    // MARK: App Lifecycle handling

    /// Records what is on screen as the foreground begins, before the user can act during the launch wait.
    func captureIdleReturnForegroundScreen() -> IdleReturnForegroundScreen {
        idleReturnForegroundScreen = IdleReturnForegroundScreen(presented: controller.presentedViewController,
                                                                wasOnNewTabPage: tabManager.currentTabsModel.currentTab?.link == nil,
                                                                isProtectionEnabled: featureFlagger.isFeatureOn(.idleReturnLaunchWaitProtection))
        return idleReturnForegroundScreen
    }

    func onForeground(isFirstForeground: Bool) {
        daxGreetingActivity.recordForegroundOpen()
        daxDialogs.recordForegroundOpen()
        homePageConfiguration.handleAppForegrounded()
        declaredAgePrompt.handleAppForegrounded()

        // Apply tracker animation suppression based on launch source
        // Must be called after launchSourceManager.handleAppAction sets the source
        if isFirstForeground {
            tabManager.applyTrackerAnimationSuppressionBasedOnLaunchSource()
        }

        // Clear external launch flags when app comes to foreground
        // This ensures flags are reset for subsequent in-app navigations
        tabManager.clearExternalLaunchFlags()

        controller.showBars()
        controller.onForeground()

        fireDailyAdBlockingPixel()

        if #available(iOS 18.4, *) {
            webExtensionEventsCoordinator?.didFocusWindow()
        }
    }

    func onBackground() {
        isReadyForLaunchPrompts = false
        homePageConfiguration.handleAppBackgrounded()
        promoCoordinationService.handleAppBackgrounded()
        Task {
            await privacyStats.handleAppTermination()
        }
    }

    private func fireDailyAdBlockingPixel() {
        let isEnabled = controller.adBlockingAvailability.isEnabled
        let storage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys> = keyValueStore.throwingKeyedStoring()
        let analyticsEnabled = isEnabled && ((try? storage.value(for: \.youTubeAnalyticsEnabled)) ?? false)
        let segmentSkipPreferences = SegmentSkipPreferences(store: keyValueStore)
        let isSegmentSkipOn = featureFlagger.isFeatureOn(.segmentSkip)
        PixelKit.fire(Pixel.Event.webExtensionDailyAdBlockingState,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters([
                "is_enabled": isEnabled ? "true" : "false",
                "analytics_enabled": analyticsEnabled ? "true" : "false",
                "segment_skip_status": segmentSkipPreferences.pixelStatus(isFeatureOn: isSegmentSkipOn),
                "segment_skip_analytics_enabled": segmentSkipPreferences.pixelAnalyticsEnabled(isFeatureOn: isSegmentSkipOn) ? "true" : "false"
            ]))
    }

}

extension MainCoordinator: URLHandling {

    func shouldProcessDeepLink(_ url: URL) -> Bool {
        // Ignore deeplinks if onboarding is active
        // as well as handle email sign-up deep link separately
        !controller.needsToShowOnboardingIntro() && !handleEmailSignUpDeepLink(url)
    }

    func handleURL(_ url: URL) {
        guard !handleAppDeepLink(url: url) else { return }
        controller.loadExternalLinkInNewTab(url)
    }

    private func handleEmailSignUpDeepLink(_ url: URL) -> Bool {
        guard url.absoluteString.starts(with: URL.emailProtection.absoluteString),
              let navViewController = controller.presentedViewController as? UINavigationController,
              let emailSignUpViewController = navViewController.topViewController as? EmailSignupViewController else {
            return false
        }
        emailSignUpViewController.loadUrl(url)
        return true
    }

    private func handleAppDeepLink(url: URL, application: UIApplication = UIApplication.shared) -> Bool {
        controller.currentTab?.aiChatContextualSheetCoordinator.dismissSheet()

        fireMediumWidgetPixelIfNeeded(url: url)

        let syncPairingInfo = featureFlagger.isFeatureOn(.canInterceptSyncSetupUrls) ? PairingInfo(url: url) : nil
        let deepLink = AppDeepLinkSchemes.fromURL(url)

        // New Search clears the navigation stack itself, only when it has to.
        if syncPairingInfo == nil
            && deepLink != .newSearch
            && url.scheme != AppDeepLinkSchemes.openVPN.url.scheme
            && url.scheme != AppDeepLinkSchemes.openAIChat.url.scheme
            && url.scheme != AppDeepLinkSchemes.openAIVoiceChat.url.scheme {
            controller.clearNavigationStack()
        }
        switch deepLink {
        case .newSearch:
            handleNewSearchDeepLink()
        case .favorites:
            controller.newTab(reuseExisting: true, allowingKeyboard: false, entrance: .fromOutsideTheApp)
        case .quickLink:
            let query = AppDeepLinkSchemes.query(fromQuickLink: url)
            controller.loadQueryInNewTab(query, reuseExisting: .any, entrance: .fromOutsideTheApp)
        case .addFavorite:
            controller.startAddFavoriteFlow()
        case .fireButton:
            let request = FireRequest(options: .all, trigger: .manualFire, scope: .all, source: .deeplink)
            controller.forgetAllWithAnimation(request: request)
        case .voiceSearch:
            controller.handleVoiceSearchOpenRequest(entrySource: AIChatEntryPointSource.forDeepLink(url))
        case .newEmail:
            controller.newEmailAddress()
        case .openVPN:
            presentNetworkProtectionStatusSettingsModal(entryPoint: .widget)
        case .openPasswords:
            handleOpenPasswords(url: url)
        case .openAIChat:
            AIChatDeepLinkHandler().handleDeepLink(url, on: controller)
        case .openAIVoiceChat:
            AIChatDeepLinkHandler().handleDeepLink(url, on: controller, voiceMode: true)
        case .openBookmarks:
            controller.segueToBookmarks()
        case .customProductPage:
            AppStoreCustomProductPageDeepLinkHandler().handleDeepLink(url, on: controller)
        default:
            if let syncPairingInfo {
                controller.segueToSettingsSync(with: SyncSettingsViewController.SourceConstants.deepLink, pairingInfo: syncPairingInfo)
                return true
            }
            return false
        }
        return true
    }

    private func handleNewSearchDeepLink() {
        // Already on a New Tab Page: focus it in place. Clearing and rebuilding it would drop
        // the keyboard the app opened with, or is about to raise, and raise it again.
        // An input left in another mode, such as Duck.ai, is still rebuilt so it opens in the
        // mode a new search starts in.
        if controller.isNewTabPageVisible, controller.presentedViewController == nil,
           controller.isInputInInitialToggleMode {
            if !controller.isInputFocused {
                controller.enterSearch()
            }
            return
        }
        controller.clearNavigationStack()
        controller.newTab(reuseExisting: true, entrance: .fromOutsideTheApp)
        controller.enterSearch()
    }

    private func handleOpenPasswords(url: URL) {
        var source: AutofillSettingsSource = .homeScreenWidget
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let queryItems = components.queryItems,
           queryItems.contains(where: { $0.name == "ls" }) {
            PixelKit.fire(Pixel.Event.autofillLoginsLaunchWidgetLock)
            source = .lockScreenWidget
        } else {
            PixelKit.fire(Pixel.Event.autofillLoginsLaunchWidgetHome)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.controller.launchAutofillLogins(openSearch: true, source: source)
        }
    }

    private func fireMediumWidgetPixelIfNeeded(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              queryItems.first(where: { $0.name == WidgetSourceType.sourceKey })?.value
                  == WidgetSourceType.quickActionsMedium.rawValue,
              let shortcut = queryItems.first(where: { $0.name == WidgetSourceType.shortcutKey })?.value
        else { return }

        PixelKit.fire(Pixel.Event.widgetMediumLaunch,
                      frequency: .dailyAndCount,
                      options: .parameters([PixelParameters.shortcut: shortcut]))
    }

    func handleAIChatAppIconShortuct() {
          controller.clearNavigationStack()
          // Give the `clearNavigationStack` call time to complete.
          DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.5) {
              self.controller.openAIChat(source: .iconShortcut)
          }
          PixelKit.fire(Pixel.Event.openAIChatFromIconShortcut)
      }
}

extension MainCoordinator: ShortcutItemHandling {

    func handleShortcutItem(_ item: UIApplicationShortcutItem) {
        if item.type == ShortcutKey.clipboard, let query = UIPasteboard.general.string {
            handleQuery(query)
        } else if item.type == ShortcutKey.passwords {
            handleSearchPassword()
        } else if item.type == ShortcutKey.openVPNSettings {
            controller.presentNetworkProtectionStatusSettingsModal(entryPoint: .shortcut)
        } else if item.type == ShortcutKey.aiChat {
            handleAIChatAppIconShortuct()
        } else if item.type == ShortcutKey.voiceSearch {
            controller.handleVoiceSearchOpenRequest(entrySource: .iconShortcut)
        }
    }

    private func handleQuery(_ query: String) {
        controller.clearNavigationStack()
        controller.loadQueryInNewTab(query, reuseExisting: .any, fromExternalLink: true, entrance: .fromOutsideTheApp)
    }

    private func handleSearchPassword() {
        controller.clearNavigationStack()
        // Give the `clearNavigationStack` call time to complete.
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.5) {
            self.controller.launchAutofillLogins(openSearch: true, source: .appIconShortcut)
        }
        PixelKit.fire(Pixel.Event.autofillLoginsLaunchAppShortcut)
    }

}

extension MainCoordinator: UserActivityHandling {

    @discardableResult
    func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
        if userActivity.activityType == SyncLoginNotificationService.activityType {
            guard let accountID = userActivity.userInfo?[SyncLoginNotificationService.accountIDKey] as? String,
                  SyncLoginNotificationService.canOpenActivity(for: accountID, syncService: controller.syncService, featureFlagger: featureFlagger) else {
                return false
            }
            controller.segueToSettingsSync(showDeviceActivity: true)
            return true
        }
        if dataImportUserActivityHandler == nil {
            dataImportUserActivityHandler = makeDataImportUserActivityHandler()
        }

        guard dataImportUserActivityHandler?.handle(userActivity) == true else {
            Logger.general.debug("Unhandled user activity type: \(userActivity.activityType)")
            return false
        }

        return true
    }

    private func makeDataImportUserActivityHandler() -> DataImportUserActivityHandler {
        DataImportUserActivityHandler(keyValueStore: keyValueStore) { [weak self] result in
            self?.handleDataImportResult(result)
        }
    }

    private func handleDataImportResult(_ result: Result<DataImportSummary, Error>) {
        switch result {
        case .success(let summary):
            controller.presentDataImportSummary(summary, importScreen: .passwords)
        case .failure(let error):
            Logger.general.error("Data import failed: \(error.localizedDescription, privacy: .public)")
        }
    }

}

// MARK: - IdleReturnLaunchDelegate

extension MainCoordinator: IdleReturnLaunchDelegate {

    func showNewTabPageAfterIdleReturn(timeAwayMs: Int?, isFirstForeground: Bool, completion: @escaping (IdleReturnNewTabPageResult) -> Void) {
        if voiceSessionStateManager.isVoiceSessionActive {
            startUntreatedReturnSession(timeAwayMs: timeAwayMs)
            completion(.suppressed)
            return
        }

        // Leave alone a screen or page the user opened while launch waited for App Lock or Automatically Clear Data.
        // Clearing every Fire tab presents the empty tab switcher itself, so that one isn't the user's.
        let presented = controller.presentedViewController
        let isEmptyTabSwitcher = presented != nil && presented === controller.tabSwitcherController
            && controller.tabSwitcherController?.tabsModel.isEmpty == true
        if idleReturnForegroundScreen.userActed(presented: isEmptyTabSwitcher ? nil : presented,
                                                isOnNewTabPage: tabManager.currentTabsModel.currentTab?.link == nil) {
            // A Duck.ai page the user opened already recorded its own entry.
            startUntreatedReturnSession(timeAwayMs: timeAwayMs, reportsDuckAIEntry: false)
            completion(.suppressed)
            return
        }

        // Restore a cold-start NTP's hatch; warm returns preserve its existing or consumed state and input focus.
        //
        // We require a non-nil current tab here: if there is no current tab,
        // we still want to fall through to `newTab(...)` to create one.
        if let currentTab = tabManager.currentTabsModel.currentTab, currentTab.link == nil {
            let screenLeftOpen = idleReturnForegroundScreen.screenLeftOpen(current: controller.presentedViewController)
            controller.closeScreensOverNewTabPageForIdleReturn(screenLeftOpen: screenLeftOpen) { [weak self] in
                guard let self else { return }
                if !controller.restoreEscapeHatchOnKeptNewTabPage(isFirstForeground: isFirstForeground, timeAwayMs: timeAwayMs) {
                    startUntreatedReturnSession(timeAwayMs: timeAwayMs)
                }
                completion(.keptCurrent)
            }
            return
        }

        // The NTP session starts when the NTP actually renders; stash the time away so it carries it.
        controller.noteNewTabPageReturn(timeAwayMs: timeAwayMs)
        controller.prepareForIdleReturnNTP { [weak self] in
            guard let self else { return }
            self.controller.openNewTabPageAfterIdleReturn()
            // The keyboard flow always focuses a page created here, so it needn't draw resting first.
            self.controller.stageFocusedNewTabPageBeforeAppOpenIfAllowed(hasLaunchAction: false)
            completion(.openedNewTab)
        }
    }

    /// The arrival on the New Tab Page the launch drew is held until the return is noted.
    func recordNewTabPageDrawnAtLaunch(timeAwayMs: Int?, completion: @escaping (IdleReturnNewTabPageResult) -> Void) {
        controller.noteNewTabPageReturn(timeAwayMs: timeAwayMs)
        controller.recordPendingNewTabPagePresentationIfVisible()
        completion(.openedNewTab)
    }

    func markLastUsedTabAsResumedAfterIdle(timeAwayMs: Int?) {
        guard !controller.resumePendingAfterIdlePresentation(timeAwayMs: timeAwayMs) else { return }
        controller.postIdleSessionInstrumentation.noteReturn(timeAwayMs: timeAwayMs)
        startReturnSession(afterIdleSurface: .lut)
    }

    func recordOrdinaryReturn(timeAwayMs: Int?) {
        startUntreatedReturnSession(timeAwayMs: timeAwayMs)
    }

    func releaseHeldNewTabPage() {
        controller.releaseHeldNewTabPage()
    }

    /// A return where no after-idle treatment was applied, so `after_idle` stays false and
    /// the post-idle event — which only reports on treated returns — is not started.
    /// `focused` starts from the input focus a short return keeps; an app-open keyboard raises it later.
    private func startUntreatedReturnSession(timeAwayMs: Int?, reportsDuckAIEntry: Bool = true) {
        guard !controller.resumePendingAfterIdlePresentation(timeAwayMs: timeAwayMs) else { return }
        controller.postIdleSessionInstrumentation.noteReturn(timeAwayMs: timeAwayMs)
        startReturnSession(afterIdleSurface: nil, reportsDuckAIEntry: reportsDuckAIEntry)
    }

    private func startReturnSession(afterIdleSurface: PostIdleSessionWideEventData.Surface?, reportsDuckAIEntry: Bool = true) {
        let focused = controller.isInputFocused
        let landedOn = landedOnForCurrentTab()
        controller.postIdleSessionInstrumentation.sessionStarted(landedOn: landedOn, afterIdleSurface: afterIdleSurface,
                                                                 focused: focused,
                                                                 toggleEnabled: controller.isReturnSessionToggleEnabled,
                                                                 togglePosition: controller.returnSessionTogglePosition(focused: focused))
        // A live voice chat carries on from its own entry.
        if landedOn == .duckAI, reportsDuckAIEntry, !voiceSessionStateManager.isVoiceSessionActive {
            controller.fireAIChatEntryPointPixel(source: .appOpen, opensNewTab: false, hasPrompt: false)
            // The Duck.ai tab is already on screen, so show it to the entry that just started.
            controller.reportDuckAISessionCurrentTab()
        }
    }

    private func landedOnForCurrentTab() -> ReturnSessionWideEventData.LandedOn {
        guard let url = tabManager.currentTabsModel.currentTab?.link?.url else { return .ntpUserInitiated }
        if url.isDuckAIURL { return .duckAI }
        if url.isDuckDuckGoSearch { return .serp }
        return .web
    }

}

// MARK: - SystemSettingsPiPTutorialPresenting

extension MainCoordinator: SystemSettingsPiPTutorialPresenting {

    func attachPlayerView(_ view: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.layer.opacity = 0.001
        controller.view.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 1),
            view.heightAnchor.constraint(equalToConstant: 1),
            view.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            view.topAnchor.constraint(equalTo: controller.view.topAnchor),
        ])
        controller.view.sendSubviewToBack(view)
    }

    func detachPlayerView(_ view: UIView) {
        view.removeFromSuperview()
    }

}

// MARK: MainCoordinator + Onboarding

extension MainCoordinator: OnboardingPresenting {

    func startOnboardingFlowIfNotSeenBefore(url: URL?) {
        // 1. Configure Onboarding Flow
        onboardingManager.configureOnboardingFlow(from: url)

        // The flow is now known. Duck.ai tailored-flow users need UTI set up before the
        // Duck.ai interlude runs inside their onboarding
        controller.setUpUnifiedToggleInputIfNeeded()

        // 2. Presenting Onboarding Flow if needed
        guard !hasPresentedOnboarding, controller.isStartupOnboardingPending else { return }
        hasPresentedOnboarding = true
        controller.startupOnboardingCover.bringToFront()
        controller.startOnboardingFlowIfNotSeenBefore()
    }

}
