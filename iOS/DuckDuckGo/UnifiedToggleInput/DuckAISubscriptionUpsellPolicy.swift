//
//  DuckAISubscriptionUpsellPolicy.swift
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

import AIChat
import Subscription

struct DuckAISubscriptionUpsellPolicy {
    private let subscriptionManager: any SubscriptionPurchasing

    init(subscriptionManager: any SubscriptionPurchasing) {
        self.subscriptionManager = subscriptionManager
    }

    var isPurchaseEligible: Bool {
        subscriptionManager.isSubscriptionPurchaseEligible
    }

    func allowsUpsell(for userTier: AIChatUserTier) -> Bool {
        userTier.allowsSubscriptionUpsell(isPurchaseEligible: isPurchaseEligible)
    }

    func shouldShowHeaderUpsell(for userTier: AIChatUserTier) -> Bool {
        allowsUpsell(for: userTier) || !subscriptionManager.hasResolvedAppStoreProducts
    }
}
