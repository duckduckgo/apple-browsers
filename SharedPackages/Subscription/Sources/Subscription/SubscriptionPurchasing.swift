//
//  SubscriptionPurchasing.swift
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

import Combine
import Foundation

/// Whether the user can buy a subscription, and the purchase and restore flows that buy or restore one.
public protocol SubscriptionPurchasing {

    // MARK: - Environment and eligibility

    /// The service environment and the purchase platform this process uses.
    var currentEnvironment: SubscriptionEnvironment { get }

    /// Whether the App Store has subscription products for the user's storefront.
    var hasAppStoreProductsAvailable: Bool { get }

    /// Emits whether the user can purchase through the App Store.
    /// Also emits when the initial product fetch finishes, even if availability is unchanged.
    var hasAppStoreProductsAvailablePublisher: AnyPublisher<Bool, Never> { get }

    /// Whether the initial App Store product fetch has finished, including an empty result or failure.
    var hasResolvedAppStoreProducts: Bool { get }

    /// The region of the user's App Store storefront.
    var currentStorefrontRegion: SubscriptionRegion { get }

    /// Checks if the user is eligible for a free trial.
    func isUserEligibleForFreeTrial() -> Bool

    /// Returns the subscription tier options (plans and pricing) for the purchase platform.
    func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, Error>

    // MARK: - Purchase and restore

    /// Returns a flow that buys a subscription, or changes its tier, through the App Store.
    @available(iOS 15.0, *)
    func makeAppStorePurchaseFlow() -> any AppStorePurchaseFlow

    /// Returns a flow that restores the account from a past App Store purchase.
    @available(iOS 15.0, *)
    func makeAppStoreRestoreFlow() -> any AppStoreRestoreFlow

    /// Returns a flow that prepares and completes a purchase through Stripe.
    func makeStripePurchaseFlow() -> any StripePurchaseFlow

    /// Records purchases that wait for approval (for example Ask to Buy), and reports when they're approved or activated.
    var pendingTransactionHandler: any PendingTransactionHandling { get }

    /// Removes the cached subscription, so the next `getSubscription(...)` fetches it from the server.
    func clearSubscriptionCache()

    /// Signs in with the tokens the subscription page passes after a purchase.
    func adopt(accessToken: String, refreshToken: String) async throws

    // MARK: - App Store

    /// The identifiers of the products the user has bought on this Apple Account.
    var purchasedProductIDs: [String] { get }

    /// Syncs the App Store transactions. It can ask the user to sign in to their Apple Account.
    @available(iOS 15.0, *)
    @MainActor func syncAppleIDAccount() async throws

    /// Fetches the App Store products again.
    @available(iOS 15.0, *)
    @MainActor func updateAvailableProducts() async

    /// Whether the user's Apple Account has an active App Store subscription.
    @available(iOS 15.0, *)
    @MainActor func hasActiveAppStoreSubscription() async -> Bool
}

extension SubscriptionPurchasing {

    /// Checks whether the user is eligible to purchase the subscription, regardless of purchase platform.
    public var isSubscriptionPurchaseEligible: Bool {
        switch currentEnvironment.purchasePlatform {
        case .appStore:
            return hasAppStoreProductsAvailable
        case .stripe:
            return true
        }
    }

    /// Whether the app knows the user's purchase eligibility: either they're eligible (possibly from a previous
    /// launch's cached products) or this launch's App Store product fetch has finished.
    public var isPurchaseEligibilityKnown: Bool {
        isSubscriptionPurchaseEligible || hasResolvedAppStoreProducts
    }
}
