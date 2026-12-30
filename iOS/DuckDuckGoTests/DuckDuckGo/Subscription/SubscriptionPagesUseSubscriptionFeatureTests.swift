//
//  SubscriptionPagesUseSubscriptionFeatureTests.swift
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
import WebKit
@_spi(Testing) import WideEvent
import PrivacyConfig
import UserNotifications
@testable import DuckDuckGo
@testable import Common
@testable import UserScript
@_spi(Testing) @testable import Subscription
@_spi(Testing) import Networking
@_spi(Testing) import PixelKit
import BrowserServicesKitTestsUtils

private struct SubscriptionExperimentAttributionProviderStub: SubscriptionExperimentAttributionProviding {
    func attribution(from selection: DefaultSubscriptionPagesUseSubscriptionFeature.SubscriptionSelection) -> PurchaseExperimentAttribution? {
        nil
    }
}

private final class PurchaseEventRecorder {
    var events: [String] = []
}

private struct RecordingSubscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviding {
    let recorder: PurchaseEventRecorder

    func attribution(from selection: DefaultSubscriptionPagesUseSubscriptionFeature.SubscriptionSelection) -> PurchaseExperimentAttribution? {
        recorder.events.append("attribution")
        return nil
    }
}

final class SubscriptionPagesUseSubscriptionFeatureTests: XCTestCase {
    
    var sut: DefaultSubscriptionPagesUseSubscriptionFeature!
    var mockSubscriptionManager: SubscriptionManagerMock!
    var mockStripePurchaseFlow: StripePurchaseFlowMock!
    var mockAppStorePurchaseFlow: AppStorePurchaseFlowMock!
    var mockAppStoreRestoreFlow: AppStoreRestoreFlowMock!
    var mockSubscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock!
    var mockNotificationCenter: NotificationCenter!
    var mockWideEvent: WideEventMock!
    var mockInternalUserDecider: PrivacyConfig.MockInternalUserDecider!
    var mockTierEventReporter: MockSubscriptionTierEventReporter!
    var mockRequestValidator: ScriptRequestValidatorMock!
    var pixelKitMock: PixelKitMock!

    @MainActor
    override func setUp() {
        super.setUp()

        mockSubscriptionManager = SubscriptionManagerMock()
        mockStripePurchaseFlow = StripePurchaseFlowMock(prepareSubscriptionPurchaseResult: .success((purchaseUpdate: .completed, accountCreationDuration: nil)))
        mockAppStorePurchaseFlow = AppStorePurchaseFlowMock()
        mockAppStoreRestoreFlow = AppStoreRestoreFlowMock()
        mockSubscriptionFeatureAvailability = SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true)
        mockNotificationCenter = NotificationCenter()
        mockWideEvent = WideEventMock()
        mockInternalUserDecider = PrivacyConfig.MockInternalUserDecider(isInternalUser: true)
        mockTierEventReporter = MockSubscriptionTierEventReporter()
        mockRequestValidator = ScriptRequestValidatorMock()
        pixelKitMock = PixelKitMock()

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: mockAppStorePurchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )

        sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: "",
            appStorePurchaseFlow: mockAppStorePurchaseFlow,
            appStoreRestoreFlow: mockAppStoreRestoreFlow,
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            tierEventReporter: mockTierEventReporter,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub(),
            pixelFiring: pixelKitMock)
    }

    override func tearDown() {
        sut = nil
        pixelKitMock = nil
        mockSubscriptionManager = nil
        mockStripePurchaseFlow = nil
        mockAppStorePurchaseFlow = nil
        mockAppStoreRestoreFlow = nil
        mockSubscriptionFeatureAvailability = nil
        mockNotificationCenter = nil
        mockWideEvent = nil
        mockTierEventReporter = nil
        mockRequestValidator = nil
        super.tearDown()
    }

    func testMessageFramePolicy_AcceptsMainFrameAndRejectsSubframes() {
        XCTAssertTrue(sut.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: true, securityOriginHost: "duckduckgo.com")))
        XCTAssertFalse(sut.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: false, securityOriginHost: "duckduckgo.com")))
    }

    // MARK: - Restore from App Store purchase

    func testRestoreAccountFromAppStorePurchase_SyncsWithAppStoreBeforeRestoring() async throws {
        // Given
        mockAppStoreRestoreFlow.restoreAccountFromPastPurchaseResult = .success("transactionJWS")
        let wideEventData = SubscriptionRestoreWideEventData(restorePlatform: .appleAccount)

        // When
        try await sut.restoreAccountFromAppStorePurchase(wideEventData: wideEventData)

        // Then
        XCTAssertTrue(mockAppStoreRestoreFlow.syncAndRestoreAccountFromPastPurchaseCalled)
        XCTAssertFalse(mockAppStoreRestoreFlow.restoreAccountFromPastPurchaseCalled)
        XCTAssertTrue(mockAppStoreRestoreFlow.syncAndRestoreAccountFromPastPurchaseWideEventData === wideEventData)
    }

    func testRestoreAccountFromAppStorePurchase_WhenNoTransactionAfterSync_ThrowsRestoreFailedDueToNoSubscription() async {
        // Given
        mockAppStoreRestoreFlow.restoreAccountFromPastPurchaseResult = .failure(.missingAccountOrTransactions)

        // When
        do {
            try await sut.restoreAccountFromAppStorePurchase(wideEventData: nil)
            XCTFail("Expected restore to fail")
        } catch {
            // Then
            XCTAssertEqual(error as? UseSubscriptionError, .restoreFailedDueToNoSubscription)
            XCTAssertTrue(mockAppStoreRestoreFlow.syncAndRestoreAccountFromPastPurchaseCalled)
        }
    }

    // MARK: - Complete Stripe payment

    func testCompleteStripePayment_ForNewPurchase_FiresStripePurchaseSuccessPixel() async throws {
        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [ExpectedFireCall(pixel: SubscriptionPixel.subscriptionStripePurchaseSuccess, frequency: .dailyAndCount)])
    }

    func testCompleteStripePayment_ForPlanChange_FiresStripePlanChangeSuccessPixel() async throws {
        _ = try await sut.completeStripePayment(params: ["change": "upgrade"], original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [ExpectedFireCall(pixel: SubscriptionPixel.subscriptionStripePlanChangeSuccess, frequency: .dailyAndCount)])
    }

    // MARK: - Stripe checkout

    private let stripeCheckoutURL = URL(string: "https://checkout.stripe.com/g/pay/cs_live_abc")!
    private let checkoutOpenedPixel = ExpectedFireCall(pixel: SubscriptionPixel.subscriptionStripeCheckoutOpened, frequency: .dailyAndCount)
    private let purchaseSuccessPixel = ExpectedFireCall(pixel: SubscriptionPixel.subscriptionStripePurchaseSuccess, frequency: .dailyAndCount)
    private let authTokens: [String: Any] = ["accessToken": "access", "refreshToken": "refresh"]

    private func givenAdoptedTokensReturn(_ subscription: DuckDuckGoSubscription) {
        mockSubscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        mockSubscriptionManager.resultSubscription = .success(subscription)
    }

    private func makeSubscription(platform: DuckDuckGoSubscription.Platform, status: DuckDuckGoSubscription.Status = .autoRenewable) -> DuckDuckGoSubscription {
        DuckDuckGoSubscription(productId: "stripe-plus-monthly",
                               name: "Plus Monthly",
                               billingPeriod: .monthly,
                               startedAt: Date(),
                               expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
                               platform: platform,
                               status: status,
                               activeOffers: [],
                               tier: .plus,
                               availableChanges: nil,
                               pendingPlans: nil,
                               planCountry: nil)
    }

    private func stripePurchaseCompletions() -> [WideEventStatus] {
        mockWideEvent.completions.compactMap { data, status in
            (data as? SubscriptionPurchaseWideEventData)?.purchasePlatform == .stripe ? status : nil
        }
    }

    func testWebViewDidNavigate_ToStripeCheckout_FiresCheckoutOpenedAndStartsStripePurchaseWideEvent() async throws {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(started.purchasePlatform, .stripe)
        XCTAssertNil(started.subscriptionIdentifier)
        XCTAssertTrue(mockWideEvent.completions.isEmpty)
    }

    func testWebViewDidNavigate_WithinTheSameCheckout_CountsOneCheckout() async {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        await sut.webViewDidNavigate(to: URL(string: "https://checkout.stripe.com/g/pay/cs_live_abc#step2")!)

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(mockWideEvent.started.count, 1)
    }

    func testWebViewDidNavigate_ToNonCheckoutURLs_DoesNothing() async {
        await sut.webViewDidNavigate(to: URL(string: "https://js.stripe.com/v3/checkout-inner.html")!)
        await sut.webViewDidNavigate(to: URL(string: "https://billing.stripe.com/p/session/abc")!)
        await sut.webViewDidNavigate(to: URL(string: "https://duckduckgo.com/subscriptions?featurePage=stripe")!)

        XCTAssertTrue(pixelKitMock.actualFireCalls.isEmpty)
        XCTAssertTrue(mockWideEvent.started.isEmpty)
    }

    @MainActor
    func testWebViewDidNavigate_ToStripeCheckoutDuringStripePlanChange_DoesNotStartPurchase() async throws {
        mockSubscriptionManager.resultSubscription = .success(makeSubscription(platform: .stripe))
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let webView = MockURLWebView(url: URL(string: "https://duckduckgo.com/subscriptions")!)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)
        sut.with(broker: UserScriptMessageBroker(context: "test", requiresRunInPageContentWorld: true))
        _ = await sut.subscriptionChangeSelected(params: ["id": "stripe-yearly-pro", "change": "upgrade"], original: message)

        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        XCTAssertFalse(pixelKitMock.actualFireCalls.contains(checkoutOpenedPixel))
        XCTAssertFalse(mockWideEvent.started.contains { $0 is SubscriptionPurchaseWideEventData })
    }

    func testSetAuthTokens_AfterCheckoutOpened_WithActiveStripeSubscription_FiresPurchaseSuccessAndCompletesWideEventWithSuccess() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
    }

    func testSetAuthTokens_WithoutCheckoutOpened_DoesNotFirePurchaseSuccess() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertTrue(pixelKitMock.actualFireCalls.isEmpty)
        XCTAssertTrue(mockWideEvent.completions.isEmpty)
    }

    func testSetAuthTokens_AfterCheckoutOpened_WithAppStoreSubscription_CompletesWideEventAsCancelled() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .apple))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.cancelled])
    }

    func testActivateSubscription_AfterCheckoutOpened_CompletesWideEventAsCancelled() async {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = await sut.activateSubscription(params: "", original: WKScriptMessage.mock())

        XCTAssertEqual(stripePurchaseCompletions(), [.cancelled])
    }

    func testSetAuthTokens_AfterCheckoutOpened_WhenNoSubscriptionYet_LeavesPurchasePendingActivation() async throws {
        mockSubscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        mockSubscriptionManager.resultSubscription = nil
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertTrue(stripePurchaseCompletions().isEmpty)
        let pending = try XCTUnwrap(mockWideEvent.updates.last as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(pending.activateAccountDuration?.start)
    }

    func testSetAuthTokens_AfterCheckoutOpened_WhenAdoptionFails_CompletesWideEventWithFailureAtActivation() async throws {
        mockSubscriptionManager.adoptResult = .failure(SubscriptionManagerError.noTokenAvailable)
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.failure])
        let failed = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(failed.failingStep, .accountActivation)
        XCTAssertNotNil(failed.errorData)
    }

    func testSetAuthTokens_AfterCheckoutOpened_WithInactiveStripeSubscription_LeavesPurchasePendingActivation() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe, status: .expired))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertTrue(stripePurchaseCompletions().isEmpty)
        let pending = try XCTUnwrap(mockWideEvent.updates.last as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(pending.activateAccountDuration?.start)
    }

    func testCompleteStripePayment_AfterAdoptionFailed_DoesNotFirePurchaseSuccessOrCompleteWideEventAgain() async throws {
        mockSubscriptionManager.adoptResult = .failure(SubscriptionManagerError.noTokenAvailable)
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.failure])
    }

    func testCompleteStripePayment_AfterSubscriptionFetchFailed_FiresPurchaseSuccessOnce() async throws {
        mockSubscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        mockSubscriptionManager.resultSubscription = .failure(SubscriptionManagerError.noTokenAvailable)
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
    }

    func testWebViewDidNavigate_ToStripeCheckoutAfterAdoptionFailed_DoesNotStartANewCheckout() async throws {
        mockSubscriptionManager.adoptResult = .failure(SubscriptionManagerError.noTokenAvailable)
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel])
        XCTAssertEqual(mockWideEvent.started.count, 1)
    }

    func testSetAuthTokens_AfterCheckoutOpened_WithActiveStripeSubscription_CompletesActivateAccountDuration() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        let completed = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(completed.activateAccountDuration?.start)
        XCTAssertNotNil(completed.activateAccountDuration?.end)
    }

    func testCompleteStripePayment_AfterPendingActivation_CompletesActivateAccountDurationFromItsStart() async throws {
        mockSubscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        mockSubscriptionManager.resultSubscription = nil
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())
        let pending = try XCTUnwrap(mockWideEvent.updates.last as? SubscriptionPurchaseWideEventData)
        let activationStart = try XCTUnwrap(pending.activateAccountDuration?.start)

        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(stripePurchaseCompletions(), [.success])
        let completed = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(completed.activateAccountDuration?.start, activationStart)
        XCTAssertNotNil(completed.activateAccountDuration?.end)
    }

    func testCompleteStripePayment_AfterCheckoutOpened_FiresPurchaseSuccessAndCompletesWideEventWithSuccess() async throws {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
        let completed = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(completed.activateAccountDuration?.start)
        XCTAssertNotNil(completed.activateAccountDuration?.end)
    }

    func testSetAuthTokensThenCompleteStripePayment_CountsOnePurchase() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())
        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
    }

    func testCompleteStripePaymentThenSetAuthTokens_CountsOnePurchase() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel])
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
    }

    func testSetAuthTokensAndCompleteStripePaymentConcurrently_CountsOnePurchase() async throws {
        givenAdoptedTokensReturn(makeSubscription(platform: .stripe))
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        async let tokens = sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())
        async let payment = sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())
        _ = try await (tokens, payment)

        XCTAssertEqual(pixelKitMock.actualFireCalls.filter { $0 == purchaseSuccessPixel }.count, 1)
        XCTAssertEqual(stripePurchaseCompletions(), [.success])
    }

    func testCompleteStripePayment_ForPlanChangeAfterCheckoutOpened_DiscardsPurchaseWideEvent() async throws {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.completeStripePayment(params: ["change": "upgrade"], original: WKScriptMessage.mock())

        XCTAssertFalse(pixelKitMock.actualFireCalls.contains(purchaseSuccessPixel))
        XCTAssertTrue(stripePurchaseCompletions().isEmpty)
        XCTAssertEqual(mockWideEvent.discarded.count, 1)
    }

    func testWebViewDidNavigate_ToStripeCheckoutAfterACompletedPurchase_StartsANewCheckout() async throws {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.completeStripePayment(params: [String: Any](), original: WKScriptMessage.mock())

        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, purchaseSuccessPixel, checkoutOpenedPixel])
        XCTAssertEqual(mockWideEvent.started.count, 2)
    }

    func testSetAuthTokens_AfterCheckoutOpened_WhenAdoptionFails_HasActivationStart() async throws {
        mockSubscriptionManager.adoptResult = .failure(SubscriptionManagerError.noTokenAvailable)
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        let failed = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(failed.activateAccountDuration?.start)
    }

    func testCancelUnpaidStripePurchaseWideEvent_AfterCheckoutOpened_CompletesWideEventAsCancelled() async {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        await sut.cancelUnpaidStripePurchaseWideEvent()

        XCTAssertEqual(stripePurchaseCompletions(), [.cancelled])
    }

    func testCancelUnpaidStripePurchaseWideEvent_WhenActivationPending_LeavesPurchasePending() async throws {
        mockSubscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        mockSubscriptionManager.resultSubscription = nil
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        _ = try await sut.setAuthTokens(params: authTokens, original: WKScriptMessage.mock())

        await sut.cancelUnpaidStripePurchaseWideEvent()

        XCTAssertTrue(stripePurchaseCompletions().isEmpty)
    }

    func testWebViewDidNavigate_ToEmailRestoreAfterCheckoutOpened_CompletesWideEventAsCancelled() async {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        await sut.webViewDidNavigate(to: SubscriptionURL.activationFlowThisDeviceEmailStep.subscriptionURL(environment: .production))

        XCTAssertEqual(stripePurchaseCompletions(), [.cancelled])
    }

    func testWebViewDidNavigate_ToStripeCheckoutAfterEmailRestoreCancelledIt_StartsANewCheckout() async {
        await sut.webViewDidNavigate(to: stripeCheckoutURL)
        await sut.webViewDidNavigate(to: SubscriptionURL.activationFlow.subscriptionURL(environment: .production))

        await sut.webViewDidNavigate(to: stripeCheckoutURL)

        XCTAssertEqual(pixelKitMock.actualFireCalls, [checkoutOpenedPixel, checkoutOpenedPixel])
        XCTAssertEqual(mockWideEvent.started.count, 2)
    }

    func testGetFeatureConfig_WhenStripeSupported_ReturnsCorrectConfig() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureConfigurationResponse else {
            XCTFail("Expected GetFeatureConfigurationResponse type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)
        XCTAssertTrue(featureValue.useAlternateStripePaymentFlow)
    }

    func testGetFeatureConfig_WhenStripeNotSupported_ReturnsCorrectConfig() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = false

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureConfigurationResponse else {
            XCTFail("Expected GetFeatureConfigurationResponse type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)
        XCTAssertFalse(featureValue.useAlternateStripePaymentFlow)
    }

    func testGetFeatureConfig_WhenStripeEnabled_ReturnsCorrectConfig() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureConfigurationResponse else {
            XCTFail("Expected GetFeatureConfigurationResponse type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)
        XCTAssertTrue(featureValue.useAlternateStripePaymentFlow)
        XCTAssertTrue(featureValue.useGetSubscriptionTierOptions)
    }

    // MARK: - GetSubscriptionTierOptions Tests

    func testGetSubscriptionTierOptions_ReturnsTierOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSubscriptionPurchaseAllowed = true
        
        let expectedTierOptions = SubscriptionTierOptions(
            platform: .ios,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: [
                        SubscriptionOption(id: "1",
                                           cost: SubscriptionOptionCost(displayPrice: "5 USD", recurrence: "monthly"),
                                           offer: nil)
                    ]
                )
            ]
        )
        
        mockSubscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .ios)
        XCTAssertEqual(tierOptions.products.count, 1)
        XCTAssertEqual(tierOptions.products[0].tier, .plus)
        XCTAssertFalse(tierOptions.products[0].options.isEmpty, "Should have purchase options when purchase is allowed")
    }

    func testGetSubscriptionTierOptions_WhenPurchaseNotAllowed_StripsPurchaseOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSubscriptionPurchaseAllowed = false
        
        let tierOptionsWithPurchase = SubscriptionTierOptions(
            platform: .ios,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: [
                        SubscriptionOption(id: "1",
                                           cost: SubscriptionOptionCost(displayPrice: "5 USD", recurrence: "monthly"),
                                           offer: nil)
                    ]
                )
            ]
        )
        
        mockSubscriptionManager.subscriptionTierOptionsResult = .success(tierOptionsWithPurchase)

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .ios)
        XCTAssertTrue(tierOptions.products[0].options.isEmpty, "Should strip purchase options when purchase is not allowed")
    }

    func testGetSubscriptionTierOptions_WhenNoOptionsAvailable_ReturnsEmpty() async throws {
        // Given
        mockSubscriptionManager.subscriptionTierOptionsResult = .failure(StoreError.tieredProductsNoProductsAvailable(nil))

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .ios)
        XCTAssertTrue(tierOptions.products.isEmpty, "Should return empty tier options when none are available")
    }

    // MARK: - Tier Options Pixel Tests

    func testGetSubscriptionTierOptions_AlwaysFiresRequestedPixel() async throws {
        // Given
        let expectedTierOptions = SubscriptionTierOptions(
            platform: .ios,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: []
                )
            ]
        )
        mockSubscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockTierEventReporter.requestedCalled, "Should fire requested pixel")
    }

    func testGetSubscriptionTierOptions_OnSuccess_FiresSuccessPixel() async throws {
        // Given
        let expectedTierOptions = SubscriptionTierOptions(
            platform: .ios,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: []
                )
            ]
        )
        mockSubscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockTierEventReporter.successCalled, "Should fire success pixel")
        XCTAssertFalse(mockTierEventReporter.failureCalled, "Should not fire failure pixel on success")
    }

    func testGetSubscriptionTierOptions_OnFailure_FiresFailurePixel() async throws {
        // Given
        mockSubscriptionManager.subscriptionTierOptionsResult = .failure(StoreError.tieredProductsNoProductsAvailable(nil))

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockTierEventReporter.failureCalled, "Should fire failure pixel")
        XCTAssertNotNil(mockTierEventReporter.failureError, "Should include error in failure pixel")
        XCTAssertFalse(mockTierEventReporter.successCalled, "Should not fire success pixel on failure")
    }

    @MainActor
    func testAppStoreSuccess_EmitsWidePixelWithContextAndDurations() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        let storeManager = StorePurchaseManagerMock()
        storeManager.isEligibleForFreeTrialResult = true
        mockSubscriptionManager.resultStorePurchaseManager = storeManager

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: false, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockWideEvent.completions.count, 1)

        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertEqual(started.subscriptionIdentifier, "yearly")
        XCTAssertEqual(started.freeTrialEligible, true)
        XCTAssertEqual(started.entryPoint, .settings)

        let updated = try XCTUnwrap(mockWideEvent.updates.last as? SubscriptionPurchaseWideEventData)
        XCTAssertNotNil(updated.activateAccountDuration?.start)
        XCTAssertNotNil(updated.activateAccountDuration?.end)

        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPurchaseWideEventData)
        XCTAssertEqual(completion.1, .success(reason: nil))
    }

    @MainActor
    func testSubscriptionSelected_WhenAppStorePurchaseSucceeds_ReportsTransactionBeforeBuildingExperimentAttribution() async {
        let recorder = PurchaseEventRecorder()
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: true, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)
        mockSubscriptionManager.resultStorePurchaseManager = StorePurchaseManagerMock()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(),
                              appStorePurchaseFlow: purchaseFlow,
                              attributionProvider: RecordingSubscriptionExperimentAttributionProvider(recorder: recorder))
        var reportedIsFreeTrial: Bool?
        sut.onAppStoreTransactionCompleted = { isFreeTrial in
            reportedIsFreeTrial = isFreeTrial
            recorder.events.append("transactionCompleted")
        }
        let webView = MockURLWebView(url: URL(string: "https://duckduckgo.com/subscriptions")!)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        XCTAssertEqual(recorder.events, ["transactionCompleted", "attribution"])
        XCTAssertEqual(reportedIsFreeTrial, true)
    }

    @MainActor
    func testSubscriptionSelected_WhenAppStorePurchaseIsCancelled_DoesNotReportTransaction() async {
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .failure(.cancelledByUser)
        mockSubscriptionManager.resultStorePurchaseManager = StorePurchaseManagerMock()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(), appStorePurchaseFlow: purchaseFlow)
        var didReportTransaction = false
        sut.onAppStoreTransactionCompleted = { _ in didReportTransaction = true }
        let webView = MockURLWebView(url: URL(string: "https://duckduckgo.com/subscriptions")!)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        XCTAssertFalse(didReportTransaction)
    }

    func testWhenMappingPurchaseWideEventOriginsThenOnlyCoarseEntryPointsAreReturned() {
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.appSettings.rawValue),
            .settings)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.onboarding.rawValue),
            .onboarding)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.existingUserPromo.rawValue),
            .appPromotion)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.newTabMenu.rawValue),
            .newTabPage)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.duckAISettings.rawValue),
            .duckAI)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.toolbarVPN.rawValue),
            .vpn)
        XCTAssertEqual(SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: nil), .web)
        XCTAssertEqual(SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: "unexpected-origin"), .unknown)
    }

    @MainActor
    func testAppStoreCancelled_EmitsWideEventCancelled() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_onboarding_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .failure(.cancelledByUser)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionSelected(params: ["id": "monthly"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertEqual(completion.1, .cancelled)
    }

    @MainActor
    func testOriginPrecedence_UsesAttributionOriginOverURL() async throws {
        let urlOrigin = URL(string: "https://duckduckgo.com/subscriptions")!
        let webView = MockURLWebView(url: urlOrigin)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .failure(.cancelledByUser)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionSelected(params: ["id": "monthly"], original: message)

        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(started.entryPoint, .settings)
    }

    // MARK: - SubscriptionChangeSelected Tests

    @MainActor
    func testSubscriptionChangeSelected_WhenTierChangeSucceeds_SetsIdleStatus() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .success("mock-transaction-jws")
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertNil(sut.transactionError)
        XCTAssertTrue(purchaseFlow.changeTierCalled)
        XCTAssertEqual(purchaseFlow.changeTierSubscriptionIdentifier, "yearly-pro")
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenNoOriginAndPlanChangeEntryIsAppSettings_StartsWideEventWithAppSettingsFunnelName() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .success("mock-transaction-jws")
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            planChangeEntry: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.funnelName, SubscriptionFunnelOrigin.appSettings.rawValue)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenUserCancels_SetsCancelledError() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .failure(.cancelledByUser)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .cancelledByUser)
        XCTAssertTrue(purchaseFlow.changeTierCalled)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenPurchaseFails_SetsPurchaseFailedError() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .failure(.purchaseFailed(NSError(domain: "test", code: 0)))

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .purchaseFailed)
        XCTAssertTrue(purchaseFlow.changeTierCalled)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenCompletionFails_SetsMissingEntitlementsError() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .success("mock-transaction-jws")
        purchaseFlow.completeSubscriptionPurchaseResult = .failure(.missingEntitlements)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .missingEntitlements)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenInvalidParams_ReturnsNilWithoutCallingFlow() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        // Invalid params - missing "id"
        let params: [String: Any] = ["change": "upgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        let result = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertNil(result)
        XCTAssertFalse(purchaseFlow.changeTierCalled)
        XCTAssertEqual(sut.transactionStatus, .idle)
    }

    @MainActor
    func testSubscriptionChangeSelected_CallsChangeTierWithCorrectIdentifier() async throws {
        // Given
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .failure(.cancelledByUser)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        let params: [String: Any] = ["id": "monthly-plus", "change": "downgrade"]
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "")

        // When
        _ = await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertTrue(purchaseFlow.changeTierCalled)
        XCTAssertEqual(purchaseFlow.changeTierSubscriptionIdentifier, "monthly-plus")
    }
    
    // MARK: - Pending Transaction Tests
    
    @MainActor
    func testSubscriptionSelected_WhenTransactionPendingAuthentication_CallsMarkPurchasePending() async throws {
        // Given
        let mockPendingTransactionHandler = MockPendingTransactionHandler()
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .failure(.transactionPendingAuthentication)
        
        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        
        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: mockPendingTransactionHandler
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: "",
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: mockPendingTransactionHandler,
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )
        
        let originURL = URL(string: "https://duckduckgo.com/subscriptions")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)
        
        // When
        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)
        
        // Then
        XCTAssertTrue(mockPendingTransactionHandler.markPurchasePendingCalled, "markPurchasePending should be called when transaction is pending authentication")
    }

    // MARK: - Plan Change Wide Event Tests

    @MainActor
    func testTierChangeSuccess_EmitsWideEventSuccess() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        // Set up existing subscription
        let existingSubscription = DuckDuckGoSubscription(
            productId: "ddg.privacy.plus.monthly.renews.us",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .apple,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(existingSubscription)

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .success("jws-token")
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionChangeSelected(params: ["id": "ddg.privacy.pro.monthly.renews.us", "change": "upgrade"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockWideEvent.completions.count, 1)

        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertEqual(started.fromPlan, "ddg.privacy.plus.monthly.renews.us")
        XCTAssertEqual(started.toPlan, "ddg.privacy.pro.monthly.renews.us")
        XCTAssertEqual(started.changeType, .upgrade)

        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .success(reason: nil))

        XCTAssertTrue(purchaseFlow.changeTierCalled)
        XCTAssertEqual(purchaseFlow.changeTierSubscriptionIdentifier, "ddg.privacy.pro.monthly.renews.us")
    }

    @MainActor
    func testTierChangeCancelled_EmitsWideEventCancelled() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        // Set up existing subscription
        let existingSubscription = DuckDuckGoSubscription(
            productId: "ddg.privacy.plus.monthly.renews.us",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .apple,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(existingSubscription)

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .failure(.cancelledByUser)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionChangeSelected(params: ["id": "ddg.privacy.pro.monthly.renews.us", "change": "upgrade"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockWideEvent.completions.count, 1)

        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .cancelled)
    }

    @MainActor
    func testTierChangeFailure_EmitsWideEventFailure() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        // Set up existing subscription
        let existingSubscription = DuckDuckGoSubscription(
            productId: "ddg.privacy.pro.yearly.renews.us",
            name: "Pro Yearly",
            billingPeriod: .yearly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(365 * 24 * 60 * 60),
            platform: .apple,
            status: .autoRenewable,
            activeOffers: [],
            tier: .pro,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(existingSubscription)

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .failure(.purchaseFailed(NSError(domain: "Test", code: -1)))

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        _ = await sut.subscriptionChangeSelected(params: ["id": "ddg.privacy.plus.yearly.renews.us", "change": "downgrade"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockWideEvent.completions.count, 1)

        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.changeType, .downgrade)

        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .failure)
    }

    @MainActor
    func testTierChangeWithNilChangeType_EmitsWideEventWithNilChangeType() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        // Set up existing subscription
        let existingSubscription = DuckDuckGoSubscription(
            productId: "ddg.privacy.pro.monthly.renews.us",
            name: "Pro Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .apple,
            status: .autoRenewable,
            activeOffers: [],
            tier: .pro,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(existingSubscription)

        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.changeTierResult = .success("jws-token")
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let subscriptionFlowsExecuter = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let sut = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: SubscriptionFunnelOrigin.appSettings.rawValue,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: subscriptionFlowsExecuter,
            requestValidator: mockRequestValidator,
            subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviderStub()
        )

        // No "change" parameter provided
        _ = await sut.subscriptionChangeSelected(params: ["id": "ddg.privacy.pro.yearly.renews.us"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 1)

        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertNil(started.changeType)
        XCTAssertEqual(started.fromPlan, "ddg.privacy.pro.monthly.renews.us")
        XCTAssertEqual(started.toPlan, "ddg.privacy.pro.yearly.renews.us")
    }

    // MARK: - Routing by effectivePlatform

    @MainActor
    func testSubscriptionChangeSelected_WhenEffectivePlatformIsStripe_DoesNotCallPerformTierChange_StartsStripeWideEvent() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        let stripeSubscription = DuckDuckGoSubscription(
            productId: "stripe-plus-monthly",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .stripe,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(stripeSubscription)
        mockSubscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        let broker = UserScriptMessageBroker(context: "test", requiresRunInPageContentWorld: true)
        sut.with(broker: broker)

        mockAppStorePurchaseFlow.changeTierCalled = false

        _ = await sut.subscriptionChangeSelected(params: ["id": "stripe-yearly-pro", "change": "upgrade"], original: message)

        XCTAssertFalse(mockAppStorePurchaseFlow.changeTierCalled, "Stripe path must not call performTierChange")
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .stripe)
        XCTAssertEqual(started.fromPlan, "stripe-plus-monthly")
        XCTAssertEqual(started.toPlan, "stripe-yearly-pro")
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenEffectivePlatformIsStripe_AndGetTokenFails_SetsErrorAndCompletesWideEventWithFailure() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        let stripeSubscription = DuckDuckGoSubscription(
            productId: "stripe-plus-monthly",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .stripe,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(stripeSubscription)
        mockSubscriptionManager.resultTokenContainer = nil

        let broker = UserScriptMessageBroker(context: "test", requiresRunInPageContentWorld: true)
        sut.with(broker: broker)

        _ = await sut.subscriptionChangeSelected(params: ["id": "stripe-yearly-pro", "change": "upgrade"], original: message)

        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .otherRestoreError)
        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .failure)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenEffectivePlatformIsGoogle_SetsErrorAndDoesNotCallPerformTierChange() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        let googleSubscription = DuckDuckGoSubscription(
            productId: "google-plus-monthly",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .google,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(googleSubscription)

        mockAppStorePurchaseFlow.changeTierCalled = false

        _ = await sut.subscriptionChangeSelected(params: ["id": "yearly-pro", "change": "upgrade"], original: message)

        XCTAssertFalse(mockAppStorePurchaseFlow.changeTierCalled, "Google platform must not call performTierChange")
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .otherRestoreError)
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenEffectivePlatformIsUnknown_SetsErrorAndDoesNotCallPerformTierChange() async throws {
        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_ios")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: "", webView: webView)

        let unknownSubscription = DuckDuckGoSubscription(
            productId: "unknown-plus-monthly",
            name: "Plus Monthly",
            billingPeriod: .monthly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(30 * 24 * 60 * 60),
            platform: .unknown,
            status: .autoRenewable,
            activeOffers: [],
            tier: .plus,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(unknownSubscription)

        mockAppStorePurchaseFlow.changeTierCalled = false

        _ = await sut.subscriptionChangeSelected(params: ["id": "yearly-pro", "change": "upgrade"], original: message)

        XCTAssertFalse(mockAppStorePurchaseFlow.changeTierCalled, "Unknown platform must not call performTierChange")
        XCTAssertEqual(sut.transactionStatus, .idle)
        XCTAssertEqual(sut.transactionError, .otherRestoreError)
    }

    // MARK: - Notification permission & expiration reminder

    private func makeFeature(notificationCenter: MockUNUserNotificationCenter,
                             scheduler: SubscriptionExpirationReminderSchedulerMock? = nil,
                             appStorePurchaseFlow: AppStorePurchaseFlowMock? = nil,
                             isExpirationReminderFeatureEnabled: @escaping () -> Bool = { true },
                             attributionProvider: SubscriptionExperimentAttributionProviding = SubscriptionExperimentAttributionProviderStub(),
                             deniedDialog: NotificationsDeniedDialogSpy = NotificationsDeniedDialogSpy()) -> DefaultSubscriptionPagesUseSubscriptionFeature {
        let purchaseFlow = appStorePurchaseFlow ?? mockAppStorePurchaseFlow!
        let executer = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: mockSubscriptionManager,
            appStorePurchaseFlow: purchaseFlow,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let feature = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: mockSubscriptionManager,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            subscriptionAttributionOrigin: "",
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: mockInternalUserDecider,
            wideEvent: mockWideEvent,
            tierEventReporter: mockTierEventReporter,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: executer,
            requestValidator: mockRequestValidator,
            userNotificationCenter: notificationCenter,
            expirationReminderScheduler: scheduler,
            isExpirationReminderFeatureEnabled: isExpirationReminderFeatureEnabled,
            subscriptionExperimentAttributionProvider: attributionProvider
        )
        feature.onShowNotificationsDeniedDialog = { await deniedDialog.show(daysBeforeCancel: $0) }
        return feature
    }

    func testGetUserSettings_WhenAuthorized_ReturnsGranted() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .authorized
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertEqual(result.notificationsPermission, .granted)
    }

    func testGetUserSettings_WhenProvisional_ReturnsProvisional() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .provisional
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertEqual(result.notificationsPermission, .provisional)
    }

    func testGetUserSettings_WhenDenied_ReturnsDenied() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .denied
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertEqual(result.notificationsPermission, .denied)
    }

    func testGetUserSettings_WhenNotDetermined_ReturnsNotDetermined() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .notDetermined
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertEqual(result.notificationsPermission, .notDetermined)
    }

    func testRequestNotificationsPermission_WhenPreviouslyDenied_ReturnsFalseWithoutPrompting() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .denied
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertFalse(result.granted)
        XCTAssertFalse(center.didRequestAuthorization,
                       "iOS must not invoke requestAuthorization when status is .denied — the OS would not surface a prompt")
    }

    func testRequestNotificationsPermission_WhenAuthorized_ReturnsTrueWithoutPrompting() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .authorized
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertTrue(result.granted)
        XCTAssertFalse(center.didRequestAuthorization)
    }

    func testRequestNotificationsPermission_WhenNotDeterminedAndUserAllows_PromptsAndReturnsTrue() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .notDetermined
        center.requestAuthorizationResult = true
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertTrue(result.granted)
        XCTAssertTrue(center.didRequestAuthorization)
    }

    func testRequestNotificationsPermission_WhenNotDeterminedAndUserDenies_PromptsAndReturnsFalse() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .notDetermined
        center.requestAuthorizationResult = false
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertFalse(result.granted)
        XCTAssertTrue(center.didRequestAuthorization)
    }

    func testRequestNotificationsPermission_WhenProvisionalAndUserAllows_PromptsAndReturnsTrue() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .provisional
        center.requestAuthorizationResult = true
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertTrue(result.granted)
        XCTAssertTrue(center.didRequestAuthorization)
    }

    func testRequestNotificationsPermission_WhenProvisionalAndUserDenies_PromptsAndReturnsFalse() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .provisional
        center.requestAuthorizationResult = false
        let sut = makeFeature(notificationCenter: center)

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertFalse(result.granted)
        XCTAssertTrue(center.didRequestAuthorization)
    }

    func testRequestNotificationsPermission_WhenFeatureFlagOff_ReturnsFalseWithoutPrompting() async throws {
        let center = MockUNUserNotificationCenter()
        center.authorizationStatus = .notDetermined
        let sut = makeFeature(notificationCenter: center, isExpirationReminderFeatureEnabled: { false })

        let response = await sut.requestNotificationsPermission(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse)

        XCTAssertFalse(result.granted)
        XCTAssertFalse(center.didRequestAuthorization,
                       "Prompt must not fire when the experiment flag is off — the user would be granting permission for nothing")
    }

    @MainActor
    func testSubscriptionSelected_WhenScheduleNotificationProvidedAndPurchaseSucceeds_CallsSchedulerWithDays() async throws {
        let center = MockUNUserNotificationCenter()
        let scheduler = SubscriptionExpirationReminderSchedulerMock()

        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: false, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let sut = makeFeature(notificationCenter: center, scheduler: scheduler, appStorePurchaseFlow: purchaseFlow)

        let originURL = URL(string: "https://duckduckgo.com/subscriptions")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        let params: [String: Any] = [
            "id": "yearly",
            "scheduleNotification": ["daysBeforeCancel": 7]
        ]
        _ = await sut.subscriptionSelected(params: params, original: message)

        XCTAssertEqual(scheduler.scheduledDaysBeforeCancel, [7],
                       "Scheduler must be invoked once with the daysBeforeCancel value from the payload")
    }

    @MainActor
    func testSubscriptionSelected_WhenScheduleNotificationOmitted_DoesNotCallScheduler() async throws {
        let center = MockUNUserNotificationCenter()
        let scheduler = SubscriptionExpirationReminderSchedulerMock()

        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: false, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)

        let sut = makeFeature(notificationCenter: center, scheduler: scheduler, appStorePurchaseFlow: purchaseFlow)

        let originURL = URL(string: "https://duckduckgo.com/subscriptions")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        XCTAssertTrue(scheduler.scheduledDaysBeforeCancel.isEmpty,
                      "Scheduler must not be invoked when scheduleNotification is absent from the payload")
    }

    @MainActor
    func testSubscriptionSelected_WhenScheduleNotificationProvidedButPurchaseFails_DoesNotCallScheduler() async throws {
        let center = MockUNUserNotificationCenter()
        let scheduler = SubscriptionExpirationReminderSchedulerMock()

        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .failure(.cancelledByUser)

        let sut = makeFeature(notificationCenter: center, scheduler: scheduler, appStorePurchaseFlow: purchaseFlow)

        let originURL = URL(string: "https://duckduckgo.com/subscriptions")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)

        let params: [String: Any] = [
            "id": "yearly",
            "scheduleNotification": ["daysBeforeCancel": 7]
        ]
        _ = await sut.subscriptionSelected(params: params, original: message)

        XCTAssertTrue(scheduler.scheduledDaysBeforeCancel.isEmpty,
                      "Scheduler must not be invoked when the purchase did not complete successfully")
    }

    @MainActor
    func testSubscriptionSelected_WhenPurchaseCompletes_PostsUserDidStartNewSubscription() async throws {
        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: false, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .success(.completed)
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(),
                              scheduler: SubscriptionExpirationReminderSchedulerMock(),
                              appStorePurchaseFlow: purchaseFlow)
        let newSubscription = expectation(forNotification: .userDidStartNewSubscription, object: sut)

        // The message holds the web view weakly, and the purchase writes its outcome to it.
        let webView = MockURLWebView(url: URL(string: "https://duckduckgo.com/subscriptions")!)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)
        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        await fulfillment(of: [newSubscription], timeout: 1.0)
        withExtendedLifetime(webView) {}
    }

    @MainActor
    func testSubscriptionSelected_WhenPurchaseConfirmationFails_DoesNotPostUserDidStartNewSubscription() async throws {
        let storeManager = StorePurchaseManagerMock()
        mockSubscriptionManager.resultStorePurchaseManager = storeManager
        let purchaseFlow = AppStorePurchaseFlowMock()
        purchaseFlow.purchaseSubscriptionResult = .success((transactionJWS: "jws", isFreeTrial: false, accountCreationDuration: nil))
        purchaseFlow.completeSubscriptionPurchaseResult = .failure(.missingEntitlements)
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(),
                              scheduler: SubscriptionExpirationReminderSchedulerMock(),
                              appStorePurchaseFlow: purchaseFlow)
        let newSubscription = expectation(forNotification: .userDidStartNewSubscription, object: sut)
        newSubscription.isInverted = true

        // The message holds the web view weakly, and the purchase writes its outcome to it.
        let webView = MockURLWebView(url: URL(string: "https://duckduckgo.com/subscriptions")!)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: "", webView: webView)
        _ = await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        await fulfillment(of: [newSubscription], timeout: 1.0)
        withExtendedLifetime(webView) {}
    }

    // MARK: - Cancellation flow

    func testHandlerForShowFeatureInfoIsRegistered() {
        XCTAssertNotNil(sut.handler(forMethodNamed: "showFeatureInfo"))
    }

    func testHandlerForRequestCancellationIsRegistered() {
        XCTAssertNotNil(sut.handler(forMethodNamed: "requestCancellation"))
    }

    @MainActor
    func testShowFeatureInfoForwardsEachKnownEntitlement() async {
        let message = WKScriptMessage.mock(name: "showFeatureInfo", body: "")
        let expectations: [String: SubscriptionEntitlement] = [
            "Network Protection": .networkProtection,
            "Identity Theft Restoration": .identityTheftRestoration,
            "Global Identity Theft Restoration": .identityTheftRestorationGlobal,
            "Data Broker Protection": .dataBrokerProtection,
            "Duck.ai": .paidAIChat
        ]

        for (feature, expected) in expectations {
            var received: SubscriptionEntitlement?
            sut.onShowFeatureInfo = { received = $0 }

            let result = await sut.showFeatureInfo(params: ["feature": feature], original: message)

            XCTAssertNil(result)
            XCTAssertEqual(received, expected, "Unexpected entitlement for \(feature)")
        }
    }

    @MainActor
    func testShowFeatureInfoWithUnknownFeatureForwardsUnknown() async {
        let message = WKScriptMessage.mock(name: "showFeatureInfo", body: "")
        var received: SubscriptionEntitlement?
        sut.onShowFeatureInfo = { received = $0 }

        _ = await sut.showFeatureInfo(params: ["feature": "Not A Feature"], original: message)

        XCTAssertEqual(received, .unknown)
    }

    @MainActor
    func testShowFeatureInfoWithMissingParamsForwardsUnknown() async {
        let message = WKScriptMessage.mock(name: "showFeatureInfo", body: "")
        var received: SubscriptionEntitlement?
        sut.onShowFeatureInfo = { received = $0 }

        _ = await sut.showFeatureInfo(params: [String: Any](), original: message)

        XCTAssertEqual(received, .unknown)
    }

    @MainActor
    func testRequestCancellationCallsCallback() async {
        let message = WKScriptMessage.mock(name: "requestCancellation", body: "")
        var callCount = 0
        sut.onRequestCancellation = { callCount += 1 }

        let result = await sut.requestCancellation(params: [String: Any](), original: message)

        XCTAssertNil(result)
        XCTAssertEqual(callCount, 1)
    }

    @MainActor
    func testCancellationHandlersWithoutCallbacksDoNothing() async {
        let message = WKScriptMessage.mock(name: "requestCancellation", body: "")

        let showResult = await sut.showFeatureInfo(params: ["feature": "Duck.ai"], original: message)
        let cancelResult = await sut.requestCancellation(params: [String: Any](), original: message)

        XCTAssertNil(showResult)
        XCTAssertNil(cancelResult)
    }

    // MARK: - Bridge result payloads
    //
    // These tests pin the JSON shape of the `result` payloads our handlers produce.
    // The broker's envelope wrapping (context / featureName / id) is covered by
    // `UserScriptMessagingTests.testDelegateRespondsWithResult` in BrowserServicesKit.
    // Renaming a key here is a breaking change to the FE↔Native contract.

    func testUserSettingsResponse_encodesGranted() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse(notificationsPermission: .granted)
        XCTAssertEqual(try jsonString(response), "{\"notificationsPermission\":\"granted\"}")
    }

    func testUserSettingsResponse_encodesDenied() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse(notificationsPermission: .denied)
        XCTAssertEqual(try jsonString(response), "{\"notificationsPermission\":\"denied\"}")
    }

    func testUserSettingsResponse_encodesNotDetermined() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse(notificationsPermission: .notDetermined)
        XCTAssertEqual(try jsonString(response), "{\"notificationsPermission\":\"notDetermined\"}")
    }

    func testNotificationsPermissionResponse_encodesGrantedTrue() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse(granted: true)
        XCTAssertEqual(try jsonString(response), "{\"granted\":true}")
    }

    func testNotificationsPermissionResponse_encodesGrantedFalse() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionResponse(granted: false)
        XCTAssertEqual(try jsonString(response), "{\"granted\":false}")
    }

    func testScheduleNotificationPreference_decodesFromExpectedShape() throws {
        let raw = "{\"daysBeforeCancel\":7}"
        let preference = try JSONDecoder().decode(DefaultSubscriptionPagesUseSubscriptionFeature.ScheduleNotificationPreference.self,
                                                  from: Data(raw.utf8))
        XCTAssertEqual(preference.daysBeforeCancel, 7)
    }

    func testGetUserSettings_WhenFeatureEnabled_IncludesNotificationsDeniedDialog() async throws {
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter())

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertEqual(result.notificationsDeniedDialog, true)
    }

    func testGetUserSettings_WhenFeatureDisabled_OmitsNotificationsDeniedDialog() async throws {
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(), isExpirationReminderFeatureEnabled: { false })

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertNil(result.notificationsDeniedDialog)
    }

    func testGetUserSettings_WhenNoScreenHandlesDialog_OmitsNotificationsDeniedDialog() async throws {
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter())
        sut.onShowNotificationsDeniedDialog = nil

        let response = await sut.getUserSettings(params: "", original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse)

        XCTAssertNil(result.notificationsDeniedDialog)
    }

    func testShowNotificationsDeniedDialog_WhenDaysNotPositive_ReturnsNotNowWithoutPresenting() async throws {
        let spy = NotificationsDeniedDialogSpy()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(), deniedDialog: spy)

        let response = await sut.showNotificationsDeniedDialog(params: ["daysBeforeCancel": 0], original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse)

        XCTAssertEqual(result.action, .notNow)
        XCTAssertTrue(spy.presentedDays.isEmpty)
    }

    func testShowNotificationsDeniedDialog_WhenFeatureDisabled_ReturnsNotNowWithoutPresenting() async throws {
        let spy = NotificationsDeniedDialogSpy()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(),
                              isExpirationReminderFeatureEnabled: { false },
                              deniedDialog: spy)

        let response = await sut.showNotificationsDeniedDialog(params: ["daysBeforeCancel": 2], original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse)

        XCTAssertEqual(result.action, .notNow)
        XCTAssertTrue(spy.presentedDays.isEmpty)
    }

    func testShowNotificationsDeniedDialog_WhenParamsInvalid_ReturnsNotNowWithoutPresenting() async throws {
        let spy = NotificationsDeniedDialogSpy()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(), deniedDialog: spy)

        let response = await sut.showNotificationsDeniedDialog(params: [:], original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse)

        XCTAssertEqual(result.action, .notNow)
        XCTAssertTrue(spy.presentedDays.isEmpty)
    }

    func testShowNotificationsDeniedDialog_WhenNoScreenHandlesDialog_ReturnsNotNow() async throws {
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter())
        sut.onShowNotificationsDeniedDialog = nil

        let response = await sut.showNotificationsDeniedDialog(params: ["daysBeforeCancel": 2], original: WKScriptMessage.mock())
        let result = try XCTUnwrap(response as? DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse)

        XCTAssertEqual(result.action, .notNow)
    }

    func testShowNotificationsDeniedDialog_PassesDaysBeforeCancelToDialog() async throws {
        let spy = NotificationsDeniedDialogSpy()
        let sut = makeFeature(notificationCenter: MockUNUserNotificationCenter(), deniedDialog: spy)

        _ = await sut.showNotificationsDeniedDialog(params: ["daysBeforeCancel": 3], original: WKScriptMessage.mock())

        XCTAssertEqual(spy.presentedDays, [3])
    }

    func testUserSettingsResponse_encodesNotificationsDeniedDialog() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.UserSettingsResponse(notificationsPermission: .denied,
                                                                                          notificationsDeniedDialog: true)
        let data = try JSONEncoder().encode(response)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json.count, 2)
        XCTAssertEqual(json["notificationsPermission"] as? String, "denied")
        XCTAssertEqual(json["notificationsDeniedDialog"] as? Bool, true)
    }

    func testNotificationsDeniedDialogResponse_encodesOpenSettings() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse(action: .openSettings)
        XCTAssertEqual(try jsonString(response), "{\"action\":\"openSettings\"}")
    }

    func testNotificationsDeniedDialogResponse_encodesNotNow() throws {
        let response = DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsDeniedDialogResponse(action: .notNow)
        XCTAssertEqual(try jsonString(response), "{\"action\":\"notNow\"}")
    }

    func testNotificationsPermissionChangedEvent_encodesGranted() throws {
        let event = DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionChangedEvent(notificationsPermission: .granted)
        XCTAssertEqual(try jsonString(event), "{\"notificationsPermission\":\"granted\"}")
    }

    private func jsonString<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}

final class NotificationsDeniedDialogSpy {
    private(set) var presentedDays: [Int] = []

    func show(daysBeforeCancel: Int) async -> NotificationsDeniedDialogAction {
        presentedDays.append(daysBeforeCancel)
        return .notNow
    }
}

final class MockURLWebView: WKWebView {
    private let mockedURL: URL
    init(url: URL) {
        self.mockedURL = url
        super.init(frame: .zero, configuration: WKWebViewConfiguration())
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var url: URL? { mockedURL }
}

final class MockPendingTransactionHandler: PendingTransactionHandling {
    var markPurchasePendingCalled = false
    var handleSubscriptionActivatedCalled = false
    var handlePendingTransactionApprovedCalled = false
    
    func markPurchasePending() {
        markPurchasePendingCalled = true
    }
    
    func handleSubscriptionActivated() {
        handleSubscriptionActivatedCalled = true
    }
    
    func handlePendingTransactionApproved() {
        handlePendingTransactionApprovedCalled = true
    }
}

final class MockSubscriptionTierEventReporter: SubscriptionTierEventReporting {
    var requestedCalled = false
    var successCalled = false
    var failureCalled = false
    var failureError: Error?

    func reportTierOptionsRequested() {
        requestedCalled = true
    }

    func reportTierOptionsSuccess() {
        successCalled = true
    }

    func reportTierOptionsFailure(error: Error) {
        failureCalled = true
        failureError = error
    }
}
