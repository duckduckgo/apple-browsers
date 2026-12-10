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

import Common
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
                                           wideEvent: WideEventMock = WideEventMock(),
                                           notificationCenter: NotificationCenter = NotificationCenter()) -> SubscriptionUndoCancellationInstrumentation {
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit,
                                                                          wideEvent: wideEvent,
                                                                          notificationCenter: notificationCenter,
                                                                          now: { tapDate })
        instrumentation.startObservingSubscriptionChanges()
        instrumentation.keepSubscriptionTapped(subscription: subscription(), productID: productID)
        return instrumentation
    }

    private func postSubscriptionChange(_ subscription: DuckDuckGoSubscription, on notificationCenter: NotificationCenter) {
        notificationCenter.post(name: .subscriptionDidChange, object: nil, userInfo: [UserDefaultsCacheKey.subscription: subscription])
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
        #expect(parameters["feature.data.ext.plan"] as? String == productID)
        #expect(parameters["feature.data.ext.free_trial"] as? Bool == false)
        #expect(parameters["feature.data.ext.method"] as? String == "in_app")
        #expect(parameters["feature.data.ext.days_to_expiry"] as? String == "d4_to_d7")
        #expect(parameters["feature.data.ext.failing_step"] == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An in-app re-purchase confirmed by the backend fires success with in_app once the refreshed subscription renews", .timeLimit(.minutes(1)),
          arguments: [DuckDuckGoSubscription.Status.autoRenewable, .gracePeriod])
    func inAppSuccess(status: DuckDuckGoSubscription.Status) throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        #expect(wideEvent.completions.isEmpty)

        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: status))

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

        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: .notAutoRenewable))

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
    @Test("A refreshed subscription that is no longer active records no failure and leaves the flow open", .timeLimit(.minutes(1)),
          arguments: [DuckDuckGoSubscription.Status.expired, .inactive, .unknown])
    func inAppRefreshWithInactiveSubscriptionRecordsNothing(status: DuckDuckGoSubscription.Status) {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: status))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failure after the flow was already completed elsewhere fires no failure pixel", .timeLimit(.minutes(1)))
    func failureAfterFlowCompletedElsewhereFiresNoFailure() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)
        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        let flow = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        wideEvent.completeFlow(flow, status: .success(), onComplete: { _, _ in })

        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: .notAutoRenewable))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(flow.failingStep == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Renewal seen after renewal_not_restored ended the flow fires no success", .timeLimit(.minutes(1)))
    func renewalAfterRenewalNotRestoredFiresNoSuccess() {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)
        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: .notAutoRenewable))

        postSubscriptionChange(subscription(status: .autoRenewable), on: notificationCenter)

        #expect(!firedPixelNames(pixelKit).contains("subscription_settings_undo_cancellation_success"))
        #expect(wideEvent.completions.count == 1)
        #expect(wideEvent.completions.first?.1 == .failure)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the App Store purchase sheet completes the flow as CANCELLED without a success or failure pixel", .timeLimit(.minutes(1)))
    func cancelledByUser() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.keepSubscriptionFinished(with: .failure(.cancelledByUser))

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

        instrumentation.keepSubscriptionFinished(with: .failure(.transactionPendingAuthentication))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click"])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A plan this device's Apple ID doesn't own fails eligibility and switches to store, and success follows once renewal is back on",
          .timeLimit(.minutes(1)))
    func ineligibleFallsBackToStore() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)

        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))
        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.method == .store)
        #expect(data.failingStep == .checkEligibility)
        #expect(wideEvent.completions.isEmpty)

        postSubscriptionChange(subscription(status: .autoRenewable), on: notificationCenter)

        #expect(pixelKit.actualFireCalls.last == ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: false, method: .store),
                                                                  frequency: .dailyAndCount))
        #expect(wideEvent.completions.first?.1 == .success())
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription change to grace period completes the flow as SUCCESS", .timeLimit(.minutes(1)))
    func subscriptionChangeToGracePeriodSucceeds() {
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(wideEvent: wideEvent, notificationCenter: notificationCenter)
        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))

        postSubscriptionChange(subscription(status: .gracePeriod), on: notificationCenter)

        #expect(wideEvent.completions.first?.1 == .success())
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription change with renewal still off leaves the flow open", .timeLimit(.minutes(1)))
    func subscriptionChangeWithoutRenewalStaysOpen() {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)
        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))

        postSubscriptionChange(subscription(status: .notAutoRenewable), on: notificationCenter)
        notificationCenter.post(name: .subscriptionDidChange, object: nil, userInfo: nil)

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click", "subscription_settings_undo_cancellation_failure"])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed step fires the failure pixel with only its error, and records the reason and step on the open flow", .timeLimit(.minutes(1)), arguments: [
        (AppStorePurchaseFlowError.productNotOwned, "product_not_owned", "check_eligibility", "store"),
        (.internalError(nil), "account_unavailable", "billing_flow_init", "store"),
        (.noProductsFound, "product_not_found", "billing_flow_init", "store"),
        (.purchaseFailed(StorePurchaseManagerError.transactionCannotBeVerified), "billing_flow_failed", "billing_flow_purchase", "store"),
        (.confirmationFailed(.purchaseFailed(URLError(.notConnectedToInternet))), "confirm_request_failed", "confirm_purchase", "in_app"),
        (.confirmationFailed(.purchaseFailed(AppStoreRestoreFlowError.subscriptionExpired)), "confirm_not_active", "confirm_purchase", "in_app"),
        (.confirmationFailed(.missingEntitlements), "confirm_not_active", "confirm_purchase", "in_app")
    ])
    func failedStep(error: AppStorePurchaseFlowError, reason: String, step: String, method: String) throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)

        instrumentation.keepSubscriptionFinished(with: .failure(error))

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
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new tap closes the open flow as retried: FAILURE after a failed purchase, otherwise UNKNOWN", .timeLimit(.minutes(1)), arguments: [
        (AppStorePurchaseFlowError.productNotOwned, WideEventStatus.unknown(reason: "retried")),
        (.purchaseFailed(StorePurchaseManagerError.unknownError), .failure)
    ])
    func newTapClosesOpenFlowAsRetried(firstResult: AppStorePurchaseFlowError, expected: WideEventStatus) throws {
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(wideEvent: wideEvent)
        instrumentation.keepSubscriptionFinished(with: .failure(firstResult))
        let firstFlow = try #require(wideEvent.started.first)

        instrumentation.keepSubscriptionTapped(subscription: subscription(), productID: productID)

        let completion = try #require(wideEvent.completions.first)
        #expect(wideEvent.completions.count == 1)
        #expect(completion.0.globalData.id == firstFlow.globalData.id)
        #expect(completion.1 == expected)
        #expect(wideEvent.started.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Renewal seen after the flow was already completed elsewhere fires no second success", .timeLimit(.minutes(1)))
    func renewalAfterFlowCompletedElsewhereFiresNoSuccess() throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)
        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))
        let flow = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        wideEvent.completeFlow(flow, status: .success(), onComplete: { _, _ in })

        postSubscriptionChange(subscription(status: .autoRenewable), on: notificationCenter)
        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: .autoRenewable))

        #expect(firedPixelNames(pixelKit) == ["subscription_settings_undo_cancellation_click", "subscription_settings_undo_cancellation_failure"])
        #expect(wideEvent.completions.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Activation latency runs from the tap to renewal back on, bucketed to the lower bound", .timeLimit(.minutes(1)))
    func activationLatencyFromTap() throws {
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        var currentDate = tapDate
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: nil,
                                                                          wideEvent: wideEvent,
                                                                          notificationCenter: notificationCenter,
                                                                          now: { currentDate })
        instrumentation.startObservingSubscriptionChanges()
        instrumentation.keepSubscriptionTapped(subscription: subscription(), productID: productID)

        currentDate = tapDate.addingTimeInterval(5)
        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))
        currentDate = tapDate.addingTimeInterval(17)
        postSubscriptionChange(subscription(status: .autoRenewable), on: notificationCenter)

        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.jsonParameters()["feature.data.ext.activation_latency_ms_bucketed"] as? String == "10000")
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch, an open flow with renewal back on completes as SUCCESS and fires success once", .timeLimit(.minutes(1)))
    func launchCompletesRenewedFlowWithOneSuccess() async throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)
        instrumentation.keepSubscriptionFinished(with: .failure(.productNotOwned))
        let renewed = subscription(status: .autoRenewable)

        await SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent).checkPendingFlows { renewed }
        await SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent).checkPendingFlows { renewed }
        postSubscriptionChange(renewed, on: notificationCenter)

        #expect(wideEvent.completions.count == 1)
        #expect(wideEvent.completions.first?.1 == .success())
        #expect(pixelKit.actualFireCalls.last == ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: false, method: .store),
                                                                  frequency: .dailyAndCount))
        #expect(firedPixelNames(pixelKit).filter { $0 == "subscription_settings_undo_cancellation_success" }.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch after the timeout without renewal, the flow completes without a success pixel", .timeLimit(.minutes(1)))
    func launchCompletesTimedOutFlowWithoutSuccess() async throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let data = SubscriptionUndoCancellationWideEventData(plan: productID,
                                                             isTrial: false,
                                                             daysToExpiry: .d0,
                                                             startDate: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1))
        wideEvent.startFlow(data)
        let notRenewed = subscription(status: .notAutoRenewable)

        await SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent).checkPendingFlows { notRenewed }

        #expect(wideEvent.completions.first?.1 == .unknown(reason: "timeout"))
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A result without a tap records nothing", .timeLimit(.minutes(1)))
    func resultWithoutTapRecordsNothing() {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent)

        instrumentation.keepSubscriptionFinished(with: .success("jws"))
        instrumentation.inAppPurchaseRefreshed(subscription: subscription(status: .autoRenewable))

        #expect(pixelKit.actualFireCalls.isEmpty)
        #expect(wideEvent.completions.isEmpty)
    }
}

@Suite("Subscription undo cancellation wide event")
struct SubscriptionUndoCancellationWideEventDataTests {

    private struct TestError: Error {}

    private let tapDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeData(start: Date, status: DuckDuckGoSubscription.Status?) -> SubscriptionUndoCancellationWideEventData {
        let data = SubscriptionUndoCancellationWideEventData(plan: "plan", isTrial: false, daysToExpiry: .d0, startDate: start)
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
    @Test("On launch after the timeout, renewal back on completes the flow as SUCCESS", .timeLimit(.minutes(1)),
          arguments: [DuckDuckGoSubscription.Status.autoRenewable, .gracePeriod])
    func renewalOnAfterTimeoutCompletesAsSuccess(status: DuckDuckGoSubscription.Status) async {
        let data = makeData(start: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1), status: status)

        #expect(await completedStatus(data) == .success())
    }

    @available(iOS 16, macOS 13, *)
    @Test("On launch before the timeout, the flow stays open without fetching the subscription", .timeLimit(.minutes(1)))
    func beforeTimeoutKeepsPendingWithoutFetching() async {
        let data = SubscriptionUndoCancellationWideEventData(plan: "plan", isTrial: false, daysToExpiry: .d0, startDate: Date())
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
    @Test("After the timeout, a failed purchase setup or purchase ends as FAILURE, otherwise UNKNOWN timeout", .timeLimit(.minutes(1)), arguments: [
        (SubscriptionUndoCancellationFailureReason?.none, WideEventStatus.unknown(reason: "timeout")),
        (.productNotOwned, .unknown(reason: "timeout")),
        (.accountUnavailable, .failure),
        (.productNotFound, .failure),
        (.billingFlowFailed, .failure),
        (.renewalNotRestored, .failure),
        (.confirmRequestFailed, .unknown(reason: "timeout")),
        (.confirmNotActive, .unknown(reason: "timeout"))
    ])
    func timeoutOutcome(reason: SubscriptionUndoCancellationFailureReason?, expected: WideEventStatus) async {
        let data = makeData(start: Date().addingTimeInterval(-SubscriptionUndoCancellationWideEventData.timeout - 1), status: .notAutoRenewable)
        if let reason {
            data.markFailed(reason: reason, error: TestError())
        }

        #expect(await completedStatus(data) == expected)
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
