//
//  Launching.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import AIChat
import AppEnvironment
import AppStatistics
import AppTelemetry
import BrowserData
import BrowserPrivacy
import InstallStatistics
import DuckAiDataStore
import HangMetrics
import Persistence
import PrivacyConfig
import UIKit
import PixelKit
import BrowserServicesKit
import Combine
import Subscription
import RemoteMessaging
import ScreenTimeDataCleaner
import WebExtensions
import FeatureFlags_iOS
import WebPageTranslation

/// Represents the transient state where the app is being prepared for user interaction after being launched by the system.
/// - Usage:
///   - This state is typically associated with the `application(_:didFinishLaunchingWithOptions:)` method.
///   - It is responsible for performing the app's initial setup, including configuring dependencies and preparing the UI.
///   - As part of this state, the `MainViewController` is created.
/// - Transitions:
///   - `Connected`: Standard transition when the app completes its launch setup and the scene is connected.
/// - Notes:
///   - Avoid performing heavy or blocking operations during this phase to ensure smooth app startup.
@MainActor
struct Launching: LaunchingHandling {

    private let appSettings = AppDependencyProvider.shared.appSettings
    private let voiceSearchHelper = VoiceSearchHelper()
    private let fireproofing: Fireproofing = UserDefaultsFireproofing()
    private let favicons: Favicons
    private let featureFlagger = AppDependencyProvider.shared.featureFlagger
    private let idleReturnEligibilityManager: IdleReturnEligibilityManaging
    private let idleReturnEvaluator: IdleReturnEvaluating
    private let contentScopeExperimentsManager = AppDependencyProvider.shared.contentScopeExperimentsManager
    private let aiChatSettings: AIChatSettings

    private let didFinishLaunchingStartTime = CFAbsoluteTimeGetCurrent()

    private let configuration: AppConfiguration
    private let startupFailureInstrumentation: any StartupFailureInstrumentation
    private let services: AppServices
    private let mainCoordinator: MainCoordinator
    private let launchTaskManager = LaunchTaskManager()
    private let launchSourceManager = LaunchSourceManager()
    private let lastBackgroundDateStorage: any ThrowingKeyedStoring<IdleReturnLastBackgroundDateKeys>
    private let onboardingManager: OnboardingManager

    // MARK: - Handle application(_:didFinishLaunchingWithOptions:) logic here

    init(startupFailureInstrumentation: any StartupFailureInstrumentation) throws {
        self.startupFailureInstrumentation = startupFailureInstrumentation
        startupFailureInstrumentation.configure(featureFlagger: featureFlagger, feature: FeatureFlag.startupFailureMetrics)
        startupFailureInstrumentation.recordUserReturnedToApp()
        let launchBackgroundTask = LaunchBackgroundTask(featureFlagger: featureFlagger)
        defer { launchBackgroundTask.end() }

        Logger.lifecycle.info("Launching: \(#function)")

        // First thing after PixelKit is set up (by the `AppDependencyProvider.shared` properties above), so a launch
        // that hangs or crashes later in this init still reports the previous one.
        let launchBreadcrumb = LaunchBreadcrumb()
        launchBreadcrumb.reportIncompleteLaunch()

        favicons = Favicons(fireproofing: fireproofing)

        let appKeyValueFileStoreService = try AppKeyValueFileStoreService()
        launchBreadcrumb.mark(.keyValueStore)
        lastBackgroundDateStorage = appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring()

        // The app's single owner of the Duck.ai bonus record, shared by every consumer.
        let aiChatBonusService = AIChatBonusService()
        // One bridge handler for every Duck.ai tab: it holds no per-tab state and builds one payload per record change.
        let aiChatBonusOffer = AIChatBonusOfferDependencies(
            handler: AIChatBonusHandler(
                service: aiChatBonusService,
                factsProvider: AIChatBonusFactsProvider(statisticsStore: StatisticsUserDefaults(), aiChatSettings: AIChatSettings())
            ),
            messageLog: AIChatBonusMessageLog()
        )

        // Initialize configuration with the key-value store
        configuration = AppConfiguration(
            appKeyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
            featureFlagger: featureFlagger
        )

        var isBookmarksDBFilePresent: Bool?
        if BoolFileMarker(name: .hasSuccessfullySetupBookmarksDatabaseBefore)?.isPresent ?? false {
            isBookmarksDBFilePresent = FileManager.default.fileExists(atPath: BookmarksDatabase.defaultDBFileURL.path)
        }

        // MARK: - Application Setup
        // Handles one-time application setup during launch
        try configuration.start(isBookmarksDBFilePresent: isBookmarksDBFilePresent)
        launchBreadcrumb.mark(.persistentStores)

        // Migrate existing fireproofed domains to eTLD+1 store
        fireproofing.migrateFireproofDomainsToETLDPlus1IfNeeded()

        // Set idleReturnNewUser at launch (before statistics load) so new vs existing users get the correct after-inactivity default.
        IdleReturnCohort.setCohortIfNeeded(
            storage: appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring(),
            statisticsStore: StatisticsUserDefaults()
        )

        // Pre-mark existing installs (before statistics load) so first_prompt_new_install can only fire on brand-new installs.
        DuckAIFirstPromptNewInstallCohort.assignIfNeeded(statisticsStore: StatisticsUserDefaults())

        // Mark brand-new installs (before statistics load) so the redesigned New Tab Page rollout can target them separately.
        NewTabPageRedesignNewUserCohort.assignIfNeeded(
            storage: appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring(),
            statisticsStore: StatisticsUserDefaults()
        )

        // MARK: - Service Initialization (continued)
        // Create and initialize remaining core services
        // These services are instantiated early in the app lifecycle for two main reasons:
        // 1. To begin their essential work immediately, without waiting for UI or other components
        // 2. To potentially complete their tasks before the app becomes visible to the user
        // This approach aims to optimize performance and ensure critical functionalities are ready ASAP
        let autofillService = AutofillService(keyValueStore: appKeyValueFileStoreService.keyValueFilesStore)

        let contentBlocking = ContentBlocking.shared

        onboardingManager = OnboardingManager(appDefaults: appSettings, featureFlagger: featureFlagger, variantManager: configuration.atbAndVariantConfiguration.variantManager, tutorialSettings: DefaultTutorialSettings())

        // Construct the storage handler before SyncService so AIChatSyncCleaner has the
        // storage hook it needs to flush pending pin updates on each sync cycle.
        let duckAiNativeStorageHandler = Self.makeNativeStorageHandler(
            featureFlagger: featureFlagger,
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore
        )

        let syncService = SyncService(bookmarksDatabase: configuration.persistentStoresConfiguration.bookmarksDatabase,
                                      privacyConfigurationManager: contentBlocking.privacyConfigurationManager,
                                      keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
                                      faviconStoring: favicons,
                                      duckAiNativeStorageHandler: duckAiNativeStorageHandler)
        syncService.registerAuditLogBackgroundTask(featureFlagger: featureFlagger)
        launchBreadcrumb.mark(.sync)

        let webExtensionManagerHolder = WebExtensionManagerHolder()
        let webExtensionAvailability = WebExtensionAvailability(
            featureFlagger: featureFlagger,
            webExtensionManagerProvider: {
                webExtensionManagerHolder.manager
            }
        )
        let fireModeStorageController = FireModeNativeStorageController(
            featureFlagger: featureFlagger,
            consentSeedSource: duckAiNativeStorageHandler,
            appConfigurationGroupName: Global.appConfigurationGroupName,
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore
        )

        let adBlockingAvailabilityStorage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys> = appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring()
        let adBlockingAvailability: AdBlockingAvailabilityProviding = AdBlockingAvailability(
            featureFlagger: featureFlagger,
            isEnabledByUserProvider: { [featureFlagger] in
                (try? adBlockingAvailabilityStorage.value(for: \.youTubeAdBlockingEnabled))
                    ?? featureFlagger.isFeatureOn(.adBlockingExtensionEnabledByDefault)
            }
        )

        // The flag also gates Apple Intelligence, so remote config could turn it on for everyone. The
        // downloadable model stays internal either way. Decided at launch: a change in internal status
        // applies after a relaunch.
        let downloadableModel = featureFlagger.internalUserDecider.isInternalUser
            ? DownloadableLlamaModel(privacyConfigurationManager: contentBlocking.privacyConfigurationManager)
            : nil
        let localModelSettings = AIChatSettings(featureFlagger: featureFlagger)
        let localModelService = AIChatLocalModelService(featureFlagger: featureFlagger,
                                                        storage: localModelSettings,
                                                        downloadableModel: downloadableModel?.model,
                                                        autoOptInDefaults: .standard,
                                                        isAIFeaturesOn: { localModelSettings.isAIChatEnabled },
                                                        aiFeaturesUpdates: NotificationCenter.default.publisher(for: .aiChatSettingsChanged)
                                                            .map { _ in () }
                                                            .eraseToAnyPublisher())
        let aiChatLocalModel = AIChatLocalModelDependencies(service: localModelService,
                                                            accessPrompt: LocalModelAccessPrompt(),
                                                            downloadableModelLifecycle: downloadableModel?.lifecycle)

        let segmentSkipPrefixListService = SegmentSkipPrefixListService(featureFlagger: featureFlagger,
                                                                        keyValueStore: appKeyValueFileStoreService.keyValueFilesStore)
        let contentBlockingService = ContentBlockingService(appSettings: appSettings,
                                                            contentBlocking: contentBlocking,
                                                            featureFlagger: featureFlagger,
                                                            sync: syncService.sync,
                                                            fireproofing: fireproofing,
                                                            contentScopeExperimentsManager: contentScopeExperimentsManager,
                                                            internalUserDecider: AppDependencyProvider.shared.internalUserDecider,
                                                            syncErrorHandler: syncService.syncErrorHandler,
                                                            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
                                                            segmentSkipPrefixList: segmentSkipPrefixListService.manager,
                                                            webExtensionAvailability: webExtensionAvailability,
                                                            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                            fireModeStorageController: fireModeStorageController,
                                                            adBlockingAvailability: adBlockingAvailability,
                                                            aiChatBonusOffer: aiChatBonusOffer,
                                                            aiChatLocalModel: aiChatLocalModel,
                                                            isBlankFrameOptimizationEnabled: BlankFrameOptimizationsExperiment.isEnabled(resolvedBy: featureFlagger))
        launchBreadcrumb.mark(.contentBlocking)

        // Constructed before MainCoordinator: its `eventHub` is threaded down to every tab.
        // EventHub gets its own store, matching macOS, so its period state never shares a file with app
        // settings. `try?` — an unopenable store degrades telemetry to in-memory rather than failing launch.
        let eventHubStore = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            .flatMap { try? KeyValueFileStore(location: $0, name: "EventHubKeyValueStore") }
        let eventHubService = EventHubService(
            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
            keyValueStore: eventHubStore,
            consentStore: appKeyValueFileStoreService.keyValueFilesStore
        )

        let translationModels = Self.makeTranslationModels(featureFlagger: featureFlagger)
        WebPageTranslationCapability.resolve(translationModels: translationModels)
        if let translationModels {
            Task { _ = await translationModels.refreshManifest() }
        }

        let freemiumPIRDebugSettings = FreemiumPIRDebugSettings(keyValueStore: appKeyValueFileStoreService.keyValueFilesStore)
        let dbpService = DBPService(appDependencies: AppDependencyProvider.shared,
                                    contentBlocking: contentBlockingService.common,
                                    freemiumPIRDebugSettings: freemiumPIRDebugSettings,
                                    onboardingActivationRecorder: SubscriptionOnboardingActivationRecorder(
                                        keyValueStore: appKeyValueFileStoreService.keyValueFilesStore))
        let configurationService = RemoteConfigurationService()
        let crashReportPrompt = CrashReportPrompt()
        let crashCollectionService = CrashCollectionService(crashReportPrompt: crashReportPrompt)
        let launchTimeMetricsService = LaunchTimeMetricsService()
        let hangMetricsService = HangMetricsService()
        let statisticsService = StatisticsService()

        let productSurfaceTelemetry = PixelProductSurfaceTelemetry(featureFlagger: featureFlagger, pixelFiring: PixelKit.shared)
        let reportingService = ReportingService(fireproofing: fireproofing,
                                                featureFlagging: featureFlagger,
                                                userDefaults: UserDefaults.app,
                                                pixelKit: PixelKit.shared,
                                                appDependencies: AppDependencyProvider.shared,
                                                privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager)

        reportingService.syncService = syncService
        autofillService.syncService = syncService
        let searchCountStore = SearchCountStore()
        let searchCountMonitor = SearchCountMonitor(store: searchCountStore, featureFlagger: featureFlagger)

        let daxDialogs = DaxDialogs(
            entityProviding: contentBlocking.contentBlockingManager,
            timeLimit: ContextualOnboardingTimeLimit(privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager),
            timeLimitReporter: reportingService.onboardingPixelReporter
        )

        let winBackOfferService = WinBackOfferFactory.makeService(keyValueFilesStore: appKeyValueFileStoreService.keyValueFilesStore,
                                                                  featureFlagger: featureFlagger,
                                                                  daxDialogs: daxDialogs)
        let subscriptionManager = AppDependencyProvider.shared.subscriptionManager
        let freemiumPIREligibilityChecker = DefaultFreemiumPIREligibilityChecker(
            featureFlagger: featureFlagger,
            runPrerequisitesDelegate: dbpService.dbpIOSPublicInterface,
            subscriptionManager: subscriptionManager,
            freemiumPIRDebugSettings: freemiumPIRDebugSettings
        )

        let remoteMessagingImageLoader = RemoteMessagingImageLoader(
            dataProvider: RemoteMessagingImageLoader.defaultDataProvider,
            cache: RemoteMessagingImageLoader.defaultCache
        )
        let idleReturnEligibilityManager = IdleReturnEligibilityManager(
            featureFlagger: featureFlagger,
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
            isStillOnboarding: { daxDialogs.isStillOnboarding() }
        )
        self.idleReturnEligibilityManager = idleReturnEligibilityManager
        self.idleReturnEvaluator = IdleReturnEvaluator(eligibilityManager: idleReturnEligibilityManager,
                                                       lastBackgroundDateStorage: lastBackgroundDateStorage)

        let featureUsageProvider = FeatureUsageProvider(bookmarksDatabase: configuration.persistentStoresConfiguration.bookmarksDatabase,
                                                        subscriptionAuthenticationState: subscriptionManager,
                                                        syncService: syncService.sync,
                                                        freemiumDBPUserStateManager: dbpService.freemiumDBPUserStateManager,
                                                        keyValueStore: appKeyValueFileStoreService.keyValueFilesStore)
        let atRiskSegmentMonitorStorage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring()
        let atRiskSegmentInputs = AtRiskSegmentAppInputs(storage: atRiskSegmentMonitorStorage)
        let atRiskSegmentEvaluator = AtRiskSegmentEvaluator(featureFlagger: featureFlagger,
                                                            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
                                                            searchCounts: searchCountStore,
                                                            featureUsage: featureUsageProvider,
                                                            inputs: atRiskSegmentInputs.withDebugOverrides())
        let atRiskSegmentMonitor = AtRiskSegmentMonitor(featureFlagger: featureFlagger,
                                                        storage: atRiskSegmentMonitorStorage,
                                                        matchingSegments: atRiskSegmentEvaluator.matchingSegments)
        let remoteMessagingService = RemoteMessagingService(bookmarksDatabase: configuration.persistentStoresConfiguration.bookmarksDatabase,
                                                            database: configuration.persistentStoresConfiguration.database,
                                                            appSettings: appSettings,
                                                            internalUserDecider: AppDependencyProvider.shared.internalUserDecider,
                                                            configurationStore: AppDependencyProvider.shared.configurationStore,
                                                            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
                                                            configurationURLProvider: AppDependencyProvider.shared.configurationURLProvider,
                                                            winBackOfferService: winBackOfferService,
                                                            freemiumPIREligibilityChecker: freemiumPIREligibilityChecker,
                                                            freemiumDBPUserStateManager: dbpService.freemiumDBPUserStateManager,
                                                            profileStateManager: dbpService.profileStateManager,
                                                            subscriptionDataReporter: reportingService.subscriptionDataReporter,
                                                            remoteMessagingImageLoader: remoteMessagingImageLoader,
                                                            idleReturnEligibilityManager: idleReturnEligibilityManager,
                                                            aiChatBonusStateProvider: aiChatBonusService,
                                                            featureUsageProvider: featureUsageProvider,
                                                            dbpRunPrerequisitesDelegate: dbpService.dbpIOSPublicInterface)
        let subscriptionService = SubscriptionService(privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
                                                      keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
                                                      featureFlagger: featureFlagger,
                                                      onboardingVPNExperimentMetrics: .live,
                                                      notificationCenter: .default)
        let maliciousSiteProtectionService = MaliciousSiteProtectionService(featureFlagger: featureFlagger,
                                                                            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager)
        let systemSettingsPiPTutorialService = SystemSettingsPiPTutorialService()
        let wideEventService = WideEventService(
            wideEvent: AppDependencyProvider.shared.wideEvent,
            subscriptionManager: subscriptionManager,
            isSyncSetupWideEventEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.sendSyncSetupWideEvent) }
        )

        // Service to display the Default Browser prompt.
        let defaultBrowserPromptService = DefaultBrowserPromptService(
            featureFlagger: featureFlagger,
            privacyConfigManager: contentBlockingService.common.privacyConfigurationManager,
            keyValueFilesStore: appKeyValueFileStoreService.keyValueFilesStore,
            systemSettingsPiPTutorialManager: systemSettingsPiPTutorialService.manager
        )

        // Has to be initialised after configuration.start in case values need to be migrated
        let aiChatSettings = AIChatSettings()
        self.aiChatSettings = aiChatSettings

        // Create What's New repository for use in modal prompts and settings
        let whatsNewRepository = DefaultWhatsNewMessageRepository(
            remoteMessageStore: remoteMessagingService.remoteMessagingClient.store,
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore
        )

        // Subscription promo for reinstallers / skipped-onboarding users
        let subscriptionPromoCoordinator = SubscriptionPromoCoordinator(
            featureFlagger: featureFlagger,
            subscriptionManager: subscriptionManager
        )
        let subscriptionPromoPresenter = SubscriptionPromoPresenter(coordinator: subscriptionPromoCoordinator)

        // Subscription promo for existing users (7+ days since install) who have never seen a subscription offer
        let subscriptionPromoExistingUserCoordinator = SubscriptionPromoExistingUserCoordinator(
            daxDialogs: daxDialogs,
            featureFlagger: featureFlagger,
            subscriptionManager: subscriptionManager
        )
        let subscriptionPromoExistingUserPresenter = SubscriptionPromoPresenter(coordinator: subscriptionPromoExistingUserCoordinator)

        // Initialise promo coordination
        let omniBarFocuser = OmniBarFocuserProvider()
        let promoQueueLeaseArbiter = PromoQueueLeaseArbiter()
        let backgroundDateStorage = lastBackgroundDateStorage
        let promptExposureReporter = PromptExposureReporter(
            storage: appKeyValueFileStoreService.keyValueFilesStore.throwingKeyedStoring(),
            installDateProvider: { StatisticsUserDefaults().installDate },
            onboardingCompletedProvider: { daxDialogs.hasSeenOnboarding },
            lastBackgroundDateProvider: { (try? backgroundDateStorage.lastBackgroundDate) ?? nil }
        )
        let promoCoordinationService = PromoCoordinationFactory.makeService(
            dependency: .init(
                launchSourceManager: launchSourceManager,
                contextualOnboardingStatusProvider: daxDialogs,
                keyValueFileStoreService: appKeyValueFileStoreService.keyValueFilesStore,
                privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
                featureFlagger: featureFlagger,
                promoQueueLeaseArbiter: promoQueueLeaseArbiter,
                whatsNewRepository: whatsNewRepository,
                remoteMessagingActionHandler: remoteMessagingService.remoteMessagingActionHandler,
                remoteMessagingPixelReporter: remoteMessagingService.pixelReporter,
                remoteMessagingImageLoader: remoteMessagingImageLoader,
                appSettings: appSettings,
                aiChatSettings: aiChatSettings,
                experimentalAIChatManager: ExperimentalAIChatManager(),
                defaultBrowserPromptPresenter: defaultBrowserPromptService.presenter,
                winBackOfferPresenter: winBackOfferService.presenter,
                winBackOfferCoordinator: winBackOfferService.coordinator,
                subscriptionPromoPresenter: subscriptionPromoPresenter,
                subscriptionPromoCoordinator: subscriptionPromoCoordinator,
                subscriptionPromoExistingUserPresenter: subscriptionPromoExistingUserPresenter,
                subscriptionPromoExistingUserCoordinator: subscriptionPromoExistingUserCoordinator,
                userScriptsDependencies: contentBlockingService.userScriptsDependencies,
                omniBarFocuser: omniBarFocuser,
                promptExposureReporter: promptExposureReporter,
                lastBackgroundDateProvider: { (try? backgroundDateStorage.lastBackgroundDate) ?? nil }
            )
        )

        let appDependencies = AppDependencyProvider.shared
        let mobileCustomization = MobileCustomization(
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
            connectionStatusObserver: appDependencies.connectionObserver,
            isDuckAIEnabled: { aiChatSettings.isAIChatEnabled })

        // MARK: - Main Coordinator Setup
        // Initialize the main coordinator which manages the app's primary view controller
        // This step may take some time due to loading from nibs, etc.

        let usageContextProvider = UsageContextProvider(featureFlagger: featureFlagger)
        let downloadManager = appDependencies.downloadManager
        let downloadMetadataStore = DownloadMetadataStore(downloadsDirectory: downloadManager.downloadsDirectory) { [featureFlagger] in
            ChatToBrowserToolCallingFeature(featureFlagger: featureFlagger).isAvailable
                && featureFlagger.isFeatureOn(.aiChatBrowserToolSearchDownloads)
        }
        downloadMetadataStore.startObservingDownloads()
        mainCoordinator = try MainCoordinator(privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
                                              syncService: syncService,
                                              contentBlockingService: contentBlockingService,
                                              bookmarksDatabase: configuration.persistentStoresConfiguration.bookmarksDatabase,
                                              remoteMessagingService: remoteMessagingService,
                                              daxDialogs: daxDialogs,
                                              idleReturnEligibilityManager: idleReturnEligibilityManager,
                                              reportingService: reportingService,
                                              variantManager: configuration.atbAndVariantConfiguration.variantManager,
                                              subscriptionService: subscriptionService,
                                              voiceSearchHelper: voiceSearchHelper,
                                              featureFlagger: featureFlagger,
                                              downloadManager: downloadManager,
                                              downloadMetadataStore: downloadMetadataStore,
                                              contentScopeExperimentManager: contentScopeExperimentsManager,
                                              aiChatSettings: aiChatSettings,
                                              fireproofing: fireproofing,
                                              favicons: favicons,
                                              maliciousSiteProtectionService: maliciousSiteProtectionService,
                                              customConfigurationURLProvider: appDependencies.configurationURLProvider,
                                              keyValueStore: appKeyValueFileStoreService.keyValueFilesStore,
                                              systemSettingsPiPTutorialManager: systemSettingsPiPTutorialService.manager,
                                              daxDialogsManager: daxDialogs,
                                              dbpIOSPublicInterface: dbpService.dbpIOSPublicInterface,
                                              launchSourceManager: launchSourceManager,
                                              winBackOfferService: winBackOfferService,
                                              freemiumPIREligibilityChecker: freemiumPIREligibilityChecker,
                                              freemiumPIRDebugSettings: freemiumPIRDebugSettings,
                                              freemiumDBPUserStateManager: dbpService.freemiumDBPUserStateManager,
                                              profileStateManager: dbpService.profileStateManager,
                                              promoCoordinationService: promoCoordinationService,
                                              crashReportPrompt: crashReportPrompt,
                                              mobileCustomization: mobileCustomization,
                                              productSurfaceTelemetry: productSurfaceTelemetry,
                                              whatsNewRepository: whatsNewRepository,
                                              sharedSecureVault: configuration.persistentStoresConfiguration.sharedSecureVault,
                                              wideEvent: appDependencies.wideEvent,
                                              subscriptionExpirationReminderScheduler: AppDependencyProvider.shared.subscriptionExpirationReminderScheduler,
                                              onboardingManager: onboardingManager,
                                              eventHub: eventHubService.eventHub,
                                              usageContextProvider: usageContextProvider,
                                              promptExposureReporter: promptExposureReporter,
                                              translationModels: translationModels,
                                              atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport(evaluator: atRiskSegmentEvaluator,
                                                                                                   inputs: atRiskSegmentInputs,
                                                                                                   searchCounts: searchCountStore,
                                                                                                   featureUsage: featureUsageProvider,
                                                                                                   monitorStorage: atRiskSegmentMonitorStorage,
                                                                                                   featureFlagger: featureFlagger)
        )
        launchBreadcrumb.mark(.mainCoordinator)

        // MARK: - UI-Dependent Services Setup
        // Initialize and configure services that depend on UI components

        webExtensionManagerHolder.manager = mainCoordinator.webExtensionManager
        systemSettingsPiPTutorialService.setPresenter(mainCoordinator)
        syncService.presenter = mainCoordinator.controller
        remoteMessagingService.messageNavigator = DefaultMessageNavigator(delegate: mainCoordinator.controller)
        omniBarFocuser.focuser = mainCoordinator.controller

        let inactivityStateStore = InactivityNotificationStateStore(
            keyValueStore: appKeyValueFileStoreService.keyValueFilesStore
        )
        let launchSourceManager = launchSourceManager
        OpenedWithIntentSignal.handler = { launchSourceManager.markOpenedWithIntent() }
        let notificationServiceManager = NotificationServiceManager(
            mainCoordinator: mainCoordinator,
            inactivityStateStore: inactivityStateStore,
            launchSourceManager: launchSourceManager,
            handleAppAction: { action in
                (UIApplication.shared.delegate as? AppDelegate)?.appStateMachine.handle(action)
            }
        )

        TakeABreakReminderScheduler.shared.startObservingSubscriptionChanges()

        let vpnService = VPNService(mainCoordinator: mainCoordinator,
                                    notificationServiceManager: notificationServiceManager,
                                    onboardingActivationRecorder: SubscriptionOnboardingActivationRecorder(
                                        keyValueStore: appKeyValueFileStoreService.keyValueFilesStore),
                                    onboardingVPNExperimentMetrics: .live)
        // Built before `AIChatService` so its closure captures locals, not `self`, which isn't initialized yet.
        var recentChatsWidgetWriter: DuckAIRecentChatsWidgetWriter?
        if let location = DuckAIWidgetsLocation.appGroup() {
            let availability = DuckAIRecentChatsWidgetAvailability(featureFlagger: featureFlagger, aiChatSettings: aiChatSettings)
            recentChatsWidgetWriter = DuckAIRecentChatsWidgetWriter(chatsObserver: duckAiNativeStorageHandler as? DuckAiNativeChatsObserving,
                                                                    readFile: { try? duckAiNativeStorageHandler?.getFile(uuid: $0)?.data },
                                                                    isAvailable: { availability.isAvailable },
                                                                    location: location)
        }
        let aiChatService = AIChatService(
            aiChatSettings: aiChatSettings,
            aiChatBonusService: aiChatBonusService,
            termsOfServiceChatsObserver: DuckAiTermsOfServiceChatsObserver(
                storageHandler: duckAiNativeStorageHandler,
                feature: DuckAiNativeTermsOfServiceFeature(featureFlagger: featureFlagger)
            ),
            recentChatsWidgetWriter: recentChatsWidgetWriter
        )
        let applicationShortcutItemsService = ApplicationShortcutItemsService(shortcutItemProviders: [
            { aiChatService.shortcutItem() },
            { await vpnService.shortcutItem() }
        ], shortcutItemsFilter: { shortcutItems in
            guard !vpnService.isSubscriptionPresent else { return shortcutItems }
            return shortcutItems.filter { $0.type != ShortcutKey.openVPNSettings }
        })
        let inactivityNotificationSchedulerService = InactivityNotificationSchedulerService(
            notificationServiceManager: notificationServiceManager,
            privacyConfigurationManager: contentBlockingService.common.privacyConfigurationManager,
            stateStore: inactivityStateStore
        )

        winBackOfferService.setURLHandler(mainCoordinator)

        let voiceSearchHelper = self.voiceSearchHelper
        let fireModeCapability = mainCoordinator.controller.fireModeCapability
        let mainViewController = mainCoordinator.controller
        let mainMenuBookmarks = mainViewController.mainMenuBookmarks
        let bookmarksMenuTree = BookmarksMenuTree(children: { mainMenuBookmarks.children(ofFolderWithID: $0) })
        let mainMenuService = MainMenuService(contextProvider: { [weak mainViewController] in
            .init(voiceSearchEnabled: voiceSearchHelper.isVoiceSearchEnabled, fireModeEnabled: fireModeCapability.isFireModeEnabled,
                  aiChatEnabled: aiChatSettings.isAIChatEnabled, favorites: mainMenuBookmarks.favorites,
                  isOnboarding: mainViewController?.needsToShowOnboardingIntro() ?? false)
        }, deferredContent: [
            DuckAIMenuSection.recentChatsIdentifier: DuckAIRecentChatsMenuContent { [weak mainViewController] in
                await mainViewController?.mainMenuRecentChats() ?? .init(recentChats: [], totalChatCount: 0)
            },
            .bookmarksTree: bookmarksMenuTree
        ], rebuildTriggers: [mainMenuBookmarks.changes, mainViewController.menuRebuildRequests.eraseToAnyPublisher()])

        // MARK: - App Services aggregation
        // This object serves as a central hub for app-wide services that:
        // 1. Respond to lifecycle events
        // 2. Persist throughout the app's runtime
        // 3. Provide core functionality across different parts of the app

        services = AppServices(mainMenuService: mainMenuService,
                               contentBlockingService: contentBlockingService,
                               syncService: syncService,
                               vpnService: vpnService,
                               dbpService: dbpService,
                               autofillService: autofillService,
                               remoteMessagingService: remoteMessagingService,
                               configurationService: configurationService,
                               reportingService: reportingService,
                               subscriptionService: subscriptionService,
                               crashCollectionService: crashCollectionService,
                               launchTimeMetricsService: launchTimeMetricsService,
                               hangMetricsService: hangMetricsService,
                               maliciousSiteProtectionService: maliciousSiteProtectionService,
                               segmentSkipPrefixListService: segmentSkipPrefixListService,
                               statisticsService: statisticsService,
                               keyValueFileStoreService: appKeyValueFileStoreService,
                               defaultBrowserPromptService: defaultBrowserPromptService,
                               winBackOfferService: winBackOfferService,
                               systemSettingsPiPTutorialService: systemSettingsPiPTutorialService,
                               inactivityNotificationSchedulerService: inactivityNotificationSchedulerService,
                               wideEventService: wideEventService,
                               aiChatService: aiChatService,
                               applicationShortcutItemsService: applicationShortcutItemsService,
                               eventHubService: eventHubService,
                               searchCountMonitor: searchCountMonitor,
                               atRiskSegmentMonitor: atRiskSegmentMonitor
        )

        // Clean up wide event data at launch
        launchTaskManager.register(task: WideEventLaunchCleanupTask(wideEventService: wideEventService))
        launchTaskManager.register(task: BlockLaunchTask(name: "Initialize PIR Secure Vault") { taskContext in
            Task {
                await dbpService.prepareSecureVaultResourcesAtLaunch()
#if DEBUG
                await dbpService.startDebugServerIfRequestedAtLaunch()
                await dbpService.seedProfileIfRequestedAtLaunch()
#endif
                taskContext.finish()
            }
        })
        launchTaskManager.register(task: SyncDevicesCountLaunchTask(syncPromoManager: SyncPromoManager(syncService: syncService.sync)))
        if #available(iOS 26, *) {
            launchTaskManager.register(task: BlockLaunchTask(name: "Report Screen Time Data") { taskContext in
                Task { @MainActor in
                    if await ScreenTimeDataCleaner().hasScreenTimeData() {
                        PixelKit.fire(ScreenTimeDataPixel.recordsFound, frequency: .dailyAndCount)
                    }
                    taskContext.finish()
                }
            })
        }

        // MARK: - Final Configuration
        // Complete the configuration process and set up the main window

#if DEBUG || ALPHA
        mainCoordinator.controller.automationServer = configuration.finalize(
            reportingService: reportingService,
            daxDialogs: daxDialogs,
            mainViewController: mainCoordinator.controller,
            launchTaskManager: launchTaskManager
        )
#else
        _ = configuration.finalize(
            reportingService: reportingService,
            daxDialogs: daxDialogs,
            mainViewController: mainCoordinator.controller,
            launchTaskManager: launchTaskManager
        )
#endif

        logAppLaunchTime()
        // Keep this init method minimal and think twice before adding anything here.
        // - Use AppConfiguration for one-time setup.
        // - Use a service for functionality that persists throughout the app's lifecycle.
        // More details: https://app.asana.com/0/1202500774821704/1209445353536498/f
        // For a broader overview: https://app.asana.com/0/1202500774821704/1209445353536490/f

    }

    private static func makeNativeStorageHandler(featureFlagger: FeatureFlagger,
                                                 keyValueStore: ThrowingKeyValueStoring) -> DuckAiNativeStorageHandling? {
        guard featureFlagger.isFeatureOn(.aiChatNativeStorage) else { return nil }

        let containerURL: URL
        if featureFlagger.isFeatureOn(.duckAINativeStoragePathMigration) {
            guard let appSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return nil
            }
            containerURL = appSupportURL.appendingPathComponent(DuckAiNativeStorageHandler.defaultDirectoryName)

            if let groupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Global.appConfigurationGroupName) {
                let outcome = DuckAiNativeStorageContainerMigration(
                    oldURL: groupContainer.appendingPathComponent(DuckAiNativeStorageHandler.defaultDirectoryName),
                    newURL: containerURL,
                    migrationKey: "com.duckduckgo.duckai.nativeStorage.defaultMigratedFromAppGroup",
                    label: .default,
                    keyValueStore: keyValueStore,
                    pixelFiring: DuckAiNativeStorageContainerMigrationPixelAdapter()
                ).run()
                if outcome == .skip {
                    return nil
                }
            }

            DuckAiNativeStorageContainerMigration.excludeFromBackup(containerURL,
                                                                    label: .default,
                                                                    pixelFiring: DuckAiNativeStorageContainerMigrationPixelAdapter())
        } else {
            // Path migration disabled: keep the legacy App Group container.
            guard let groupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Global.appConfigurationGroupName) else {
                return nil
            }
            containerURL = groupContainer.appendingPathComponent(DuckAiNativeStorageHandler.defaultDirectoryName)
        }

        let dbURL = containerURL.appendingPathComponent("chats.db")
        if !FileManager.default.fileExists(atPath: dbURL.path) {
            Logger.aiChat.info("[NativeStorage] DB does not exist yet, will be created at: \(dbURL.path)")
        }

        do {
            return try DuckAiNativeStorageHandler(
                .disk(path: containerURL,
                      keyStoreProvider: DuckAiKeyStoreProvider(accessGroup: Global.appConfigurationGroupName),
                      pixelFiring: DuckAiNativeStoragePixelAdapter())
            )
        } catch {
            Logger.aiChat.error("[NativeStorage] Handler init failed: \(error)")
            return nil
        }
    }

    /// Nil when web page translation is off, or when its store or models folder can't be opened:
    /// translation is then unavailable rather than failing launch.
    private static func makeTranslationModels(featureFlagger: FeatureFlagger) -> TranslationModels? {
        guard featureFlagger.isFeatureOn(.pageTranslation) else {
            return nil
        }

        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }

        // Translation gets its own store, so its cached manifest never shares a file with app settings.
        let instrumentation = WebPageTranslationInstrumentation()
        let keyValueStore: KeyValueFileStore
        do {
            keyValueStore = try KeyValueFileStore(location: applicationSupport, name: "WebPageTranslationStore")
        } catch {
            instrumentation.report(.setupFailed(.modelStore, error: error))
            return nil
        }

        let modelsDirectory = applicationSupport.appendingPathComponent("WebPageTranslation")
        do {
            return try TranslationModels(directory: modelsDirectory, keyValueStore: keyValueStore, report: { instrumentation.report($0) })
        } catch {
            instrumentation.report(.setupFailed(.modelStore, error: error))
            return nil
        }
    }

    private func logAppLaunchTime() {
        let launchTime = CFAbsoluteTimeGetCurrent() - didFinishLaunchingStartTime
        PixelKit.fire(Pixel.Event.appDidFinishLaunchingTime(time: Pixel.Event.BucketAggregation(number: launchTime)),
                      options: .parameters([PixelParameters.time: String(launchTime)]))
    }

    // MARK: -

    private var appDependencies: AppDependencies {
        .init(
            startupFailureInstrumentation: startupFailureInstrumentation,
            mainCoordinator: mainCoordinator,
            services: services,
            launchTaskManager: launchTaskManager,
            launchSourceManager: launchSourceManager,
            aiChatSettings: aiChatSettings,
            featureFlagger: featureFlagger,
            voiceSearchHelper: voiceSearchHelper,
            appSettings: appSettings,
            backgroundTaskManager: BackgroundTaskManager(featureFlagger: featureFlagger),
            idleReturnEligibilityManager: idleReturnEligibilityManager,
            idleReturnEvaluator: idleReturnEvaluator
        )
    }

}

private enum ScreenTimeDataPixel: PixelKit.Event {

    case recordsFound

    var name: String { "screen-time_records-present" }
    var parameters: [String: String]? { nil }
    var standardParameters: [PixelKitStandardParameter]? { nil }
    var namePrefix: PixelKitNamePrefix { .none }

}

extension Launching {

    struct StateContext {

        let appDependencies: AppDependencies

    }

    func makeStateContext() -> StateContext {
        .init(appDependencies: appDependencies)
    }

    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        Connected(stateContext: makeStateContext(), actionToHandle: actionToHandle, window: window,
                  lastBackgroundDateStorage: lastBackgroundDateStorage)
    }

}

struct DuckAiNativeStoragePixelAdapter: DuckAiNativeStoragePixelFiring {

    func fire(_ event: DuckAiNativeStorageEvent) {
        switch event {
        case .initSuccess:
            PixelKit.fire(Pixel.Event.duckAiNativeStorageInitSuccess)
        case .initError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageInitError.withError(error),
                          frequency: .dailyAndStandard)
        case .migrationDone(let key):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationDoneUnique(key: key), frequency: .legacyInitial)
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationDoneCount(key: key))
        case .migrationDoneBlankKey:
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationDoneBlankCount)
        case .migrationStarted:
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationStarted)
        case .migrationAlreadyDone:
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationAlreadyDone)
        case .migrationError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageMigrationError.withError(error))
        case .settingsPutError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageSettingsPutError.withError(error),
                          frequency: .dailyAndStandard)
        case .settingsGetError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageSettingsGetError.withError(error),
                          frequency: .dailyAndStandard)
        case .settingsDeleteError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageSettingsDeleteError.withError(error),
                          frequency: .dailyAndStandard)
        case .chatPutError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageChatPutError.withError(error),
                          frequency: .dailyAndStandard)
        case .chatGetError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageChatGetError.withError(error),
                          frequency: .dailyAndStandard)
        case .chatDeleteError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageChatDeleteError.withError(error),
                          frequency: .dailyAndStandard)
        case .filePutError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageFilePutError.withError(error),
                          frequency: .dailyAndStandard)
        case .fileGetError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageFileGetError.withError(error),
                          frequency: .dailyAndStandard)
        case .fileListError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageFileListError.withError(error),
                          frequency: .dailyAndStandard)
        case .fileDeleteError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageFileDeleteError.withError(error),
                          frequency: .dailyAndStandard)
        case .lastUsedModelParseError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageLastUsedModelParseError.withError(error),
                          frequency: .dailyAndStandard)
        case .lastUsedReasoningModeParseError(let error):
            PixelKit.fire(Pixel.Event.duckAiNativeStorageLastUsedReasoningModeParseError.withError(error),
                          frequency: .dailyAndStandard)
        case .invalidValue(let invalidValue):
            PixelKit.fire(DuckAiNativeStorageInvalidValuePixel(parameters: invalidValue.parameters), frequency: .dailyAndCount)
        }
    }
}

struct DuckAiNativeStorageInvalidValuePixel: PixelKit.Event {
    let parameters: [String: String]?
    var name: String { DuckAiNativeStorageInvalidValue.pixelName }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}

/// Launch opens shared App Group databases. iOS kills apps suspended while holding their locks with 0xdead10cc.
/// https://developer.apple.com/documentation/xcode/sigkill
@MainActor
struct LaunchBackgroundTask {

    private let runner: BackgroundTaskRunning
    private let identifier: UIBackgroundTaskIdentifier

    init(featureFlagger: FeatureFlagger,
         runner: BackgroundTaskRunning = ApplicationBackgroundTaskRunner()) {
        self.runner = runner
        if featureFlagger.isFeatureOn(.launchBackgroundTask) {
            // Ending on expiration would let iOS suspend the app mid-launch while it holds a database lock.
            identifier = runner.beginBackgroundTask(withName: "Launch") {}
        } else {
            identifier = .invalid
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        runner.endBackgroundTask(identifier)
    }
}
