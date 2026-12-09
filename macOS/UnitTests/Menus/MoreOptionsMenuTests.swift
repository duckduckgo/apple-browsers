//
//  MoreOptionsMenuTests.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import FeatureFlags_macOS
import NetworkProtectionUI
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
@_spi(Testing) import Subscription
import VPN
import WebExtensions
import XCTest
@_spi(Testing) import Networking
@_spi(Testing) import PixelKit

@testable import DuckDuckGo_Privacy_Browser

final class MoreOptionsMenuTests: XCTestCase {

    var tabCollectionViewModel: TabCollectionViewModel!
    var fireproofDomains: MockFireproofDomains!
    var passwordManagerCoordinator: PasswordManagerCoordinator!
    var networkProtectionVisibilityMock: NetworkProtectionVisibilityMock!
    var capturingActionDelegate: CapturingOptionsButtonMenuDelegate!
    var internalUserDecider: MockInternalUserDecider!
    var defaultBrowserProvider: DefaultBrowserProviderMock!
    var dockCustomizer: DockCustomizerMock!
    var videoPresenter: CapturingAddToDockVideoPresenter!
    var addToDockPixelFiring: PixelKitMock!
    var mockSubscriptionManager: SubscriptionManagerMock!

    private var mockFreemiumDBPPresenter: MockFreemiumDBPPresenter! = .init()
    private var mockFreemiumDBPFeature: MockFreemiumDBPFeature!
    private var mockNotificationCenter: MockNotificationCenter!
    private var mockPixelHandler: MockDataBrokerProtectionFreemiumPixelHandler!
    private var mockFreemiumDBPUserStateManager: MockFreemiumDBPUserStateManager!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var mockWinBackOfferVisibilityManager: MockWinBackOfferVisibilityManager!
    private var promoKeyValueStore: InMemoryThrowingKeyValueStore!
    private var webExtensionManager: WebExtensionManaging?

    var moreOptionsMenu: MoreOptionsMenu!

    @MainActor
    override func setUp() {
        super.setUp()
        tabCollectionViewModel = TabCollectionViewModel(isPopup: false)
        fireproofDomains = MockFireproofDomains(domains: [])
        passwordManagerCoordinator = PasswordManagerCoordinator(bitwardenManagement: nil)
        networkProtectionVisibilityMock = NetworkProtectionVisibilityMock(isInstalled: false, visible: false)
        capturingActionDelegate = CapturingOptionsButtonMenuDelegate()
        internalUserDecider = MockInternalUserDecider()
        defaultBrowserProvider = DefaultBrowserProviderMock()
        dockCustomizer = DockCustomizerMock()
        dockCustomizer.addToDock()
        videoPresenter = CapturingAddToDockVideoPresenter()
        addToDockPixelFiring = PixelKitMock()
        defaultBrowserProvider.isDefault = true
        mockFeatureFlagger = MockFeatureFlagger()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockFreemiumDBPFeature = MockFreemiumDBPFeature()

        mockNotificationCenter = MockNotificationCenter()
        mockPixelHandler = MockDataBrokerProtectionFreemiumPixelHandler()
        mockFreemiumDBPUserStateManager = MockFreemiumDBPUserStateManager()
        mockWinBackOfferVisibilityManager = MockWinBackOfferVisibilityManager()
        promoKeyValueStore = InMemoryThrowingKeyValueStore()
    }

    @MainActor
    override func tearDown() {
        tabCollectionViewModel = nil
        passwordManagerCoordinator = nil
        capturingActionDelegate = nil
        mockSubscriptionManager = nil
        moreOptionsMenu = nil
        defaultBrowserProvider = nil
        dockCustomizer = nil
        videoPresenter = nil
        addToDockPixelFiring = nil
        fireproofDomains = nil
        internalUserDecider = nil
        mockFeatureFlagger = nil
        mockFreemiumDBPFeature = nil
        mockFreemiumDBPPresenter = nil
        mockFreemiumDBPUserStateManager = nil
        mockNotificationCenter = nil
        mockPixelHandler = nil
        networkProtectionVisibilityMock = nil
        mockWinBackOfferVisibilityManager = nil
        promoKeyValueStore = nil
        webExtensionManager = nil
    }

    @MainActor
    private func setupMoreOptionsMenu(isFireWindowDefault: Bool = false,
                                      freeTrialBadgePersistor: FreeTrialBadgePersisting = FreeTrialBadgePersistor(keyValueStore: UserDefaults.standard),
                                      isExtensionManagementAvailable: Bool = false) {
        setupMoreOptionsMenu(isFireWindowDefault: isFireWindowDefault,
                             dockCustomizer: self.dockCustomizer,
                             freeTrialBadgePersistor: freeTrialBadgePersistor,
                             isExtensionManagementAvailable: isExtensionManagementAvailable)
    }
    @MainActor
    private func setupMoreOptionsMenu(isFireWindowDefault: Bool = false,
                                      dockCustomizer: DockCustomization,
                                      freeTrialBadgePersistor: FreeTrialBadgePersisting = FreeTrialBadgePersistor(keyValueStore: UserDefaults.standard),
                                      isExtensionManagementAvailable: Bool = false) {
        let aiChatPreferencesStorage = MockAIChatPreferencesStorage()
        aiChatPreferencesStorage.showShortcutInApplicationMenu = true

        moreOptionsMenu = MoreOptionsMenu(tabCollectionViewModel: tabCollectionViewModel,
                                          bookmarkManager: MockBookmarkManager(),
                                          historyCoordinator: HistoryCoordinatingMock(),
                                          recentlyClosedCoordinator: RecentlyClosedCoordinatorMock(),
                                          fireproofDomains: fireproofDomains,
                                          passwordManagerCoordinator: passwordManagerCoordinator,
                                          vpnFeatureGatekeeper: networkProtectionVisibilityMock,
                                          subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true, usesUnifiedFeedbackForm: false),
                                          sharingMenu: NSMenu(),
                                          internalUserDecider: internalUserDecider,
                                          subscriptionManager: mockSubscriptionManager,
                                          freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                          freemiumDBPFeature: mockFreemiumDBPFeature,
                                          freemiumDBPPresenter: mockFreemiumDBPPresenter,
                                          dockCustomizer: dockCustomizer ?? self.dockCustomizer,
                                          defaultBrowserPreferences: .init(defaultBrowserProvider: defaultBrowserProvider),
                                          notificationCenter: mockNotificationCenter,
                                          featureFlagger: mockFeatureFlagger,
                                          dataBrokerProtectionFreemiumPixelHandler: mockPixelHandler,
                                          aiChatMenuConfiguration: AIChatMenuConfiguration(
                                            storage: aiChatPreferencesStorage,
                                            remoteSettings: MockRemoteAISettings(),
                                            featureFlagger: mockFeatureFlagger
                                          ),
                                          isFireWindowDefault: isFireWindowDefault,
                                          freeTrialBadgePersistor: freeTrialBadgePersistor,
                                          winBackOfferVisibilityManager: mockWinBackOfferVisibilityManager,
                                          webExtensionAvailability: MockWebExtensionAvailability(isExtensionManagementAvailable: isExtensionManagementAvailable),
                                          passwordManagerPromoOfferDecider: makePasswordManagerPromoOfferDecider(isExtensionManagementAvailable: isExtensionManagementAvailable),
                                          addToDockMenuAction: AddToDockMenuAction(dockCustomization: dockCustomizer,
                                                                                   featureFlagger: mockFeatureFlagger,
                                                                                   videoPresenter: videoPresenter,
                                                                                   pixelFiring: addToDockPixelFiring))

        moreOptionsMenu.actionDelegate = capturingActionDelegate
    }

        /// Helper method to wait for subscription submenu building to complete
    @MainActor
    private func waitForSubscriptionSubmenuBuilding(timeout: TimeInterval = 2.0) async {
        var cancellables = Set<AnyCancellable>()
        let submenuBuilt = expectation(description: "Subscription submenu built")

        moreOptionsMenu.submenuBuildingComplete
            .first { $0 == true }
            .sink { _ in
                submenuBuilt.fulfill()
            }
            .store(in: &cancellables)

        await fulfillment(of: [submenuBuilt], timeout: timeout)
    }

    // MARK: - Subscription & Freemium

    private func mockAuthentication() {
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
    }

    @MainActor
    func testThatSubscriptionIsNotPresentWhenUnauthenticatedAndPurchaseNotAllowedOnAppStore() {
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore)

        setupMoreOptionsMenu()

        XCTAssertFalse(mockSubscriptionManager.isUserAuthenticated)
        XCTAssertFalse(moreOptionsMenu.items.map { $0.title }.contains(UserText.subscriptionOptionsMenuItem))
    }

    @MainActor
    func testThatSubscriptionIsPresentWhenUnauthenticatedAndPurchaseAllowedOnAppStore() {
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore)

        setupMoreOptionsMenu()

        XCTAssertFalse(mockSubscriptionManager.isUserAuthenticated)
        XCTAssertTrue(moreOptionsMenu.items.map { $0.title }.contains(UserText.subscriptionOptionsMenuItem))
    }

    @MainActor
    func testThatSubscriptionIsPresentDespiteCanPurchaseFlagOnStripe() {
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)

        setupMoreOptionsMenu()

        XCTAssertFalse(mockSubscriptionManager.isUserAuthenticated)
        XCTAssertTrue(moreOptionsMenu.items.map { $0.title }.contains(UserText.subscriptionOptionsMenuItem))
    }

    @MainActor
    func testThatMoreOptionMenuHasTheExpectedItemsWhenFreemiumFeatureUnavailable() {
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = false

        setupMoreOptionsMenu()

        XCTAssertFalse(mockSubscriptionManager.isUserAuthenticated)
        XCTAssertTrue(mockSubscriptionManager.hasAppStoreProductsAvailable)

        XCTAssertEqual(moreOptionsMenu.items[0].title, UserText.sendFeedback)
        XCTAssertTrue(moreOptionsMenu.items[1].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[2].title, UserText.plusButtonNewTabMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[3].title, UserText.newWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[4].title, UserText.newBurnerWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[5].title, UserText.newAIChatMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[6].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[7].title, UserText.zoom)
        XCTAssertTrue(moreOptionsMenu.items[8].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[9].title, UserText.bookmarks)
        XCTAssertEqual(moreOptionsMenu.items[10].title, UserText.downloads)
        XCTAssertEqual(moreOptionsMenu.items[11].title, UserText.mainMenuHistory)
        XCTAssertEqual(moreOptionsMenu.items[12].title, UserText.passwordManagementTitle)
        XCTAssertTrue(moreOptionsMenu.items[13].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[14].title, UserText.emailOptionsMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[15].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[16].title, UserText.subscriptionOptionsMenuItem)
        XCTAssertFalse(moreOptionsMenu.items[16].hasSubmenu)
        XCTAssertTrue(moreOptionsMenu.items[17].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[18].title, UserText.fireproofSite)
        XCTAssertEqual(moreOptionsMenu.items[19].title, UserText.deleteBrowsingDataMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[20].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[21].title, UserText.findInPageMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[22].title, UserText.shareMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[23].title, UserText.printMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[24].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[25].title, UserText.mainMenuHelp)
        XCTAssertEqual(moreOptionsMenu.items[26].title, UserText.settings)
    }

    @MainActor
    func testThatMoreOptionMenuHasTheExpectedItemsWhenFreemiumFeatureAvailable() {
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = true

        setupMoreOptionsMenu()

        XCTAssertFalse(mockSubscriptionManager.isUserAuthenticated)
        XCTAssertTrue(mockSubscriptionManager.hasAppStoreProductsAvailable)

        XCTAssertEqual(moreOptionsMenu.items[0].title, UserText.sendFeedback)
        XCTAssertTrue(moreOptionsMenu.items[1].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[2].title, UserText.plusButtonNewTabMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[3].title, UserText.newWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[4].title, UserText.newBurnerWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[5].title, UserText.newAIChatMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[6].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[7].title, UserText.zoom)
        XCTAssertTrue(moreOptionsMenu.items[8].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[9].title, UserText.bookmarks)
        XCTAssertEqual(moreOptionsMenu.items[10].title, UserText.downloads)
        XCTAssertEqual(moreOptionsMenu.items[11].title, UserText.mainMenuHistory)
        XCTAssertEqual(moreOptionsMenu.items[12].title, UserText.passwordManagementTitle)
        XCTAssertTrue(moreOptionsMenu.items[13].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[14].title, UserText.emailOptionsMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[15].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[16].title, UserText.subscriptionOptionsMenuItem)
        XCTAssertFalse(moreOptionsMenu.items[16].hasSubmenu)
        XCTAssertEqual(moreOptionsMenu.items[17].title, UserText.freemiumDBPOptionsMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[18].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[19].title, UserText.fireproofSite)
        XCTAssertEqual(moreOptionsMenu.items[20].title, UserText.deleteBrowsingDataMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[21].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[22].title, UserText.findInPageMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[23].title, UserText.shareMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[24].title, UserText.printMenuItem)
        XCTAssertTrue(moreOptionsMenu.items[25].isSeparatorItem)
        XCTAssertEqual(moreOptionsMenu.items[26].title, UserText.mainMenuHelp)
        XCTAssertEqual(moreOptionsMenu.items[27].title, UserText.settings)
    }

    @MainActor
    func testWhenClickingFreemiumDBPOptionThenFreemiumPresenterIsCalledAndNotificationIsPostedAndPixelFired() throws {
        // Given
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = true
        setupMoreOptionsMenu()

        let freemiumItemIndex = try XCTUnwrap(moreOptionsMenu.indexOfItem(withTitle: UserText.freemiumDBPOptionsMenuItem))

        // When
        moreOptionsMenu.performActionForItem(at: freemiumItemIndex)

        // Then
        XCTAssertTrue(mockFreemiumDBPPresenter.didCallShowFreemium)
        XCTAssertTrue(mockNotificationCenter.didCallPostNotification)
        XCTAssertEqual(mockNotificationCenter.lastPostedNotification, .freemiumDBPEntryPointActivated)
        XCTAssertEqual(mockPixelHandler.lastFiredEvent, DataBrokerProtectionFreemiumPixels.overFlowScan)
        XCTAssertEqual(mockFreemiumDBPPresenter.lastEntryPoint, .appMenuPreScan)
    }

    @MainActor
    func testWhenClickingFreemiumDBPOptionAndFreemiumActivatedThenFreemiumPresenterIsCalledAndNotificationIsPostedAndPixelFired() throws {
        // Given
        mockFreemiumDBPUserStateManager.didPostFirstProfileSavedNotification = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = true
        setupMoreOptionsMenu()

        let freemiumItemIndex = try XCTUnwrap(moreOptionsMenu.indexOfItem(withTitle: UserText.freemiumDBPOptionsMenuItem))

        // When
        moreOptionsMenu.performActionForItem(at: freemiumItemIndex)

        // Then
        XCTAssertTrue(mockFreemiumDBPPresenter.didCallShowFreemium)
        XCTAssertTrue(mockNotificationCenter.didCallPostNotification)
        XCTAssertEqual(mockNotificationCenter.lastPostedNotification, .freemiumDBPEntryPointActivated)
        XCTAssertEqual(mockPixelHandler.lastFiredEvent, DataBrokerProtectionFreemiumPixels.overFlowResults)
        XCTAssertEqual(mockFreemiumDBPPresenter.lastEntryPoint, .appMenuPostScan)
    }

    @MainActor
    func testWhenMoreOptionsMenuBuiltAndFreemiumAvailableThenOnlyScanImpressionPixelsFire() {
        // Given
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = true

        // When
        setupMoreOptionsMenu()

        // Then
        XCTAssertTrue(mockPixelHandler.allFiredEvents.contains(.overFlowScanImpressionCount))
        XCTAssertTrue(mockPixelHandler.allFiredEvents.contains(.overFlowScanImpression))
        XCTAssertFalse(mockPixelHandler.allFiredEvents.contains(.overFlowResultsImpressionCount))
        XCTAssertFalse(mockPixelHandler.allFiredEvents.contains(.overFlowResultsImpression))
    }

    @MainActor
    func testWhenMoreOptionsMenuBuiltAndFreemiumActivatedThenOnlyResultsImpressionPixelsFire() {
        // Given
        mockFreemiumDBPUserStateManager.didPostFirstProfileSavedNotification = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = true

        // When
        setupMoreOptionsMenu()

        // Then
        XCTAssertFalse(mockPixelHandler.allFiredEvents.contains(.overFlowScanImpressionCount))
        XCTAssertFalse(mockPixelHandler.allFiredEvents.contains(.overFlowScanImpression))
        XCTAssertTrue(mockPixelHandler.allFiredEvents.contains(.overFlowResultsImpressionCount))
        XCTAssertTrue(mockPixelHandler.allFiredEvents.contains(.overFlowResultsImpression))
    }

    @MainActor
    func testWhenMoreOptionsMenuBuiltAndFreemiumUnavailableThenNoImpressionPixelsFire() {
        // Given
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.currentEnvironment = SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe)
        mockFreemiumDBPFeature.featureAvailable = false

        // When
        setupMoreOptionsMenu()

        // Then
        XCTAssertTrue(mockPixelHandler.allFiredEvents.isEmpty)
    }

    @MainActor
    func testWhenClickingWinBackOfferPurchasePageThenActionDelegateIsCalled() throws {
        // Given
        mockWinBackOfferVisibilityManager.isOfferAvailable = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        setupMoreOptionsMenu()

        let subscriptionItemIndex = try XCTUnwrap(moreOptionsMenu.indexOfItem(with: #selector(MoreOptionsMenu.openWinBackOfferPurchasePage(_:))))

        // When
        moreOptionsMenu.performActionForItem(at: subscriptionItemIndex)

        // Then
        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedWinBackOfferPurchasePageCalled)
    }

    // MARK: - Paid AI Chat

    @MainActor
    func testWhenUserIsAuthenticatedWithPaidAIChatFeatureThenPaidAIChatItemAppearsInSubscriptionSubmenu() async throws {
        // Given
        mockAuthentication()
        mockSubscriptionManager.resultFeatures = [.paidAIChat]
        setupMoreOptionsMenu()

        // When
        let subscriptionItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.subscriptionOptionsMenuItem })
        XCTAssertTrue(subscriptionItem.hasSubmenu, "Subscription item should have submenu when user is authenticated")

        await waitForSubscriptionSubmenuBuilding()
        let subscriptionSubmenu = try XCTUnwrap(subscriptionItem.submenu)

        // Then
        let paidAIChatItem = subscriptionSubmenu.items.first { $0.title == UserText.paidAIChat }
        XCTAssertNotNil(paidAIChatItem, "Paid AI Chat item should appear in subscription submenu when user has entitlement")
    }

    @MainActor
    func testWhenUserIsAuthenticatedWithoutPaidAIChatFeatureThenPaidAIChatItemDoesNotAppear() async throws {
        // Given
        mockAuthentication()
        mockSubscriptionManager.resultFeatures = []
        setupMoreOptionsMenu()

        // When
        let subscriptionItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.subscriptionOptionsMenuItem })
        XCTAssertTrue(subscriptionItem.hasSubmenu, "Subscription item should have submenu when user is authenticated")

        await waitForSubscriptionSubmenuBuilding()
        let subscriptionSubmenu = try XCTUnwrap(subscriptionItem.submenu)

        // Then
        let paidAIChatItem = subscriptionSubmenu.items.first { $0.title == UserText.paidAIChat }
        XCTAssertNil(paidAIChatItem, "Paid AI Chat item should not appear when user doesn't have the entitlement")
    }

    @MainActor
    func testWhenClickingPaidAIChatItemThenActionDelegateIsCalled() async throws {
        // Given
        mockAuthentication()
        mockSubscriptionManager.resultFeatures = [.paidAIChat]
        setupMoreOptionsMenu()
        moreOptionsMenu.actionDelegate = capturingActionDelegate
        let subscriptionItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.subscriptionOptionsMenuItem })
        let subscriptionSubmenu = try XCTUnwrap(subscriptionItem.submenu)

        await waitForSubscriptionSubmenuBuilding()

        let paidAIChatItem = try XCTUnwrap(subscriptionSubmenu.items.first { $0.title == UserText.paidAIChat })
        let paidAIChatItemIndex = try XCTUnwrap(subscriptionSubmenu.items.firstIndex(of: paidAIChatItem))

        // When
        subscriptionSubmenu.performActionForItem(at: paidAIChatItemIndex)

        // Then
        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedPaidAIChatCalled, "Action delegate should be called when paid AI chat item is clicked")
    }

    // MARK: Zoom

    @MainActor
    func testWhenClickingDefaultZoomInZoomSubmenuThenTheActionDelegateIsAlerted() {
        setupMoreOptionsMenu()

        guard let zoomSubmenu = moreOptionsMenu.zoomMenuItem.submenu else {
            XCTFail("No zoom submenu available")
            return
        }
        let defaultZoomItemIndex = zoomSubmenu.indexOfItem(withTitle: UserText.defaultZoomPageMoreOptionsItem)

        zoomSubmenu.performActionForItem(at: defaultZoomItemIndex)

        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedAccessibilityPreferencesCalled)
    }

    // MARK: Password Manager Extensions

    @MainActor
    func testWhenExtensionManagementIsAvailableThenExtensionsItemIsShownBelowPasswords() {
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        let passwordsIndex = moreOptionsMenu.indexOfItem(withTitle: UserText.passwordManagementTitle)
        XCTAssertEqual(moreOptionsMenu.items[passwordsIndex + 1].title, UserText.extensionsSettingsTitle)
    }

    @MainActor
    func testWhenExtensionManagementIsUnavailableThenExtensionsItemIsHidden() {
        setupMoreOptionsMenu(isExtensionManagementAvailable: false)

        XCTAssertEqual(moreOptionsMenu.indexOfItem(withTitle: UserText.extensionsSettingsTitle), -1)
    }

    @MainActor
    func testWhenClickingExtensionsItemThenTheActionDelegateIsAlerted() {
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        moreOptionsMenu.performActionForItem(at: moreOptionsMenu.indexOfItem(withTitle: UserText.extensionsSettingsTitle))

        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedExtensionsPreferencesCalled)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenInstallIsOfferedThenPromoFollowsExtensionsItem() throws {
        try arrangeOnePasswordInChrome()
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        let extensionsIndex = moreOptionsMenu.indexOfItem(withTitle: UserText.extensionsSettingsTitle)
        XCTAssertEqual(promoIndex, extensionsIndex + 1)
        XCTAssertTrue(moreOptionsMenu.items[extensionsIndex + 2].isSeparatorItem)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenDiscoveryIsOfferedThenPromoIsHidden() throws {
        try arrangeOnePasswordInCatalog()
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        XCTAssertNil(promoIndex)
    }

    @MainActor
    func testWhenNothingIsOfferedThenPromoIsHidden() {
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        XCTAssertNil(promoIndex)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenPromoIsClickedThenTheActionDelegateGetsTheListing() throws {
        let listing = try arrangeOnePasswordInChrome()
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        moreOptionsMenu.installPasswordManagerExtension(listing)

        XCTAssertEqual(capturingActionDelegate.optionsButtonMenuRequestedPasswordManagerExtensionInstallListing, listing)
    }

    @available(macOS 15.4, *)
    @MainActor
    func testWhenPromoIsDismissedThenItIsRemovedAndTheInstallIsDeclined() throws {
        try arrangeOnePasswordInChrome()
        setupMoreOptionsMenu(isExtensionManagementAvailable: true)

        moreOptionsMenu.declinePasswordManagerExtensionInstall()

        XCTAssertNil(promoIndex)
        let items = moreOptionsMenu.items
        XCTAssertFalse(zip(items, items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem }, "Removing the promo leaves no double separator")
        XCTAssertEqual(makePasswordManagerPromoOfferDecider(isExtensionManagementAvailable: true).decideOffer(for: .passwords), .discover)
    }

    // MARK: Preferences
    @MainActor
    func testWhenClickingOnPreferenceMenuItemThenTheActionDelegateIsAlerted() {
        setupMoreOptionsMenu()

        moreOptionsMenu.performActionForItem(at: moreOptionsMenu.items.count - 1)
        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedPreferencesCalled)
    }

    // MARK: - Bookmarks

    @MainActor
    func testWhenClickingOnBookmarkAllTabsMenuItemThenTheActionDelegateIsAlerted() throws {
        setupMoreOptionsMenu()

        // GIVEN
        let bookmarksMenu = try XCTUnwrap(moreOptionsMenu.item(at: 9)?.submenu)
        let bookmarkAllTabsIndex = try XCTUnwrap(bookmarksMenu.indexOfItem(withTitle: UserText.bookmarkAllTabs))
        let bookmarkAllTabsMenuItem = try XCTUnwrap(bookmarksMenu.items[bookmarkAllTabsIndex])
        bookmarkAllTabsMenuItem.isEnabled = true

        // WHEN
        bookmarksMenu.performActionForItem(at: bookmarkAllTabsIndex)

        // THEN
        XCTAssertTrue(capturingActionDelegate.optionsButtonMenuRequestedBookmarkAllOpenTabsCalled)
    }

    // MARK: - Default Browser Action and Add To Dock

    @MainActor
    func testWhenBrowserIsNotAddedToDockThenMenuItemIsVisible() {
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
    }

    @MainActor
    func testWhenBrowserIsNotInTheDockAndIsNotSetAsDefaultThenTheOrderIsCorrect() {
        dockCustomizer.dockStatus = false
        defaultBrowserProvider.isDefault = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
        XCTAssertEqual(moreOptionsMenu.items[2].title, UserText.setAsDefaultBrowser)
    }

    @MainActor
    func testWhenAddingToDockIsNotSupportedThenAddToDockMenuItemIsNotVisible() {
        defaultBrowserProvider.isDefault = false
        dockCustomizer.supportsAddingToDock = false
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertNotEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.setAsDefaultBrowser)
    }

    @MainActor
    func testWhenAppStoreBuildCanShowVideoAndNotInDockThenMenuItemIsVisible() {
        dockCustomizer.supportsAddingToDock = false
        mockFeatureFlagger.featuresStub[FeatureFlag.appStoreAddToDockOnlyCTA.rawValue] = true
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
    }

    @MainActor
    func testWhenAppStoreBuildCanShowVideoAndNotificationIsShownThenMenuItemWithIndicatorIsVisible() {
        dockCustomizer.supportsAddingToDock = false
        mockFeatureFlagger.featuresStub[FeatureFlag.appStoreAddToDockOnlyCTA.rawValue] = true
        dockCustomizer.dockStatus = false
        dockCustomizer.shouldShowNotification = true

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].action, #selector(MoreOptionsMenu.addToDock(_:)))
        XCTAssertNotNil(moreOptionsMenu.items[1].view)
    }

    @MainActor
    func testWhenAppStoreBuildCannotShowVideoThenMenuItemIsNotVisible() {
        defaultBrowserProvider.isDefault = false
        dockCustomizer.supportsAddingToDock = false
        mockFeatureFlagger.featuresStub[FeatureFlag.appStoreAddToDockOnlyCTA.rawValue] = false
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.setAsDefaultBrowser)
    }

    @MainActor
    func testWhenAppStoreBuildCanShowVideoAndInDockThenMenuItemIsNotVisible() {
        dockCustomizer.supportsAddingToDock = false
        mockFeatureFlagger.featuresStub[FeatureFlag.appStoreAddToDockOnlyCTA.rawValue] = true
        dockCustomizer.dockStatus = true

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertNotEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
    }

    @MainActor
    func testWhenAppStoreAddToDockItemIsClickedThenVideoIsPresented() {
        dockCustomizer.supportsAddingToDock = false
        mockFeatureFlagger.featuresStub[FeatureFlag.appStoreAddToDockOnlyCTA.rawValue] = true
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()
        moreOptionsMenu.addToDock(moreOptionsMenu.items[1])

        XCTAssertEqual(videoPresenter.presentations, [.init(entryPoint: .moreOptionsMenu, primaryAction: .done)])
        XCTAssertEqual(addToDockPixelFiring.actualFireCalls,
                       [ExpectedFireCall(pixel: GeneralPixel.userAddedToDockFromMoreOptionsMenu, frequency: .dailyAndStandard)])
    }

    @MainActor
    func testWhenDMGAddToDockItemIsClickedThenAppIsAddedToDock() {
        dockCustomizer.dockStatus = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()
        moreOptionsMenu.addToDock(moreOptionsMenu.items[1])

        XCTAssertTrue(dockCustomizer.isAddedToDock)
        XCTAssertTrue(videoPresenter.presentations.isEmpty)
    }

    @MainActor
    func testWhenBrowserIsAddedToDockThenMenuItemIsNotVisible() {
        dockCustomizer.dockStatus = true

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertNotEqual(moreOptionsMenu.items[1].title, UserText.addDuckDuckGoToDock)
    }

    @MainActor
    func testWhenBrowserIsDefaultThenSetAsDefaultBrowserMenuItemIsHidden() {
        defaultBrowserProvider.isDefault = true

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertNotEqual(moreOptionsMenu.items[1].title, UserText.setAsDefaultBrowser)
    }

    @MainActor
    func testWhenBrowserIsNotDefaultThenSetAsDefaultBrowserMenuItemIsShown() {
        defaultBrowserProvider.isDefault = false

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        XCTAssertEqual(moreOptionsMenu.items[1].title, UserText.setAsDefaultBrowser)
    }

    // MARK: - Page Items

    @MainActor
    func testWhenTabIsNotFireproofThenFireproofSiteItemIsPresentAndEnabled() throws {
        let url = try XCTUnwrap("https://example.com".url)
        let tab = Tab(content: .url(url, source: .link))
        tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
        fireproofDomains = MockFireproofDomains(domains: [])
        tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        let fireproofingItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.fireproofSite })
        XCTAssertTrue(fireproofingItem.isEnabled)
    }

    @MainActor
    func testWhenTabIsFireproofThenRemoveFireproofingItemIsPresentAndEnabled() throws {
        let url = try XCTUnwrap("https://example.com".url)
        let tab = Tab(content: .url(url, source: .link))
        tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
        fireproofDomains = MockFireproofDomains(domains: ["example.com"])
        tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        let fireproofingItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.removeFireproofing })
        XCTAssertTrue(fireproofingItem.isEnabled)
    }

    @MainActor
    func testWhenTabIsDuckDuckGoThenFireproofSiteItemIsPresentAndDisabled() throws {
        let url = try XCTUnwrap("https://duckduckgo.com".url)
        let tab = Tab(content: .url(url, source: .link))
        tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
        tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        let fireproofingItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.fireproofSite })
        XCTAssertFalse(fireproofingItem.isEnabled)
    }

    @MainActor
    func testWhenTabIsDuckAiThenFireproofSiteItemIsPresentAndDisabled() throws {
        let url = try XCTUnwrap("https://duck.ai".url)
        let tab = Tab(content: .url(url, source: .link))
        tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
        tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)

        setupMoreOptionsMenu()
        moreOptionsMenu.update()

        let fireproofingItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.fireproofSite })
        XCTAssertFalse(fireproofingItem.isEnabled)
    }

    @MainActor
    func testWhenTabSupportsFindInPageThenFindInPageItemIsPresentAndEnabled() throws {
        let tabContentsSupportingFindInPage: [Tab.TabContent] = [
            .url(try XCTUnwrap("https://example.com".url), credential: nil, source: .ui),
            .subscription(.aboutDuckDuckGo),
            .identityTheftRestoration(.aboutDuckDuckGo),
            .releaseNotes,
            .webExtensionUrl(.aboutDuckDuckGo)
        ]
        for tabContent in tabContentsSupportingFindInPage {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let findInPageItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.findInPageMenuItem })
            XCTAssertTrue(findInPageItem.isEnabled)
        }
    }

    @MainActor
    func testWhenTabDoesNotSupportFindInPageThenFindInPageItemIsPresentAndDisabled() throws {
        let tabContentsNotSupportingFindInPage: [Tab.TabContent] = [
            .url(try XCTUnwrap("duck://player/abcde12345".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("duck://favicon/www.example.com".url), credential: nil, source: .ui),
            .newtab,
            .settings(pane: nil),
            .bookmarks,
            .anyHistoryPane,
            .onboarding,
            .dataBrokerProtection(.subscribed)
        ]
        for tabContent in tabContentsNotSupportingFindInPage {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let findInPageItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.findInPageMenuItem })
            XCTAssertFalse(findInPageItem.isEnabled)
        }
    }

    @MainActor
    func testWhenTabSupportsSharingThenShareItemIsPresentAndEnabled() throws {
        let tabContentsSupportingSharing: [Tab.TabContent] = [
            .url(try XCTUnwrap("https://example.com".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("https://duckduckgo.com".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("https://wikipedia.org".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("duck://player/abcde12345".url), credential: nil, source: .ui)
        ]
        for tabContent in tabContentsSupportingSharing {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let findInPageItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.shareMenuItem })
            XCTAssertTrue(findInPageItem.isEnabled, "\(tabContent) expected to support sharing")
        }
    }

    @MainActor
    func testWhenTabDoesNotSupportSharingThenShareItemIsPresentAndDisabled() throws {
        let tabContentsNotSupportingSharing: [Tab.TabContent] = [
            .url(try XCTUnwrap("duck://favicon/www.example.com".url), credential: nil, source: .ui),
            .subscription(.aboutDuckDuckGo),
            .identityTheftRestoration(.aboutDuckDuckGo),
            .releaseNotes,
            .webExtensionUrl(.aboutDuckDuckGo),
            .newtab,
            .anyHistoryPane,
            .bookmarks,
            .settings(pane: nil)
        ]
        for tabContent in tabContentsNotSupportingSharing {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let shareItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.shareMenuItem })
            XCTAssertFalse(shareItem.isEnabled, "\(tabContent) expected to not support sharing")
        }
    }

    @MainActor
    func testWhenTabSupportsPrintingThenPrintItemIsPresentAndEnabled() throws {
        let tabContentsSupportingPrinting: [Tab.TabContent] = [
            .url(try XCTUnwrap("https://example.com".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("https://duckduckgo.com".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("https://wikipedia.org".url), credential: nil, source: .ui)
        ]
        for tabContent in tabContentsSupportingPrinting {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let printItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.printMenuItem })
            XCTAssertTrue(printItem.isEnabled, "\(tabContent) expected to support printing")
        }
    }

    @MainActor
    func testWhenTabDoesNotSupportPrintingThenPrintItemIsPresentAndDisabled() throws {
        let tabContentsSupportingPrinting: [Tab.TabContent] = [
            .url(try XCTUnwrap("duck://player/abcde12345".url), credential: nil, source: .ui),
            .url(try XCTUnwrap("duck://favicon/www.example.com".url), credential: nil, source: .ui),
            .subscription(.aboutDuckDuckGo),
            .identityTheftRestoration(.aboutDuckDuckGo),
            .releaseNotes,
            .webExtensionUrl(.aboutDuckDuckGo),
            .newtab,
            .anyHistoryPane,
            .bookmarks,
            .settings(pane: nil)
        ]
        for tabContent in tabContentsSupportingPrinting {
            let tab = Tab(content: tabContent)
            tabCollectionViewModel = TabCollectionViewModel(tabCollection: .init(tabs: [tab]))
            tabCollectionViewModel.select(at: .unpinned(0), forceChange: true)
            setupMoreOptionsMenu()
            moreOptionsMenu.update()

            let printItem = try XCTUnwrap(moreOptionsMenu.items.first { $0.title == UserText.printMenuItem })
            XCTAssertFalse(printItem.isEnabled, "\(tabContent) expected to not support printing")
        }
    }

    // MARK: - Feedback sub-menu tests

    func testCorrectItemsAreShown_whenNotInternalAndNotSubscriptionUser() {
        let sut = FeedbackSubMenu(targetting: self,
                                  authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(),
                                  internalUserDecider: MockInternalUserDecider(),
                                  moreOptionsMenuIconsProvider: CurrentMoreOptionsMenuIcons(),
                                  featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.items.count == 4)
        XCTAssertEqual(sut.item(at: 0)?.title, UserText.reportBrokenSite)
        XCTAssertEqual(sut.item(at: 1)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 2)?.title, UserText.reportBrowserProblem)
        XCTAssertEqual(sut.item(at: 3)?.title, UserText.requestNewFeature)
    }

    func testCorrectItemsAreShown_whenNotInternalUserAndSubscriptionUser() {
        let sut = FeedbackSubMenu(targetting: self,
                                  authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(isUserAuthenticated: true),
                                  internalUserDecider: MockInternalUserDecider(),
                                  moreOptionsMenuIconsProvider: CurrentMoreOptionsMenuIcons(),
                                  featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.items.count == 6)
        XCTAssertEqual(sut.item(at: 0)?.title, UserText.reportBrokenSite)
        XCTAssertEqual(sut.item(at: 1)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 2)?.title, UserText.reportBrowserProblem)
        XCTAssertEqual(sut.item(at: 3)?.title, UserText.requestNewFeature)
        XCTAssertEqual(sut.item(at: 4)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 5)?.title, UserText.sendSubscriptionFeedback)
    }

    func testCorrectItemsAreShown_whenInternalUserAndNotSubscriptionUser() {
        let sut = FeedbackSubMenu(targetting: self,
                                  authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(isUserAuthenticated: false),
                                  internalUserDecider: MockInternalUserDecider(isInternalUser: true),
                                  moreOptionsMenuIconsProvider: CurrentMoreOptionsMenuIcons(),
                                  featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.items.count == 6)
        XCTAssertEqual(sut.item(at: 0)?.title, UserText.reportBrokenSite)
        XCTAssertEqual(sut.item(at: 1)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 2)?.title, UserText.reportBrowserProblem)
        XCTAssertEqual(sut.item(at: 3)?.title, UserText.requestNewFeature)
        XCTAssertEqual(sut.item(at: 4)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 5)?.title, "Copy Version")
    }

    func testCorrectItemsAreShown_whenInternalUserAndSubscriptionUser() {
        let sut = FeedbackSubMenu(targetting: self,
                                  authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(isUserAuthenticated: true),
                                  internalUserDecider: MockInternalUserDecider(isInternalUser: true),
                                  moreOptionsMenuIconsProvider: CurrentMoreOptionsMenuIcons(),
                                  featureFlagger: MockFeatureFlagger())

        XCTAssertTrue(sut.items.count == 8)
        XCTAssertEqual(sut.item(at: 0)?.title, UserText.reportBrokenSite)
        XCTAssertEqual(sut.item(at: 1)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 2)?.title, UserText.reportBrowserProblem)
        XCTAssertEqual(sut.item(at: 3)?.title, UserText.requestNewFeature)
        XCTAssertEqual(sut.item(at: 4)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 5)?.title, UserText.sendSubscriptionFeedback)
        XCTAssertEqual(sut.item(at: 6)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 7)?.title, "Copy Version")
    }

    func testCorrectItemsAreShown_whenNewFeedbackFeatureFlagIsOn() {
        let featureFlagger = MockFeatureFlagger()
        let sut = FeedbackSubMenu(targetting: self,
                                  authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(isUserAuthenticated: true),
                                  internalUserDecider: MockInternalUserDecider(isInternalUser: true),
                                  moreOptionsMenuIconsProvider: CurrentMoreOptionsMenuIcons(),
                                  featureFlagger: featureFlagger)

        XCTAssertTrue(sut.items.count == 8)
        XCTAssertEqual(sut.item(at: 0)?.title, UserText.reportBrokenSite)
        XCTAssertEqual(sut.item(at: 1)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 2)?.title, "Report a Browser Problem")
        XCTAssertEqual(sut.item(at: 3)?.title, "Request a New Feature")
        XCTAssertEqual(sut.item(at: 4)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 5)?.title, UserText.sendSubscriptionFeedback)
        XCTAssertEqual(sut.item(at: 6)?.isSeparatorItem, true)
        XCTAssertEqual(sut.item(at: 7)?.title, "Copy Version")
    }

    @MainActor
    func testOpenNewWindowItemsAreInCorrectPosition_whenOpenFireWindowByDefaultChanges() {
        setupMoreOptionsMenu()

        XCTAssertEqual(moreOptionsMenu.items[3].title, UserText.newWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[4].title, UserText.newBurnerWindowMenuItem)

        setupMoreOptionsMenu(isFireWindowDefault: true)

        XCTAssertEqual(moreOptionsMenu.items[3].title, UserText.newBurnerWindowMenuItem)
        XCTAssertEqual(moreOptionsMenu.items[4].title, UserText.newWindowMenuItem)
    }

    // MARK: - Free Trial Badge Visibility

    @MainActor
    func testSubscriptionBadge_ShowsWhenEligibleAndUnderCap() {
        // Given
        let persistor = MockFreeTrialBadgePersistor(initialCount: 3, cap: 4)

        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        setupMoreOptionsMenu(freeTrialBadgePersistor: persistor)

        // When
        let subscriptionItem = moreOptionsMenu.items.first {
            $0.action == #selector(MoreOptionsMenu.openSubscriptionPurchasePage(_:))
        }

        // Then
        XCTAssertNotNil(subscriptionItem, "Subscription item should be present")
        XCTAssertNotNil(subscriptionItem?.view, "Free trial badge should be shown when under view limit and eligible")
    }

    @MainActor
    func testSubscriptionBadge_HidesWhenEligibleAndAtOrAboveCap() {
        // Given
        let persistor = MockFreeTrialBadgePersistor(initialCount: 4, cap: 4)

        mockSubscriptionManager.hasAppStoreProductsAvailable = true
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        setupMoreOptionsMenu(freeTrialBadgePersistor: persistor)

        // When
        let subscriptionItem = moreOptionsMenu.items.first {
            $0.action == #selector(MoreOptionsMenu.openSubscriptionPurchasePage(_:))
        }

        // Then
        XCTAssertNotNil(subscriptionItem, "Subscription item should be present")
        XCTAssertNil(subscriptionItem?.view, "Free trial badge should be hidden when view limit has been reached")
    }

    // MARK: - Win-back Offer

    @MainActor
    func testSubscriptionBadge_ShowsWhenWinBackOfferIsAvailable() {
        // Given
        mockWinBackOfferVisibilityManager.isOfferAvailable = true

        mockSubscriptionManager.hasAppStoreProductsAvailable = true

        setupMoreOptionsMenu()

        // When
        let subscriptionItem = moreOptionsMenu.items.first {
            $0.action == #selector(MoreOptionsMenu.openWinBackOfferPurchasePage(_:))
        }

        // Then
        XCTAssertNotNil(subscriptionItem, "Subscription item should be present")
        XCTAssertNotNil(subscriptionItem?.view, "Win-back offer badge should be shown when available")
    }

    @MainActor
    func testSubscriptionBadge_HidesWhenWinBackOfferIsNotAvailable() {
        // Given
        mockWinBackOfferVisibilityManager.isOfferAvailable = false

        mockSubscriptionManager.hasAppStoreProductsAvailable = true

        setupMoreOptionsMenu()

        // When
        let subscriptionItem = moreOptionsMenu.items.first {
            $0.action == #selector(MoreOptionsMenu.openSubscriptionPurchasePage(_:))
        }

        // Then
        XCTAssertNotNil(subscriptionItem, "Subscription item should be present")
        XCTAssertNil(subscriptionItem?.view, "Win-back offer badge should be hidden when not available")
    }

    // MARK: - Password Manager Promo Helpers

    private var promoIndex: Int? {
        moreOptionsMenu.items.firstIndex { $0.accessibilityIdentifier() == "MoreOptionsMenu.passwordManagerInstallPromo" }
    }

    @MainActor
    private func makePasswordManagerPromoOfferDecider(isExtensionManagementAvailable: Bool) -> PasswordManagerPromoOfferDecider {
        PasswordManagerPromoOfferDecider(availability: MockWebExtensionAvailability(isExtensionManagementAvailable: isExtensionManagementAvailable),
                                         featureFlagger: mockFeatureFlagger,
                                         webExtensionManager: { [weak self] in self?.webExtensionManager },
                                         detectedExtensions: DetectedPasswordManagerExtensionsStore(keyValueStore: promoKeyValueStore, featureFlagger: mockFeatureFlagger),
                                         keyValueStore: promoKeyValueStore)
    }

    /// 1Password is in the catalog, with the promos on.
    @available(macOS 15.4, *)
    @MainActor
    @discardableResult
    private func arrangeOnePasswordInCatalog() throws -> ChromeWebStoreListing {
        mockFeatureFlagger.enableFeatures([.passwordManagerExtensionPromos])
        let listing = try onePasswordListing()
        let manager = MockWebExtensionManager()
        manager.chromeWebStore = MockChromeWebStore(entries: [(ChromeWebStoreID.onePassword.rawValue, listing)])
        webExtensionManager = manager
        return listing
    }

    /// 1Password is in the catalog and was detected in Chrome.
    @available(macOS 15.4, *)
    @MainActor
    @discardableResult
    private func arrangeOnePasswordInChrome() throws -> ChromeWebStoreListing {
        let listing = try arrangeOnePasswordInCatalog()
        DetectedPasswordManagerExtensionsStore(keyValueStore: promoKeyValueStore, featureFlagger: mockFeatureFlagger).record([.onePassword], in: .chrome)
        return listing
    }

    @MainActor
    private func onePasswordListing() throws -> ChromeWebStoreListing {
        let settings = ["id": "id", "name": "1Password", "cwsUri": "https://chromewebstore.google.com/detail/1password"]
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        return try XCTUnwrap(catalog.listing(of: .onePassword))
    }

}

// MARK: - Test Doubles

private final class MockFreeTrialBadgePersistor: FreeTrialBadgePersisting {
    private(set) var viewCount: Int
    private let cap: Int

    init(initialCount: Int, cap: Int) {
        self.viewCount = initialCount
        self.cap = cap
    }

    var hasReachedViewLimit: Bool { viewCount >= cap }

    func incrementViewCount() {
        if viewCount < cap { viewCount += 1 }
    }
}

final class MockSubscriptionAuthenticationStateProvider: SubscriptionAuthenticationStateProvider {
    var isUserAuthenticated: Bool = false

    init(isUserAuthenticated: Bool = false) {
        self.isUserAuthenticated = isUserAuthenticated
    }
}

final class NetworkProtectionVisibilityMock: VPNFeatureGatekeeper {

    var onboardStatusPublisher: AnyPublisher<NetworkProtectionUI.OnboardingStatus, Never> {
        Just(.default).eraseToAnyPublisher()
    }

    var isInstalled: Bool
    var visible: Bool

    init(isInstalled: Bool, visible: Bool) {
        self.isInstalled = isInstalled
        self.visible = visible
    }

    func isVPNVisible() -> Bool {
        return visible
    }

    func shouldUninstallAutomatically() -> Bool {
        return !visible
    }

    func canStartVPN() async throws -> Bool {
        return false
    }

    func disableForAllUsers() async {
        // intentional no-op
    }

    func disableIfUserHasNoAccess() async {
        // Intentional no-op
    }
}

final class MockFreemiumDBPFeature: FreemiumDBPFeature {
    var featureAvailable = false {
        didSet {
            isAvailableSubject.send(featureAvailable)
        }
    }
    var isAvailableSubject = PassthroughSubject<Bool, Never>()

    var mockFeatureFlagEnabled: Bool?
    var mockIsAvailableIgnoringPurchaseCapability: Bool?

    var isFeatureFlagEnabled: Bool {
        mockFeatureFlagEnabled ?? featureAvailable
    }

    var isAvailable: Bool {
        featureAvailable
    }

    var isAvailableIgnoringPurchaseCapability: Bool {
        mockIsAvailableIgnoringPurchaseCapability ?? featureAvailable
    }

    var isAvailablePublisher: AnyPublisher<Bool, Never> {
        return isAvailableSubject.eraseToAnyPublisher()
    }

    func subscribeToDependencyUpdates() {}
}

final class MockFreemiumDBPPresenter: FreemiumDBPPresenter {
    var didCallShowFreemium = false
    var lastEntryPoint: FreemiumDBPEntryPoint?

    func showFreemiumDBPAndSetActivated(entryPoint: FreemiumDBPEntryPoint,
                                        windowControllersManager: WindowControllersManagerProtocol? = nil) {
        didCallShowFreemium = true
        lastEntryPoint = entryPoint
    }
}

// MARK: - Lazy submenu population tests

@MainActor
final class LazyMoreOptionsMenuSubMenuTests: XCTestCase {

    // MARK: FeedbackSubMenu

    func testFeedbackSubMenuHasPlaceholderBeforeOpenWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = FeedbackSubMenu(targetting: NSObject(),
                                     authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(),
                                     internalUserDecider: MockInternalUserDecider(),
                                     moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                     featureFlagger: featureFlagger)
        XCTAssertEqual(submenu.items.count, 1)
    }

    func testFeedbackSubMenuIsPopulatedAfterMenuNeedsUpdateWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = FeedbackSubMenu(targetting: self,
                                     authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(),
                                     internalUserDecider: MockInternalUserDecider(),
                                     moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                     featureFlagger: featureFlagger)
        submenu.menuNeedsUpdate(submenu)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    func testFeedbackSubMenuIsBuiltEagerlyWhenFlagIsOff() {
        let featureFlagger = MockFeatureFlagger()
        let submenu = FeedbackSubMenu(targetting: NSObject(),
                                     authenticationStateProvider: MockSubscriptionAuthenticationStateProvider(),
                                     internalUserDecider: MockInternalUserDecider(),
                                     moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                     featureFlagger: featureFlagger)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    // MARK: ZoomSubMenu

    func testZoomSubMenuHasPlaceholderBeforeOpenWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = ZoomSubMenu(targetting: NSObject(),
                                  tabCollectionViewModel: TabCollectionViewModel(isPopup: false),
                                  moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                  featureFlagger: featureFlagger)
        XCTAssertEqual(submenu.items.count, 1)
    }

    func testZoomSubMenuIsPopulatedAfterMenuNeedsUpdateWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let tabCollectionViewModel = TabCollectionViewModel(isPopup: false)
        let submenu = ZoomSubMenu(targetting: self,
                                  tabCollectionViewModel: tabCollectionViewModel,
                                  moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                  featureFlagger: featureFlagger)
        submenu.menuNeedsUpdate(submenu)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    func testZoomSubMenuIsBuiltEagerlyWhenFlagIsOff() {
        let featureFlagger = MockFeatureFlagger()
        let submenu = ZoomSubMenu(targetting: NSObject(),
                                  tabCollectionViewModel: TabCollectionViewModel(isPopup: false),
                                  moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                  featureFlagger: featureFlagger)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    // MARK: LoginsSubMenu

    func testLoginsSubMenuHasPlaceholderBeforeOpenWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = LoginsSubMenu(targetting: NSObject(),
                                    passwordManagerCoordinator: PasswordManagerCoordinator(bitwardenManagement: nil),
                                    moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                    featureFlagger: featureFlagger)
        XCTAssertEqual(submenu.items.count, 1)
    }

    func testLoginsSubMenuIsPopulatedAfterMenuNeedsUpdateWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = LoginsSubMenu(targetting: self,
                                    passwordManagerCoordinator: PasswordManagerCoordinator(bitwardenManagement: nil),
                                    moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                    featureFlagger: featureFlagger)
        submenu.menuNeedsUpdate(submenu)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    func testLoginsSubMenuIsBuiltEagerlyWhenFlagIsOff() {
        let featureFlagger = MockFeatureFlagger()
        let submenu = LoginsSubMenu(targetting: NSObject(),
                                    passwordManagerCoordinator: PasswordManagerCoordinator(bitwardenManagement: nil),
                                    moreOptionsMenuIconsProvider: MockMoreOpationsMenuIconProvider(),
                                    featureFlagger: featureFlagger)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    // MARK: HelpSubMenu

    func testHelpSubMenuHasPlaceholderBeforeOpenWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = HelpSubMenu(targetting: NSObject(),
                                  featureFlagger: featureFlagger)
        XCTAssertEqual(submenu.items.count, 1)
    }

    func testHelpSubMenuIsPopulatedAfterMenuNeedsUpdateWhenFlagIsOn() {
        let featureFlagger = MockFeatureFlagger(featuresStub: ["lazyMenuRebuild": true])
        let submenu = HelpSubMenu(targetting: self,
                                  featureFlagger: featureFlagger)
        submenu.menuNeedsUpdate(submenu)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }

    func testHelpSubMenuIsBuiltEagerlyWhenFlagIsOff() {
        let featureFlagger = MockFeatureFlagger()
        let submenu = HelpSubMenu(targetting: NSObject(),
                                  featureFlagger: featureFlagger)
        XCTAssertGreaterThan(submenu.items.count, 1)
    }
}

private final class MockWebExtensionAvailability: WebExtensionAvailabilityProviding {
    var isAvailable = false
    var isAutoconsentExtensionAvailable = false
    var isExtensionManagementAvailable: Bool
    var isAppleSurrogateRedirectionEnabled = false

    init(isExtensionManagementAvailable: Bool) {
        self.isExtensionManagementAvailable = isExtensionManagementAvailable
    }
}
