//
//  VPNSubscriptionPromotionHelperTests.swift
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
@_spi(Testing) import Networking
@_spi(Testing) @testable import Subscription
import Core
@_spi(Testing) import Persistence
@testable import DuckDuckGo

final class VPNSubscriptionPromotionHelperTests: XCTestCase {

    private var sut: VPNSubscriptionPromotionHelping!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var mockSubscriptionManager: SubscriptionManagerMock!
    private var mockKeyValueStore: MockKeyValueStore!
    private var mockFreeTrialBadgePersistor: FreeTrialBadgePersisting!
    private let persistenceKey = "free-trial-badge.view-count"

    override func setUpWithError() throws {
        mockFeatureFlagger = MockFeatureFlagger()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockKeyValueStore = MockKeyValueStore()
        mockFreeTrialBadgePersistor = FreeTrialBadgePersistor(keyValueStore: mockKeyValueStore)
        sut = VPNSubscriptionPromotionHelper(featureFlagger: mockFeatureFlagger,
                                             subscriptionManager: mockSubscriptionManager,
                                             freeTrialBadgePersistor: mockFreeTrialBadgePersistor)
    }

    override func tearDownWithError() throws {
        sut = nil
        mockFeatureFlagger = nil
        mockSubscriptionManager = nil
        mockKeyValueStore = nil
        mockFreeTrialBadgePersistor = nil
    }

    func testWhenSubscriptionIsActive_subscriptionPromoStatusIsSubscribed() {
        // When
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(status: .autoRenewable))

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .subscribed)
    }

    // MARK: - VPN menu destination

    func testWhenSubscribedWithVPNEntitlement_vpnMenuDestinationIsVPN() async {
        // Given
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(status: .autoRenewable))
        mockSubscriptionManager.resultFeatures = [.networkProtection]

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(destination, .vpn)
    }

    func testWhenExpiredPlanIncludesVPNWithoutEntitlement_vpnMenuDestinationIsSubscriptionSettings() async {
        // Given
        var subscription = makeSubscription(status: .expired, expiresInDays: -10)
        subscription.features = [.networkProtection]
        mockSubscriptionManager.resultSubscription = .success(subscription)
        mockSubscriptionManager.resultFeatures = []

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .subscribed)
        XCTAssertEqual(destination, .subscriptionSettings)
        XCTAssertEqual(mockSubscriptionManager.isFeatureEnabledCallCount, 1)
    }

    func testWhenEntitledWithEmptySubscriptionCache_vpnMenuDestinationIsVPN() async {
        // Given
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        mockSubscriptionManager.resultFeatures = [.networkProtection]

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(destination, .vpn)
    }

    func testWhenSubscribedWithOtherEntitlementsOnly_vpnMenuDestinationIsSubscriptionSettings() async {
        // Given
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(status: .autoRenewable))
        mockSubscriptionManager.resultFeatures = [.dataBrokerProtection, .identityTheftRestoration]

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(destination, .subscriptionSettings)
    }

    func testWhenNoSubscription_AndPromoIsShown_vpnMenuDestinationIsSubscriptionFlowWithoutCheckingEntitlements() async {
        // Given
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockFeatureFlagger.enabledFeatureFlags = [.vpnMenuItem]
        mockKeyValueStore.set(0, forKey: persistenceKey)

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(destination, .subscriptionFlow(sut.subscriptionURLComponents()))
        XCTAssertEqual(mockSubscriptionManager.isFeatureEnabledCallCount, 0)
    }

    func testWhenNoSubscription_AndNoPromo_vpnMenuDestinationIsSubscriptionFlow() async {
        // Given
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = false
        mockFeatureFlagger.enabledFeatureFlags = []

        // When
        let destination = await sut.vpnMenuDestination()

        // Then
        XCTAssertEqual(destination, .subscriptionFlow(sut.subscriptionURLComponents()))
    }

    func testWhenSubscriptionIsNotActive_AndBadgeLimitIsNotReached_subscriptionPromoStatusIsPromo() {
        // When
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockFeatureFlagger.enabledFeatureFlags = [.vpnMenuItem]
        mockKeyValueStore.set(0, forKey: persistenceKey)

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .promo)
    }

    func testWhenSubscriptionIsNotActive_AndFeatureFlaggerIsDisabled_subscriptionPromoStatusIsNoPromo() {
        // When
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockFeatureFlagger.enabledFeatureFlags = []
        mockKeyValueStore.set(0, forKey: persistenceKey)

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .noPromo)
    }

    func testWhenSubscriptionIsNotActive_AndBadgeLimitIsReached_subscriptionPromoStatusIsNoPromo() {
        // When
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockFeatureFlagger.enabledFeatureFlags = [.vpnMenuItem]
        mockKeyValueStore.set(4, forKey: persistenceKey)

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .noPromo)
    }

    func testWhenSubscriptionIsNotActive_AndUserIsNotEligibleForFreeTrial_subscriptionPromoStatusIsNoPromo() {
        // When
        mockSubscriptionManager.resultSubscription = .none
        mockSubscriptionManager.isEligibleForFreeTrialResult = false
        mockFeatureFlagger.enabledFeatureFlags = [.vpnMenuItem]
        mockKeyValueStore.set(0, forKey: persistenceKey)

        // Then
        XCTAssertEqual(sut.subscriptionPromoStatus, .noPromo)
    }

    func testSubscriptionURLComponents() {
        // When
        let components = sut.subscriptionURLComponents()

        // Then
        XCTAssertNotNil(components)
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "origin" })?.value, SubscriptionFunnelOrigin.newTabMenu.rawValue)
    }

    func testSubscriptionPromoWasShown_IncrementsPersistorCount() {
        // When
        mockFeatureFlagger.enabledFeatureFlags = [.vpnMenuItem]
        sut.subscriptionPromoWasShown()

        // Then
        XCTAssertEqual(mockFreeTrialBadgePersistor.viewCount, 1)
    }

    func testWhenFeatureFlagIsDisabled_SubscriptionPromoWasShown_DoesNotIncrementPersistorCount() {
        // When
        mockFeatureFlagger.enabledFeatureFlags = []
        sut.subscriptionPromoWasShown()

        // Then
        XCTAssertEqual(mockFreeTrialBadgePersistor.viewCount, 0)
    }

    // MARK: - Helpers

    private func makeSubscription(status: DuckDuckGoSubscription.Status, expiresInDays: Int = 10) -> DuckDuckGoSubscription {
        DuckDuckGoSubscription(
            productId: "test",
            name: "test",
            billingPeriod: .yearly,
            startedAt: Date().startOfDay.daysAgo(30),
            expiresOrRenewsAt: Date().startOfDay.daysAgo(-expiresInDays),
            platform: .stripe,
            status: status,
            activeOffers: [],
            tier: nil,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
    }

}
