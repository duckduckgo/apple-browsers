//
//  SubscriptionAIChatStateHandler.swift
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

import Combine
import Foundation
import Subscription

/// Notifies when AI Chat needs to reload because the subscription changed.
///
/// Sign-in, sign-out and plan changes all alter the features and limits AI Chat must reflect.
protocol SubscriptionAIChatStateHandling: AnyObject {
    /// Called when subscription state changes. Set this to react to changes immediately.
    var onSubscriptionStateChanged: (() -> Void)? { get set }
}

final class SubscriptionAIChatStateHandler: SubscriptionAIChatStateHandling {
    var onSubscriptionStateChanged: (() -> Void)?
    private var subscriptionUpdatesObservation: AnyCancellable?

    /// - Parameters:
    ///   - subscriptionStatusProvider: Where sign-ins, sign-outs, entitlement and subscription changes are observed.
    ///   - coalescingInterval: How long to wait for further changes before calling `onSubscriptionStateChanged` once for all of them.
    init(subscriptionStatusProvider: any SubscriptionStatusProviding,
         coalescingInterval: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(100)) {
        subscriptionUpdatesObservation = subscriptionStatusProvider.subscriptionUpdatesPublisher()
            .filter { update in
                switch update.event {
                case .authenticationChanged, .entitlementsChanged, .subscriptionChanged:
                    return true
                case .current, .purchased, .activationPendingChanged:
                    return false
                }
            }
            .debounce(for: coalescingInterval, scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.onSubscriptionStateChanged?()
            }
    }
}
