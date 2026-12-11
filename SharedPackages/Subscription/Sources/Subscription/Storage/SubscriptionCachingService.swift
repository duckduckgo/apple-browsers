//
//  SubscriptionCachingService.swift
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
import FoundationExtensions
import os.log

/// Manages caching of `DuckDuckGoSubscription` with expiration logic. Every member is synchronous and safe to call from any thread.
protocol SubscriptionCachingService {

    /// Returns `true` if a non-expired cached subscription exists.
    var isPresent: Bool { get }

    /// Returns the cached subscription's status, or `nil` if no non-expired subscription is cached.
    var cachedSubscriptionStatus: DuckDuckGoSubscription.Status? { get }

    /// Returns the cached subscription if it exists and has not expired.
    func get() -> DuckDuckGoSubscription?

    /// Stores a subscription in the cache with appropriate expiration.
    func set(_ subscription: DuckDuckGoSubscription)

    /// Clears the cached subscription.
    func reset()
}

/// Default implementation backed by `UserDefaultsCache<DuckDuckGoSubscription>`.
///
/// Expiration is determined by:
/// - In DEBUG builds: default 20-minute expiration (avoids immediate invalidation of short-lived test subscriptions)
/// - In release builds: the subscription's `expiresOrRenewsAt` date if it is in the future, otherwise default expiration
final class DefaultSubscriptionCachingService: SubscriptionCachingService, @unchecked Sendable {

    private let subscriptionCache: UserDefaultsCache<DuckDuckGoSubscription>

    public var isPresent: Bool { subscriptionCache.get() != nil }

    public var cachedSubscriptionStatus: DuckDuckGoSubscription.Status? { subscriptionCache.get()?.status }

    public init(subscriptionCache: UserDefaultsCache<DuckDuckGoSubscription> = UserDefaultsCache<DuckDuckGoSubscription>(
        key: UserDefaultsCacheKey.subscription,
        settings: UserDefaultsCacheSettings(defaultExpirationInterval: .minutes(20))
    )) {
        self.subscriptionCache = subscriptionCache
    }

    public func get() -> DuckDuckGoSubscription? {
        subscriptionCache.get()
    }

    public func set(_ subscription: DuckDuckGoSubscription) {
#if !DEBUG
        let expiryDate = subscription.expiresOrRenewsAt
        if expiryDate.isInTheFuture() {
            Logger.subscriptionCachingService.debug("Subscription cache set with expiration date: \(expiryDate, privacy: .public)")
            subscriptionCache.set(subscription, expires: expiryDate)
            return
        }
#endif
        // Debug subscriptions expire within minutes, so use the default cache lifetime.
        Logger.subscriptionCachingService.debug("Subscription cache set with default expiration date")
        subscriptionCache.set(subscription)
    }

    public func reset() {
        subscriptionCache.reset()
    }
}
