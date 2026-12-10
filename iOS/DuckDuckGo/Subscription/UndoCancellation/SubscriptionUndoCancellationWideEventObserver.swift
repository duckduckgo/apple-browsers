//
//  SubscriptionUndoCancellationWideEventObserver.swift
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
import Common
import PixelKit
import Subscription
import WideEvent

protocol SubscriptionUndoCancellationWideEventObserving: AnyObject {
    func startObservingSubscriptionChanges()
}

final class SubscriptionUndoCancellationWideEventObserver: SubscriptionUndoCancellationWideEventObserving {

    private typealias UndoCancellationData = SubscriptionUndoCancellationWideEventData

    private let wideEvent: WideEventManaging
    private let pixelFiring: PixelFiring?
    private let notificationCenter: NotificationCenter
    private let subscriptionFetcher: () async throws -> DuckDuckGoSubscription?
    private let now: () -> Date
    private var subscriptionObserver: NSObjectProtocol?

    init(wideEvent: WideEventManaging,
         pixelFiring: PixelFiring? = PixelKit.shared,
         notificationCenter: NotificationCenter = .default,
         subscriptionFetcher: @escaping () async throws -> DuckDuckGoSubscription?,
         now: @escaping () -> Date = Date.init) {
        self.wideEvent = wideEvent
        self.pixelFiring = pixelFiring
        self.notificationCenter = notificationCenter
        self.subscriptionFetcher = subscriptionFetcher
        self.now = now
    }

    deinit {
        if let subscriptionObserver {
            notificationCenter.removeObserver(subscriptionObserver)
        }
    }

    func startObservingSubscriptionChanges() {
        guard subscriptionObserver == nil else { return }

        subscriptionObserver = notificationCenter.addObserver(forName: .subscriptionDidChange, object: nil, queue: .main) { [weak self] notification in
            Task {
                await self?.handleSubscriptionChange(notification)
            }
        }
    }

    @MainActor
    func handleSubscriptionChange(_ notification: Notification) async {
        let pendingFlows = wideEvent.getAllFlowData(UndoCancellationData.self)
        guard !pendingFlows.isEmpty else { return }

        let subscription: DuckDuckGoSubscription?
        if let subscriptionFromPayload = notification.userInfo?[UserDefaultsCacheKey.subscription] as? DuckDuckGoSubscription {
            subscription = subscriptionFromPayload
        } else {
            do {
                subscription = try await subscriptionFetcher()
            } catch {
                return
            }
        }

        guard UndoCancellationData.isRenewalOn(subscription) else { return }

        let now = now()
        for data in pendingFlows {
            data.endActivation(at: now)
            pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: data.isTrial, method: data.method),
                              frequency: .dailyAndCount)
            _ = try? await wideEvent.completeFlow(data, status: .success())
        }
    }
}
