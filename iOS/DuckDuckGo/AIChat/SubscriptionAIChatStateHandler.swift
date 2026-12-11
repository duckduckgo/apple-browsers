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

    /// - Parameter subscriptionStatusProvider: Where sign-ins, sign-outs and subscription changes are observed.
    init(subscriptionStatusProvider: any SubscriptionStatusProviding) {
        subscriptionUpdatesObservation = subscriptionStatusProvider.observeSubscriptionUpdates { [weak self] update in
            switch update.event {
            case .authenticationChanged, .subscriptionChanged:
                self?.onSubscriptionStateChanged?()
            case .current, .entitlementsChanged, .purchased:
                break
            }
        }
    }
}
