//
//  SubscriptionSettingsViewModelTests.swift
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

import XCTest
import Combine
@testable import DuckDuckGo
@_spi(Testing) @testable import Subscription
@_spi(Testing) import Networking
@_spi(Testing) import PixelKit
@_spi(Testing) import WideEvent
import Persistence

@MainActor
final class SubscriptionSettingsViewModelTests: XCTestCase {

    var sut: SubscriptionSettingsViewModel!
    var mockSubscriptionManager: SubscriptionManagerMock!
    var cancellables = Set<AnyCancellable>()
    var mockFeatureFlagger: MockFeatureFlagger!
    var appStorePurchaseFlow: AppStorePurchaseFlowMock!
    fileprivate var onboardingKeyValueStore: InMemoryThrowingStore!

    override func setUp() {
        super.setUp()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultURL = URL(string: "https://example.com")!
        mockSubscriptionManager.resultStorePurchaseManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        appStorePurchaseFlow = AppStorePurchaseFlowMock()
        mockFeatureFlagger = MockFeatureFlagger()
        onboardingKeyValueStore = InMemoryThrowingStore()
        cancellables = Set<AnyCancellable>()
    }

    override func tearDown() {
        sut = nil
        mockSubscriptionManager = nil
        appStorePurchaseFlow = nil
        cancellables.removeAll()
        super.tearDown()
    }

    // MARK: - Presentation State

    func testPresentationState_UsesInitialConfigurationBeforeRefresh() {
        sut = makeSUT(initialConfiguration: .expired)

        XCTAssertEqual(sut.state.presentationState, .expired)
    }

    func testSubscriptionManagement_WhenActiveDefaultHasNotResolved_IsLoading() {
        sut = makeSUT(initialConfiguration: .subscribed)
        XCTAssertTrue(sut.isResolvingSubscriptionManagement)

        sut = makeSUT(initialConfiguration: .expired)
        XCTAssertTrue(sut.isResolvingSubscriptionManagement)
    }

    func testSubscriptionManagement_WhenInitialLookupsFail_StopsLoadingAndAllowsActivationRecovery() async {
        mockSubscriptionManager.resultSubscription = .failure(SubscriptionManagerError.noLocalSubscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT(initialConfiguration: .subscribed)
        let lookupFinished = expectation(description: "Both initial subscription lookups finished")
        sut.$state
            .filter { [mockSubscriptionManager] state in
                mockSubscriptionManager?.getSubscriptionCallCount == 2 &&
                    state.hasCompletedSubscriptionLookup &&
                    !state.isLoadingSubscriptionInfo
            }
            .first()
            .sink { _ in lookupFinished.fulfill() }
            .store(in: &cancellables)

        sut.onFirstAppear()
        await fulfillment(of: [lookupFinished], timeout: 15.0)

        XCTAssertEqual(sut.state.presentationState, .activating)
        XCTAssertFalse(sut.isResolvingSubscriptionManagement)
        XCTAssertFalse(sut.state.presentationState.showsSubscriptionManagement)
    }

    func testPresentationState_WhenActiveSubscriptionLoads_ReplacesActivatingDefault() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        sut = makeSUT(initialConfiguration: .activating)

        await waitForPresentationState(.subscribed)

        XCTAssertEqual(sut.state.presentationState, .subscribed)
        XCTAssertFalse(sut.isResolvingSubscriptionManagement)
    }

    func testPresentationState_WhenExpiredSubscriptionLoads_ReplacesSubscribedDefault() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT(initialConfiguration: .subscribed)

        await waitForPresentationState(.expired)

        XCTAssertEqual(sut.state.presentationState, .expired)
    }

    func testPresentationState_WhenRefreshFindsNoSubscription_BecomesActivating() async {
        mockSubscriptionManager.resultSubscription = nil
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT(initialConfiguration: .expired)

        await waitForPresentationState(.activating)

        XCTAssertEqual(sut.state.presentationState, .activating)
    }

    func testPresentationState_WhenSubscriptionChangesWhileViewIsOpen_UsesRefreshedState() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        sut = makeSUT(initialConfiguration: .activating)
        await waitForPresentationState(.subscribed)

        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired))
        let expired = expectationForPresentationState(.expired)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
        await fulfillment(of: [expired], timeout: 5.0)

        XCTAssertEqual(sut.state.presentationState, .expired)
        XCTAssertEqual(sut.state.subscriptionInfo?.status, .expired)
    }

    func testPresentationState_WhenExpiredSubscriptionRenewsWhileViewIsOpen_UsesRefreshedState() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT(initialConfiguration: .subscribed)
        await waitForPresentationState(.expired)

        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        let subscribed = expectationForPresentationState(.subscribed)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
        await fulfillment(of: [subscribed], timeout: 5.0)

        XCTAssertEqual(sut.state.presentationState, .subscribed)
        XCTAssertEqual(sut.state.subscriptionInfo?.status, .autoRenewable)
    }

    func testPresentationState_WhenActiveSubscriptionHasNoEntitlements_RemainsActivating() async {
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1)],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable,
                                                                                                    tier: .plus,
                                                                                                    availableChanges: availableChanges))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = []
        sut = makeSUT(initialConfiguration: .activating)

        await waitForSubscriptionUpdate()

        XCTAssertEqual(sut.state.presentationState, .activating)
        XCTAssertFalse(sut.shouldShowViewAllPlans)
        XCTAssertFalse(sut.shouldShowUpgrade)
        XCTAssertNil(sut.tierBadgeToDisplay)
    }

    func testPresentationState_WhenActiveSubscriptionEntitlementsAreLoading_KeepsManagementLoading() async {
        let activeSubscription = SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .plus)
        let entitlementStatus = EntitlementStatus(enabledEntitlements: [.networkProtection])
        let responseGate = EntitlementResponseGate(response: entitlementStatus)
        mockSubscriptionManager.resultSubscription = .success(activeSubscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.getAllEntitlementStatusHandler = {
            await responseGate.nextResponse()
        }
        sut = makeSUT(initialConfiguration: .subscribed)

        sut.onFirstAppear()
        await responseGate.waitUntilFirstRequestIsSuspended()

        XCTAssertEqual(sut.state.presentationState, .activating)
        XCTAssertTrue(sut.isResolvingSubscriptionManagement)
        XCTAssertFalse(sut.shouldShowViewAllPlans)
        XCTAssertFalse(sut.shouldShowUpgrade)
        XCTAssertNil(sut.tierBadgeToDisplay)

        let subscribed = expectationForPresentationState(.subscribed)
        await responseGate.resumeFirstRequest()
        await fulfillment(of: [subscribed], timeout: 15.0)

        XCTAssertFalse(sut.isResolvingSubscriptionManagement)
    }

    func testPresentationState_WhenEntitlementsActivateWhileViewIsOpen_BecomesSubscribed() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = []
        sut = makeSUT(initialConfiguration: .activating)
        await waitForSubscriptionUpdate()

        mockSubscriptionManager.resultFeatures = [.networkProtection]
        let subscribed = expectationForPresentationState(.subscribed)
        postEntitlementsDidChange(mockSubscriptionManager.resultFeatures)
        await fulfillment(of: [subscribed], timeout: 5.0)

        XCTAssertEqual(sut.state.presentationState, .subscribed)
    }

    func testPresentationState_WhenEntitlementsDisappearWhileViewIsOpen_BecomesActivating() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        sut = makeSUT(initialConfiguration: .subscribed)
        await waitForSubscriptionUpdate()
        XCTAssertEqual(sut.state.presentationState, .subscribed)

        mockSubscriptionManager.resultFeatures = []
        let activating = expectationForPresentationState(.activating)
        postEntitlementsDidChange(mockSubscriptionManager.resultFeatures)
        await fulfillment(of: [activating], timeout: 5.0)

        XCTAssertEqual(sut.state.presentationState, .activating)
    }

    func testOnboardingRefreshContext_WhenEntitlementsChangeWithinSubscribedState_UsesNewSnapshot() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        sut = makeSUT(initialConfiguration: .activating)
        await waitForPresentationState(.subscribed)
        let previousContext = sut.state.onboardingRefreshContext

        mockSubscriptionManager.resultFeatures = [.networkProtection, .dataBrokerProtection]
        let contextUpdated = expectation(description: "Onboarding refresh context uses new entitlements")
        sut.$state
            .map(\.onboardingRefreshContext)
            .filter { $0 != previousContext && $0.presentationState == .subscribed }
            .first()
            .sink { _ in contextUpdated.fulfill() }
            .store(in: &cancellables)
        postEntitlementsDidChange(mockSubscriptionManager.resultFeatures)
        await fulfillment(of: [contextUpdated], timeout: 5.0)

        XCTAssertEqual(sut.state.onboardingRefreshContext.entitlementStatus,
                       EntitlementStatus(enabledEntitlements: mockSubscriptionManager.resultFeatures))
    }

    func testPresentationState_WhenOlderRefreshCompletesLast_DoesNotOverwriteNewerState() async {
        let activeSubscription = SubscriptionMockFactory.subscription(status: .autoRenewable)
        let expiredSubscription = SubscriptionMockFactory.subscription(status: .expired)
        let responseGate = SubscriptionResponseGate(secondResponse: expiredSubscription)
        mockSubscriptionManager.getSubscriptionHandler = { _ in
            await responseGate.nextResponse()
        }
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]
        sut = makeSUT(initialConfiguration: .subscribed)

        NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
        await responseGate.waitUntilFirstRequestIsSuspended()

        let expired = expectationForPresentationState(.expired)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
        await fulfillment(of: [expired], timeout: 5.0)

        let staleActive = expectationForPresentationState(.subscribed)
        staleActive.isInverted = true
        await responseGate.resumeFirstRequest(with: activeSubscription)
        await fulfillment(of: [staleActive], timeout: 0.5)

        XCTAssertEqual(sut.state.presentationState, .expired)
        XCTAssertEqual(sut.state.subscriptionInfo?.status, .expired)
    }

    // MARK: - Tier Badge Display Tests

    func testTierBadgeToDisplay_WhenNoSubscriptionInfo_ReturnsNil() {
        // Given - No subscription set
        mockSubscriptionManager.resultSubscription = nil
        sut = makeSUT()

        // Then
        XCTAssertNil(sut.tierBadgeToDisplay)
    }

    func testTierBadgeToDisplay_WhenSubscriptionHasNoTier_ReturnsNil() async {
        // Given - Subscription without tier
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: nil))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When - trigger fetch
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertNil(sut.tierBadgeToDisplay)
    }

    func testTierBadgeToDisplay_WhenProTier_AlwaysReturnsPro() async {
        // Given - Pro tier with feature flag OFF
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .pro))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When - trigger fetch
        await waitForSubscriptionUpdate()

        // Then - Pro tier always shows regardless of feature flag
        XCTAssertEqual(sut.tierBadgeToDisplay, .pro)
    }

    func testTierBadgeToDisplay_WhenPlusTier_ReturnsPlus() async {
        // Given - Plus tier with feature flag ON
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When - trigger fetch
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertEqual(sut.tierBadgeToDisplay, .plus)
    }

    // MARK: - View All Plans Visibility Tests

    func testShouldShowViewAllPlans_WhenNoSubscription_ReturnsFalse() {
        // Given - No subscription
        mockSubscriptionManager.resultSubscription = nil
        sut = makeSUT()

        // Then
        XCTAssertFalse(sut.shouldShowViewAllPlans)
    }

    func testShouldShowViewAllPlans_WhenSubscriptionInactive_ReturnsFalse() async {
        // Given - Inactive subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertFalse(sut.shouldShowViewAllPlans)
    }

    func testShouldShowViewAllPlans_WhenActiveSubscription_ReturnsTrue() async {
        // Given - Active subscription with feature flag ON
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertTrue(sut.shouldShowViewAllPlans)
    }

    func testShouldShowViewAllPlans_WhenActiveProTierSubscription_ReturnsTrue() async {
        // Given - Active Pro tier subscription with feature flag OFF
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, tier: .pro))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then - Pro tier shows View All Plans even without feature flag
        XCTAssertTrue(sut.shouldShowViewAllPlans)
    }

    // MARK: - View All Plans Action Tests

    func testViewAllPlans_WhenApplePlatform_SetsIsShowingPlansViewTrue() async {
        // Given - Apple platform subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When
        sut.navigateToPlans()

        // Then
        XCTAssertTrue(sut.state.isShowingPlansView)
    }

    func testViewAllPlans_WhenGooglePlatform_SetsIsShowingGoogleViewTrue() async {
        // Given - Google platform subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .google, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When
        sut.navigateToPlans()

        // Then
        XCTAssertTrue(sut.state.isShowingGoogleView)
    }

    func testViewAllPlans_WhenStripePlatform_SetsIsShowingPlansViewTrue() async {
        // Given - Stripe platform subscription (same as Apple: navigateToPlans sets isShowingPlansView)
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.customerPortalURL = URL(string: "https://stripe.com/portal")!
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When
        sut.navigateToPlans()

        // Then
        XCTAssertTrue(sut.state.isShowingPlansView)
    }

    func testViewAllPlans_WhenUnknownPlatform_SetsIsShowingInternalSubscriptionNoticeTrue() async {
        // Given - Unknown platform subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .unknown, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When
        sut.navigateToPlans()

        // Then
        XCTAssertTrue(sut.state.isShowingInternalSubscriptionNotice)
    }

    func testDisplayPlansView_UpdatesState() {
        // Given
        sut = makeSUT()
        XCTAssertFalse(sut.state.isShowingPlansView)

        // When
        sut.displayPlansView(true)

        // Then
        XCTAssertTrue(sut.state.isShowingPlansView)

        // When
        sut.displayPlansView(false)

        // Then
        XCTAssertFalse(sut.state.isShowingPlansView)
    }

    // MARK: - Upgrade Section Visibility Tests

    func testShouldShowUpgrade_WhenNoSubscription_ReturnsFalse() {
        // Given - No subscription
        mockSubscriptionManager.resultSubscription = nil
        sut = makeSUT()

        // Then
        XCTAssertFalse(sut.shouldShowUpgrade)
    }

    func testShouldShowUpgrade_WhenSubscriptionInactive_ReturnsFalse() async {
        // Given - Inactive subscription with available upgrades
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1)],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .expired,
            tier: .plus,
            availableChanges: availableChanges
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertFalse(sut.shouldShowUpgrade)
    }

    func testShouldShowUpgrade_WhenNoAvailableUpgrades_ReturnsFalse() async {
        // Given - Active subscription with feature flag ON but no available upgrades
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .plus,
            availableChanges: DuckDuckGoSubscription.AvailableChanges(upgrade: [], downgrade: [])
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertFalse(sut.shouldShowUpgrade)
    }

    func testShouldShowUpgrade_WhenAllConditionsMet_ReturnsTrue() async {
        // Given - Active subscription with feature flag ON and available upgrades
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1)],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .plus,
            availableChanges: availableChanges
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertTrue(sut.shouldShowUpgrade)
    }

    // MARK: - First Available Upgrade Tier Tests

    func testFirstAvailableUpgradeTier_WhenNoSubscription_ReturnsNil() {
        // Given
        mockSubscriptionManager.resultSubscription = nil
        sut = makeSUT()

        // Then
        XCTAssertNil(sut.firstAvailableUpgradeTier)
    }

    func testFirstAvailableUpgradeTier_WhenNoAvailableChanges_ReturnsNil() async {
        // Given
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .plus,
            availableChanges: nil
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertNil(sut.firstAvailableUpgradeTier)
    }

    func testFirstAvailableUpgradeTier_WhenEmptyUpgrades_ReturnsNil() async {
        // Given
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .plus,
            availableChanges: DuckDuckGoSubscription.AvailableChanges(upgrade: [], downgrade: [])
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then
        XCTAssertNil(sut.firstAvailableUpgradeTier)
    }

    func testFirstAvailableUpgradeTier_ReturnsTierWithLowestOrder() async {
        // Given - Multiple upgrades with different orders
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [
                DuckDuckGoSubscription.TierChange(tier: "ultra", productIds: [], order: 3),
                DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1),
                DuckDuckGoSubscription.TierChange(tier: "premium", productIds: [], order: 2)
            ],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .plus,
            availableChanges: availableChanges
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then - Should return "pro" (lowest order = 1)
        XCTAssertEqual(sut.firstAvailableUpgradeTier, "pro")
    }

    // MARK: - Navigate To Plans (Upgrade) Action Tests

    func testNavigateToPlans_WithTier_WhenApplePlatform_SetsIsShowingUpgradeViewTrue() async {
        // Given - Apple platform subscription
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1)],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            platform: .apple,
            tier: .plus,
            availableChanges: availableChanges
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When - pass tier to simulate upgrade button click
        sut.navigateToPlans(tier: "pro")

        // Then
        XCTAssertTrue(sut.state.isShowingUpgradeView)
        XCTAssertFalse(sut.state.isShowingPlansView)
        XCTAssertEqual(sut.state.pendingUpgradeTier, "pro")
    }

    func testNavigateToPlans_WithoutTier_WhenApplePlatform_SetsIsShowingPlansViewTrue() async {
        // Given - Apple platform subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            platform: .apple,
            tier: .plus
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When - no tier means "View All Plans" not upgrade
        sut.navigateToPlans()

        // Then
        XCTAssertTrue(sut.state.isShowingPlansView)
        XCTAssertFalse(sut.state.isShowingUpgradeView)
    }

    func testNavigateToPlans_WithTier_WhenGooglePlatform_SetsIsShowingGoogleViewTrue() async {
        // Given - Google platform subscription
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            platform: .google,
            tier: .plus
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        // When - pass tier to simulate upgrade button click
        sut.navigateToPlans(tier: "pro")

        // Then - Google shows the same view regardless of tier
        XCTAssertTrue(sut.state.isShowingGoogleView)
    }

    func testDisplayUpgradeView_UpdatesState() {
        // Given
        sut = makeSUT()
        XCTAssertFalse(sut.state.isShowingUpgradeView)

        // When
        sut.displayUpgradeView(true)

        // Then
        XCTAssertTrue(sut.state.isShowingUpgradeView)

        // When
        sut.displayUpgradeView(false)

        // Then
        XCTAssertFalse(sut.state.isShowingUpgradeView)
    }

    // MARK: - Pending Plan Tests

    func testSubscriptionDetails_WhenPendingPlanExists_ShowsDowngradeCopy() async {
        // Given - Subscription with a pending downgrade plan
        let pendingPlan = DuckDuckGoSubscription.PendingPlan(
            productId: "ddg-privacy-pro-monthly-plus",
            billingPeriod: .monthly,
            effectiveAt: Date(timeIntervalSince1970: 1711557633),
            status: "pending",
            tier: .plus
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .pro,
            pendingPlans: [pendingPlan]
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        let expectation = expectation(description: "Subscription details updated")
        sut.$state
            .map { $0.subscriptionDetails }
            .filter { !$0.isEmpty }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.onFirstAppear()
        await fulfillment(of: [expectation], timeout: 2.0)

        // Then - Should show pending downgrade message
        XCTAssertFalse(sut.state.subscriptionDetails.isEmpty)
        XCTAssertTrue(sut.state.subscriptionDetails.contains("Plus"))
        XCTAssertTrue(sut.state.subscriptionDetails.contains("Monthly"))
    }

    func testExpiringHeaderDetails_WhenPendingDowngradeExists_IsNil() async {
        let pendingPlan = DuckDuckGoSubscription.PendingPlan(
            productId: "ddg-privacy-pro-monthly-plus",
            billingPeriod: .monthly,
            effectiveAt: Date(timeIntervalSince1970: 1711557633),
            status: "pending",
            tier: .plus
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .notAutoRenewable,
            tier: .pro,
            pendingPlans: [pendingPlan]
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        let expectation = expectation(description: "Subscription details updated")
        sut.$state
            .map { $0.subscriptionDetails }
            .filter { !$0.isEmpty }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.onFirstAppear()
        await fulfillment(of: [expectation], timeout: 2.0)

        XCTAssertNotNil(sut.state.cancelPendingDowngradeDetails)
        XCTAssertNil(sut.state.expiringHeaderDetails)
    }

    func testExpiringHeaderDetails_WhenNotAutoRenewable_PutsDateOnItsOwnLine() async throws {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        let expectation = expectation(description: "Subscription details updated")
        sut.$state
            .map { $0.subscriptionDetails }
            .filter { !$0.isEmpty }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.onFirstAppear()
        await fulfillment(of: [expectation], timeout: 2.0)

        let details = try XCTUnwrap(sut.state.expiringHeaderDetails)
        XCTAssertTrue(details.hasPrefix("Your subscription will expire on\n"))
        XCTAssertFalse(details.contains(" \n"))
    }

    func testSubscriptionDetails_WhenNoPendingPlan_ShowsRenewalCopy() async {
        // Given - Subscription without pending plan
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .pro,
            pendingPlans: nil
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then - Should show standard renewal message
        XCTAssertNotNil(sut.state.subscriptionDetails)
        XCTAssertTrue(sut.state.subscriptionDetails.contains("renews") == true)
    }

    func testSubscriptionDetails_WhenEmptyPendingPlans_ShowsRenewalCopy() async {
        // Given - Subscription with empty pending plans array
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .pro,
            pendingPlans: []
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then - Should show standard renewal message (empty array = no pending plan)
        XCTAssertNotNil(sut.state.subscriptionDetails)
        XCTAssertTrue(sut.state.subscriptionDetails.contains("renews") == true)
    }

    func testSubscriptionDetails_WhenPendingPlanSameTierAsCurrent_ShowsRenewalCopyAndNoBanner() async {
        // Given - Crossgrade: pending plan has same tier as current (e.g. Pro yearly → Pro monthly)
        // Downgrade copy and banner should not be shown; normal renewal copy only
        let pendingPlan = DuckDuckGoSubscription.PendingPlan(
            productId: "ddg-privacy-pro-monthly-renews",
            billingPeriod: .monthly,
            effectiveAt: Date(timeIntervalSince1970: 1711557633),
            status: "pending",
            tier: .pro
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .pro,
            pendingPlans: [pendingPlan]
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        
        // When
        await waitForSubscriptionUpdate()
        
        // Then - Should show normal renewal/expiry copy, not pending downgrade
        XCTAssertFalse(sut.state.subscriptionDetails.isEmpty)
        XCTAssertTrue(sut.state.subscriptionDetails.contains("renews"),
                      "Expected renewal copy, got: \(sut.state.subscriptionDetails)")
        XCTAssertNil(sut.state.cancelPendingDowngradeDetails,
                     "Banner should be hidden for same-tier pending plan (crossgrade)")
    }

    func testShouldShowUpgrade_WhenPendingPlanExists_ReturnsFalse() async {
        // Given - Active subscription with pending plan and available upgrades
        let pendingPlan = DuckDuckGoSubscription.PendingPlan(
            productId: "ddg-privacy-pro-monthly-plus",
            billingPeriod: .monthly,
            effectiveAt: Date(),
            status: "pending",
            tier: .plus
        )
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(
            upgrade: [DuckDuckGoSubscription.TierChange(tier: "pro", productIds: [], order: 1)],
            downgrade: []
        )
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            tier: .pro,
            availableChanges: availableChanges,
            pendingPlans: [pendingPlan]
        ))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        // When
        await waitForSubscriptionUpdate()

        // Then - Should NOT show upgrade when there's a pending plan
        XCTAssertFalse(sut.shouldShowUpgrade)
    }

    // MARK: - Cancel Pending Downgrade

    func testCancelPendingDowngrade_WhenAppleSubscriptionNoCurrentProductId_DoesNotInvokePerformer() async {
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple, tier: .plus)
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        let mockPerformer = MockSubscriptionFlowsExecuter()
        sut = makeSUT(subscriptionFlowsExecuter: mockPerformer)
        await waitForSubscriptionUpdate()

        sut.cancelPendingDowngrade()

        try? await Task.sleep(nanoseconds: 100_000_000) // Allow runCancelHandler task to complete
        XCTAssertNil(mockPerformer.capturedProductId)
    }

    func testCancelPendingDowngrade_WhenAppleSubscriptionWithAvailableChangesCurrentProductId_InvokesPerformerWithCurrentProductId() async {
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(upgrade: [], downgrade: [], currentProductId: "be-current-product-id")
        let subscription = SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            platform: .apple,
            tier: .plus,
            availableChanges: availableChanges
        )
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        let mockPerformer = MockSubscriptionFlowsExecuter()
        let performerCalled = expectation(description: "Tier change performer called")
        mockPerformer.onPerformTierChange = { performerCalled.fulfill() }

        sut = makeSUT(subscriptionFlowsExecuter: mockPerformer)
        await waitForSubscriptionUpdate()

        sut.cancelPendingDowngrade()

        await fulfillment(of: [performerCalled], timeout: 5.0)
        XCTAssertEqual(mockPerformer.capturedProductId, "be-current-product-id")
    }

    func testCancelPendingDowngrade_WhenGoogleSubscription_ShowsGoogleView() async {
        mockSubscriptionManager.resultSubscription = .success(
            SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .google, tier: .plus))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await waitForSubscriptionUpdate()

        sut.cancelPendingDowngrade()

        XCTAssertTrue(sut.state.isShowingGoogleView)
    }

    func testCancelPendingDowngrade_WhenNoSubscriptionInfo_ShowsInternalNotice() {
        mockSubscriptionManager.resultSubscription = nil
        mockSubscriptionManager.resultTokenContainer = nil
        sut = makeSUT()

        sut.cancelPendingDowngrade()

        XCTAssertTrue(sut.state.isShowingInternalSubscriptionNotice)
    }

    func testSetCancelDowngradeStatus_WhenIdle_SetsCancelDowngradeTransactionStatusToNil() async {
        let subscription = SubscriptionMockFactory.subscription(
            status: .autoRenewable,
            platform: .apple,
            tier: .plus,
            availableChanges: DuckDuckGoSubscription.AvailableChanges(upgrade: [], downgrade: [], currentProductId: "test-product-id"))
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let mockPerformer = MockSubscriptionFlowsExecuter()
        let performerCalled = expectation(description: "Performer called")
        mockPerformer.onPerformTierChange = { [weak mockPerformer] in
            mockPerformer?.setTransactionStatus?(.idle)
            performerCalled.fulfill()
        }
        sut = makeSUT(subscriptionFlowsExecuter: mockPerformer)
        await waitForSubscriptionUpdate()

        sut.cancelPendingDowngrade()
        await fulfillment(of: [performerCalled], timeout: 5.0)

        XCTAssertNil(sut.state.cancelDowngradeTransactionStatus)
    }

    func testSetCancelDowngradeError_SetsCancelDowngradeErrorInState() async {
        sut = makeSUT()
        let error = AppStorePurchaseFlowError.purchaseFailed(NSError(domain: "Test", code: -1))

        sut.setCancelDowngradeError(error)

        XCTAssertEqual(sut.state.cancelDowngradeError, .purchaseFailed)
    }

    func testClearCancelDowngradeError_ClearsErrorInState() {
        sut = makeSUT()
        sut.setCancelDowngradeError(AppStorePurchaseFlowError.purchaseFailed(NSError(domain: "Test", code: -1)))

        sut.clearCancelDowngradeError()

        XCTAssertNil(sut.state.cancelDowngradeError)
    }

    // MARK: - Onboarding State

    func testRefreshOnboardingState_BeforeCalled_DefaultsToHidden() {
        sut = makeSUT()

        guard case .hidden = sut.onboardingSetupState else {
            return XCTFail("Expected .hidden, got \(sut.onboardingSetupState)")
        }
    }

    /// `MockFeatureFlagger.assignedCohort` always returns `nil` here, so this only covers the enrollment branch;
    /// the other branches are covered in `SubscriptionOnboardingExperimentTests`.
    func testRefreshOnboardingState_WhenNotEnrolledInExperiment_ResolvesToHidden() async {
        sut = makeSUT()
        var persistor = SubscriptionOnboardingProgressPersistor(keyValueStore: onboardingKeyValueStore)
        persistor.recordPostCheckoutFlowStartedIfNeeded(now: Date())

        await sut.refreshOnboardingState(isPIRAvailable: true)

        guard case .hidden = sut.onboardingSetupState else {
            return XCTFail("Expected .hidden, got \(sut.onboardingSetupState)")
        }
    }

    // MARK: - Cancellation Flow

    func testIsEligibleToCancel_WhenFlagOnAndAutoRenewingApple_ReturnsTrue() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await waitForSubscriptionUpdate()

        XCTAssertTrue(sut.isEligibleToCancel)
    }

    func testIsEligibleToCancel_WhenFlagOnAndAppleTrial_ReturnsTrue() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable,
                                                                platform: .apple,
                                                                activeOffers: [DuckDuckGoSubscription.Offer(type: .trial)])
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await loadSubscriptionWithoutRefresh()

        XCTAssertTrue(subscription.hasActiveTrialOffer)
        XCTAssertTrue(sut.isEligibleToCancel)
    }

    func testIsEligibleToCancel_WhenFlagOnAndNotApple_ReturnsFalse() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        for platform in [DuckDuckGoSubscription.Platform.stripe, .google, .unknown] {
            mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: platform))
            sut = makeSUT()
            await loadSubscriptionWithoutRefresh()

            XCTAssertFalse(sut.isEligibleToCancel, "Expected ineligible for \(platform)")
        }
    }

    func testIsEligibleToCancel_WhenFlagOnAndNotAutoRenewing_ReturnsFalse() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        for status in [DuckDuckGoSubscription.Status.notAutoRenewable, .gracePeriod, .inactive, .expired, .unknown] {
            mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: status, platform: .apple))
            sut = makeSUT()
            await loadSubscriptionWithoutRefresh()

            XCTAssertFalse(sut.isEligibleToCancel, "Expected ineligible for \(status)")
        }
    }

    func testIsEligibleToCancel_WhenNoSubscription_ReturnsFalse() {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        sut = makeSUT()

        XCTAssertFalse(sut.isEligibleToCancel)
    }

    func testIsEligibleToCancel_WhenFlagOnAndNotEnglishUS_ReturnsFalse() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        for identifier in ["en_GB", "es_US", "de_DE", "en"] {
            sut = makeSUT(locale: Locale(identifier: identifier))
            await waitForSubscriptionUpdate()

            XCTAssertFalse(sut.isEligibleToCancel, "Expected ineligible for \(identifier)")
            XCTAssertNotEqual(sut.subscriptionManageButtonText, UserText.subscriptionManageSubscription)
        }
    }

    func testIsEligibleToCancel_WhenFlagChangesWhileRunning_FollowsTheFlag() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await waitForSubscriptionUpdate()
        XCTAssertFalse(sut.isEligibleToCancel)

        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        XCTAssertTrue(sut.isEligibleToCancel)

        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertFalse(sut.isEligibleToCancel)
    }

    func testSubscriptionManageButtonText_WhenAutoRenewingApple_FollowsTheFlag() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await waitForSubscriptionUpdate()
        XCTAssertEqual(sut.subscriptionManageButtonText, UserText.subscriptionManagePayment)

        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        XCTAssertEqual(sut.subscriptionManageButtonText, UserText.subscriptionManageSubscription)
    }

    func testSubscriptionManageButtonText_WhenCancelledAppleAndFlagOn_ShowsManageSubscriptionWithoutCancelRow() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await waitForSubscriptionUpdate()

        XCTAssertEqual(sut.subscriptionManageButtonText, UserText.subscriptionManageSubscription)
        XCTAssertFalse(sut.isEligibleToCancel)
    }

    func testSubscriptionManageButtonText_WhenStripeAndFlagOn_ShowsManagePayment() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()

        await waitForSubscriptionUpdate()

        XCTAssertEqual(sut.subscriptionManageButtonText, UserText.subscriptionManagePayment)
    }

    func testCancelSubscriptionTapped_ReportsCancelSubscriptionTapped() {
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)

        sut.cancelSubscriptionTapped()

        XCTAssertEqual(instrumentation.cancelSubscriptionTappedCount, 1)
        XCTAssertEqual(instrumentation.appStoreSubscriptionCancelledCount, 0)
    }

    func testManageSubscription_WhenAppleAndCancellationFlowOn_StartsCancellationJourneyFromManageSubscription() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        await assertManageSubscriptionStartsCancellationJourney(platform: .apple, expected: .manageSubscription)
    }

    func testManageSubscription_WhenCancellationFlowOff_StartsCancellationJourneyFromManagePaymentOrCancel() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        await assertManageSubscriptionStartsCancellationJourney(platform: .stripe, expected: .managePaymentOrCancel)
    }

    func testManageSubscription_WhenStripePortalLoads_ReportsManageSubscriptionSheetShown() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.customerPortalURL = URL(string: "https://billing.stripe.com/p/session/test")!
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()
        let shown = expectation(description: "Manage subscription sheet shown reported")
        instrumentation.onManageSubscriptionSheetShown = { shown.fulfill() }

        sut.manageSubscription()

        await fulfillment(of: [shown], timeout: 5.0)
        XCTAssertEqual(instrumentation.manageSubscriptionSheetShownCount, 1)
        XCTAssertTrue(instrumentation.stripePortalFailures.isEmpty)
    }

    func testManageSubscription_WhenStripePortalURLFails_ReportsStripePortalFailed() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.customerPortalURL = nil
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()
        let failed = expectation(description: "Stripe portal failure reported")
        instrumentation.onStripePortalFailed = { failed.fulfill() }

        sut.manageSubscription()

        await fulfillment(of: [failed], timeout: 5.0)
        XCTAssertEqual(instrumentation.stripePortalFailures.count, 1)
    }

    func testDisplayStripeView_WhenPortalClosesAfterManageSubscription_RefreshesSubscriptionWithoutAppStorePixel() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        sut.manageSubscription()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .stripe))
        let refetched = expectation(forSubscriptionStatus: .notAutoRenewable)
        sut.displayStripeView(false)

        await fulfillment(of: [refetched], timeout: 5.0)
        XCTAssertEqual(instrumentation.appStoreSubscriptionCancelledCount, 0)
    }

    func testDisplayStripeView_WhenClosedWithoutManageSubscription_DoesNotRefreshSubscription() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .stripe))
        let refetched = expectation(forSubscriptionStatus: .notAutoRenewable)
        refetched.isInverted = true
        sut.displayStripeView(false)

        await fulfillment(of: [refetched], timeout: 1.0)
    }

    func testManageSubscription_WhenAppleInactiveAndFlagOn_DoesNotRefetchOrFireCancelled() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        await assertManageSubscriptionWhenAppleInactiveDoesNotRefetchOrFireCancelled()
    }

    func testManageSubscription_WhenAppleInactiveAndFlagOff_DoesNotRefetchOrFireCancelled() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        await assertManageSubscriptionWhenAppleInactiveDoesNotRefetchOrFireCancelled()
    }

    func testOpenStoreCancellation_WhenInactive_DoesNotRefetchOrFireCancelled() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionCancellationFlow]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        await sut.openStoreCancellation()

        XCTAssertEqual(sut.state.subscriptionInfo?.status, .expired)
        XCTAssertEqual(instrumentation.appStoreSubscriptionCancelledCount, 0)
    }

    // MARK: - Keep Subscription

    func testIsEligibleToKeepSubscription_WhenFlagChangesWhileRunning_FollowsTheFlag() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        XCTAssertFalse(sut.isEligibleToKeepSubscription)

        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        XCTAssertTrue(sut.isEligibleToKeepSubscription)

        mockFeatureFlagger.enabledFeatureFlags = []
        XCTAssertFalse(sut.isEligibleToKeepSubscription)
    }

    func testIsEligibleToKeepSubscription_WhenFlagOnAndNotApple_ReturnsFalse() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        for platform in [DuckDuckGoSubscription.Platform.stripe, .google, .unknown] {
            mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: platform))
            sut = makeSUT()
            await loadSubscriptionWithoutRefresh()

            XCTAssertFalse(sut.isEligibleToKeepSubscription, "Expected ineligible for \(platform)")
        }
    }

    func testIsEligibleToKeepSubscription_WhenFlagOnAndNotExpiring_ReturnsFalse() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        for status in [DuckDuckGoSubscription.Status.autoRenewable, .gracePeriod, .inactive, .expired, .unknown] {
            mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: status, platform: .apple))
            sut = makeSUT()
            await loadSubscriptionWithoutRefresh()

            XCTAssertFalse(sut.isEligibleToKeepSubscription, "Expected ineligible for \(status)")
        }
    }

    func testIsEligibleToKeepSubscription_WhenFlagOnAndNotEnglishUS_ReturnsTrue() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        sut = makeSUT(locale: Locale(identifier: "de_DE"))
        await loadSubscriptionWithoutRefresh()

        XCTAssertTrue(sut.isEligibleToKeepSubscription)
    }

    func testKeepSubscription_WhenRepurchaseSucceeds_ShowsConfirmedStatusWhenLoadingEnds() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertTrue(appStorePurchaseFlow.keepSubscriptionCalled)
        XCTAssertFalse(sut.state.isKeepingSubscription)
        XCTAssertEqual(sut.state.subscriptionInfo?.status, .autoRenewable)
        XCTAssertFalse(sut.isEligibleToKeepSubscription)
    }

    func testKeepSubscription_ShowsLoadingFromTapUntilDone() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        var loadingStates: [Bool] = []
        sut.$state
            .map(\.isKeepingSubscription)
            .removeDuplicates()
            .sink { loadingStates.append($0) }
            .store(in: &cancellables)

        await sut.keepSubscription()

        XCTAssertEqual(loadingStates, [false, true, false])
    }

    func testKeepSubscription_WhenCurrentProductIdPresent_RepurchasesCurrentProductId() async {
        let availableChanges = DuckDuckGoSubscription.AvailableChanges(currentProductId: "current-product-id")
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable,
                                                                                                    platform: .apple,
                                                                                                    availableChanges: availableChanges))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionProductID, "current-product-id")
    }

    func testKeepSubscription_WhenNoCurrentProductId_RepurchasesProductId() async {
        let subscription = SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple)
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionProductID, subscription.productId)
    }

    func testKeepSubscription_WhenRenewalStillOffAfterSuccess_RetriesOnce() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellationRetry]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, 2)
    }

    func testKeepSubscription_WhenRenewalStillOffAfterSuccessAndRetryFlagOff_DoesNotRetry() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, 1)
    }

    func testKeepSubscription_WhenRenewalOnAfterSuccess_DoesNotRetry() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellationRetry]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, 1)
    }

    func testKeepSubscription_WhenConfirmationFails_ReloadsStatus() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .failure(.confirmationFailed(.purchaseFailed(NSError(domain: "Test", code: -1))))
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertEqual(sut.state.subscriptionInfo?.status, .autoRenewable)
        XCTAssertFalse(sut.isEligibleToKeepSubscription)
    }

    func testKeepSubscription_WhenCancelledByUser_KeepsStatusWithoutRefresh() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .failure(.cancelledByUser)
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertEqual(sut.state.subscriptionInfo?.status, .notAutoRenewable)
    }

    func testKeepSubscription_WhenPurchasePending_KeepsStatusWithoutRefresh() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .failure(.transactionPendingAuthentication)
        sut = makeSUT()
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertEqual(sut.state.subscriptionInfo?.status, .notAutoRenewable)
    }

    func testKeepSubscriptionShown_WhenFlagOn_IsReported() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellation]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)

        await loadSubscriptionWithoutRefresh()

        XCTAssertEqual(instrumentation.shownCount, 1)
    }

    func testKeepSubscriptionShown_WhenFlagOff_IsNotReported() async {
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)

        await loadSubscriptionWithoutRefresh()

        XCTAssertEqual(instrumentation.shownCount, 0)
    }

    func testKeepSubscription_ReportsTapAndResult() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .failure(.cancelledByUser)
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(instrumentation.tappedCount, 1)
        XCTAssertEqual(instrumentation.finishedResults, [.failure(.cancelledByUser)])
        XCTAssertTrue(instrumentation.inAppRefreshedSubscriptions.isEmpty)
    }

    func testKeepSubscription_WhenFallingBackToStore_ReportsNoInAppRefresh() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .failure(.noProductsFound)
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        await sut.keepSubscription()

        XCTAssertEqual(instrumentation.finishedResults, [.failure(.noProductsFound)])
        XCTAssertTrue(instrumentation.inAppRefreshedSubscriptions.isEmpty)
    }

    func testKeepSubscription_WhenNewerRefreshIsStillLoading_DoesNotRetryRenewedSubscription() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellationRetry]
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()
        let renewedSubscription = SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple)
        var requestCount = 0
        var isNewerRefreshReleased = false
        mockSubscriptionManager.getSubscriptionHandler = { @MainActor _ in
            requestCount += 1
            if requestCount == 1 {
                NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
                while requestCount < 2 { try await Task.sleep(nanoseconds: 1_000_000) }
            } else if requestCount == 2 {
                while !isNewerRefreshReleased { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            return renewedSubscription
        }

        await sut.keepSubscription()
        isNewerRefreshReleased = true

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, 1)
        XCTAssertEqual(instrumentation.inAppRefreshedSubscriptions.map(\.status), [.autoRenewable])
    }

    func testKeepSubscription_WhenRepurchaseSucceeds_ReportsTheRefreshedSubscription() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))

        await sut.keepSubscription()

        XCTAssertEqual(instrumentation.inAppRefreshedSubscriptions.count, 1)
        XCTAssertEqual(instrumentation.inAppRefreshedSubscriptions.first?.status, .autoRenewable)
    }

    func testKeepSubscription_WhenRepurchaseSucceedsButRefreshFails_ReportsNoRefreshedSubscription() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        let instrumentation = SubscriptionUndoCancellationInstrumentationSpy()
        sut = makeSUT(undoCancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()
        mockSubscriptionManager.resultSubscription = .failure(URLError(.notConnectedToInternet))

        await sut.keepSubscription()

        XCTAssertTrue(instrumentation.inAppRefreshedSubscriptions.isEmpty)
    }

    func testKeepSubscription_WhenRetryTurnsRenewalOn_ReportsOneSuccessAndNoFailure() async {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellationRetry]
        appStorePurchaseFlow.onKeepSubscription = { [unowned self] in
            if appStorePurchaseFlow.keepSubscriptionCallCount == 2 {
                mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .autoRenewable, platform: .apple))
            }
        }
        let (pixelKit, wideEvent) = await arrangeKeepSubscriptionWithRenewalOff()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, 2)
        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name),
                       ["subscription_settings_undo_cancellation_click", "subscription_settings_undo_cancellation_success"])
        XCTAssertEqual(wideEvent.completions.map(\.1), [.success()])
    }

    func testKeepSubscription_WhenRetryLeavesRenewalOff_ReportsRenewalNotRestoredOnce() async throws {
        mockFeatureFlagger.enabledFeatureFlags = [.subscriptionUndoCancellationRetry]
        try await assertKeepSubscriptionReportsRenewalNotRestored(expectedAttempts: 2)
    }

    func testKeepSubscription_WhenRetryFlagOffAndRenewalStaysOff_ReportsRenewalNotRestoredOnce() async throws {
        try await assertKeepSubscriptionReportsRenewalNotRestored(expectedAttempts: 1)
    }

    // MARK: - Withdrawal

    func testWithdrawal_WhenConfirmationIsSet_NotifiesSettingsViewModel() async {
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.withdrawSubscriptionResult = .success(WithdrawSubscriptionResponse())
        sut = makeSUT()
        let withdrawal = sut.withdrawal
        var confirmationNotificationCount = 0
        sut.objectWillChange
            .sink { _ in
                if withdrawal.isWithdrawing && withdrawal.confirmation == nil {
                    confirmationNotificationCount += 1
                }
            }
            .store(in: &cancellables)

        await withdrawal.withdraw()

        XCTAssertEqual(confirmationNotificationCount, 1)
        XCTAssertNotNil(withdrawal.confirmation)
    }

    // MARK: - Helpers

    private func assertManageSubscriptionWhenAppleInactiveDoesNotRefetchOrFireCancelled() async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        let refetched = expectation(forSubscriptionStatus: .notAutoRenewable)
        refetched.isInverted = true
        sut.manageSubscription()

        await fulfillment(of: [refetched], timeout: 1.0)
        XCTAssertEqual(sut.state.subscriptionInfo?.status, .expired)
        XCTAssertEqual(instrumentation.appStoreSubscriptionCancelledCount, 0)
    }

    private func assertManageSubscriptionStartsCancellationJourney(platform: DuckDuckGoSubscription.Platform,
                                                                   expected: SubscriptionCancellationWideEventData.EntryPoint) async {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .expired, platform: platform))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let instrumentation = SubscriptionCancellationInstrumentationSpy()
        sut = makeSUT(cancellationInstrumentation: instrumentation)
        await loadSubscriptionWithoutRefresh()

        sut.manageSubscription()

        XCTAssertEqual(instrumentation.manageSubscriptionTappedEntryPoints, [expected])
    }

    private func assertKeepSubscriptionReportsRenewalNotRestored(expectedAttempts: Int) async throws {
        let (pixelKit, wideEvent) = await arrangeKeepSubscriptionWithRenewalOff()

        await sut.keepSubscription()

        XCTAssertEqual(appStorePurchaseFlow.keepSubscriptionCallCount, expectedAttempts)
        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name),
                       ["subscription_settings_undo_cancellation_click", "subscription_settings_undo_cancellation_failure"])
        XCTAssertEqual(wideEvent.completions.map(\.1), [.failure])
        let data = try XCTUnwrap(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        XCTAssertEqual(data.errorData?.description, "renewal_not_restored")
    }

    private func arrangeKeepSubscriptionWithRenewalOff() async -> (PixelKitMock, WideEventMock) {
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.subscription(status: .notAutoRenewable, platform: .apple))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        appStorePurchaseFlow.keepSubscriptionResult = .success("jws")
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        sut = makeSUT(undoCancellationInstrumentation: SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent))
        await loadSubscriptionWithoutRefresh()
        return (pixelKit, wideEvent)
    }

    private func makeSUT(initialConfiguration: SubscriptionSettingsViewConfiguration = .subscribed,
                         subscriptionFlowsExecuter: SubscriptionFlowsExecuting? = nil,
                         locale: Locale = Locale(identifier: "en_US"),
                         cancellationInstrumentation: SubscriptionCancellationInstrumenting = SubscriptionCancellationInstrumentationSpy(),
                         undoCancellationInstrumentation: SubscriptionUndoCancellationInstrumenting = SubscriptionUndoCancellationInstrumentationSpy()) -> SubscriptionSettingsViewModel {
        SubscriptionSettingsViewModel(
            initialConfiguration: initialConfiguration,
            subscriptionManager: mockSubscriptionManager,
            featureFlagger: mockFeatureFlagger,
            keyValueStorage: MockKeyValueStorage(),
            onboardingKeyValueStore: onboardingKeyValueStore,
            userScriptsDependencies: DefaultScriptSourceProvider.Dependencies.makeMock(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            appStorePurchaseFlow: appStorePurchaseFlow,
            locale: locale,
            cancellationInstrumentation: cancellationInstrumentation,
            undoCancellationInstrumentation: undoCancellationInstrumentation
        )
    }

    private func waitForSubscriptionUpdate() async {
        let expectation = expectation(description: "Subscription info updated")

        // Wait for subscriptionDetails to be non-empty, which indicates the full
        // update has completed (subscriptionInfo is set first, then subscriptionDetails)
        sut.$state
            .map { $0.subscriptionDetails }
            .filter { !$0.isEmpty }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.onFirstAppear()

        await fulfillment(of: [expectation], timeout: 15.0)
    }

    private func waitForPresentationState(_ presentationState: SubscriptionSettingsPresentationState) async {
        let expectation = expectationForPresentationState(presentationState)

        sut.onFirstAppear()

        await fulfillment(of: [expectation], timeout: 15.0)
    }

    private func expectationForPresentationState(_ presentationState: SubscriptionSettingsPresentationState) -> XCTestExpectation {
        let expectation = expectation(description: "Presentation state updated to \(presentationState)")
        sut.$state
            .map(\.presentationState)
            .filter { $0 == presentationState }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)
        return expectation
    }

    private func postEntitlementsDidChange(_ entitlements: [SubscriptionEntitlement]) {
        let payload = EntitlementsDidChangePayload(entitlements: entitlements)
        NotificationCenter.default.post(name: .entitlementsDidChange,
                                        object: mockSubscriptionManager,
                                        userInfo: payload.notificationUserInfo)
    }

    private func loadSubscriptionWithoutRefresh() async {
        let loaded = expectation(forSubscriptionStatus: nil)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: nil)
        await fulfillment(of: [loaded], timeout: 5.0)
    }

    private func expectation(forSubscriptionStatus status: DuckDuckGoSubscription.Status?) -> XCTestExpectation {
        let expectation = expectation(description: "Subscription status updated")
        sut.$state
            .compactMap { $0.subscriptionInfo?.status }
            .filter { status == nil || $0 == status }
            .first()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)
        return expectation
    }
}

private actor SubscriptionResponseGate {

    private let secondResponse: DuckDuckGoSubscription
    private var requestCount = 0
    private var firstRequestContinuation: CheckedContinuation<DuckDuckGoSubscription?, Never>?

    init(secondResponse: DuckDuckGoSubscription) {
        self.secondResponse = secondResponse
    }

    func nextResponse() async -> DuckDuckGoSubscription? {
        requestCount += 1
        guard requestCount == 1 else { return secondResponse }
        return await withCheckedContinuation { continuation in
            firstRequestContinuation = continuation
        }
    }

    func waitUntilFirstRequestIsSuspended() async {
        while firstRequestContinuation == nil {
            await Task.yield()
        }
    }

    func resumeFirstRequest(with subscription: DuckDuckGoSubscription) {
        firstRequestContinuation?.resume(returning: subscription)
        firstRequestContinuation = nil
    }
}

private actor EntitlementResponseGate {

    private let response: EntitlementStatus
    private var requestCount = 0
    private var firstRequestContinuation: CheckedContinuation<EntitlementStatus, Never>?

    init(response: EntitlementStatus) {
        self.response = response
    }

    func nextResponse() async -> EntitlementStatus {
        requestCount += 1
        guard requestCount == 1 else { return response }
        return await withCheckedContinuation { continuation in
            firstRequestContinuation = continuation
        }
    }

    func waitUntilFirstRequestIsSuspended() async {
        while firstRequestContinuation == nil {
            await Task.yield()
        }
    }

    func resumeFirstRequest() {
        firstRequestContinuation?.resume(returning: response)
        firstRequestContinuation = nil
    }
}

// MARK: - Mock Tier Change Performer

private final class MockSubscriptionFlowsExecuter: SubscriptionFlowsExecuting {
    var capturedProductId: String?
    var setTransactionStatus: ((SubscriptionTransactionStatus) -> Void)?
    var setTransactionError: ((AppStorePurchaseFlowError?) -> Void)?
    var onPerformTierChange: (() async -> Void)?

    @MainActor
    func performTierChange(to productId: String,
                           changeType: String?,
                           wideEventFunnelName: String?,
                           setTransactionStatus: ((SubscriptionTransactionStatus) -> Void)?,
                           setTransactionError: ((AppStorePurchaseFlowError?) -> Void)?,
                           pushPurchaseUpdate: ((PurchaseUpdate) async -> Void)?) async {
        capturedProductId = productId
        self.setTransactionStatus = setTransactionStatus
        self.setTransactionError = setTransactionError
        await onPerformTierChange?()
    }
}

// MARK: - Mock KeyValueStorage

private final class MockKeyValueStorage: KeyValueStoring {
    private var storage: [String: Any] = [:]

    func object(forKey defaultName: String) -> Any? {
        storage[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        storage[defaultName] = value
    }

    func removeObject(forKey defaultName: String) {
        storage.removeValue(forKey: defaultName)
    }
}

private final class InMemoryThrowingStore: ThrowingKeyValueStoring {
    private var values: [String: Any] = [:]

    func object(forKey key: String) throws -> Any? {
        values[key]
    }

    func set(_ value: Any?, forKey key: String) throws {
        values[key] = value
    }

    func removeObject(forKey key: String) throws {
        values.removeValue(forKey: key)
    }
}
