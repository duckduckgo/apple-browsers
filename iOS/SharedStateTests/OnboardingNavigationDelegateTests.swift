//
//  OnboardingNavigationDelegateTests.swift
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
import History
import BrowserServicesKit
import RemoteMessaging
import DataBrokerProtection_iOS
import RemoteMessagingTestsUtils
@testable import Configuration
import Combine
@_spi(Testing) import Subscription
import Common
@testable import DuckDuckGo
@testable import Core
import PrivacyConfig
import AIChat

// swiftlint:disable force_try

private final class MockIdleReturnEligibilityManager: IdleReturnEligibilityManaging {
    func isFeatureAvailable() -> Bool { false }
    func isEligibleForNTPAfterIdle() -> Bool { false }
    func effectiveAfterInactivityOption() -> AfterInactivityOption { .lastUsedTab }
    func idleThresholdSeconds() -> Int { 60 }
    func ntpAfterIdleState() -> NTPAfterIdleState { .notEligible }
}

final class OnboardingNavigationDelegateTests: XCTestCase {

    var mainVC: MainViewController!
    var onboardingPixelReporter: OnboardingPixelReporterMock!
    let keyValueStore: ThrowingKeyValueStoring = try! MockKeyValueFileStore()

    override func setUpWithError() throws {
        throw XCTSkip("Potentially flaky")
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
            tld: TLD()
        )
        let freemiumPIRDebugSettings = FreemiumPIRDebugSettings(keyValueStore: keyValueStore)
        let freemiumDBPUserDefaults = try XCTUnwrap(UserDefaults(suiteName: "OnboardingNavigationDelegateTests.\(UUID().uuidString)"))
        let freemiumDBPUserStateManager = DefaultFreemiumDBPUserStateManager(
            userDefaults: freemiumDBPUserDefaults,
            isUserAuthenticated: { false },
            isFreemiumEnabled: { false }
        )
        let profileStateManager = DefaultDBPProfileStateManager(keyValueStore: freemiumDBPUserDefaults)
        
        let remoteMessagingClient = RemoteMessagingClient(
            bookmarksDatabase: db,
            appSettings: AppSettingsMock(),
            internalUserDecider: MockInternalUserDecider(),
            configurationStore: MockConfigurationStoring(),
            database: db,
            errorEvents: nil,
            remoteMessagingAvailabilityProvider: MockRemoteMessagingAvailabilityProviding(),
            remoteMessagingSurfacesProvider: DefaultRemoteMessagingSurfacesProvider(),
            duckPlayerStorage: MockDuckPlayerStorage(),
            configurationURLProvider: MockConfigurationURLProvider(),
            winBackOfferService: .mocked,
            freemiumPIREligibilityChecker: DefaultFreemiumPIREligibilityChecker(
                featureFlagger: MockFeatureFlagger(),
                runPrerequisitesDelegate: nil,
                subscriptionManager: SubscriptionManagerMock(),
                freemiumPIRDebugSettings: freemiumPIRDebugSettings
            ),
            freemiumDBPUserStateManager: freemiumDBPUserStateManager,
            profileStateManager: profileStateManager,
            idleReturnEligibilityManager: MockIdleReturnEligibilityManager(),
            aiChatBonusStateProvider: MockAIChatBonusStateProvider(),
            featureUsageProvider: StubFeatureUsageProvider()
        )
        let homePageConfiguration = HomePageConfiguration(remoteMessagingStore: MockRemoteMessagingStore(), subscriptionDataReporter: MockSubscriptionDataReporter())
        let tabsModel = TabsModel(desktop: true)
        onboardingPixelReporter = OnboardingPixelReporterMock()
        let tabsPersistence = try TabsModelPersistence()
        let featureFlagger = MockFeatureFlagger()
        let aiChatSettings = MockAIChatSettingsProvider()
        mainVC = MainViewController(
            bookmarksDatabase: db,
            bookmarksDatabaseCleaner: bookmarkDatabaseCleaner,
            historyManager: MockHistoryManager(historyCoordinator: MockHistoryCoordinator(), isEnabledByUser: true, historyFeatureEnabled: true),
            homePageConfiguration: homePageConfiguration,
            syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false),
            syncDataProviders: dataProviders,
            appSettings: AppSettingsMock(),
            previewsSource: MockTabPreviewsSource(),
            tabsModel: tabsModel,
            tabsPersistence: tabsPersistence,
            syncPausedStateManager: CapturingSyncPausedStateManager(),
            subscriptionDataReporter: MockSubscriptionDataReporter(),
            variantManager: MockVariantManager(),
            contextualOnboardingPresenter: ContextualOnboardingPresenterMock(),
            contextualOnboardingLogic: ContextualOnboardingLogicMock(),
            contextualOnboardingPixelReporter: onboardingPixelReporter,
            subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock.enabled,
            voiceSearchHelper: MockVoiceSearchHelper(isSpeechRecognizerAvailable: true, voiceSearchEnabled: true),
            featureFlagger: featureFlagger,
            contentScopeExperimentsManager: MockContentScopeExperimentManager(),
            fireproofing: MockFireproofing(),
            textZoomCoordinator: MockTextZoomCoordinator(),
            websiteDataManager: MockWebsiteDataManager(),
            maliciousSiteProtectionManager: MockMaliciousSiteProtectionManager(),
            maliciousSiteProtectionPreferencesManager: MockMaliciousSiteProtectionPreferencesManager(),
            aiChatSettings: aiChatSettings,
            aiChatAddressBarExperience: AIChatAddressBarExperience(featureFlagger: featureFlagger,
                                                                   aiChatSettings: aiChatSettings),
            profileStateManager: profileStateManager,
            themeManager: MockThemeManager(),
            keyValueStore: keyValueStore,
            customConfigurationURLProvider: MockCustomURLProvider()
        )
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        window.rootViewController?.present(mainVC, animated: false, completion: nil)

        let viewLoadedExpectation = expectation(description: "View is loaded")
        DispatchQueue.main.async {
            XCTAssertNotNil(self.mainVC.view, "The view should be loaded")
            viewLoadedExpectation.fulfill()
        }
        waitForExpectations(timeout: 5, handler: nil)
        mainVC.loadQueryInNewTab("try something")
    }

    override func tearDown() {
        mainVC = nil
    }

    func testSearchForQueryLoadsQueryInCurrentTab() throws {
        // GIVEN
        let query = "Some query"
        let expectedUrl = try XCTUnwrap(URL.makeSearchURL(query: query, queryContext: nil))

        // WHEN
        mainVC.searchFromOnboarding(for: query)

        // THEN
        assertExpected(queryURL: expectedUrl)
    }

    func testNavigateToURLLoadsSiteInCurrentTab() throws {
        // GIVEN
        let site = "duckduckgo.com"
        let expectedUrl = try XCTUnwrap(URL(string: site))

        // WHEN
        mainVC.navigateFromOnboarding(to: expectedUrl)

        // THEN
        assertExpected(url: expectedUrl)
    }

    func testWhenDidRequestLoadQueryIsCalledThenLoadsQueryInCurrentTab() throws {
        // GIVEN
        let query = "Some query"
        let expectedUrl = try XCTUnwrap(URL.makeSearchURL(query: query, queryContext: nil))

        // WHEN
        mainVC.tab(.fake(), didRequestLoadQuery: query)

        // THEN
        assertExpected(queryURL: expectedUrl)
    }

    func testWhenDidRequestLoadsURLIsCalledThenLoadSiteInCurrentTab() throws {
        // GIVEN
        let site = "duckduckgo.com"
        let expectedUrl = try XCTUnwrap(URL(string: site))

        // WHEN
        mainVC.tab(.fake(), didRequestLoadURL: expectedUrl)

        // THEN
        assertExpected(url: expectedUrl)
    }

    func assertExpected(queryURL: URL) {
        XCTAssertNotNil(mainVC.currentTab?.url)
        XCTAssertEqual(mainVC.currentTab?.url?.scheme, queryURL.scheme)
        XCTAssertEqual(mainVC.currentTab?.url?.host, queryURL.host)
        XCTAssertEqual(mainVC.currentTab?.url?.query, queryURL.query)
    }

    func assertExpected(url: URL) {
        XCTAssertNotNil(mainVC.currentTab?.url)
        XCTAssertEqual(mainVC.currentTab?.url, url)
    }

    // MARK: Pixel

    func testWhenPrivacyBarIconIsPressed_AndPrivacyIconIsHighlighted_ThenFireFirstTimePrivacyDashboardUsedPixel() {
        // GIVEN
        let isHighlighted = true
        XCTAssertFalse(onboardingPixelReporter.didCallMeasurePrivacyDashboardOpenedForFirstTime)

        // WHEN
        mainVC.onPrivacyIconPressed(isHighlighted: isHighlighted)

        // THEN
        XCTAssertTrue(onboardingPixelReporter.didCallMeasurePrivacyDashboardOpenedForFirstTime)
    }

    func testWhenPrivacyBarIconIsPressed_AndPrivacyIconIsNotHighlighted_ThenDoNotFireFirstTimePrivacyDashboardUsedPixel() {
        // GIVEN
        let isHighlighted = false
        XCTAssertFalse(onboardingPixelReporter.didCallMeasurePrivacyDashboardOpenedForFirstTime)

        // WHEN
        mainVC.onPrivacyIconPressed(isHighlighted: isHighlighted)

        // THEN
        XCTAssertFalse(onboardingPixelReporter.didCallMeasurePrivacyDashboardOpenedForFirstTime)
    }

}

// swiftlint:enable force_try

private struct StubFeatureUsageProvider: FeatureUsageProviding {
    var bookmarksCount = 0
    var isSyncEnabled = false
    var isSubscriber = false
    var hasUsedDuckPlayer = false
    var didActivateFreemiumPIR = false
    var hasUsedDuckAI = false
    var hasUsedPasswords: Bool? = false
    var isEmailProtectionSignedIn: Bool? = false
    var hasTappedAddToDock: Bool? = false
}
