//
//  WinBackOfferVisibilityManagerTests.swift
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
import Common
@_spi(Testing) @testable import Subscription

final class WinBackOfferVisibilityManagerTests: XCTestCase {

    var mockSubscriptionManager: SubscriptionManagerMock!
    var mockStore: MockWinbackOfferStore!
    var mockFeatureFlagProvider: MockWinBackOfferFeatureFlagProvider!
    var manager: WinBackOfferVisibilityManager!

    override func setUp() {
        super.setUp()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockStore = MockWinbackOfferStore()
        mockFeatureFlagProvider = MockWinBackOfferFeatureFlagProvider()
        manager = WinBackOfferVisibilityManager(
            subscriptionManager: mockSubscriptionManager,
            winbackOfferStore: mockStore,
            winbackOfferFeatureFlagProvider: mockFeatureFlagProvider
        )
    }

    override func tearDown() {
        manager = nil
        mockFeatureFlagProvider = nil
        mockStore = nil
        mockSubscriptionManager = nil
        super.tearDown()
    }

    func testWhenFeatureDisabled_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day) // 4 days ago

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    func testWhenUserHasActiveSubscription_TheOfferIsNotAvailable() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        mockSubscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        manager = WinBackOfferVisibilityManager(
            subscriptionManager: mockSubscriptionManager,
            winbackOfferStore: mockStore,
            winbackOfferFeatureFlagProvider: mockFeatureFlagProvider
        )

        // Wait for subscription check
        try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 second

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    func testWhenNoChurnDateIsStored_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = nil

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    func testTwoDaysAfterChurnDate_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-2 * .day) // Only 2 days ago, offer starts after 3 days

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    func testWhenOfferNotYetPresented_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day) // 4 days ago, enough time has passed
        mockStore.offerPresentationDate = nil // But modal has not been shown yet

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable, "Offer should not be available until launch message is presented")
    }

    func testFourDaysAfterChurnDate_TheOfferIsAvailable() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day) // 4 days ago, within the 3-8 day window
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day) // Presented 1 day ago

        // When the check finds no active subscription
        await settle()
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertTrue(isAvailable)
    }

    func testTenDaysAfterChurnDate_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-10 * .day) // 10 days ago, beyond the 5-day window

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    func testWhenOfferAlreadyRedeemed_TheOfferIsNotAvailable() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        mockStore.offerRedeemed = true

        // When
        let isAvailable = manager.isOfferAvailable

        // Then
        XCTAssertFalse(isAvailable)
    }

    // MARK: - Urgency message

    func testWhenLastDayOfOffer_TheUrgencyMessageIsShown() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-7 * .day) // Churned 7 days ago
        mockStore.offerPresentationDate = Date().addingTimeInterval(-3 * .day) // Presented 3 days ago (urgency window)

        // When the check finds no active subscription
        await settle()
        let shouldShow = manager.shouldShowUrgencyMessage

        // Then
        XCTAssertTrue(shouldShow)
    }

    func testUrgencyMessageShowsDuringFinalCalendarDay() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let now = Date()
        let presentationDate = now.addingTimeInterval(.days(-3) + .seconds(25))
        mockStore.offerPresentationDate = presentationDate
        manager = WinBackOfferVisibilityManager(
            subscriptionManager: mockSubscriptionManager,
            winbackOfferStore: mockStore,
            winbackOfferFeatureFlagProvider: mockFeatureFlagProvider,
            dateProvider: { now }
        )

        // When the check finds no active subscription
        await settle()
        let shouldShow = manager.shouldShowUrgencyMessage

        // Then
        XCTAssertTrue(shouldShow)
    }

    func testWhenFirstDayOfOffer_TheUrgencyMessageIsNotShown() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-3 * .day) // First day of offer

        // When
        let shouldShow = manager.shouldShowUrgencyMessage

        // Then
        XCTAssertFalse(shouldShow)
    }

    func testWhenOfferNotAvailable_TheUrgencyMessageIsNotShown() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-10 * .day) // Beyond availability window

        // When
        let shouldShow = manager.shouldShowUrgencyMessage

        // Then
        XCTAssertFalse(shouldShow)
    }

    // MARK: - Launch message

    func testWhenOfferAvailable_AndModalNotShown_TheLaunchMessageIsShown() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        mockStore.offerPresentationDate = nil

        // When the check finds no active subscription
        await settle()
        let shouldShow = manager.shouldShowLaunchMessage

        // Then
        XCTAssertTrue(shouldShow)
    }

    func testWhenOfferAvailable_AndModalAlreadyShown_TheLaunchMessageIsNotShown() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day) // Already presented

        // When
        let shouldShow = manager.shouldShowLaunchMessage

        // Then
        XCTAssertFalse(shouldShow)
    }

    func testWhenOfferNotAvailable_TheLaunchMessageIsNotShown() {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = nil

        // When
        let shouldShow = manager.shouldShowLaunchMessage

        // Then
        XCTAssertFalse(shouldShow)
    }

    func testWhenSettingLaunchMessagePresentedToTrue_TheLaunchMessageIsShown() {
        // When
        manager.setLaunchMessagePresented(true)

        // Then
        XCTAssertNotNil(mockStore.offerPresentationDate)
    }

    // MARK: - Offer start window

    func testWhenUserChurnedMoreThan3DaysAgo_ItStartsTheOfferWindow() async {
        // Given
        let expiryDate = Date().addingTimeInterval(-4 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let newSubscription = createMockSubscription(status: .expired, expiryDate: expiryDate)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertTrue(manager.shouldShowLaunchMessage)
    }

    func testWhenUserChurnedLessThan3DaysAgo_ItDoesNotStartOfferWindow() async {
        // Given
        let expiryDate = Date().addingTimeInterval(-2 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let newSubscription = createMockSubscription(status: .expired, expiryDate: expiryDate)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertFalse(manager.shouldShowLaunchMessage)
    }

    // MARK: - Offer redemption

    func testWhenSettingOfferRedeemedToTrue_ItStoresTheRedemption() {
        // When
        manager.setOfferRedeemed(true)

        // Then
        XCTAssertTrue(mockStore.offerRedeemed)
    }

    // MARK: - Subscription change observer

    func testWhenSubscriptionExpires_ItStoresChurnDate() async {
        // Given
        let expiryDate = Date().addingTimeInterval(-100 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let newSubscription = createMockSubscription(status: .expired, expiryDate: expiryDate)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockStore.churnDate, expiryDate)
        XCTAssertFalse(mockStore.offerRedeemed)
        XCTAssertNil(mockStore.offerPresentationDate)
    }

    func testWhenSubscriptionStillActive_ItDoesNotStoreChurnDate() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let newSubscription = createMockSubscription(status: .gracePeriod)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertNil(mockStore.churnDate)
    }

    func testWhenChurningAfterCooldownPeriod_ItResetsOffer() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let oldChurnDate = Date().addingTimeInterval(-300 * .day) // 300 days ago, beyond 270-day cooldown
        mockStore.churnDate = oldChurnDate
        mockStore.offerRedeemed = true
        mockStore.offerPresentationDate = Date().addingTimeInterval(-295 * .day)

        let newSubscription = createMockSubscription(status: .expired)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertNotNil(mockStore.churnDate)
        XCTAssertNotEqual(mockStore.churnDate, oldChurnDate)
        XCTAssertFalse(mockStore.offerRedeemed)
        XCTAssertNil(mockStore.offerPresentationDate)
    }

    func testWhenChurningWithinCooldownPeriod_ItDoesNotResetOffer() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        let recentChurnDate = Date().addingTimeInterval(-100 * .day) // 100 days ago, within 270-day cooldown
        mockStore.churnDate = recentChurnDate
        mockStore.offerRedeemed = true

        let newSubscription = createMockSubscription(status: .expired)

        // When
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(newSubscription))

        // Give time for the update to be delivered
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        guard let updatedChurnDate = mockStore.churnDate else {
            XCTFail("Churn date should be stored when churning within cooldown period")
            return
        }
        XCTAssertGreaterThan(updatedChurnDate, recentChurnDate)
        XCTAssertTrue(mockStore.offerRedeemed)
    }

    // MARK: - Feature flag transitions

    func testWhenFlagIsOffAtLaunch_ItDoesNotFetchTheSubscription() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))

        // When
        manager = makeManager()
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()

        // Then
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 0)
    }

    func testWhenFlagIsOnAtLaunch_ItFetchesTheSubscriptionOnce() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))

        // When
        manager = makeManager()
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()

        // Then
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
    }

    func testWhenFlagTurnsOnAfterLaunch_AnActiveSubscriberIsNotOfferedTheWinBack() async {
        // Given an active subscriber with a stored churn date and a recent offer presentation
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))
        mockStore.churnDate = Date().addingTimeInterval(-10 * .day)
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day)
        manager = makeManager()
        await settle()

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true

        // Then the first read doesn't offer it before the check returns
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertFalse(manager.shouldShowUrgencyMessage)
        await settle()

        // Then
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertFalse(manager.shouldShowUrgencyMessage)
    }

    func testWhenFlagTurnsOnAfterLaunch_AnActiveSubscriberIsNotShownTheLaunchMessage() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        manager = makeManager()
        await settle()

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true

        // Then the first read doesn't show it before the check returns
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()

        // Then
        XCTAssertFalse(manager.shouldShowLaunchMessage)
    }

    func testWhenFlagTurnsOnAfterLaunch_ItRecordsTheChurnOfALapsedSubscriber() async {
        // Given
        let expiryDate = Date().addingTimeInterval(-10 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: expiryDate))
        manager = makeManager()
        await settle()
        XCTAssertNil(mockStore.churnDate)

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()

        // Then
        XCTAssertEqual(mockStore.churnDate, expiryDate)
        XCTAssertTrue(manager.shouldShowLaunchMessage)
    }

    func testWhenTheFlagIsReadAsOnWithoutAnUpdate_ReadingTheOfferStateStartsNoCheckAndRecordsNothing() async {
        // Given a lapsed user, with the flag off at launch
        let expiryDate = Date().addingTimeInterval(-10 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: expiryDate))
        manager = makeManager()
        await settle()

        // When the flag reads as on before its update arrives, and the offer state is read
        mockFeatureFlagProvider.publishesChanges = false
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        _ = manager.isOfferAvailable
        _ = manager.shouldShowLaunchMessage
        _ = manager.shouldShowUrgencyMessage
        await settle()

        // Then
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 0)
        XCTAssertNil(mockStore.churnDate)
    }

    func testWhenSubscriptionExpiresWhileFlagIsOff_ItRecordsTheChurnOnceTheFlagTurnsOn() async {
        // Given
        let expiryDate = Date().addingTimeInterval(-10 * .day)
        let expiredSubscription = createMockSubscription(status: .expired, expiryDate: expiryDate)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        manager = makeManager()

        // When the subscription expires while the flag is off
        mockSubscriptionManager.resultSubscription = .success(expiredSubscription)
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(expiredSubscription))
        await settle()

        // Then nothing is recorded yet
        XCTAssertNil(mockStore.churnDate)

        // When the flag turns on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        await settle()

        // Then the update already told it the subscription is inactive, so no check is needed
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        XCTAssertEqual(mockStore.churnDate, expiryDate)
    }

    func testWhenUserResubscribesDuringTheOfferWhileFlagIsOff_ItIsNotOfferedAgainAfterChurningWithinTheCooldown() async {
        // Given a lapsed user with the offer running and the flag on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()
        await settle()
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day)
        XCTAssertTrue(manager.isOfferAvailable)

        // When the flag turns off and the user resubscribes
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        let activeSubscription = createMockSubscription(status: .autoRenewable)
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(activeSubscription))
        await settle()

        // Then the redemption is recorded
        XCTAssertTrue(mockStore.hasRedeemedOffer())
        XCTAssertNil(mockStore.offerPresentationDate)

        // When the flag turns back on and the user churns again within the cooldown
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        await settle()
        let lapsedAgain = createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-5 * .day))
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(lapsedAgain))
        await settle()

        // Then
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
    }

    func testWhenUserResubscribesWithoutThePresentedOfferWhileFlagIsOff_NoRedemptionIsRecorded() async {
        // Given a lapsed user who was never shown the offer
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()
        await settle()

        // When the flag turns off and the user resubscribes
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(createMockSubscription(status: .autoRenewable)))
        await settle()

        // Then
        XCTAssertFalse(mockStore.hasRedeemedOffer())
    }

    // MARK: - Offer state updates

    @MainActor
    func testWhenTheCheckFindsTheOfferOnItsLastDay_AnUpdateIsDeliveredAfterWhichTheUrgencyMessageIsShown() async {
        // Given the last day of a running offer, before the check has run
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockStore.churnDate = Date().addingTimeInterval(-7 * .day)
        mockStore.offerPresentationDate = Date().addingTimeInterval(-3 * .day)
        manager = makeManager()
        var urgencyAtEachUpdate: [Bool] = []
        let observation = manager.offerStateUpdates.sink { [unowned self] in urgencyAtEachUpdate.append(manager.shouldShowUrgencyMessage) }
        XCTAssertFalse(manager.shouldShowUrgencyMessage)

        // When the check finds no active subscription
        await settle()

        // Then
        XCTAssertEqual(urgencyAtEachUpdate, [true])
        observation.cancel()
    }

    func testWhenTheFlagChanges_AnUpdateIsDeliveredWithTheNewOfferState() async {
        // Given a running offer
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()
        await settle()
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day)
        var availabilityAtEachUpdate: [Bool] = []
        let observation = manager.offerStateUpdates.sink { [unowned self] in availabilityAtEachUpdate.append(manager.isOfferAvailable) }

        // When the flag goes off, then on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        await settle()
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        await settle()

        // Then
        XCTAssertEqual(availabilityAtEachUpdate, [false, true])
        observation.cancel()
    }

    func testWhenFlagTurnsOffWhileOfferIsRunning_TheOfferIsHiddenAndReturnsWhenTheFlagIsBackOn() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()
        await settle()
        mockStore.offerPresentationDate = Date().addingTimeInterval(-1 * .day)
        XCTAssertTrue(manager.isOfferAvailable)

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false

        // Then
        XCTAssertFalse(manager.isOfferAvailable)

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true

        // Then
        XCTAssertTrue(manager.isOfferAvailable)
    }

    func testWhenFlagGoesOffOnOffOnOff_TheLaunchMessageFollowsTheFlagAndTheCheckRunsOnce() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()

        // When
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        await settle()
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false

        // Then
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
    }

    func testWhenTheCheckFinishesAfterTheFlagTurnedOff_ItRecordsTheChurnOnceTheFlagIsBackOn() async {
        // Given a lapsed user, and the check started while the flag was on
        let expiryDate = Date().addingTimeInterval(-10 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: expiryDate))
        manager = makeManager()

        // When the flag turns off before the check returns
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        await settle()

        // Then nothing is recorded or shown while the flag is off
        XCTAssertNil(mockStore.churnDate)
        XCTAssertFalse(manager.shouldShowLaunchMessage)

        // When the flag turns back on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        await settle()

        // Then the churn is recorded without another fetch
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        XCTAssertEqual(mockStore.churnDate, expiryDate)
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
    }

    func testWhenSubscriptionExpiresWhileFlagIsOffAfterACheck_ItRecordsTheChurnOnceTheFlagIsBackOn() async {
        // Given an active subscriber, checked while the flag was on
        let expiryDate = Date().addingTimeInterval(-10 * .day)
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))
        manager = makeManager()
        await settle()
        XCTAssertFalse(manager.shouldShowLaunchMessage)

        // When the flag turns off and the subscription expires
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        let expiredSubscription = createMockSubscription(status: .expired, expiryDate: expiryDate)
        mockSubscriptionManager.resultSubscription = .success(expiredSubscription)
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(expiredSubscription))
        await settle()
        XCTAssertNil(mockStore.churnDate)

        // When the flag turns back on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        await settle()

        // Then
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        XCTAssertEqual(mockStore.churnDate, expiryDate)
    }

    func testWhenAnActiveAccountSignsInWhileFlagIsOff_TheOfferIsNotShownOnceTheFlagIsBackOn() async {
        // Given a lapsed user who is shown the launch message
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-10 * .day)))
        manager = makeManager()
        await settle()
        XCTAssertTrue(manager.shouldShowLaunchMessage)

        // When the flag turns off, the user signs out, then signs in to an account with an active subscription
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = false
        mockSubscriptionManager.sendUpdate(SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: false, entitlements: []))
        mockSubscriptionManager.resultSubscription = .success(createMockSubscription(status: .autoRenewable))
        mockSubscriptionManager.sendUpdate(SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: []))
        await settle()

        // When the flag turns back on
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true

        // Then nothing is shown before or after the new check returns
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        XCTAssertFalse(manager.isOfferAvailable)
        await settle()
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        XCTAssertFalse(manager.isOfferAvailable)
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 2)
    }

    func testWhenTheCheckFails_NothingIsShownUntilASubscriptionUpdateArrives() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .failure(SubscriptionManagerError.noLocalSubscription)
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        manager = makeManager()
        await settle()

        // Then
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        await settle()

        // When a subscription update reports a lapsed subscription
        let lapsedSubscription = createMockSubscription(status: .expired, expiryDate: Date().addingTimeInterval(-4 * .day))
        mockSubscriptionManager.resultSubscription = .success(lapsedSubscription)
        XCTAssertFalse(manager.shouldShowLaunchMessage)
        mockSubscriptionManager.sendUpdate(.subscriptionChanged(lapsedSubscription))
        await settle()

        // Then
        XCTAssertTrue(manager.shouldShowLaunchMessage)
    }

    func testWhenTheUserIsSignedOut_TheCheckTreatsTheSubscriptionAsInactive() async {
        // Given
        mockFeatureFlagProvider.isWinBackOfferFeatureEnabled = true
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionManager.resultSubscription = .failure(SubscriptionTokenError.noTokenAvailable)
        mockStore.churnDate = Date().addingTimeInterval(-4 * .day)
        manager = makeManager()

        // When
        await settle()

        // Then
        XCTAssertTrue(manager.shouldShowLaunchMessage)
        XCTAssertEqual(mockSubscriptionManager.getSubscriptionCallCount, 1)
    }

    // MARK: - Helpers

    private func makeManager() -> WinBackOfferVisibilityManager {
        WinBackOfferVisibilityManager(
            subscriptionManager: mockSubscriptionManager,
            winbackOfferStore: mockStore,
            winbackOfferFeatureFlagProvider: mockFeatureFlagProvider
        )
    }

    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func createMockSubscription(status: DuckDuckGoSubscription.Status, expiryDate: Date = Date().addingTimeInterval(30 * .day)) -> DuckDuckGoSubscription {
        DuckDuckGoSubscription(
            productId: "test-product",
            name: "Privacy Pro",
            billingPeriod: .monthly,
            startedAt: Date().addingTimeInterval(-30 * .day),
            expiresOrRenewsAt: expiryDate,
            platform: .apple,
            status: status,
            activeOffers: [],
            tier: nil,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
    }
}

// MARK: - Mocks

class MockWinbackOfferStore: WinbackOfferStoring {
    var churnDate: Date?
    var offerRedeemed: Bool = false
    var firstDayModalShown: Bool = false
    var didDismissUrgencyMessage: Bool = false
    var offerPresentationDate: Date?

    func storeChurnDate(_ churnDate: Date) {
        self.churnDate = churnDate
    }

    func getChurnDate() -> Date? {
        return churnDate
    }

    func setHasRedeemedOffer(_ didRedeem: Bool) {
        offerRedeemed = didRedeem
    }

    func hasRedeemedOffer() -> Bool {
        return offerRedeemed
    }

    func storeOfferPresentationDate(_ date: Date?) {
        offerPresentationDate = date
    }

    func getOfferPresentationDate() -> Date? {
        return offerPresentationDate
    }

    func clearChurnDate() { }
}

class MockWinBackOfferFeatureFlagProvider: WinBackOfferFeatureFlagProvider {
    private let updates = PassthroughSubject<Void, Never>()
    /// Whether changing `isWinBackOfferFeatureEnabled` publishes an update, as `FeatureFlagger` does.
    var publishesChanges = true
    var isWinBackOfferFeatureEnabled: Bool = true {
        didSet { if publishesChanges { updates.send() } }
    }
    var updatesPublisher: AnyPublisher<Void, Never> { updates.eraseToAnyPublisher() }
}
