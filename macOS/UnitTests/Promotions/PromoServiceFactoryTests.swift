//
//  PromoServiceFactoryTests.swift
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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

import Combine
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
import RemoteMessagingTestsUtils
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class PromoServiceFactoryTests: XCTestCase {

    private var dependencies: PromoDependencies!

    @MainActor
    override func setUp() {
        super.setUp()
        dependencies = makeDependencies()
    }

    override func tearDown() {
        dependencies = nil
        super.tearDown()
    }

    func testFactoryCreatesRMFPromosWithCorrectConfiguration() async {
        let ntpPromo = await PromoServiceFactory.remoteMessageNewTabPage(model: dependencies.activeRemoteMessageModel)
        let tabBarPromo = await PromoServiceFactory.remoteMessageTabBar(model: dependencies.activeRemoteMessageModel)

        for promo in [ntpPromo, tabBarPromo] {
            XCTAssertTrue(promo.triggers.isEmpty)
            XCTAssertEqual(promo.initiated, .app)
            XCTAssertEqual(promo.promoType.severity, .medium)
            XCTAssertFalse(promo.respectsGlobalCooldown)
            XCTAssertTrue(promo.setsGlobalCooldown)
            XCTAssertNotNil(promo.delegate)
        }

        XCTAssertEqual(ntpPromo.id, "remote-message-ntp")
        XCTAssertEqual(tabBarPromo.id, "remote-message-tabbar")
        XCTAssertEqual(ntpPromo.context, .newTabPage)
        XCTAssertEqual(tabBarPromo.context, .global)
    }

    func testFactoryCreatesNextStepsPromoWithCorrectConfiguration() {
        let promo = PromoServiceFactory.nextSteps

        XCTAssertEqual(promo.id, "next-steps-cards")
        XCTAssertTrue(promo.triggers.isEmpty)
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .medium)
        XCTAssertEqual(promo.context, .newTabPage)
        XCTAssertFalse(promo.respectsGlobalCooldown)
        XCTAssertTrue(promo.setsGlobalCooldown)
        XCTAssertNil(promo.delegate)
    }

    func testFactoryCreatesFreemiumDBPPromoWithCorrectConfiguration() {
        let promo = PromoServiceFactory.freemiumDBP

        XCTAssertEqual(promo.id, "freemium-dbp-ntp-banner")
        XCTAssertEqual(promo.triggers, [.newTabPageAppeared])
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .medium)
        XCTAssertEqual(promo.context, .newTabPage)
        XCTAssertTrue(promo.respectsGlobalCooldown)
        XCTAssertTrue(promo.setsGlobalCooldown)
        XCTAssertNil(promo.delegate)
    }

    func testFactoryCreatesBookmarkToolbarPromoWithCorrectConfiguration() async {
        let promo = await PromoServiceFactory.bookmarkToolbar(dependencies: dependencies)

        XCTAssertEqual(promo.id, "bookmark-toolbar")
        XCTAssertEqual(promo.triggers, [.bookmarkAdded, .bookmarksImported])
        XCTAssertEqual(promo.initiated, .user)
        XCTAssertEqual(promo.promoType.severity, .medium)
        XCTAssertNil(promo.promoType.timeoutInterval)
        XCTAssertEqual(promo.context, .global)
        XCTAssertTrue(promo.respectsGlobalCooldown)
        XCTAssertTrue(promo.setsGlobalCooldown)
        XCTAssertNotNil(promo.delegate)
    }

    func testFactoryCreatesDefaultBrowserAndDockPromosWithCorrectConfiguration() async {
        let popoverPromo = await PromoServiceFactory.defaultBrowserAndDockPopover(service: dependencies.defaultBrowserAndDockPromptService)
        let bannerPromo = await PromoServiceFactory.defaultBrowserAndDockBanner(service: dependencies.defaultBrowserAndDockPromptService)
        let inactiveModalPromo = await PromoServiceFactory.defaultBrowserAndDockInactiveModal(service: dependencies.defaultBrowserAndDockPromptService)

        for promo in [popoverPromo, bannerPromo, inactiveModalPromo] {
            XCTAssertEqual(promo.triggers, [.windowBecameKey, .appLaunched])
            XCTAssertEqual(promo.initiated, .app)
            XCTAssertEqual(promo.context, .global)
            XCTAssertTrue(promo.respectsGlobalCooldown)
            XCTAssertTrue(promo.setsGlobalCooldown)
            XCTAssertTrue(promo.coexistingPromoIDs.isEmpty)
            XCTAssertNotNil(promo.delegate)
        }

        XCTAssertEqual(popoverPromo.id, "default-browser-and-dock-popover")
        XCTAssertEqual(popoverPromo.promoType.severity, .medium)
        XCTAssertEqual(bannerPromo.id, "default-browser-and-dock-banner")
        XCTAssertEqual(bannerPromo.promoType.severity, .medium)
        XCTAssertEqual(inactiveModalPromo.id, "default-browser-and-dock-inactive-modal")
        XCTAssertEqual(inactiveModalPromo.promoType.severity, .high)
    }

    func testFactoryCreatesSessionRestorePromoWithCorrectConfiguration() {
        let promo = PromoServiceFactory.sessionRestore(coordinator: dependencies.sessionRestoreCoordinator)

        XCTAssertEqual(promo.id, "session-restore")
        XCTAssertTrue(promo.triggers.isEmpty)
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .medium)
        XCTAssertEqual(promo.context, .global)
        XCTAssertFalse(promo.respectsGlobalCooldown)
        XCTAssertFalse(promo.setsGlobalCooldown)
        XCTAssertNotNil(promo.delegate)
    }

    func testFactoryCreatesDeclaredAgePromoWithCorrectConfiguration() async {
        let promo = await PromoServiceFactory.declaredAge(dependencies: dependencies)

        XCTAssertEqual(promo.id, "declared-age")
        XCTAssertEqual(promo.triggers, [.windowBecameKey, .declaredAgeBecameEligible])
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .high)
        XCTAssertNil(promo.promoType.timeoutInterval)
        XCTAssertEqual(promo.context, .global)
        XCTAssertFalse(promo.respectsGlobalCooldown)
        XCTAssertFalse(promo.setsGlobalCooldown)
        XCTAssertTrue(promo.canShowDuringOnboarding)
        XCTAssertTrue(promo.showsOverVisiblePromos)
        XCTAssertNotNil(promo.delegate)
    }

    func testDeclaredAgePromoHasTopPriority() async {
        let promos = await PromoServiceFactory.makeAllPromos(dependencies: dependencies)

        XCTAssertEqual(promos.first?.id, "declared-age")
    }

    func testFactoryCreatesSubscriptionPromoWithCorrectConfiguration() {
        let promo = PromoServiceFactory.subscriptionPromo(delegate: FireWindowSubscriptionPromoDelegate())

        XCTAssertEqual(promo.id, "subscription-promo-fire-window")
        XCTAssertTrue(promo.triggers.isEmpty)
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .medium)
        XCTAssertEqual(promo.context, .fireWindow)
        XCTAssertFalse(promo.respectsGlobalCooldown)
        XCTAssertFalse(promo.setsGlobalCooldown)
        XCTAssertNotNil(promo.delegate)
    }

    func testFactoryCreatesVPNUpsellPromosWithCorrectConfiguration() {
        let buttonPromo = PromoServiceFactory.vpnUpsellToolbarButton(delegate: dependencies.vpnUpsellToolbarButtonPromoDelegate)
        let dotPromo = PromoServiceFactory.vpnUpsellDotBadge(delegate: dependencies.vpnUpsellDotBadgePromoDelegate)

        for promo in [buttonPromo, dotPromo] {
            XCTAssertEqual(promo.triggers, [.vpnUpsellBecameEligible, .appLaunched])
            XCTAssertEqual(promo.initiated, .app)
            XCTAssertEqual(promo.context, .global)
            XCTAssertEqual(promo.promoType.severity, .low)
            XCTAssertEqual(promo.promoType.timeoutResult, .ignored())
            XCTAssertNotNil(promo.delegate)
        }

        XCTAssertEqual(buttonPromo.id, "vpn-upsell-toolbar-button")
        XCTAssertEqual(buttonPromo.promoType.timeoutInterval, .days(7))
        XCTAssertEqual(dotPromo.id, "vpn-upsell-dot-badge")
        XCTAssertEqual(dotPromo.promoType.timeoutInterval, .days(3))
    }

    func testFactoryCreatesExtensionsAddressBarPromoWithCorrectConfiguration() async {
        let promo = await PromoServiceFactory.extensionsAddressBar(dependencies: dependencies)

        XCTAssertEqual(promo.id, "extensions-address-bar")
        XCTAssertEqual(promo.triggers, [.appLaunched, .windowBecameKey, .extensionsPromoBecameEligible])
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .low)
        XCTAssertEqual(promo.promoType.timeoutInterval, .days(5))
        XCTAssertEqual(promo.promoType.timeoutResult, .ignored())
        XCTAssertEqual(promo.context, .global)
        XCTAssertTrue(promo.delegate === dependencies.extensionsAddressBarPromoDelegate)
    }

    func testFactoryCreatesExtensionsAutofillDropdownPromoWithCorrectConfiguration() async {
        let promo = await PromoServiceFactory.extensionsAutofillDropdown(dependencies: dependencies)

        XCTAssertEqual(promo.id, "extensions-autofill-dropdown")
        XCTAssertEqual(promo.triggers, [.appLaunched, .windowBecameKey, .extensionsPromoBecameEligible])
        XCTAssertEqual(promo.initiated, .app)
        XCTAssertEqual(promo.promoType.severity, .low)
        XCTAssertEqual(promo.promoType.timeoutInterval, .days(5))
        XCTAssertEqual(promo.promoType.timeoutResult, .ignored())
        XCTAssertEqual(promo.context, .global)
        XCTAssertTrue(promo.delegate === dependencies.extensionsAutofillDropdownPromoDelegate)
    }

    func testWhenVPNUpsellBecameEligibleNotificationPostedThenPromoTriggerFires() {
        let expectation = expectation(description: "trigger fired")
        let cancellable = PromoTrigger.triggerPublisher
            .filter { $0 == .vpnUpsellBecameEligible }
            .sink { _ in expectation.fulfill() }

        NotificationCenter.default.post(name: .vpnUpsellBecameEligible, object: nil)

        waitForExpectations(timeout: 1)
        cancellable.cancel()
    }

}

extension PromoServiceFactoryTests {
    @MainActor
    private func makeDependencies() -> PromoDependencies {
        let activeRemoteMessageModel = ActiveRemoteMessageModel(
            remoteMessagingStore: MockRemoteMessagingStore(),
            remoteMessagingAvailabilityProvider: MockRemoteMessagingAvailabilityProvider(),
            openURLHandler: { _ in },
            navigateToFeedbackHandler: { },
            navigateToPIRHandler: { },
            navigateToSoftwareUpdateHandler: { }
        )
        let defaultBrowserAndDockPromptService = DefaultBrowserAndDockPromptService(
            privacyConfigManager: MockPrivacyConfigurationManager(),
            keyValueStore: InMemoryThrowingKeyValueStore(),
            notificationPresenter: MockDefaultBrowserAndDockPromptNotificationPresenter(),
            uiHosting: { nil },
            isOnboardingCompletedProvider: { true },
            dockCustomization: DockCustomizerMock(),
            addToDockVideoFeatureFlagger: MockFeatureFlagger(),
            addToDockVideoPresenter: CapturingAddToDockVideoPresenter()
        )
        let windowControllersManager = WindowControllersManagerMock()
        return PromoDependencies(
            keyValueStore: InMemoryThrowingKeyValueStore(),
            isExternallyActivated: false,
            isNewUserProvider: { false },
            isOnboardingCompletedProvider: { true },
            activeRemoteMessageModel: activeRemoteMessageModel,
            defaultBrowserAndDockPromptService: defaultBrowserAndDockPromptService,
            userChurnService: MockUserChurnStateProvider(),
            defaultBrowserWinBackConfirmationMonitor: MockDefaultBrowserConfirmationMonitor(),
            sessionRestoreCoordinator: SessionRestorePromptCoordinatorMock(),
            subscriptionPromoDelegate: FireWindowSubscriptionPromoDelegate(),
            featureFlagger: MockFeatureFlagger(),
            cookiePopupProtectionPreferences: CookiePopupProtectionPreferences(persistor: MockCookiePopupProtectionPreferencesPersistor(), windowControllersManager: WindowControllersManagerMock()),
            windowControllersManager: WindowControllersManagerMock(),
            syncService: nil,
            syncBookmarksAdapter: nil,
            pinningManager: MockPinningManager(),
            cookiePopupsBlockedPromoDelegate: CookiePopupsBlockedPromoDelegate(
                keyValueStore: InMemoryThrowingKeyValueStore(),
                windowControllersManager: windowControllersManager,
                cookiePopupProtectionPreferences: CookiePopupProtectionPreferences(persistor: MockCookiePopupProtectionPreferencesPersistor(), windowControllersManager: windowControllersManager),
                appearancePreferences: AppearancePreferences(
                    persistor: AppearancePreferencesPersistorMock(),
                    privacyConfigurationManager: MockPrivacyConfigurationManager(),
                    featureFlagger: MockFeatureFlagger(),
                    aiChatMenuConfig: MockAIChatConfig()
                ),
                onboardingStateUpdater: MockOnboardingStateUpdater(),
                autoconsentStats: MockAutoconsentStats()
            ),
            duckPlayerOverlayObserver: {
                let featureFlagger = MockFeatureFlagger()
                return DuckPlayerOverlayObserver(
                    duckPlayer: DuckPlayer(
                        preferencesPersistor: DuckPlayerPreferencesPersistorMock(),
                        privacyConfigurationManager: MockPrivacyConfigurationManager(),
                        internalUserDecider: featureFlagger.internalUserDecider
                    ),
                    windowControllersManager: windowControllersManager
                )
            }(),
            updateController: nil,
            updateNotificationBridge: nil,
            brokenSitePromptPresentationCoordinator: BrokenSitePromptPresentationCoordinator(),
            quitSurveyPromoObserver: QuitSurveyPromoObserver(),
            vpnUpsellToolbarButtonPromoDelegate: VPNUpsellToolbarButtonPromoDelegate(
                visibilityManager: makeVPNUpsellVisibilityManager(),
                persistor: MockVPNUpsellUserDefaultsPersistor()
            ),
            vpnUpsellDotBadgePromoDelegate: VPNUpsellDotBadgePromoDelegate(
                visibilityManager: makeVPNUpsellVisibilityManager(),
                persistor: MockVPNUpsellUserDefaultsPersistor()
            ),
            autofillImportPromoObserver: AutofillImportPromoObserver(loginImportStateProvider: MockAutofillLoginImportState()),
            syncSetupBookmarksPromoManager: .makeForTesting(content: .bookmarks),
            syncSetupAutofillPromoManager: .makeForTesting(content: .autofill),
            bookmarksBarSyncPromoDelegate: BookmarksBarSyncPromoDelegate(
                featureFlagger: MockFeatureFlagger(),
                syncService: nil,
                isBookmarksBarSettingOn: { true },
                notificationCenter: NotificationCenter(),
                legacyStorage: KeyedStorage(storage: InMemoryKeyValueStore()),
                recordResult: { _, _ in }
            ),
            bookmarkAddedSyncPromoDelegate: BookmarkAddedSyncPromoDelegate(
                featureFlagger: MockFeatureFlagger(),
                syncService: nil,
                storage: KeyedStorage(storage: InMemoryKeyValueStore()),
                recordResult: { _, _ in }
            ),
            bookmarksEmptyStatePromoDelegate: BookmarksEmptyStatePromoDelegate(
                hasTopLevelEntitiesProvider: { false },
                bookmarksChangedPublisher: Empty().eraseToAnyPublisher(),
                dataImportCompletedPublisher: Empty().eraseToAnyPublisher(),
                syncService: nil,
                recordResult: { _, _ in }
            ),
            autofillEmptyStatePromoDelegate: AutofillEmptyStatePromoDelegate(
                isAnyCategoryEmptyProvider: { true },
                dataImportCompletedPublisher: Empty().eraseToAnyPublisher(),
                syncService: nil,
                recordResult: { _, _ in }
            ),
            extensionsPasswordSettingsPromoDelegate: ExtensionsPromoDelegate(
                decider: MockPasswordManagerPromoOfferDecider(),
                offerChanges: Empty().eraseToAnyPublisher(),
                source: .settings
            ),
            extensionsImportFlowPromoDelegate: ExtensionsPromoDelegate(
                decider: MockPasswordManagerPromoOfferDecider(),
                offersDiscovery: false,
                offerChanges: Empty().eraseToAnyPublisher(),
                source: .settings
            ),
            extensionsPasswordsEmptyStatePromoDelegate: ExtensionsPromoDelegate(
                decider: MockPasswordManagerPromoOfferDecider(),
                offerChanges: Empty().eraseToAnyPublisher(),
                source: .settings
            ),
            extensionsAddressBarPromoDelegate: ExtensionsPromoDelegate(
                decider: MockPasswordManagerPromoOfferDecider(),
                offerChanges: Empty().eraseToAnyPublisher(),
                source: .settings
            ),
            extensionsAutofillDropdownPromoDelegate: ExtensionsPromoDelegate(
                decider: MockPasswordManagerPromoOfferDecider(),
                offerChanges: Empty().eraseToAnyPublisher(),
                source: .settings
            )
        )
    }
}

extension SyncPromoManager {

    static func makeForTesting(content: SyncPromoContent) -> SyncPromoManager {
        SyncPromoManager(
            content: content,
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            syncService: nil,
            contentCountProvider: { 0 },
            isDuckDuckGoPasswordManager: { false },
            legacyStorage: KeyedStorage(storage: InMemoryKeyValueStore()),
            openSyncSettings: { },
            recordResult: { _, _ in }
        )
    }
}
