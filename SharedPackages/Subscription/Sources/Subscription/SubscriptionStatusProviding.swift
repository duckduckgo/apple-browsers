//
//  SubscriptionStatusProviding.swift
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
import Networking

/// Whether the user is signed in, their subscription and the features it includes.
public protocol SubscriptionStatusProviding: SubscriptionAuthenticationStateProvider {

    /// Opens a stream of subscription updates. The first update is the current state (`.current`), then each change follows
    /// in the order the state changed, carrying the state after it. Act on the update's values: reading this provider's
    /// properties after an update can already return a newer state.
    /// - Returns: The stream. It ends when the caller stops iterating it.
    func subscriptionUpdates() -> AsyncStream<SubscriptionUpdate>

    /// Retrieve the purchased subscription.
    /// - Parameter forceRefresh: When `true`, skips the cache and fetches the subscription from the remote backend. When `false`, returns the cached subscription if available, otherwise fetches remotely.
    /// - Returns: The subscription if available, or `nil` if no subscription exists on the backend.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` if the user is not authenticated. `SubscriptionManagerError.noLocalSubscription` if the token is invalid and no cached subscription is available.
    /// - Note: This method may post `.subscriptionDidChange` notifications from an arbitrary async context. Subscribers must dispatch to the main thread if needed (e.g. `.receive(on: DispatchQueue.main)`).
    @discardableResult func getSubscription(forceRefresh: Bool) async throws -> DuckDuckGoSubscription?

    /// - Returns: true is a subscription (expired or not) is present, false otherwise.
    func isSubscriptionPresent() -> Bool

    /// Returns the entitlements of a valid token, refreshing the token when it has expired or is about to.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when no valid token can be returned right now.
    func entitlements() async throws(SubscriptionTokenError) -> [SubscriptionEntitlement]

    /// Returns the features available for the current subscription, a feature is enabled only if the user has the corresponding entitlement.
    /// - Parameter forceRefresh: When `true`, ignores the subscription and token cache and re-downloads everything.
    /// - Returns: The subscription entitlements, or an empty array if no subscription is available.
    func currentSubscriptionFeatures(forceRefresh: Bool) async throws -> [SubscriptionEntitlement]

    /// Whether a feature is included in the Subscription.
    /// This allows us to know if a feature is included in the current subscription.
    func isFeatureIncludedInSubscription(_ feature: SubscriptionEntitlement) async throws -> Bool

    /// Whether the feature is enabled for use.
    /// This is mostly useful post-purchases.
    func isFeatureEnabled(_ feature: SubscriptionEntitlement) async throws -> Bool

    /// Returns the enabled status of all entitlements in a single token fetch.
    /// This is more efficient than calling `isFeatureEnabled` multiple times.
    func getAllEntitlementStatus() async -> EntitlementStatus

    /// Refreshes the token so that it carries the entitlements the server has now, for example after a purchase or a plan change.
    /// Posts `entitlementsDidChange` when they differ from the cached ones. A failure keeps the session, except a rejected
    /// refresh, which goes through token recovery as any other refresh does.
    func refreshEntitlements() async
}

extension SubscriptionStatusProviding {

    /// Convenience for ``getSubscription(forceRefresh:)`` that returns the cached subscription when available.
    @discardableResult
    public func getSubscription() async throws -> DuckDuckGoSubscription? {
        try await getSubscription(forceRefresh: false)
    }

    /// Whether the current subscription has an active free-trial offer. `false` on any fetch failure.
    public func isOnFreeTrial() async -> Bool {
        (try? await getSubscription())?.hasActiveTrialOffer ?? false
    }

    /// Whether the current subscription is active. `false` on any fetch failure.
    public func isActiveSubscription() async -> Bool {
        (try? await getSubscription())?.isActive ?? false
    }
}
