//
//  StripePurchaseInstrumentation.swift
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
import PixelKit
import Subscription
import WideEvent

actor StripePurchaseInstrumentation {

    private enum StripeCheckout {
        case idle
        case opened(SubscriptionPurchaseWideEventData)
        case completed
        case failed
    }

    private let wideEvent: WideEventManaging
    private let pixelFiring: PixelFiring?
    private let entryPoint: SubscriptionPurchaseWideEventData.EntryPoint
    private var stripeCheckout: StripeCheckout = .idle

    init(wideEvent: WideEventManaging, pixelFiring: PixelFiring?, entryPoint: SubscriptionPurchaseWideEventData.EntryPoint) {
        self.wideEvent = wideEvent
        self.pixelFiring = pixelFiring
        self.entryPoint = entryPoint
    }

    func checkoutOpened() {
        switch stripeCheckout {
        case .opened, .failed: return
        case .idle, .completed: break
        }

        let data = SubscriptionPurchaseWideEventData(purchasePlatform: .stripe,
                                                     subscriptionIdentifier: nil,
                                                     freeTrialEligible: true,
                                                     entryPoint: entryPoint)
        wideEvent.startFlow(data)
        pixelFiring?.fire(SubscriptionPixel.subscriptionStripeCheckoutOpened, frequency: .dailyAndCount)
        stripeCheckout = .opened(data)
    }

    func startActivation() {
        guard case .opened(let data) = stripeCheckout, data.activateAccountDuration == nil else { return }

        data.activateAccountDuration = WideEvent.MeasuredInterval.startingNow()
        wideEvent.updateFlow(data)
    }

    func purchaseCompletedFromAuthTokens() {
        guard case .opened = stripeCheckout else { return }
        purchaseCompleted()
    }

    func purchaseCompleted() {
        switch stripeCheckout {
        case .completed, .failed:
            return
        case .idle:
            break
        case .opened(let data):
            data.activateAccountDuration?.complete()
            wideEvent.completeFlow(data, status: .success, onComplete: { _, _ in })
        }

        pixelFiring?.fire(SubscriptionPixel.subscriptionStripePurchaseSuccess, frequency: .dailyAndCount)
        stripeCheckout = .completed
    }

    func failActivation(with error: Error) {
        guard case .opened(let data) = stripeCheckout else { return }

        data.markAsFailed(at: .accountActivation, error: error)
        wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
        stripeCheckout = .failed
    }

    func cancelUnpaidWideEvent() {
        guard case .opened(let data) = stripeCheckout, data.activateAccountDuration == nil else { return }

        cancelWideEvent()
    }

    func cancelWideEvent() {
        guard case .opened(let data) = stripeCheckout else { return }

        wideEvent.completeFlow(data, status: .cancelled, onComplete: { _, _ in })
        stripeCheckout = .idle
    }

    func discardWideEvent() {
        guard case .opened(let data) = stripeCheckout else { return }

        wideEvent.discardFlow(data)
        stripeCheckout = .idle
    }
}
