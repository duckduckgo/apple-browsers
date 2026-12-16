//
//  OnboardingDaxFavouritesTests.swift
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

import XCTest
@_spi(Testing) import Persistence
import Bookmarks
import DDGSync
@_spi(Testing) import WideEvent
import History
import BrowserServicesKit
import RemoteMessaging
import RemoteMessagingTestsUtils
import DataBrokerProtection_iOS
@testable import Configuration
import Core
@_spi(Testing) import Subscription
import Common
@testable import DuckDuckGo
import SystemSettingsPiPTutorialTestSupport
import Combine
import PrivacyConfig
import SegmentSkipPrefixList
import AIChat
import AIChatTestingUtilities

private final class MockSubscriptionExpirationReminderSchedulerForMainVC: SubscriptionExpirationReminderScheduling {
    func scheduleReminder(daysBeforeCancel: Int) async {}
    func scheduleReminder(timeBeforeCancel: TimeInterval) async {}
}

private final class MockIdleReturnEligibilityManagerForMainVC: IdleReturnEligibilityManaging {
    func isFeatureAvailable() -> Bool { false }
    func isEligibleForNTPAfterIdle() -> Bool { false }
    func effectiveAfterInactivityOption() -> AfterInactivityOption { .lastUsedTab }
    func idleThresholdSeconds() -> Int { 60 }
    func ntpAfterIdleState() -> NTPAfterIdleState { .notEligible }
}

 @MainActor
 final class OnboardingDaxFavouritesTests: XCTestCase {
    private var sut: MainViewController!
    private var makeHost: ((HomePageConfiguration) -> MainViewController)!
    private var tutorialSettingsMock: MockTutorialSettings!
    private var contextualOnboardingLogicMock: ContextualOnboardingLogicMock!
    private var onboardingPixelReporter: OnboardingPixelReporterMock!

    let mockWebsiteDataManager = MockWebsiteDataManager()
    let keyValueStore: ThrowingKeyValueStoring = MockKeyValueFileStore()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let db = CoreDataDatabase.bookmarksMock
        let bookmarkDatabaseCleaner = BookmarkDatabaseCleaner(bookmarkDatabase: db, errorEvents: nil)
        let dataProviders = SyncDataProviders(
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            bookmarksDatabase: db,
            secureVaultFactory: AutofillSecureVaultFactory,
            secureVaultErrorReporter: SecureVaultReporter(),
            keyValueStore: keyValueStore,
            settingHandlers: [],
            favoritesDisplayModeStorage: MockFavoritesDisplayModeStoring(),
            syncErrorHandler: SyncErrorHandler(),
            faviconStoring: MockFaviconStore(),
            tld: TLD(),
            featureFlagger: MockFeatureFlagger()
        )

        let homePageConfiguration = HomePageConfiguration(remoteMessagingStore: MockRemoteMessagingStore(),
                                                          subscriptionDataReporter: MockSubscriptionDataReporter(),
                                                          isStillOnboarding: { false },
                                                          promoGate: ActivationPromoGate(),
                                                          promptExposureReporter: MockPromptExposureReporter())
        let tabsModel = TabsModel(desktop: true)
        tutorialSettingsMock = MockTutorialSettings(hasSeenOnboarding: false)
        contextualOnboardingLogicMock = ContextualOnboardingLogicMock()
        let historyManager = MockHistoryManager()
        let syncService = MockDDGSyncing(authState: .active, isSyncInProgress: false)
        let syncAutoRestoreHandler = MockSyncAutoRestoreHandler()
        let featureFlagger = MockFeatureFlagger()
        let aiChatSettings = MockAIChatSettingsProvider()
        let freemiumPIRDebugSettings = FreemiumPIRDebugSettings(keyValueStore: keyValueStore)
        let freemiumDBPUserDefaults = try XCTUnwrap(UserDefaults(suiteName: "OnboardingDaxFavouritesTests.\(UUID().uuidString)"))
        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(
            userDefaults: freemiumDBPUserDefaults,
            isUserAuthenticated: { false },
            isFreemiumEnabled: { false }
        )
        let fireproofing = MockFireproofing()
        let textZoomCoordinatorProvider = MockTextZoomCoordinatorProvider()
        let subscriptionDataReporter = MockSubscriptionDataReporter()
        let onboardingPixelReporter = OnboardingPixelReporterMock()
        self.onboardingPixelReporter = onboardingPixelReporter
        let tabsPersistence = TabsModelPersistence(normalStore: keyValueStore, fireStore: MockKeyValueFileStore(), legacyStore: MockKeyValueStore())
        let variantManager = MockVariantManager()
        let daxDialogsFactory = ContextualDaxDialogFactory(contextualOnboardingLogic: contextualOnboardingLogicMock,
                                                                      contextualOnboardingPixelReporter: onboardingPixelReporter)
        let contextualOnboardingPresenter = ContextualOnboardingPresenter(variantManager: variantManager, daxDialogsFactory: daxDialogsFactory)
        let mockConfigManager = MockPrivacyConfigurationManager()

        let mockScriptDependencies = DefaultScriptSourceProvider.Dependencies(appSettings: AppSettingsMock(),
                                                                              sync: MockDDGSyncing(),
                                                                              privacyConfigurationManager: mockConfigManager,
                                                                              contentBlockingManager: ContentBlockerRulesManagerMock(),
                                                                              fireproofing: fireproofing,
                                                                              contentScopeExperimentsManager: MockContentScopeExperimentManager(),
                                                                              internalUserDecider: MockInternalUserDecider(),
                                                                              syncErrorHandler: CapturingAdapterErrorHandler(),
                                                                              webExtensionAvailability: nil,
                                                                              aiChatBonusOffer: AIChatBonusOfferDependencies(handler: MockAIChatBonusHandling(), messageLog: AIChatBonusMessageLog()),
                                                                              segmentSkipPrefixList: SegmentSkipPrefixListManager(directory: FileManager.default.temporaryDirectory,
                                                                                                                                  keyValueStore: InMemoryThrowingKeyValueStore(),
                                                                                                                                  isEnabled: { false }))

        let fireModel = TabsModel(tabs: [], desktop: false, mode: .fire)
        let modelProvider = TabsModelProvider(normalTabsModel: tabsModel, fireModeTabsModel: fireModel, persistence: tabsPersistence)
        let tabManager = TabManager(tabsModelProvider: modelProvider,
                                    previewsSource: MockTabPreviewsSource(),
                                    interactionStateSource: nil,
                                    privacyConfigurationManager: mockConfigManager,
                                    bookmarksDatabase: db,
                                    historyManager: historyManager,
                                    syncService: syncService,
                                    userScriptsDependencies: mockScriptDependencies,
                                    contentBlockingAssetsPublisher: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>().eraseToAnyPublisher(),
                                    subscriptionDataReporter: subscriptionDataReporter,
                                    contextualOnboardingPresenter: contextualOnboardingPresenter,
                                    contextualOnboardingLogic: contextualOnboardingLogicMock,
                                    onboardingPixelReporter: onboardingPixelReporter,
                                    featureFlagger: featureFlagger,
                                    contentScopeExperimentManager: MockContentScopeExperimentManager(),
                                    appSettings: AppDependencyProvider.shared.appSettings,
                                    textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                                    autoconsentManagementProvider: MockAutoconsentManagementProvider(),
                                    websiteDataManager: mockWebsiteDataManager,
                                    fireproofing: fireproofing,
                                    favicons: Favicons(),
                                    maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager(),
                                    maliciousSiteProtectionPreferencesManager: MockMaliciousSiteProtectionPreferencesManager(),
                                    featureDiscovery: DefaultFeatureDiscovery(wasUsedBeforeStorage: UserDefaults.standard),
                                    keyValueStore: MockKeyValueFileStore(),
                                    daxDialogsManager: MockDaxDialogsManager(),
                                    aiChatSettings: aiChatSettings,
                                    productSurfaceTelemetry: MockProductSurfaceTelemetry(),
                                    privacyStats: MockPrivacyStats(),
                                    voiceSearchHelper: MockVoiceSearchHelper(),
                                    launchSourceManager: MockLaunchSourceManager(),
                                    darkReaderFeatureSettings: MockDarkReaderFeatureSettings(),
                                    usageContextProvider: UsageContextProvider(),
                                    adBlockingAvailability: StubAdBlockingAvailability(),
                                    eventHub: StubEventHub()
        )
        let fireExecutor = FireExecutor(tabManager: tabManager,
                                        websiteDataManager: mockWebsiteDataManager,
                                        daxDialogsManager: MockDaxDialogsManager(),
                                        syncService: syncService,
                                        bookmarksDatabaseCleaner: bookmarkDatabaseCleaner,
                                        fireproofing: fireproofing,
                                        favicons: Favicons(),
                                        textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                                        autoconsentManagementProvider: MockAutoconsentManagementProvider(),
                                        historyManager: historyManager,
                                        featureFlagger: featureFlagger,
                                        privacyConfigurationManager: mockConfigManager,
                                        appSettings: AppSettingsMock(),
                                        sitePermissionsStore: tabManager.sitePermissionsStore,
                                        aiChatSyncCleaner: MockAIChatSyncCleaning())
        makeHost = { homePageConfiguration in
            MainViewController(
                privacyConfigurationManager: mockConfigManager,
                bookmarksDatabase: db,
                historyManager: historyManager,
                homePageConfiguration: homePageConfiguration,
                syncService: syncService,
                syncDataProviders: dataProviders,
                userScriptsDependencies: mockScriptDependencies,
                contentBlockingAssetsPublisher: PassthroughSubject<ContentBlockingUpdating.NewContent, Never>().eraseToAnyPublisher(),
                appSettings: AppSettingsMock(),
                previewsSource: MockTabPreviewsSource(),
                tabManager: tabManager,
                downloadManager: DownloadManager(),
                syncPausedStateManager: CapturingSyncPausedStateManager(),
                subscriptionDataReporter: subscriptionDataReporter,
                contextualOnboardingLogic: self.contextualOnboardingLogicMock,
                contextualOnboardingPixelReporter: onboardingPixelReporter,
                tutorialSettings: self.tutorialSettingsMock,
                subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock.enabled,
                voiceSearchHelper: MockVoiceSearchHelper(isSpeechRecognizerAvailable: true, voiceSearchEnabled: true),
                featureFlagger: featureFlagger,
                idleReturnEligibilityManager: MockIdleReturnEligibilityManagerForMainVC(),
                afterInactivityOptionAdapter: AfterInactivityOptionAdapter(initialOption: .lastUsedTab, keyValueStore: self.keyValueStore),
                lastTabShortcutAdapter: LastTabShortcutAdapter(keyValueStore: self.keyValueStore),
                syncAutoRestoreHandler: syncAutoRestoreHandler,
                syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false }),
                contentScopeExperimentsManager: MockContentScopeExperimentManager(),
                fireproofing: fireproofing,
                favicons: Favicons(),
                textZoomCoordinatorProvider: textZoomCoordinatorProvider,
                websiteDataManager: self.mockWebsiteDataManager,
                maliciousSiteProtectionPreferencesManager: MockMaliciousSiteProtectionPreferencesManager(),
                aiChatSettings: aiChatSettings,
                aiChatAddressBarExperience: AIChatAddressBarExperience(aiChatSettings: aiChatSettings),
                themeManager: MockThemeManager(),
                keyValueStore: self.keyValueStore,
                customConfigurationURLProvider: MockCustomURLProvider(),
                systemSettingsPiPTutorialManager: MockSystemSettingsPiPTutorialManager(),
                daxDialogsManager: MockDaxDialogsManager(),
                dbpIOSPublicInterface: nil,
                freemiumPIREligibilityChecker: DefaultFreemiumPIREligibilityChecker(
                    featureFlagger: featureFlagger,
                    runPrerequisitesDelegate: nil,
                    subscriptionManager: SubscriptionManagerMock(),
                    freemiumPIRDebugSettings: freemiumPIRDebugSettings
                ),
                freemiumPIRDebugSettings: freemiumPIRDebugSettings,
                freemiumDBPUserStateManager: freemiumDBPUserStateManager,
                profileStateManager: DefaultDBPProfileStateManager(keyValueStore: freemiumDBPUserDefaults),
                launchSourceManager: LaunchSourceManager(),
                winBackOfferVisibilityManager: MockWinBackOfferVisibilityManager(),
                mobileCustomization: MobileCustomization(keyValueStore: MockThrowingKeyValueStore()),
                remoteMessagingActionHandler: MockRemoteMessagingActionHandler(),
                remoteMessagingImageLoader: MockRemoteMessagingImageLoader(),
                remoteMessagingPixelReporter: MockRemoteMessagingPixelReporter(),
                productSurfaceTelemetry: MockProductSurfaceTelemetry(),
                fireExecutor: fireExecutor,
                remoteMessagingDebugHandler: MockRemoteMessagingDebugHandler(),
                privacyStats: MockPrivacyStats(),
                whatsNewRepository: MockWhatsNewMessageRepository(scheduledRemoteMessage: nil),
                darkReaderFeatureSettings: MockDarkReaderFeatureSettings(),
                onboardingManager: OnboardingManagerMock(),
                usageContextProvider: UsageContextProvider(),
                promptExposureReporter: MockPromptExposureReporter(),
                wideEvent: WideEventMock(),
                subscriptionExpirationReminderScheduler: MockSubscriptionExpirationReminderSchedulerForMainVC()
            )
        }
        sut = makeHost(homePageConfiguration)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        window.rootViewController?.present(sut, animated: false, completion: nil)
    }

    override func tearDownWithError() throws {
        UserDefaults.app.removeObject(forKey: FireModeCapability.isFireModeEnabledKey)
        sut = nil
        makeHost = nil
        try super.tearDownWithError()
    }

    func testTabManagerUsageIsRecordedOnceOnPresentationAndNeverDuringPreview() async throws {
        let telemetry = try XCTUnwrap(sut.productSurfaceTelemetry as? MockProductSurfaceTelemetry)
        let prepared = await sut.makeTabSwitcher()
        let switcher = try XCTUnwrap(prepared)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = sut
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        window.addSubview(switcher.view)
        switcher.prepareForPresentation(centerCurrentTab: true)
        switcher.view.removeFromSuperview()
        XCTAssertEqual(telemetry.tabManagerUsedCallCount, 0)

        sut.presentTabSwitcher(switcher)
        let presented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in telemetry.tabManagerUsedCallCount == 1 }, object: nil)
        await fulfillment(of: [presented], timeout: 5)
        XCTAssertEqual(telemetry.tabManagerUsedCallCount, 1)
        XCTAssertIdentical(sut.tabSwitcherController, switcher)
        await withCheckedContinuation { continuation in
            switcher.dismiss(animated: false) { continuation.resume() }
        }
        XCTAssertNil(sut.tabSwitcherController)
    }

    func testWhenIPadInitialLayoutHasRemoteMessageThenSuggestionsStayHiddenWhileUnfocused() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let configuration = HomePageConfiguration(
            remoteMessagingStore: ActivationRemoteMessagingStore(message: makeRemoteMessage(id: "message")),
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: ActivationPromoGate(),
            promptExposureReporter: MockPromptExposureReporter()
        )
        configuration.prepareForNTP(openedAfterIdle: false)
        XCTAssertFalse(configuration.homeMessages.isEmpty)
        let host = makeHost(configuration)

        host.loadViewIfNeeded()

        XCTAssertTrue(AppWidthObserver.shared.isLargeWidth)
        XCTAssertTrue(try XCTUnwrap(host.suggestionTrayController).canShow(for: .favorites))
        XCTAssertFalse(host.omniBar.isTextFieldEditing)
        XCTAssertFalse(host.omniBar.isInputFirstResponder)
        XCTAssertTrue(host.viewCoordinator.suggestionTrayContainer.isHidden)
    }

    func testWhenIPadAddressBarWillBeginEditingThenSuggestionsShowBeforeFocus() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let configuration = HomePageConfiguration(
            remoteMessagingStore: ActivationRemoteMessagingStore(message: makeRemoteMessage(id: "message")),
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: ActivationPromoGate(),
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        host.tabManager.currentTabsModel.currentTab?.link = Link(title: nil, url: websiteURL)
        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        host.hideSuggestionTray()

        host.onTextFieldWillBeginEditing(host.omniBar.barView, tapped: false)

        XCTAssertFalse(host.omniBar.isTextFieldEditing)
        XCTAssertFalse(host.omniBar.isInputFirstResponder)
        XCTAssertFalse(host.viewCoordinator.suggestionTrayContainer.isHidden)
    }

    func testWhenIPadAutocompleteIsSuspendedThenPlusButtonRefreshesSuggestions() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        let tray = makeSuggestionTraySpy(for: sut, websiteURL: websiteURL)
        tray.showsAutocompleteSuggestions = true
        sut.suggestionTrayController = tray
        sut.viewCoordinator.suggestionTrayContainer.isHidden = false
        XCTAssertFalse(sut.omniBar.isTextFieldEditing)
        switch sut.onEditingEnd() {
        case .suspended:
            break
        case .dismissed:
            XCTFail("Visible autocomplete should keep the editing session suspended")
        }
        let query = "weather tomorrow"

        sut.autocomplete(pressedPlusButtonForSuggestion: .phrase(phrase: query))

        XCTAssertEqual(sut.omniBar.text, query)
        XCTAssertFalse(sut.omniBar.isTextFieldEditing)
        XCTAssertTrue(tray.eligibilityRequests.contains(.autocomplete(query: query)))
    }

    func testKeyboardClearanceChangesScrollContentWithoutShrinkingTheRestingViewport() throws {
        let host = try XCTUnwrap(sut)
        host.newTab(allowingKeyboard: false)
        let page = try XCTUnwrap(host.newTabPageViewController as? NewTabPageViewController)
        let viewport = page.view.bounds
        for keyboardInset: CGFloat in [0, 350, 500, 200, 0] {
            page.setKeyboardContentInset(keyboardInset, restingBottomInset: 100)
            page.view.layoutIfNeeded()

            XCTAssertEqual(page.additionalSafeAreaInsets.bottom, 100)
            XCTAssertEqual(page.scrollContentBottomInset, max(0, keyboardInset - 100))
            XCTAssertEqual(page.view.bounds, viewport)
        }
        page.setKeyboardContentInset(350, restingBottomInset: 100)
        page.dismiss()
        XCTAssertEqual(page.scrollContentBottomInset, 0, "A retained page must not restore stale keyboard clearance after a tab switch")
    }

    func testWhenSuggestionTrayActivatesThenRemoteMessageIsPreparedBeforeEligibility() throws {
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        let message = RemoteMessageModel(
            id: "message",
            surfaces: .newTabPage,
            content: .small(titleText: "Title", descriptionText: "Description"),
            matchingRules: [],
            exclusionRules: [],
            isMetricsEnabled: false
        )
        let coordinatedStore = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let coordinatedConfiguration = HomePageConfiguration(
            remoteMessagingStore: coordinatedStore,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        XCTAssertTrue(coordinatedConfiguration.homeMessages.isEmpty)
        XCTAssertTrue(coordinatedStore.fetchedTriggerFilters.isEmpty)
        let coordinatedHost = makeHost(coordinatedConfiguration)
        let coordinatedTray = makeSuggestionTraySpy(for: coordinatedHost, websiteURL: websiteURL)
        var filtersAtEligibility: [TriggerFilter] = []
        var messagesAtEligibility: [HomeMessage] = []
        var acquiredMessageIDsAtEligibility: [String] = []
        coordinatedTray.onEligibilityCheck = {
            filtersAtEligibility = coordinatedStore.fetchedTriggerFilters
            messagesAtEligibility = coordinatedConfiguration.homeMessages
            acquiredMessageIDsAtEligibility = gate.acquiredMessageIDs
        }
        coordinatedHost.suggestionTrayController = coordinatedTray

        coordinatedHost.onTextFieldWillBeginEditing(coordinatedHost.viewCoordinator.omniBar.barView, tapped: false)

        let expectedMessages = [HomeMessage.remoteMessage(remoteMessage: message)]
        XCTAssertEqual(coordinatedTray.eligibilityRequests, [.favorites])
        XCTAssertEqual(filtersAtEligibility, [.noTrigger])
        XCTAssertEqual(messagesAtEligibility, expectedMessages)
        XCTAssertEqual(acquiredMessageIDsAtEligibility, [message.id])
        XCTAssertEqual(coordinatedStore.fetchedTriggerFilters, [.noTrigger])
        XCTAssertEqual(coordinatedConfiguration.homeMessages, expectedMessages)
        XCTAssertEqual(gate.acquiredMessageIDs, [message.id])
    }

    func testWhenFireNTPAttachesOrReachesForegroundReadyThenItDoesNotAcquireRemoteMessage() {
        enableFireModeForTest()
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)
        host.tabManager.setBrowsingMode(.fire, source: .tabSelection)
        host.tabManager.addHomeTab()

        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        host.prepareHomePageMessagesForForegroundIfNeeded()

        XCTAssertTrue(store.fetchedTriggerFilters.isEmpty)
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertNil(gate.owner)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    func testWhenFireConditionalHostActivatesThenItDoesNotAcquireRemoteMessage() throws {
        enableFireModeForTest()
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)
        host.tabManager.setBrowsingMode(.fire, source: .tabSelection)
        host.tabManager.addHomeTab()
        host.suggestionTrayController = makeSuggestionTraySpy(for: host, websiteURL: websiteURL)

        host.onTextFieldWillBeginEditing(host.viewCoordinator.omniBar.barView, tapped: false)

        XCTAssertTrue(store.fetchedTriggerFilters.isEmpty)
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertNil(gate.owner)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    func testWhenOwnedRemoteMessageEntersFireNTPThenItKeepsTheExistingOwner() {
        enableFireModeForTest()
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)

        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        let context = configuration.presentationContext(for: .remoteMessage(remoteMessage: message))
        host.tabManager.setBrowsingMode(.fire, source: .tabSelection)
        host.newTab(allowingKeyboard: false)

        XCTAssertEqual(gate.acquiredMessageIDs, [message.id])
        XCTAssertEqual(configuration.presentationContext(for: .remoteMessage(remoteMessage: message)), context)
        XCTAssertEqual(configuration.homeMessages, [.remoteMessage(remoteMessage: message)])
    }

    func testWhenNormalRestoredNTPReachesForegroundReadyThenItAcquiresRemoteMessage() {
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            isRMFAdmissionEnabled: false,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)

        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        configuration.handleAppForegrounded()
        host.prepareHomePageMessagesForForegroundIfNeeded()

        XCTAssertEqual(store.fetchedTriggerFilters, [.noTrigger])
        XCTAssertEqual(gate.acquiredMessageIDs, [message.id])
        XCTAssertEqual(configuration.homeMessages, [.remoteMessage(remoteMessage: message)])
    }

    func testWhenRestoredWebsiteReachesForegroundReadyThenItDoesNotAcquireRemoteMessage() throws {
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            isRMFAdmissionEnabled: false,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)

        host.tabManager.currentTabsModel.currentTab?.link = Link(title: nil, url: websiteURL)
        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        host.newTabPageViewController = nil
        configuration.handleAppForegrounded()
        host.prepareHomePageMessagesForForegroundIfNeeded()

        XCTAssertTrue(store.fetchedTriggerFilters.isEmpty)
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertNil(gate.owner)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    func testWhenUnifiedInputConditionalHostIsInactiveThenFireModeRefreshDoesNotAcquireRemoteMessage() {
        let message = makeRemoteMessage(id: "message")
        let store = ActivationRemoteMessagingStore(message: message)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let mainHost = makeHost(configuration)
        let conditionalHost = UnifiedInputContentContainerViewController(
            switchBarHandler: InactiveConditionalHostSwitchBarHandler()
        )
        conditionalHost.suggestionTrayDependencies = mainHost.suggestionTrayDependencies

        conditionalHost.refreshFireMode(fireMode: false)

        XCTAssertTrue(store.fetchedTriggerFilters.isEmpty)
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertNil(gate.owner)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    func testWhenConditionalHostHasRawIdleWithoutHatchThenItUsesNoTriggerPolicy() throws {
        let websiteURL = try XCTUnwrap(URL(string: "https://example.com"))
        let afterIdleMessage = makeRemoteMessage(id: "after-idle")
        let store = ActivationRemoteMessagingStore(afterIdleMessage: afterIdleMessage)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)
        host.tabManager.currentTabsModel.currentTab?.openedAfterIdle = true
        host.suggestionTrayController = makeSuggestionTraySpy(for: host, websiteURL: websiteURL)

        host.onTextFieldWillBeginEditing(host.viewCoordinator.omniBar.barView, tapped: false)

        XCTAssertEqual(store.fetchedTriggerFilters, [.noTrigger])
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    func testWhenForegroundNTPHasRawIdleWithoutHatchThenItUsesNoTriggerPolicy() {
        let afterIdleMessage = makeRemoteMessage(id: "after-idle")
        let store = ActivationRemoteMessagingStore(afterIdleMessage: afterIdleMessage)
        let gate = ActivationPromoGate()
        let configuration = HomePageConfiguration(
            remoteMessagingStore: store,
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            isStillOnboarding: { false },
            promoGate: gate,
            isRMFAdmissionEnabled: false,
            promptExposureReporter: MockPromptExposureReporter()
        )
        let host = makeHost(configuration)

        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        configuration.handleAppForegrounded()
        host.tabManager.currentTabsModel.currentTab?.openedAfterIdle = true
        host.prepareHomePageMessagesForForegroundIfNeeded()

        XCTAssertEqual(store.fetchedTriggerFilters, [.noTrigger])
        XCTAssertTrue(gate.acquiredMessageIDs.isEmpty)
        XCTAssertTrue(configuration.homeMessages.isEmpty)
    }

    private func makeRemoteMessage(id: String) -> RemoteMessageModel {
        RemoteMessageModel(
            id: id,
            surfaces: .newTabPage,
            content: .small(titleText: "Title", descriptionText: "Description"),
            matchingRules: [],
            exclusionRules: [],
            isMetricsEnabled: false
        )
    }

    private func enableFireModeForTest() {
        UserDefaults.app.set(true, forKey: FireModeCapability.isFireModeEnabledKey)
    }

    private func makeSuggestionTraySpy(for host: MainViewController, websiteURL: URL) -> SuggestionTrayEligibilitySpy {
        host.tabManager.currentTabsModel.currentTab?.link = Link(title: nil, url: websiteURL)
        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        host.newTabPageViewController = nil
        let dependencies = host.suggestionTrayDependencies
        let tray = SuggestionTrayEligibilitySpy(
            favoritesViewModel: dependencies.favoritesViewModel,
            bookmarksDatabase: dependencies.bookmarksDatabase,
            historyManager: dependencies.historyManager,
            tabsModelProvider: dependencies.tabsModelProvider,
            featureFlagger: dependencies.featureFlagger,
            appSettings: dependencies.appSettings,
            aiChatSettings: dependencies.aiChatSettings,
            featureDiscovery: dependencies.featureDiscovery,
            newTabPageDependencies: dependencies.newTabPageDependencies,
            productSurfaceTelemetry: dependencies.productSurfaceTelemetry,
            hideBorder: false
        )
        _ = tray.view
        return tray
    }

    func testWhenMarkOnboardingSeenIsCalled_ThenSetHasSeenOnboardingTrue() {
        // GIVEN
        tutorialSettingsMock.hasSeenOnboarding = false

        // WHEN
        sut.markOnboardingSeen()

        // THEN
        XCTAssertTrue(tutorialSettingsMock.hasSeenOnboarding)
    }

    func testWhenHasSeenOnboardingIntroIsCalled_AndHasSeenOnboardingSettingIsTrue_ThenReturnFalse() throws {
        // GIVEN
        sut.markOnboardingSeen()

        // WHEN
        let result = sut.needsToShowOnboardingIntro()

        // THEN
        XCTAssertFalse(result)
    }

    func testWhenHasSeenOnboardingIntroIsCalled_AndHasSeenOnboardingIsFalse_ThenReturnTrue() throws {
        // GIVEN
        tutorialSettingsMock.hasSeenOnboarding = false

        // WHEN
        let result = sut.needsToShowOnboardingIntro()

        // THEN
        XCTAssertTrue(result)
    }

    func testMarkingDownloadsSeenKeepsTheToolbarTipDotUntilThePageChanges() throws {
        let host = makeHost(sut.homePageConfiguration)
        let featureFlagger = try XCTUnwrap(host.featureFlagger as? MockFeatureFlagger)
        featureFlagger.enabledFeatureFlags = [.hideToolbarsMenuItem]
        let url = try XCTUnwrap(URL(string: "https://example.com/archive.zip"))
        let response = URLResponse(url: url, mimeType: "application/zip", expectedContentLength: 1, textEncodingName: nil)
        _ = try XCTUnwrap(host.downloadManager.makeDownload(response: response, temporary: false))
        let page = try XCTUnwrap(URL(string: "about:blank"))
        host.tabManager.currentTabsModel.currentTab?.link = Link(title: nil, url: page)
        host.loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: false)
        let tab = try XCTUnwrap(host.currentTab)
        let button = host.viewCoordinator.menuToolbarButton
        let unreadDownloadIcon = try XCTUnwrap(button.configuration?.image)

        tab.toolbarMenuTipDidPresent()
        host.downloadManager.markAllDownloadsSeen()
        XCTAssertEqual(button.configuration?.image, unreadDownloadIcon)

        tab.webView(tab.webView, didStartProvisionalNavigation: nil)
        XCTAssertNotEqual(button.configuration?.image, unreadDownloadIcon)
    }

    func testToolbarTipsWaitForLinearAndContextualOnboardingToFinish() throws {
        let daxDialogs = try XCTUnwrap(sut.daxDialogsManager as? MockDaxDialogsManager)
        daxDialogs.hasSeenOnboarding = true
        XCTAssertFalse(sut.hasCompletedBrowserOnboarding)

        daxDialogs.hasSeenOnboarding = false
        sut.markOnboardingSeen()
        XCTAssertFalse(sut.hasCompletedBrowserOnboarding)

        daxDialogs.hasSeenOnboarding = true
        XCTAssertTrue(sut.hasCompletedBrowserOnboarding)
    }

    func testWhenAddFavouriteIsCalled_ThenItShouldEnableAddFavouriteFlowOnContextualOnboardingLogic() {
        // GIVEN
        contextualOnboardingLogicMock.canStartFavoriteFlow = true
        XCTAssertFalse(contextualOnboardingLogicMock.didCallEnableAddFavoriteFlow)

        // WHEN
        sut.startAddFavoriteFlow()

        // THEN
        XCTAssertTrue(contextualOnboardingLogicMock.didCallEnableAddFavoriteFlow)
    }

    // MARK: - iPad tab bar Fire button

    func testWhenDuckAIFireOnboardingIsRunningThenTabsBarFireTapShowsOnboardingFireConfirmation() {
        for state in [DuckAIFireOnboardingState.awaitingFirstResponse, .active] {
            sut.duckAIFireOnboardingFlow.state = state

            XCTAssertTrue(sut.tabsBarDidPressFireButton(TabsBarViewController.create()))
        }
        XCTAssertTrue(onboardingPixelReporter.didCallMeasureDuckAIFireButtonCTAAction)
    }

    func testWhenDuckAIFireOnboardingIsNotRunningThenTabsBarKeepsItsOwnFireConfirmation() {
        for state in [DuckAIFireOnboardingState.idle, .completed] {
            sut.duckAIFireOnboardingFlow.state = state

            XCTAssertFalse(sut.tabsBarDidPressFireButton(TabsBarViewController.create()))
        }
        XCTAssertFalse(onboardingPixelReporter.didCallMeasureDuckAIFireButtonCTAAction)
    }

    func testWhenTabsBarIsVisibleThenFireConfirmationAnchorsToTabsBarFireButton() {
        let tabsBar = TabsBarViewController.create()
        sut.tabsBarController = tabsBar
        sut.viewCoordinator.tabBarContainer.isHidden = false

        XCTAssertTrue(sut.fireConfirmationSource() === tabsBar.fireButton)
    }

    func testWhenTabsBarIsHiddenThenFireConfirmationDoesNotAnchorToTabsBarFireButton() {
        let tabsBar = TabsBarViewController.create()
        sut.tabsBarController = tabsBar
        sut.viewCoordinator.tabBarContainer.isHidden = true

        XCTAssertFalse(sut.fireConfirmationSource() === tabsBar.fireButton)
    }
}

@MainActor
private final class SuggestionTrayEligibilitySpy: SuggestionTrayViewController {
    private(set) var eligibilityRequests: [SuggestionType] = []
    var onEligibilityCheck: (() -> Void)?
    var showsAutocompleteSuggestions = false

    override var isShowingAutocompleteSuggestions: Bool {
        showsAutocompleteSuggestions
    }

    override func canShow(for type: SuggestionType, animated: Bool = true) -> Bool {
        eligibilityRequests.append(type)
        onEligibilityCheck?()
        return false
    }
}

@MainActor
private final class ActivationPromoGate: PromoGating {
    private let arbiter = PromoQueueLeaseArbiter()
    private let cooldownPolicy = MockPromoQueueCooldownPolicy()
    private(set) var acquiredMessageIDs: [String] = []

    var owner: PromoQueueLeaseOwnerSnapshot? {
        arbiter.snapshot.owner
    }

    func tryAcquireRemoteMessageLease(for messageID: String) -> PromoQueueRemoteMessageLease? {
        acquiredMessageIDs.append(messageID)
        guard case .acquired(let lease) = arbiter.acquireRemoteMessageLease(for: messageID) else {
            return nil
        }
        return PromoQueueRemoteMessageLease(arbiterLease: lease, cooldownPolicy: cooldownPolicy)
    }
}

private final class ActivationRemoteMessagingStore: RemoteMessagingStoring {
    let afterIdleMessage: RemoteMessageModel?
    let noTriggerMessage: RemoteMessageModel?
    private(set) var fetchedTriggerFilters: [TriggerFilter] = []

    init(message: RemoteMessageModel) {
        afterIdleMessage = nil
        noTriggerMessage = message
    }

    init(afterIdleMessage: RemoteMessageModel) {
        self.afterIdleMessage = afterIdleMessage
        noTriggerMessage = nil
    }

    func resetFetches() {
        fetchedTriggerFilters.removeAll()
    }

    func saveProcessedResult(_ processorResult: RemoteMessagingConfigProcessor.ProcessorResult) async {}
    func fetchRemoteMessagingConfig() -> RemoteMessagingConfig? { nil }

    func fetchScheduledRemoteMessage(surfaces: RemoteMessageSurfaceType, triggerFilter: TriggerFilter) -> RemoteMessageModel? {
        fetchedTriggerFilters.append(triggerFilter)
        switch triggerFilter {
        case .specific(.afterIdle):
            return afterIdleMessage
        case .noTrigger:
            return noTriggerMessage
        case .any:
            return afterIdleMessage ?? noTriggerMessage
        }
    }

    func hasShownRemoteMessage(withID id: String) -> Bool { false }
    func fetchShownRemoteMessageIDs() -> [String] { [] }
    func dismissRemoteMessage(withID id: String) async {}
    func fetchDismissedRemoteMessageIDs() -> [String] { [] }
    func updateRemoteMessage(withID id: String, asShown shown: Bool) async {}
    func recordRemoteMessageImpression(withID id: String) async -> RemoteMessageImpressionResult { .notRecorded }
    func resetRemoteMessages() async {}
}

private final class InactiveConditionalHostSwitchBarHandler: SwitchBarHandling {
    var currentText = ""
    var currentToggleState = TextEntryMode.search
    var isVoiceSearchEnabled = false
    var hasUserInteractedWithText = false
    var isCurrentTextValidURL = false
    var buttonState = SwitchBarButtonState.noButtons
    var isTopBarPosition = true
    var isToggleEnabled = true
    var isFireTab = false
    var isUsingExpandedBottomBarHeight = false
    var isUsingFadeOutAnimation = false
    var shouldDisableAutocorrectOnEmpty = false
    var hidesVoiceButton = false
    var hasSubmittedPrompt = false
    var modeParameters: [String: String] = [:]

    var hasSubmittedPromptPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var currentTextPublisher: AnyPublisher<String, Never> { Empty().eraseToAnyPublisher() }
    var toggleStatePublisher: AnyPublisher<TextEntryMode, Never> { Empty().eraseToAnyPublisher() }
    var textSubmissionPublisher: AnyPublisher<(text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger), Never> { Empty().eraseToAnyPublisher() }
    var microphoneButtonTappedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var clearButtonTappedPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    var hasUserInteractedWithTextPublisher: AnyPublisher<Bool, Never> { Empty().eraseToAnyPublisher() }
    var isCurrentTextValidURLPublisher: AnyPublisher<Bool, Never> { Empty().eraseToAnyPublisher() }
    var currentButtonStatePublisher: AnyPublisher<SwitchBarButtonState, Never> { Empty().eraseToAnyPublisher() }

    func updateCurrentText(_ text: String) {}
    func submitText(_ text: String) {}
    func setToggleState(_ state: TextEntryMode) {}
    func clearText() {}
    func microphoneButtonTapped() {}
    func markUserInteraction() {}
    func clearButtonTapped() {}
    func updateBarPosition(isTop: Bool) {}
}
