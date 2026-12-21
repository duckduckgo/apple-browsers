//
//  SubscriptionPagesUseSubscriptionFeatureTests.swift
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

import AIChat
import BrowserServicesKitTestsUtils
import Common
import FoundationExtensions
@_spi(Testing) import Networking
@_spi(Testing) @testable import Subscription
import WebKit
import XCTest
import UserScript
@_spi(Testing) import PixelKit
@_spi(Testing) import WideEvent

@testable import DuckDuckGo_Privacy_Browser

final class SubscriptionPagesUseSubscriptionFeatureTests: XCTestCase {

    private var sut: SubscriptionPagesUseSubscriptionFeature!

    private var mockStorePurchaseManager: StorePurchaseManagerMock!
    private var subscriptionManager: SubscriptionManagerMock!
    private var subscriptionSuccessPixelHandler: SubscriptionAttributionPixelHandling!
    private var mockUIHandler: SubscriptionUIHandlerMock!
    private var mockAIChatTabOpener: MockAIChatTabOpener!
    private var aiChatSourceHandler: AIChatConversationSourceHandler!
    private var mockSubscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock!
    private var mockFreemiumDBPUserStateManager: MockFreemiumDBPUserStateManager!
    private var mockPixelHandler: MockDataBrokerProtectionFreemiumPixelHandler!
    private var mockNotificationCenter: NotificationCenter!
    private var mockWideEvent: WideEventMock!
    private var mockEventReporter: MockSubscriptionEventReporter!
    private var mockRequestValidator: ScriptRequestValidatorMock!
    private var mockBuildType: ApplicationBuildTypeMock!
    private var mockPixelFiring: PixelKitMock!
    private var broker: UserScriptMessageBroker!

    private struct Constants {
        static let mockParams: [String: String] = [:]
        @MainActor static let mockWebView = WKWebView()
        @MainActor static let mockScriptMessage = WKScriptMessage.mock(name: "", body: "", webView: mockWebView)
    }

    @MainActor
    override func setUpWithError() throws {
        broker = UserScriptMessageBroker(context: "testBroker")
        mockStorePurchaseManager = StorePurchaseManagerMock()
        subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.resultStorePurchaseManager = mockStorePurchaseManager
        subscriptionManager.resultURL = URL(string: "https://duckduckgo.com/subscription/feature")!
        subscriptionSuccessPixelHandler = SubscriptionAttributionPixelHandler()
        let mockStripePurchaseFlowV2 = StripePurchaseFlowMock(prepareSubscriptionPurchaseResult: .failure(.noProductsFound))
        mockUIHandler = SubscriptionUIHandlerMock { _ in }
        mockSubscriptionFeatureAvailability = SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true,
                                                                                  usesUnifiedFeedbackForm: false)
        mockFreemiumDBPUserStateManager = MockFreemiumDBPUserStateManager()
        mockPixelHandler = MockDataBrokerProtectionFreemiumPixelHandler()
        mockNotificationCenter = NotificationCenter()
        mockWideEvent = WideEventMock()
        mockEventReporter = MockSubscriptionEventReporter()
        mockRequestValidator = ScriptRequestValidatorMock()
        mockBuildType = ApplicationBuildTypeMock()
        mockPixelFiring = PixelKitMock()

        let flowPerformer = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: subscriptionManager,
            uiHandler: mockUIHandler,
            wideEvent: mockWideEvent,
            subscriptionEventReporter: mockEventReporter,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        mockAIChatTabOpener = MockAIChatTabOpener()
        aiChatSourceHandler = AIChatConversationSourceHandler()
        sut = SubscriptionPagesUseSubscriptionFeature(subscriptionManager: subscriptionManager,
                                                      subscriptionSuccessPixelHandler: subscriptionSuccessPixelHandler,
                                                      stripePurchaseFlow: mockStripePurchaseFlowV2,
                                                      uiHandler: mockUIHandler,
                                                      subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
                                                      freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
                                                      notificationCenter: mockNotificationCenter,
                                                      dataBrokerProtectionFreemiumPixelHandler: mockPixelHandler,
                                                      aiChatURL: URL.duckDuckGo,
                                                      aiChatTabOpener: mockAIChatTabOpener,
                                                      aiChatConversationSourceHandler: aiChatSourceHandler,
                                                      wideEvent: mockWideEvent,
                                                      subscriptionEventReporter: mockEventReporter,
                                                      pendingTransactionHandler: MockPendingTransactionHandler(),
                                                      flowPerformer: flowPerformer,
                                                      requestValidator: mockRequestValidator,
                                                      buildType: mockBuildType,
                                                      pixelFiring: mockPixelFiring)
        sut.with(broker: broker)
    }

    override func tearDown() {
        mockFreemiumDBPUserStateManager = nil
        mockNotificationCenter = nil
        mockPixelHandler = nil
        mockStorePurchaseManager = nil
        mockSubscriptionFeatureAvailability = nil
        mockUIHandler = nil
        mockAIChatTabOpener = nil
        aiChatSourceHandler = nil
        mockWideEvent = nil
        mockEventReporter = nil
        mockRequestValidator = nil
        mockBuildType = nil
        mockPixelFiring = nil
        subscriptionManager = nil
        subscriptionSuccessPixelHandler = nil
        sut = nil
        broker = nil
    }

    func testGetFeatureConfig_WhenStripeSupported_ReturnsCorrectConfig() async throws {
        // Given
        mockBuildType.isSparkleBuild = true
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureValue else {
            XCTFail("Expected GetFeatureValue type")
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
        guard let featureValue = result as? GetFeatureValue else {
            XCTFail("Expected GetFeatureValue type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)

        XCTAssertFalse(featureValue.useAlternateStripePaymentFlow)
    }

    func testGetFeatureConfig_WhenStripeSupportedOnNonSparkleBuild_DoesNotUseAlternateStripePaymentFlow() async throws {
        mockBuildType.isSparkleBuild = false
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true

        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        guard let featureValue = result as? GetFeatureValue else {
            XCTFail("Expected GetFeatureValue type")
            return
        }

        XCTAssertFalse(featureValue.useAlternateStripePaymentFlow)
    }

    func testGetFeatureConfig_WhenStripeSupported_ReturnsCorrectConfigWithTierOptions() async throws {
        // Given
        mockBuildType.isSparkleBuild = true
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureValue else {
            XCTFail("Expected GetFeatureValue type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)
        XCTAssertTrue(featureValue.useGetSubscriptionTierOptions)
        XCTAssertTrue(featureValue.useAlternateStripePaymentFlow)
    }

    func testGetFeatureConfig_WhenStripeNotSupported_ReturnsCorrectConfigWithTierOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = false

        // When
        let result = try await sut.getFeatureConfig(params: "", original: WKScriptMessage.mock())

        // Then
        guard let featureValue = result as? GetFeatureValue else {
            XCTFail("Expected GetFeatureValue type")
            return
        }

        XCTAssertTrue(featureValue.useUnifiedFeedback)
        XCTAssertTrue(featureValue.useGetSubscriptionTierOptions)
        XCTAssertFalse(featureValue.useAlternateStripePaymentFlow)
    }

    // MARK: - Feature Selection Tests

    @MainActor
    func testFeatureSelected_NetworkProtection_PostsCorrectNotification() async throws {
        // Given
        let params = ["productFeature": "Network Protection"]
        let expectation = expectation(description: "Network protection notification posted")

        let observer = mockNotificationCenter.addObserver(forName: .ToggleNetworkProtectionInMainWindow, object: sut, queue: nil) { _ in
            expectation.fulfill()
        }
        defer { mockNotificationCenter.removeObserver(observer) }

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [expectation], timeout: 1.0)
    }

    @MainActor
    func testFeatureSelected_DataBrokerProtection_PostsNotificationAndShowsTab() async throws {
        // Given
        let params = ["productFeature": "Data Broker Protection"]
        let dbpNotificationExpectation = expectation(description: "DBP notification posted")
        let uiHandlerExpectation = expectation(description: "UI handler show tab called")

        let observer = mockNotificationCenter.addObserver(forName: .openPersonalInformationRemoval, object: sut, queue: nil) { _ in
            dbpNotificationExpectation.fulfill()
        }
        defer { mockNotificationCenter.removeObserver(observer) }

        mockUIHandler.setDidPerformActionCallback { action in
            if case .didShowTab(.dataBrokerProtection) = action {
                uiHandlerExpectation.fulfill()
            }
        }

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [dbpNotificationExpectation, uiHandlerExpectation], timeout: 1.0)
    }

    @MainActor
    func testFeatureSelected_IdentityTheftRestoration_ShowsCorrectTab() async throws {
        // Given
        let params = ["productFeature": "Identity Theft Restoration"]
        let uiHandlerExpectation = expectation(description: "UI handler show tab called")

        mockUIHandler.setDidPerformActionCallback { action in
            if case .didShowTab(.identityTheftRestoration(let url)) = action {
                XCTAssertNotNil(url)
                uiHandlerExpectation.fulfill()
            }
        }

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [uiHandlerExpectation], timeout: 1.0)
    }

    @MainActor
    func testFeatureSelected_IdentityTheftRestorationGlobal_ShowsCorrectTab() async throws {
        // Given
        let params = ["productFeature": "Global Identity Theft Restoration"]
        let uiHandlerExpectation = expectation(description: "UI handler show tab called")

        mockUIHandler.setDidPerformActionCallback { action in
            if case .didShowTab(.identityTheftRestoration(let url)) = action {
                XCTAssertNotNil(url)
                uiHandlerExpectation.fulfill()
            }
        }

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [uiHandlerExpectation], timeout: 1.0)
    }

    @MainActor
    func testFeatureSelected_PaidAIChat_OpensDuckAIFromTheSubscriptionPage() async throws {
        // Given
        let params = ["productFeature": "Duck.ai"]

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(mockAIChatTabOpener.lastURL, URL.duckDuckGo)
        XCTAssertEqual(mockAIChatTabOpener.lastBehavior, .newTab(selected: true))
        XCTAssertEqual(aiChatSourceHandler.consumeData(), .subscriptionPage)
    }

    @MainActor
    func testFeatureSelected_UnknownFeature_DoesNothing() async throws {
        // Given
        let params = ["productFeature": "unknown"]
        let uiHandlerExpectation = expectation(description: "UI handler should not be called")
        uiHandlerExpectation.isInverted = true

        mockUIHandler.setDidPerformActionCallback { action in
            if case .didShowTab = action {
                uiHandlerExpectation.fulfill()
            }
        }

        // When
        let result = try await sut.featureSelected(params: params, original: Constants.mockScriptMessage)

        // Then
        XCTAssertNil(result)
        await fulfillment(of: [uiHandlerExpectation], timeout: 0.1)
    }

    @MainActor
    func testAppStoreSuccess_EmitsWideEventWithContext() async throws {
        throw XCTSkip("Temporarily disabled")

        let originURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appsettings_macos")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionSelected", body: [:], webView: webView)

        subscriptionManager.resultURL = URL(string: "https://duckduckgo.com/subscriptions")!
        mockStorePurchaseManager.isEligibleForFreeTrialResult = true
        mockUIHandler.setAlertResponse(alertResponse: .alertFirstButtonReturn)

        _ = try await sut.subscriptionSelected(params: ["id": "yearly"], original: message)

        XCTAssertEqual(mockWideEvent.started.count, 2)
        XCTAssertEqual(mockWideEvent.completions.count, 2)
        let startedFirst = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        let startedSecond = try XCTUnwrap(mockWideEvent.started.last as? SubscriptionRestoreWideEventData)
        XCTAssertEqual(startedFirst.entryPoint, .settings)
        XCTAssertEqual(startedSecond.funnelName, "funnel_onpurchasecheck_multiple")
    }

    func testWhenMappingPurchaseWideEventOriginsThenOnlyCoarseEntryPointsAreReturned() {
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.appSettings.rawValue),
            .settings)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.appMenu.rawValue),
            .appMenu)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.winBackLaunch.rawValue),
            .appPromotion)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.onboardingSubscriptionUpsell.rawValue),
            .onboarding)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.newTabPageNextStepsCard.rawValue),
            .newTabPage)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.duckAISettings.rawValue),
            .duckAI)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.vpnToolbarUpsell.rawValue),
            .vpn)
        XCTAssertEqual(
            SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: SubscriptionFunnelOrigin.freeScan.rawValue),
            .personalInformationRemoval)
        XCTAssertEqual(SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: nil), .web)
        XCTAssertEqual(SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: "unexpected-origin"), .unknown)
    }

    // MARK: - GetSubscriptionTierOptions Tests

    func testGetSubscriptionTierOptions_ReturnsTierOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSubscriptionPurchaseAllowed = true

        let expectedTierOptions = SubscriptionTierOptions(
            platform: .macos,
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

        subscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .macos)
        XCTAssertEqual(tierOptions.products.count, 1)
        XCTAssertEqual(tierOptions.products[0].tier, .plus)
        XCTAssertFalse(tierOptions.products[0].options.isEmpty, "Should have purchase options when purchase is allowed")
    }

    func testGetSubscriptionTierOptions_WhenPurchaseNotAllowed_StripsPurchaseOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSubscriptionPurchaseAllowed = false

        let tierOptionsWithPurchase = SubscriptionTierOptions(
            platform: .macos,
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

        subscriptionManager.subscriptionTierOptionsResult = .success(tierOptionsWithPurchase)

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .macos)
        XCTAssertTrue(tierOptions.products[0].options.isEmpty, "Should strip purchase options when purchase is not allowed")
    }

    func testGetSubscriptionTierOptions_WhenNoOptionsAvailable_ReturnsEmpty() async throws {
        // Given
        subscriptionManager.subscriptionTierOptionsResult = .failure(SubscriptionTierOptionsProviderError.tierOptionsNotAvailableForPlatform)

        // When
        let result = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .macos)
        XCTAssertTrue(tierOptions.products.isEmpty, "Should return empty tier options when none are available")
    }

    // MARK: - Stripe Tier Options Tests

    @MainActor
    func testGetSubscriptionTierOptions_Stripe_ReturnsTierOptions() async throws {
        // Given
        mockSubscriptionFeatureAvailability.isSubscriptionPurchaseAllowed = true

        let expectedTierOptions = SubscriptionTierOptions(
            platform: .stripe,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: [
                        SubscriptionOption(id: "stripe-monthly-plus",
                                           cost: SubscriptionOptionCost(displayPrice: "9.99 USD", recurrence: "monthly"),
                                           offer: nil)
                    ]
                )
            ]
        )

        let mockStripePurchaseFlow = StripePurchaseFlowMock(
            prepareSubscriptionPurchaseResult: .failure(.noProductsFound)
        )

        // Set environment to use Stripe
        let stripeSubscriptionManager = SubscriptionManagerMock()
        stripeSubscriptionManager.currentEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .stripe)
        stripeSubscriptionManager.resultStorePurchaseManager = mockStorePurchaseManager
        stripeSubscriptionManager.resultURL = URL(string: "https://duckduckgo.com/subscription/feature")!
        stripeSubscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        let flowPerformer = DefaultSubscriptionFlowsExecuter(
            subscriptionManager: stripeSubscriptionManager,
            uiHandler: mockUIHandler,
            wideEvent: mockWideEvent,
            subscriptionEventReporter: mockEventReporter,
            pendingTransactionHandler: MockPendingTransactionHandler()
        )
        let stripeSut = SubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: stripeSubscriptionManager,
            subscriptionSuccessPixelHandler: subscriptionSuccessPixelHandler,
            stripePurchaseFlow: mockStripePurchaseFlow,
            uiHandler: mockUIHandler,
            subscriptionFeatureAvailability: mockSubscriptionFeatureAvailability,
            freemiumDBPUserStateManager: mockFreemiumDBPUserStateManager,
            notificationCenter: mockNotificationCenter,
            dataBrokerProtectionFreemiumPixelHandler: mockPixelHandler,
            aiChatURL: URL.duckDuckGo,
            wideEvent: mockWideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            flowPerformer: flowPerformer,
            requestValidator: mockRequestValidator
        )
        stripeSut.with(broker: broker)

        // When
        let result = try await stripeSut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        guard let tierOptions = result as? SubscriptionTierOptions else {
            XCTFail("Expected SubscriptionTierOptions type")
            return
        }

        XCTAssertEqual(tierOptions.platform, .stripe)
    }

    // MARK: - Tier Options Pixel Tests

    func testGetSubscriptionTierOptions_AlwaysFiresRequestedPixel() async throws {
        // Given
        let expectedTierOptions = SubscriptionTierOptions(
            platform: .macos,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: []
                )
            ]
        )
        subscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsRequested.name })
    }

    func testGetSubscriptionTierOptions_OnSuccess_FiresSuccessPixel() async throws {
        // Given
        let expectedTierOptions = SubscriptionTierOptions(
            platform: .macos,
            products: [
                SubscriptionTier(
                    tier: .plus,
                    features: [TierFeature(product: .networkProtection, name: .plus)],
                    options: []
                )
            ]
        )
        subscriptionManager.subscriptionTierOptionsResult = .success(expectedTierOptions)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsSuccess(origin: nil).name })
        XCTAssertFalse(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsFailure(error: NSError(domain: "test", code: 0)).name })
    }

    func testGetSubscriptionTierOptions_OnFailure_FiresFailurePixel() async throws {
        // Given
        subscriptionManager.subscriptionTierOptionsResult = .failure(SubscriptionTierOptionsProviderError.tierOptionsNotAvailableForPlatform)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertTrue(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsFailure(error: NSError(domain: "test", code: 0)).name })
        XCTAssertFalse(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsSuccess(origin: nil).name })
    }

    func testGetSubscriptionTierOptions_OnFailure_FiresFailurePixelWithError() async throws {
        // Given
        subscriptionManager.subscriptionTierOptionsResult = .failure(SubscriptionTierOptionsProviderError.tierOptionsNotAvailableForPlatform)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        // The error is now embedded in the pixel enum (SubscriptionPixel.subscriptionTierOptionsFailure(error:))
        let failureEvent = mockEventReporter.reportedTierOptionEvents.first { $0.eventName == SubscriptionPixel.subscriptionTierOptionsFailure(error: NSError(domain: "test", code: 0)).name }
        XCTAssertNotNil(failureEvent, "Failure pixel should be fired")
        XCTAssertFalse(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsSuccess(origin: nil).name })
    }

    func testGetSubscriptionTierOptions_OnFailure_DoesNotFireSuccessPixel() async throws {
        // Given
        subscriptionManager.subscriptionTierOptionsResult = .failure(SubscriptionTierOptionsProviderError.tierOptionsNotAvailableForPlatform)

        // When
        _ = try await sut.getSubscriptionTierOptions(params: "", original: WKScriptMessage.mock())

        // Then
        XCTAssertFalse(mockEventReporter.reportedTierOptionEvents.contains { $0.eventName == SubscriptionPixel.subscriptionTierOptionsSuccess(origin: nil).name })
    }

    // MARK: - subscriptionChangeSelected Tests

    @MainActor
    func testSubscriptionChangeSelected_AppStore_Success_CompletesFlow() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user with existing subscription
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        // Set up successful purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .success((transactionJWS: "test-transaction-jws", isFreeTrial: false))

        // Set up successful confirmation
        let subscription = DuckDuckGoSubscription(
            productId: "yearly-pro",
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
        subscriptionManager.confirmPurchaseResponse = .success(subscription)

        var didPresentProgress = false
        var didDismissProgress = false
        var didUpdateProgress = false

        mockUIHandler.setDidPerformActionCallback { action in
            switch action {
            case .didPresentProgressViewController:
                didPresentProgress = true
            case .didDismissProgressViewController:
                didDismissProgress = true
            case .didUpdateProgressViewController:
                didUpdateProgress = true
            default:
                break
            }
        }

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertTrue(didPresentProgress, "Should present progress view")
        XCTAssertTrue(didUpdateProgress, "Should update progress view during completion")
        XCTAssertTrue(didDismissProgress, "Should dismiss progress view")
    }

    @MainActor
    func testSubscriptionChangeSelected_AppStore_UserCancelled_DismissesWithoutAlert() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        // Set up cancelled purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .failure(.purchaseCancelledByUser)

        var didShowAlert = false
        var didDismissProgress = false

        mockUIHandler.setDidPerformActionCallback { action in
            switch action {
            case .didShowAlert:
                didShowAlert = true
            case .didDismissProgressViewController:
                didDismissProgress = true
            default:
                break
            }
        }

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertFalse(didShowAlert, "Should NOT show alert when user cancels")
        XCTAssertTrue(didDismissProgress, "Should dismiss progress view")
        XCTAssertTrue(mockEventReporter.reportedActivationErrors.contains { error in
            if case .cancelledByUser = error { return true }
            return false
        }, "Should report cancelled by user error")
    }

    @MainActor
    func testSubscriptionChangeSelected_AppStore_PurchaseFailed_ShowsAlert() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        // Set up failed purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .failure(.productNotFound)

        var shownAlertType: SubscriptionAlertType?
        mockUIHandler.setAlertResponse(alertResponse: .alertFirstButtonReturn)
        mockUIHandler.setDidPerformActionCallback { action in
            if case .didShowAlert(let alertType) = action {
                shownAlertType = alertType
            }
        }

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(shownAlertType, .somethingWentWrong, "Should show 'Something Went Wrong' alert")
        XCTAssertTrue(mockEventReporter.reportedActivationErrors.contains { error in
            if case .purchaseFailed = error { return true }
            return false
        }, "Should report purchase failed error")
    }

    /// No current subscription; app environment is Stripe → effectivePlatform = .stripe from fallback.
    @MainActor
    func testSubscriptionChangeSelected_Stripe_CompletesWithoutAlert() async throws {
        // Given: no current subscription (getSubscription not set), environment is Stripe
        // effectivePlatform = currentSubscription?.platform ?? (.stripe) = .stripe
        let params: [String: Any] = ["id": "stripe-yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        subscriptionManager.currentEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .stripe)
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        var didShowAlert = false
        var didDismissProgress = false

        mockUIHandler.setDidPerformActionCallback { action in
            switch action {
            case .didShowAlert:
                didShowAlert = true
            case .didDismissProgressViewController:
                didDismissProgress = true
            default:
                break
            }
        }

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertFalse(didShowAlert, "Stripe tier change should not show any alert")
        XCTAssertTrue(didDismissProgress, "Should dismiss progress view")
        // Note: For Stripe, the handler sends a redirect with the access token via pushPurchaseUpdate
        // The actual redirect message can't be easily verified without mocking the broker
    }

    /// When the user has an existing Stripe subscription, we use the Stripe path (token + redirect)
    /// even if app environment is Apple. effectivePlatform = currentSubscription.platform, so Stripe wins.
    @MainActor
    func testSubscriptionChangeSelected_WhenEnvironmentIsAppleButCurrentSubscriptionIsStripe_UsesStripePath_DoesNotCallAppStorePurchase() async throws {
        // Given: app environment is Apple, but current subscription is Stripe
        // (effectivePlatform = currentSubscription.platform = .stripe, so we use Stripe flow)
        subscriptionManager.currentEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .appStore)

        let params: [String: Any] = ["id": "stripe-yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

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
        subscriptionManager.resultSubscription = .success(stripeSubscription)
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        mockStorePurchaseManager.purchaseSubscriptionCalled = false

        var didDismissProgress = false
        mockUIHandler.setDidPerformActionCallback { action in
            if case .didDismissProgressViewController = action { didDismissProgress = true }
        }

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then: Stripe path was used (no App Store purchase), wide event started with .stripe
        XCTAssertFalse(mockStorePurchaseManager.purchaseSubscriptionCalled, "Stripe path must not call App Store purchase")
        XCTAssertTrue(didDismissProgress, "Should dismiss progress view")
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .stripe)
        XCTAssertEqual(started.fromPlan, "stripe-plus-monthly")
        XCTAssertEqual(started.toPlan, "stripe-yearly-pro")
    }

    @MainActor
    func testSubscriptionChangeSelected_WhenNoOriginAndPlanChangeEntryIsAppSettings_StartsWideEventWithAppSettingsFunnelName() async throws {
        // Given
        let originURL = URL(string: "https://duckduckgo.com/subscriptions/plans?planChangeEntry=funnel_appsettings_macos")!
        let webView = MockURLWebView(url: originURL)
        let message = WKScriptMessage.mock(name: "subscriptionChangeSelected", body: [:], webView: webView)
        let params: [String: Any] = ["id": "stripe-yearly-pro", "change": "upgrade"]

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
        subscriptionManager.resultSubscription = .success(stripeSubscription)
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.funnelName, SubscriptionFunnelOrigin.appSettings.rawValue)
    }

    @MainActor
    func testSubscriptionChangeSelected_ReportsErrorForAllErrorTypes() async throws {
        // Given
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()

        let errorCases: [StorePurchaseManagerError] = [
            .productNotFound,
            .purchaseFailed(NSError(domain: "test", code: 0)),
            .purchaseCancelledByUser
        ]

        for error in errorCases {
            mockEventReporter.reportedActivationErrors.removeAll()
            mockStorePurchaseManager.purchaseSubscriptionResult = .failure(error)
            mockUIHandler.setAlertResponse(alertResponse: .alertFirstButtonReturn)

            let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]

            // When
            _ = try await sut.subscriptionChangeSelected(params: params, original: Constants.mockScriptMessage)

            // Then
            XCTAssertFalse(mockEventReporter.reportedActivationErrors.isEmpty,
                          "Should report error for \(error)")
        }
    }

    // MARK: - Tier Change Wide Event Tests

    @MainActor
    func testSubscriptionChangeSelected_AppStore_Success_EmitsWideEventSuccess() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user with existing subscription
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let existingSubscription = DuckDuckGoSubscription(
            productId: "monthly-plus",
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
        subscriptionManager.resultSubscription = .success(existingSubscription)

        // Set up successful purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .success((transactionJWS: "test-transaction-jws", isFreeTrial: false))

        // Set up successful confirmation
        let newSubscription = DuckDuckGoSubscription(
            productId: "yearly-pro",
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
            planCountry: nil,
        )
        subscriptionManager.confirmPurchaseResponse = .success(newSubscription)

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertEqual(started.changeType, .upgrade)
        XCTAssertEqual(started.fromPlan, "monthly-plus")
        XCTAssertEqual(started.toPlan, "yearly-pro")

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .success(reason: nil))
    }

    @MainActor
    func testSubscriptionChangeSelected_AppStore_Cancelled_EmitsWideEventCancelled() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "downgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user with existing subscription
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let existingSubscription = DuckDuckGoSubscription(
            productId: "yearly-pro",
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
        subscriptionManager.resultSubscription = .success(existingSubscription)

        // Set up cancelled purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .failure(.purchaseCancelledByUser)

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertEqual(started.changeType, .downgrade)

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .cancelled)
    }

    @MainActor
    func testSubscriptionChangeSelected_AppStore_Failure_EmitsWideEventFailure() async throws {
        // Given
        let params: [String: Any] = ["id": "yearly-pro", "change": "upgrade"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user with existing subscription
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let existingSubscription = DuckDuckGoSubscription(
            productId: "monthly-plus",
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
        subscriptionManager.resultSubscription = .success(existingSubscription)

        // Set up failed purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .failure(.productNotFound)
        mockUIHandler.setAlertResponse(alertResponse: .alertFirstButtonReturn)

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertEqual(started.changeType, .upgrade)

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .failure)
    }

    @MainActor
    func testSubscriptionChangeSelected_AppStore_NilChangeType_EmitsWideEventWithNilChangeType() async throws {
        // Given - no "change" parameter provided
        let params: [String: Any] = ["id": "yearly-pro"]
        let message = Constants.mockScriptMessage

        // Set up authenticated user with existing subscription
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let existingSubscription = DuckDuckGoSubscription(
            productId: "monthly-plus",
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
        subscriptionManager.resultSubscription = .success(existingSubscription)

        // Set up successful purchase
        mockStorePurchaseManager.purchaseSubscriptionResult = .success((transactionJWS: "test-transaction-jws", isFreeTrial: false))

        // Set up successful confirmation
        let newSubscription = DuckDuckGoSubscription(
            productId: "yearly-pro",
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
        subscriptionManager.confirmPurchaseResponse = .success(newSubscription)

        // When
        _ = try await sut.subscriptionChangeSelected(params: params, original: message)

        // Then
        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(started.purchasePlatform, .appStore)
        XCTAssertNil(started.changeType, "changeType should be nil when not provided by frontend")
        XCTAssertEqual(started.fromPlan, "monthly-plus")
        XCTAssertEqual(started.toPlan, "yearly-pro")

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        XCTAssertTrue(completion.0 is SubscriptionPlanChangeWideEventData)
        XCTAssertEqual(completion.1, .success(reason: nil))
    }

    // MARK: - Hybrid Stripe Checkout

    private static let stripeCheckoutURL = URL(string: "https://checkout.stripe.com/c/pay/cs_test_123")!
    private static let subscriptionPageURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appmenu_macos")!
    private static let stripeAuthTokens = ["accessToken": "access", "refreshToken": "refresh"]

    private func configureHybridStripeSession() {
        mockBuildType.isSparkleBuild = true
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = true
        subscriptionManager.currentEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .stripe)
    }

    private func firedPixelNames() -> [String] {
        mockPixelFiring.actualFireCalls.map(\.pixel.name)
    }

    private func assertCheckoutNavigationStartsNoPurchase(to url: URL = stripeCheckoutURL,
                                                          from sourceURL: URL = subscriptionPageURL,
                                                          file: StaticString = #filePath,
                                                          line: UInt = #line) {
        sut.mainFrameNavigationWillStart(to: url, from: sourceURL)

        XCTAssertFalse(mockWideEvent.started.contains { $0 is SubscriptionPurchaseWideEventData }, file: file, line: line)
        XCTAssertFalse(firedPixelNames().contains(SubscriptionPixel.subscriptionPurchaseAttempt(origin: nil).name), file: file, line: line)
    }

    func testStripeCheckoutOpenedFromSubscriptionPage_InHybridSession_StartsStripePurchaseWideEvent() throws {
        configureHybridStripeSession()

        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(started.purchasePlatform, .stripe)
        XCTAssertEqual(started.entryPoint, .appMenu)
        XCTAssertNil(started.activateAccountDuration)
    }

    func testStripeCheckoutOpenedFromSubscriptionPage_InHybridSession_FiresPurchaseAttemptPixelWithOrigin() throws {
        configureHybridStripeSession()

        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        let attempt = SubscriptionPixel.subscriptionPurchaseAttempt(origin: "funnel_appmenu_macos")
        let fired = try XCTUnwrap(mockPixelFiring.actualFireCalls.first)
        XCTAssertEqual(mockPixelFiring.actualFireCalls.count, 1)
        XCTAssertEqual(fired.pixel.name, attempt.name)
        XCTAssertEqual(fired.pixel.parameters, attempt.parameters)
        XCTAssertEqual(fired.frequency, .legacyDailyAndCount)
    }

    func testStripeCheckoutOpenedFromSubscriptionPage_InHybridSession_SetsAttributionOrigin() {
        configureHybridStripeSession()

        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        XCTAssertEqual(subscriptionSuccessPixelHandler.origin, "funnel_appmenu_macos")
    }

    func testStripeCheckoutOpenedTwice_StartsOneWideEventAndFiresOneAttemptPixel() {
        configureHybridStripeSession()

        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)
        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        XCTAssertEqual(mockWideEvent.started.count, 1)
        XCTAssertEqual(mockPixelFiring.actualFireCalls.count, 1)
    }

    func testStripeCheckoutOpenedFromOtherSite_DoesNotStartWideEvent() {
        configureHybridStripeSession()

        assertCheckoutNavigationStartsNoPurchase(from: URL(string: "https://example.com/shop")!)
    }

    func testNonStripeNavigationFromSubscriptionPage_DoesNotStartWideEvent() {
        configureHybridStripeSession()

        assertCheckoutNavigationStartsNoPurchase(to: URL(string: "https://duckduckgo.com/subscriptions/welcome")!)
    }

    func testStripeCheckoutOpened_WhenNotSparkleBuild_DoesNotStartWideEvent() {
        configureHybridStripeSession()
        mockBuildType.isSparkleBuild = false

        assertCheckoutNavigationStartsNoPurchase()
    }

    func testStripeCheckoutOpened_WhenAlternateStripePaymentFlowDisabled_DoesNotStartWideEvent() {
        configureHybridStripeSession()
        mockSubscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled = false

        assertCheckoutNavigationStartsNoPurchase()
    }

    func testStripeCheckoutOpened_WhenAppStorePlatform_DoesNotStartWideEvent() {
        configureHybridStripeSession()
        subscriptionManager.currentEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .appStore)

        assertCheckoutNavigationStartsNoPurchase()
    }

    @MainActor
    func testStripeCheckoutOpened_DuringStripePlanChange_DoesNotStartPurchaseWideEvent() async throws {
        configureHybridStripeSession()
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        _ = try await sut.subscriptionChangeSelected(params: ["id": "stripe-yearly-pro", "change": "upgrade"], original: Constants.mockScriptMessage)

        assertCheckoutNavigationStartsNoPurchase()
        XCTAssertTrue(mockWideEvent.started.first is SubscriptionPlanChangeWideEventData)
    }

    @MainActor
    func testStripeCheckoutOpened_ThenCompleteStripePayment_CompletesPurchaseWideEventWithSuccess() async throws {
        configureHybridStripeSession()
        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        _ = try await sut.completeStripePayment(params: [String: String](), original: Constants.mockScriptMessage)

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let completion = try XCTUnwrap(mockWideEvent.completions.first)
        let data = try XCTUnwrap(completion.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(data.purchasePlatform, .stripe)
        XCTAssertEqual(completion.1, .success(reason: nil))
        XCTAssertNotNil(data.activateAccountDuration?.start)
        XCTAssertNotNil(data.activateAccountDuration?.end)
    }

    @MainActor
    func testStripeCheckoutOpened_ThenSetAuthTokensAndCompleteStripePayment_KeepsActivationStartFromAuthTokens() async throws {
        configureHybridStripeSession()
        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        subscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        _ = try await sut.setAuthTokens(params: Self.stripeAuthTokens, original: Constants.mockScriptMessage)
        let started = try XCTUnwrap(mockWideEvent.started.first as? SubscriptionPurchaseWideEventData)
        let activationStart = try XCTUnwrap(started.activateAccountDuration?.start)

        _ = try await sut.completeStripePayment(params: [String: String](), original: Constants.mockScriptMessage)

        XCTAssertEqual(mockWideEvent.completions.count, 1)
        let data = try XCTUnwrap(mockWideEvent.completions.first?.0 as? SubscriptionPurchaseWideEventData)
        XCTAssertEqual(data.activateAccountDuration?.start, activationStart)
        XCTAssertNotNil(data.activateAccountDuration?.end)
    }

    @MainActor
    func testSetAuthTokens_AfterStripeCheckoutOpened_DoesNotFireRestoreEmailSuccessPixel() async throws {
        configureHybridStripeSession()
        sut.mainFrameNavigationWillStart(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL)

        subscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        _ = try await sut.setAuthTokens(params: Self.stripeAuthTokens, original: Constants.mockScriptMessage)

        XCTAssertFalse(firedPixelNames().contains(SubscriptionPixel.subscriptionRestorePurchaseEmailSuccess.name))
    }

    @MainActor
    func testSetAuthTokens_WithoutStripeCheckout_FiresRestoreEmailSuccessPixelAndDoesNotTouchPurchaseWideEvent() async throws {
        configureHybridStripeSession()

        subscriptionManager.adoptResult = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        _ = try await sut.setAuthTokens(params: Self.stripeAuthTokens, original: Constants.mockScriptMessage)

        XCTAssertEqual(firedPixelNames(), [SubscriptionPixel.subscriptionRestorePurchaseEmailSuccess.name])
        XCTAssertTrue(mockWideEvent.started.isEmpty)
        XCTAssertFalse(mockWideEvent.updates.contains { $0 is SubscriptionPurchaseWideEventData })
    }
}

// MARK: - Mocks

final class MockSubscriptionEventReporter: SubscriptionEventReporter {

    struct TierOptionEventRecord {
        let eventName: String
    }

    var reportedActivationErrors: [SubscriptionError] = []
    var reportedTierOptionEvents: [TierOptionEventRecord] = []

    func report(subscriptionActivationError: SubscriptionError) {
        reportedActivationErrors.append(subscriptionActivationError)
    }

    func report(subscriptionTierOptionEvent: PixelKit.Event) {
        reportedTierOptionEvents.append(TierOptionEventRecord(eventName: subscriptionTierOptionEvent.name))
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
