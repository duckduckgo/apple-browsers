//
//  SubscriptionUndoCancellationInstrumentationTests.swift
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

import Foundation
import Testing
@_spi(Testing) import PixelKit
@_spi(Testing) import WideEvent
@_spi(Testing) @testable import Subscription
@testable import DuckDuckGo

@Suite("Subscription undo cancellation instrumentation")
struct SubscriptionUndoCancellationInstrumentationTests {

    private let tapDate = Date(timeIntervalSince1970: 1_700_000_000)
    private let productID = "ddg.privacy.pro.monthly.renews.us"

    private func subscription(status: DuckDuckGoSubscription.Status = .notAutoRenewable,
                              expiresIn days: Int = 5,
                              activeOffers: [DuckDuckGoSubscription.Offer] = []) -> DuckDuckGoSubscription {
        DuckDuckGoSubscription(productId: productID,
                               name: "Test Subscription",
                               billingPeriod: .monthly,
                               startedAt: tapDate.addingTimeInterval(.days(-25)),
                               expiresOrRenewsAt: tapDate.addingTimeInterval(.days(days)),
                               platform: .apple,
                               status: status,
                               activeOffers: activeOffers,
                               tier: nil,
                               availableChanges: nil,
                               pendingPlans: nil,
                               planCountry: nil)
    }

    private func makeTappedInstrumentation(pixelKit: PixelKitMock = PixelKitMock(),
                                           wideEvent: WideEventMock = WideEventMock()) -> SubscriptionUndoCancellationInstrumentation {
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent, now: { tapDate })
        instrumentation.keepSubscriptionTapped(subscription: subscription())
        return instrumentation
    }

    private func firedPixelNames(_ pixelKit: PixelKitMock) -> [String] {
        pixelKit.actualFireCalls.map(\.pixel.name)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Shown fires once per visit with the trial flag", .timeLimit(.minutes(1)))
    func shownFiresOncePerVisit() {
        let pixelKit = PixelKitMock()
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: nil)

        instrumentation.keepSubscriptionShown(subscription: subscription(activeOffers: [.init(type: .trial)]))
        instrumentation.keepSubscriptionShown(subscription: subscription(activeOffers: [.init(type: .trial)]))

        #expect(pixelKit.actualFireCalls == [ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationShown(isTrial: true),
                                                              frequency: .dailyAndCount)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tap fires the click pixel and starts a flow with the tap's details", .timeLimit(.minutes(1)))
    func tapFiresClickAndStartsFlow() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()

        _ = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        #expect(pixelKit.actualFireCalls == [ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationClick(isTrial: false),
                                                              frequency: .dailyAndCount)])
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        let parameters = data.jsonParameters()
        #expect(parameters["feature.data.ext.plan"] as? String == "plus_monthly")
        #expect(parameters["feature.data.ext.free_trial"] as? Bool == false)
        #expect(parameters["feature.data.ext.method"] as? String == "in_app")
        #expect(parameters["feature.data.ext.days_to_expiry"] as? String == "d4_to_d7")
        #expect(parameters["feature.data.ext.failing_step"] == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An in-app re-purchase confirmed by the backend fires success with in_app once the refreshed subscription renews", .timeLimit(.minutes(1)))
    func inAppSuccess() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .success("jws"))
        #expect(wideEvent.completions.isEmpty)

        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .autoRenewable))

        #expect(pixelKit.actualFireCalls.last == ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: false, method: .inApp),
                                                                  frequency: .dailyAndCount))
        let completion = try #require(wideEvent.completions.first)
        #expect(wideEvent.completions.count == 1)
        #expect(completion.1 == .success())
    }

    @available(iOS 16, macOS 13, *)
    @Test("An in-app re-purchase confirmed while renewal is still off fails billing_flow_purchase and ends the flow as FAILURE", .timeLimit(.minutes(1)))
    func inAppSuccessWithoutRenewalFailsTheFlow() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .success("jws"))
        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .notAutoRenewable))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click", "subscription_settings_undo_cancellation_failure"])
        #expect(pixelKit.actualFireCalls.last?.pixel.parameters == nil)
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.errorData?.description == "renewal_not_restored")
        #expect(data.jsonParameters()["feature.data.ext.failing_step"] as? String == "billing_flow_purchase")
        #expect(data.jsonParameters()["feature.data.ext.method"] as? String == "in_app")
        #expect(wideEvent.completions.count == 1)
        #expect(wideEvent.completions.first?.1 == .failure)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A refreshed subscription that is neither auto-renewing nor not auto-renewable records nothing and leaves the flow open", .timeLimit(.minutes(1)),
          arguments: [DuckDuckGoSubscription.Status.gracePeriod, .expired, .inactive, .unknown])
    func inAppRefreshWithInactiveSubscriptionRecordsNothing(status: DuckDuckGoSubscription.Status) {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .success("jws"))
        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: status))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failure after the flow was already completed elsewhere fires no failure pixel", .timeLimit(.minutes(1)))
    func failureAfterFlowCompletedElsewhereFiresNoFailure() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)
        instrumentation.purchaseFlowReturned(with: .success("jws"))
        let flow = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        wideEvent.completeFlow(flow, status: .success(), onComplete: { _, _ in })

        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .notAutoRenewable))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(flow.failingStep == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the App Store purchase sheet completes the flow as CANCELLED without a success or failure pixel", .timeLimit(.minutes(1)))
    func cancelledByUser() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .failure(.cancelledByUser))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        let completion = try #require(wideEvent.completions.first)
        #expect(completion.1 == .cancelled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A purchase waiting for approval leaves the flow open", .timeLimit(.minutes(1)))
    func pendingLeavesFlowOpen() {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .failure(.transactionPendingAuthentication))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A plan this device's Apple ID doesn't own records check_eligibility without a failure pixel, switches to store and leaves the flow open",
          .timeLimit(.minutes(1)))
    func ineligibleFallsBackToStore() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .failure(.productNotOwned))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.method == .store)
        #expect(data.failingStep == .checkEligibility)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed step fires the failure pixel with only its error and records the reason and step; purchase setup and purchase failures end the flow as FAILURE",
          .timeLimit(.minutes(1)), arguments: [
        (AppStorePurchaseFlowError.internalError(nil), "account_unavailable", "billing_flow_init", "in_app", [WideEventStatus.failure]),
        (.noProductsFound, "product_not_found", "billing_flow_init", "in_app", [.failure]),
        (.purchaseFailed(StorePurchaseManagerError.transactionCannotBeVerified), "billing_flow_failed", "billing_flow_purchase", "in_app", [.failure])
    ])
    func failedStep(error: AppStorePurchaseFlowError, reason: String, step: String, method: String, completions: [WideEventStatus]) throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .failure(error))

        let failure = try #require(pixelKit.actualFireCalls.last)
        #expect(failure.pixel.name == "subscription_settings_undo_cancellation_failure")
        #expect(failure.pixel.parameters == nil)
        #expect(failure.pixel.error?.code == error.errorCode)
        #expect(failure.frequency == .dailyAndCount)
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        let parameters = data.jsonParameters()
        #expect(parameters["feature.data.ext.failing_step"] as? String == step)
        #expect(parameters["feature.data.ext.method"] as? String == method)
        #expect(data.errorData?.code == error.errorCode)
        #expect(data.errorData?.description == reason)
        #expect(wideEvent.completions.map(\.1) == completions)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed confirmation records the reason and confirm_purchase step without a failure pixel and leaves the flow open",
          .timeLimit(.minutes(1)), arguments: [
        (AppStorePurchaseFlowError.confirmationFailed(.purchaseFailed(URLError(.notConnectedToInternet))), "confirm_request_failed"),
        (.confirmationFailed(.purchaseFailed(AppStoreRestoreFlowError.subscriptionExpired)), "confirm_not_active"),
        (.confirmationFailed(.missingEntitlements), "confirm_not_active")
    ])
    func failedConfirmation(error: AppStorePurchaseFlowError, reason: String) throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .failure(error))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.jsonParameters()["feature.data.ext.failing_step"] as? String == "confirm_purchase")
        #expect(data.errorData?.code == error.errorCode)
        #expect(data.errorData?.description == reason)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new tap closes the open flow as UNKNOWN retried", .timeLimit(.minutes(1)), arguments: [
        AppStorePurchaseFlowError.productNotOwned,
        .confirmationFailed(.missingEntitlements)
    ])
    func newTapClosesOpenFlowAsRetried(firstResult: AppStorePurchaseFlowError) throws {
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(wideEvent: wideEvent)
        instrumentation.purchaseFlowReturned(with: .failure(firstResult))
        let firstFlow = try #require(wideEvent.started.first)

        instrumentation.keepSubscriptionTapped(subscription: subscription())

        let completion = try #require(wideEvent.completions.first)
        #expect(wideEvent.completions.count == 1)
        #expect(completion.0.globalData.id == firstFlow.globalData.id)
        #expect(completion.1 == .unknown(reason: "retried"))
        #expect(wideEvent.started.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Renewal seen after the flow was already completed elsewhere fires no second success", .timeLimit(.minutes(1)))
    func renewalAfterFlowCompletedElsewhereFiresNoSuccess() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)
        instrumentation.purchaseFlowReturned(with: .failure(.productNotOwned))
        let flow = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        wideEvent.completeFlow(flow, status: .success(), onComplete: { _, _ in })

        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .autoRenewable))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(wideEvent.completions.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A result without a tap records nothing", .timeLimit(.minutes(1)))
    func resultWithoutTapRecordsNothing() {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent)

        instrumentation.purchaseFlowReturned(with: .success("jws"))
        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .autoRenewable))

        #expect(pixelKit.actualFireCalls.isEmpty)
        #expect(wideEvent.completions.isEmpty)
    }
}

@Suite("Subscription undo cancellation wide event")
struct SubscriptionUndoCancellationWideEventDataTests {

    private struct TestError: Error {}

    private let tapDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeData(start: Date, status: DuckDuckGoSubscription.Status?) -> SubscriptionUndoCancellationWideEventData {
        let data = SubscriptionUndoCancellationWideEventData(plan: .plusMonthly, isTrial: false, daysToExpiry: .d0, startDate: start)
        data.subscriptionChecker = {
            guard let status else { throw TestError() }
            return SubscriptionMockFactory.subscription(status: status)
        }
        return data
    }

    private func completedStatus(_ data: SubscriptionUndoCancellationWideEventData) async -> WideEventStatus? {
        guard case .complete(let status) = await data.completionDecision(for: .appLaunch) else { return nil }
        return status
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch after the timeout, only an auto-renewing subscription completes the flow as SUCCESS", .timeLimit(.minutes(1)), arguments: [
        (DuckDuckGoSubscription.Status.autoRenewable, WideEventStatus.success()),
        (.gracePeriod, .unknown(reason: "timeout")),
        (.notAutoRenewable, .unknown(reason: "timeout"))
    ])
    func launchAfterTimeoutOutcome(status: DuckDuckGoSubscription.Status, expected: WideEventStatus) async {
        let data = makeData(start: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1), status: status)

        #expect(await completedStatus(data) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch before the timeout, the flow stays open without fetching the subscription", .timeLimit(.minutes(1)))
    func beforeTimeoutKeepsPendingWithoutFetching() async {
        let data = SubscriptionUndoCancellationWideEventData(plan: .plusMonthly, isTrial: false, daysToExpiry: .d0, startDate: Date())
        var fetchCount = 0
        data.subscriptionChecker = {
            fetchCount += 1
            return SubscriptionMockFactory.subscription(status: .autoRenewable)
        }

        #expect(await completedStatus(data) == nil)
        #expect(fetchCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch after the timeout, an unreadable subscription ends the flow with the timeout status", .timeLimit(.minutes(1)))
    func unreadableSubscriptionAfterTimeoutEndsAsTimeout() async {
        let data = makeData(start: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1), status: nil)

        #expect(await completedStatus(data) == .unknown(reason: "timeout"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("After the timeout, a flow still open ends as UNKNOWN timeout whatever step failed", .timeLimit(.minutes(1)), arguments: [
        SubscriptionUndoCancellationFailureReason?.none,
        .productNotOwned,
        .confirmRequestFailed,
        .confirmNotActive
    ])
    func timeoutOutcome(reason: SubscriptionUndoCancellationFailureReason?) async {
        let data = makeData(start: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1), status: .notAutoRenewable)
        if let reason {
            data.markFailed(reason: reason, error: TestError())
        }

        #expect(await completedStatus(data) == .unknown(reason: "timeout"))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days to expiry are bucketed like Android", .timeLimit(.minutes(1)), arguments: [
        (0, SubscriptionUndoCancellationWideEventData.DaysToExpiry.d0),
        (1, .d1To3),
        (3, .d1To3),
        (4, .d4To7),
        (7, .d4To7),
        (8, .d8Plus)
    ])
    func daysToExpiryBuckets(days: Int, expected: SubscriptionUndoCancellationWideEventData.DaysToExpiry) {
        #expect(SubscriptionUndoCancellationWideEventData.DaysToExpiry(from: tapDate, to: tapDate.addingTimeInterval(.days(days))) == expected)
    }
}
