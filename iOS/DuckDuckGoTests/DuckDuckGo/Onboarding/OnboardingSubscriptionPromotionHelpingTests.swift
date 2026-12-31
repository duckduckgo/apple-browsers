//
//  OnboardingSubscriptionPromotionHelpingTests.swift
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

import AppExtensionTelemetry
import XCTest
import Testing
import AppStatistics
import AppTelemetry
import Onboarding
@_spi(Testing) import Subscription
import FeatureFlags_iOS
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

final class OnboardingSubscriptionPromotionHelpingTests: XCTestCase {

    private var sut: OnboardingSubscriptionPromotionHelper!
    private var mockFeatureFlagger: MockFeatureFlagger!
    private var mockSubscriptionManager: SubscriptionManagerMock!
    private var mockStatisticsStore: MockStatisticsStore!
    private var pixelKitMock: PixelKitMock!

    override func setUpWithError() throws {
        mockFeatureFlagger = MockFeatureFlagger()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockStatisticsStore = MockStatisticsStore()
        pixelKitMock = PixelKitMock()

        sut = OnboardingSubscriptionPromotionHelper(
            featureFlagger: mockFeatureFlagger,
            subscriptionManager: mockSubscriptionManager,
            pixelFiring: pixelKitMock,
            statisticsStore: mockStatisticsStore,
            downloadReasonProvider: { nil }
        )
    }

    override func tearDownWithError() throws {
        sut = nil
        mockFeatureFlagger = nil
        mockSubscriptionManager = nil
        mockStatisticsStore = nil
        pixelKitMock = nil
    }

    // MARK: - proceedButtonText Tests

    func testReturnsFreeTrialTextWhenUserIsEligibleForFreeTrial() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [FeatureFlag.privacyProOnboardingPromotion]
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        // When
        let result = sut.proceedButtonText

        // Then
        XCTAssertEqual(result, UserText.SubscriptionPromotionOnboarding.Buttons.Rebranding.tryItFree)
    }

    func testReturnsNonFreeTrialTextWhenUserIsNotEligibleForFreeTrial() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [FeatureFlag.privacyProOnboardingPromotion]
        mockSubscriptionManager.isEligibleForFreeTrialResult = false

        // When
        let result = sut.proceedButtonText

        // Then
        XCTAssertEqual(result, UserText.SubscriptionPromotionOnboarding.Buttons.learnMore)
    }

    // MARK: - shouldDisplay Tests

    func testShouldDisplayWhenFeatureFlagEnabledAndCanPurchase() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [FeatureFlag.privacyProOnboardingPromotion]
        mockSubscriptionManager.hasAppStoreProductsAvailable = true

        // When
        let result = sut.shouldDisplay

        // Then
        XCTAssertTrue(result)
    }

    func testShouldNotDisplayWhenFeatureFlagDisabled() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = []
        mockSubscriptionManager.hasAppStoreProductsAvailable = true

        // When
        let result = sut.shouldDisplay

        // Then
        XCTAssertFalse(result)
    }

    func testShouldNotDisplayWhenCannotPurchase() {
        // Given
        mockFeatureFlagger.enabledFeatureFlags = [FeatureFlag.privacyProOnboardingPromotion]
        mockSubscriptionManager.hasAppStoreProductsAvailable = false

        // When
        let result = sut.shouldDisplay

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - Pixel Firing Tests

    func testFireImpressionPixelIncludesReturningUserAndFreeTrialParams() {
        // Given
        mockStatisticsStore.variant = VariantIOS.returningUser.name
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        // When
        sut.fireImpressionPixel()

        // Then
        XCTAssertEqual(pixelKitMock.actualFireCalls.count, 1)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.pixel.name, Pixel.Event.subscriptionOnboardingPromotionImpression.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.returningUser], "true")
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.freeTrial], "true")
    }

    func testFireImpressionPixelForNewUserNotEligibleForFreeTrial() {
        // Given
        mockStatisticsStore.variant = nil
        mockSubscriptionManager.isEligibleForFreeTrialResult = false

        // When
        sut.fireImpressionPixel()

        // Then
        XCTAssertEqual(pixelKitMock.actualFireCalls.count, 1)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.returningUser], "false")
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.freeTrial], "false")
    }

    func testFireTapPixelIncludesReturningUserAndFreeTrialParams() {
        // Given
        mockStatisticsStore.variant = nil
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        // When
        sut.fireTapPixel()

        // Then
        XCTAssertEqual(pixelKitMock.actualFireCalls.count, 1)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.pixel.name, Pixel.Event.subscriptionOnboardingPromotionTap.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.returningUser], "false")
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.freeTrial], "true")
    }

    func testFireDismissPixelIncludesReturningUserAndFreeTrialParams() {
        // Given
        mockStatisticsStore.variant = VariantIOS.returningUser.name
        mockSubscriptionManager.isEligibleForFreeTrialResult = true

        // When
        sut.fireDismissPixel()

        // Then
        XCTAssertEqual(pixelKitMock.actualFireCalls.count, 1)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.pixel.name, Pixel.Event.subscriptionOnboardingPromotionDismiss.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.returningUser], "true")
        XCTAssertEqual(pixelKitMock.actualFireCalls.first?.additionalParameters?[PixelParameters.freeTrial], "true")
    }

    // MARK: - Redirect URL Tests

    func testRedirectURLAlwaysUsesOnboardingOrigin() {
        // When
        let components = sut.redirectURLComponents(featurePage: nil)

        // Then
        XCTAssertNotNil(components)
        XCTAssertEqual(
            components?.queryItems?.first(where: { $0.name == "origin" })?.value,
            SubscriptionFunnelOrigin.onboarding.rawValue
        )
    }

    func testRedirectURLWithNilFeaturePageOmitsFeaturePageQueryItem() throws {
        // Given
        let featurePage: OnboardingSubscriptionPromotionPage? = nil

        // When
        let components = try XCTUnwrap(sut.redirectURLComponents(featurePage: featurePage))

        // Then
        // Passing nil keeps the URL at the default purchase landing page — no `featurePage` query item should be appended.
        XCTAssertNil(components.queryItems?.first(where: { $0.name == "featurePage" }))
    }

    func testRedirectURLWithDuckAIFeaturePageIncludesFeaturePageQueryItemWithRawValue() throws {
        // Given
        let featurePage = OnboardingSubscriptionPromotionPage.duckAI

        // When
        let components = try XCTUnwrap(sut.redirectURLComponents(featurePage: featurePage))

        // Then
        XCTAssertEqual(
            components.queryItems?.first(where: { $0.name == "featurePage" })?.value,
            "duckai"
        )
    }
}

@Suite("Onboarding subscription promotion - download reason")
struct OnboardingSubscriptionPromotionDownloadReasonTests {

    @available(iOS 16, macOS 13, *)
    @Test("The promotion is hidden for users who chose VPN as their download reason", .timeLimit(.minutes(1)))
    func promotionIsHiddenForVPNReason() {
        // GIVEN
        let sut = makeSUT(downloadReason: .vpn)

        // WHEN
        let result = sut.shouldDisplay

        // THEN
        #expect(!result)
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "The promotion still shows for the other download reasons",
        .timeLimit(.minutes(1)),
        arguments: [nil, .browserPrivately, .privateAIChat, .noAI, .blockAds] as [OnboardingDownloadReason?]
    )
    func promotionShowsForOtherReasons(downloadReason: OnboardingDownloadReason?) {
        // GIVEN
        let sut = makeSUT(downloadReason: downloadReason)

        // WHEN
        let result = sut.shouldDisplay

        // THEN
        #expect(result)
    }

    private func makeSUT(downloadReason: OnboardingDownloadReason?) -> OnboardingSubscriptionPromotionHelper {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = [FeatureFlag.privacyProOnboardingPromotion]
        let subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.hasAppStoreProductsAvailable = true
        return OnboardingSubscriptionPromotionHelper(
            featureFlagger: featureFlagger,
            subscriptionManager: subscriptionManager,
            pixelFiring: nil,
            statisticsStore: MockStatisticsStore(),
            downloadReasonProvider: { downloadReason }
        )
    }
}

@Suite("Onboarding subscription promotion - Duck.ai promotion")
struct OnboardingSubscriptionPromotionDuckAITests {

    @Test(
        "The promotion is the Duck.ai one when the user started an AI chat during onboarding, for every download reason",
        arguments: [nil, .browserPrivately, .privateAIChat, .noAI, .blockAds] as [OnboardingDownloadReason?]
    )
    func duckAIPromotionWhenUserStartedAIChat(downloadReason: OnboardingDownloadReason?) {
        // GIVEN
        let sut = makeSUT(downloadReason: downloadReason, didStartAIChat: true)

        // WHEN
        let result = sut.isDuckAIPromotion

        // THEN
        #expect(result)
    }

    @Test(
        "The promotion is the standard one when the user didn't start an AI chat during onboarding, for every download reason",
        arguments: [nil, .browserPrivately, .privateAIChat, .noAI, .blockAds] as [OnboardingDownloadReason?]
    )
    func standardPromotionWhenUserDidNotStartAIChat(downloadReason: OnboardingDownloadReason?) {
        // GIVEN
        let sut = makeSUT(downloadReason: downloadReason, didStartAIChat: false)

        // WHEN
        let result = sut.isDuckAIPromotion

        // THEN
        #expect(!result)
    }

    private func makeSUT(downloadReason: OnboardingDownloadReason?, didStartAIChat: Bool) -> OnboardingSubscriptionPromotionHelper {
        OnboardingSubscriptionPromotionHelper(
            featureFlagger: MockFeatureFlagger(),
            subscriptionManager: SubscriptionManagerMock(),
            pixelFiring: nil,
            statisticsStore: MockStatisticsStore(),
            downloadReasonProvider: { downloadReason },
            didStartAIChatDuringOnboarding: { didStartAIChat }
        )
    }
}
