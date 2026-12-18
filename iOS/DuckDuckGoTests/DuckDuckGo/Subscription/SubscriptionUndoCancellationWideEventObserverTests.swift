//
//  SubscriptionUndoCancellationWideEventObserverTests.swift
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

@Suite("Subscription undo cancellation wide event observer")
struct SubscriptionUndoCancellationWideEventObserverTests {

    private struct TestError: Error {}

    private let tapDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func subscription(status: DuckDuckGoSubscription.Status) -> DuckDuckGoSubscription {
        SubscriptionMockFactory.subscription(status: status)
    }

    private func subscriptionChange(_ subscription: DuckDuckGoSubscription?) -> Notification {
        Notification(name: .subscriptionDidChange,
                     object: nil,
                     userInfo: subscription.map { [UserDefaultsCacheKey.subscription: $0] })
    }

    private func makeTappedInstrumentation(pixelKit: PixelKitMock, wideEvent: WideEventMock) -> SubscriptionUndoCancellationInstrumentation {
        let instrumentation = SubscriptionUndoCancellationInstrumentation(pixelFiring: pixelKit, wideEvent: wideEvent, now: { tapDate })
        instrumentation.keepSubscriptionTapped(subscription: subscription(status: .notAutoRenewable))
        return instrumentation
    }

    private func makeObserver(pixelKit: PixelKitMock,
                              wideEvent: WideEventMock,
                              notificationCenter: NotificationCenter = .default,
                              secondsSinceTap: TimeInterval = 17,
                              fetcher: @escaping () async throws -> DuckDuckGoSubscription? = { nil }) -> SubscriptionUndoCancellationWideEventObserver {
        SubscriptionUndoCancellationWideEventObserver(wideEvent: wideEvent,
                                                      pixelFiring: pixelKit,
                                                      notificationCenter: notificationCenter,
                                                      subscriptionFetcher: fetcher,
                                                      now: { tapDate.addingTimeInterval(secondsSinceTap) })
    }

    private func successPixelCount(_ pixelKit: PixelKitMock) -> Int {
        pixelKit.actualFireCalls.filter { $0.pixel.name == "subscription_settings_undo_cancellation_success" }.count
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription change to auto-renewing completes the open flow as SUCCESS and fires success with its method", .timeLimit(.minutes(1)))
    func renewalCompletesOpenFlow() async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent).purchaseFlowReturned(with: .failure(.productNotOwned))
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent)

        await observer.handleSubscriptionChange(subscriptionChange(subscription(status: .autoRenewable)))

        #expect(wideEvent.completions.map(\.1) == [.success()])
        #expect(pixelKit.actualFireCalls.last == ExpectedFireCall(pixel: SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: false, method: .store),
                                                                  frequency: .dailyAndCount))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription change to anything but auto-renewing leaves the open flow open", .timeLimit(.minutes(1)),
          arguments: [DuckDuckGoSubscription.Status.notAutoRenewable, .gracePeriod, .expired])
    func noRenewalLeavesFlowOpen(status: DuckDuckGoSubscription.Status) async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent).purchaseFlowReturned(with: .failure(.productNotOwned))
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent)

        await observer.handleSubscriptionChange(subscriptionChange(subscription(status: status)))

        #expect(wideEvent.completions.isEmpty)
        #expect(successPixelCount(pixelKit) == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A flow completed elsewhere while the fallback fetch runs fires no second success", .timeLimit(.minutes(1)))
    func flowCompletedDuringFallbackFetchFiresNoSecondSuccess() async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)
        instrumentation.purchaseFlowReturned(with: .failure(.productNotOwned))
        let renewed = subscription(status: .autoRenewable)
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent, fetcher: {
            instrumentation.subscriptionRefreshedAfterPurchase(renewed)
            return renewed
        })

        await observer.handleSubscriptionChange(subscriptionChange(nil))

        #expect(wideEvent.completions.map(\.1) == [.success()])
        #expect(successPixelCount(pixelKit) == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription change without a payload decides from the fallback fetch", .timeLimit(.minutes(1)), arguments: [true, false])
    func subscriptionChangeWithoutPayloadUsesFallbackFetch(fetchSucceeds: Bool) async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent).purchaseFlowReturned(with: .failure(.productNotOwned))
        let renewed = subscription(status: .autoRenewable)
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent, fetcher: {
            guard fetchSucceeds else { throw TestError() }
            return renewed
        })

        await observer.handleSubscriptionChange(subscriptionChange(nil))

        #expect(wideEvent.completions.map(\.1) == (fetchSucceeds ? [.success()] : []))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Renewal seen after renewal_not_restored ended the flow fires no success", .timeLimit(.minutes(1)))
    func renewalAfterRenewalNotRestoredFiresNoSuccess() async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let instrumentation = makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent)
        instrumentation.purchaseFlowReturned(with: .success("jws"))
        instrumentation.subscriptionRefreshedAfterPurchase(subscription(status: .notAutoRenewable))
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent)

        await observer.handleSubscriptionChange(subscriptionChange(subscription(status: .autoRenewable)))

        #expect(successPixelCount(pixelKit) == 0)
        #expect(wideEvent.completions.map(\.1) == [.failure])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Activation latency runs from the tap to renewal back on, bucketed to the lower bound", .timeLimit(.minutes(1)))
    func activationLatencyFromTap() async throws {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent).purchaseFlowReturned(with: .failure(.productNotOwned))
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent, secondsSinceTap: 17)

        await observer.handleSubscriptionChange(subscriptionChange(subscription(status: .autoRenewable)))

        let data = try #require(wideEvent.started.first as? SubscriptionUndoCancellationWideEventData)
        #expect(data.jsonParameters()["feature.data.ext.activation_latency_ms_bucketed"] as? String == "10000")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A posted subscription change reaches the observer once it starts observing", .timeLimit(.minutes(1)))
    func postedSubscriptionChangeCompletesPendingFlow() async {
        let pixelKit = PixelKitMock()
        let wideEvent = WideEventMock()
        let notificationCenter = NotificationCenter()
        makeTappedInstrumentation(pixelKit: pixelKit, wideEvent: wideEvent).purchaseFlowReturned(with: .failure(.productNotOwned))
        let observer = makeObserver(pixelKit: pixelKit, wideEvent: wideEvent, notificationCenter: notificationCenter)
        observer.startObservingSubscriptionChanges()
        defer { withExtendedLifetime(observer) {} }

        let status = await withCheckedContinuation { continuation in
            wideEvent.onComplete = { _, status in continuation.resume(returning: status) }
            notificationCenter.post(subscriptionChange(subscription(status: .autoRenewable)))
        }

        #expect(status == .success())
    }
}
