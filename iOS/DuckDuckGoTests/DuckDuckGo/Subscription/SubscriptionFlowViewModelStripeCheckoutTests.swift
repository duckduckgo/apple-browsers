//
//  SubscriptionFlowViewModelStripeCheckoutTests.swift
//  DuckDuckGo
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

import XCTest
import PrivacyConfig
import BrowserServicesKitTestsUtils
@_spi(Testing) import Subscription
@_spi(Testing) import WideEvent
@testable import DuckDuckGo

@MainActor
final class SubscriptionFlowViewModelStripeCheckoutTests: XCTestCase {

    private let stripeCheckoutURL = URL(string: "https://checkout.stripe.com/g/pay/cs_live_abc")!
    private var wideEvent: WideEventMock!

    override func setUp() {
        super.setUp()
        wideEvent = WideEventMock()
    }

    override func tearDown() {
        wideEvent = nil
        super.tearDown()
    }

    func testURLChange_ToStripeCheckoutInFirstPurchaseFlow_StartsStripePurchaseWideEvent() async {
        let started = expectStripePurchaseStarted()
        let sut = makeViewModel(flowType: .firstPurchase)
        await sut.onFirstAppear()

        sut.webViewModel.url = stripeCheckoutURL

        await fulfillment(of: [started], timeout: 1.0)
    }

    func testURLChange_ToStripeCheckoutInPlanUpdateFlow_DoesNotStartStripePurchaseWideEvent() async {
        let started = expectStripePurchaseStarted()
        started.isInverted = true
        let sut = makeViewModel(flowType: .planUpdate)
        await sut.onFirstAppear()

        sut.webViewModel.url = stripeCheckoutURL

        await fulfillment(of: [started], timeout: 0.5)
    }

    func testDeinit_AfterCheckoutOpened_CompletesStripePurchaseWideEventAsCancelled() async {
        let started = expectStripePurchaseStarted()
        let cancelled = expectation(description: "Stripe purchase wide event cancelled")
        wideEvent.onComplete = { data, status in
            if (data as? SubscriptionPurchaseWideEventData)?.purchasePlatform == .stripe, status == .cancelled {
                cancelled.fulfill()
            }
        }
        var sut: SubscriptionFlowViewModel? = makeViewModel(flowType: .firstPurchase)
        await sut?.onFirstAppear()
        sut?.webViewModel.url = stripeCheckoutURL
        await fulfillment(of: [started], timeout: 1.0)

        sut = nil

        await fulfillment(of: [cancelled], timeout: 1.0)
    }

    // MARK: - Helpers

    private func expectStripePurchaseStarted() -> XCTestExpectation {
        let started = expectation(description: "Stripe purchase wide event started")
        wideEvent.onStart = { data in
            if (data as? SubscriptionPurchaseWideEventData)?.purchasePlatform == .stripe {
                started.fulfill()
            }
        }
        return started
    }

    private func makeViewModel(flowType: SubscriptionFlowType) -> SubscriptionFlowViewModel {
        SubscriptionFlowViewModel(initialURL: URL(string: "https://duckduckgo.com/subscriptions")!,
                                  flowType: flowType,
                                  userScript: SubscriptionPagesUserScript(),
                                  userScriptsDependencies: DefaultScriptSourceProvider.Dependencies.makeMock(),
                                  subFeature: makeSubscriptionFeature(),
                                  subscriptionManager: SubscriptionManagerMock(),
                                  featureFlagger: PrivacyConfig.MockFeatureFlagger(),
                                  wideEvent: WideEventMock(),
                                  dataBrokerProtectionViewControllerProvider: nil,
                                  onboardingKeyValueStore: nil,
                                  meetsPIRLocaleRequirement: { false },
                                  onFlowEvent: nil)
    }

    private func makeSubscriptionFeature() -> DefaultSubscriptionPagesUseSubscriptionFeature {
        let subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.resultStorePurchaseManager = StorePurchaseManagerMock()
        let purchaseFlow = AppStorePurchaseFlowMock()
        return DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: subscriptionManager,
            subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true),
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            internalUserDecider: PrivacyConfig.MockInternalUserDecider(isInternalUser: false),
            wideEvent: wideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: DefaultSubscriptionFlowsExecuter(subscriptionManager: subscriptionManager,
                                                                         appStorePurchaseFlow: purchaseFlow,
                                                                         wideEvent: wideEvent,
                                                                         pendingTransactionHandler: MockPendingTransactionHandler()),
            requestValidator: ScriptRequestValidatorMock(),
            subscriptionExperimentAttributionProvider: DefaultSubscriptionExperimentAttributionProvider(featureFlagger: PrivacyConfig.MockFeatureFlagger()),
            pixelFiring: nil)
    }
}
