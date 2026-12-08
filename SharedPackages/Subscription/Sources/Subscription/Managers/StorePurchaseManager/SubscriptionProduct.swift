//
//  SubscriptionProduct.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import StoreKit

/// A protocol that defines the core functionality and properties of a subscription product.
@available(iOS 15.0, *)
public protocol SubscriptionProduct {
    /// The unique identifier of the product.
    var id: String { get }

    /// The user-facing name of the product.
    var displayName: String { get }

    /// The formatted price that should be displayed to users.
    var displayPrice: String { get }

    /// A detailed description of the product.
    var description: String { get }

    /// Indicates whether this is a monthly subscription.
    var isMonthly: Bool { get }

    /// Indicates whether this is a yearly subscription.
    var isYearly: Bool { get }

    /// The introductory offer associated with this subscription, if any.
    var introductoryOffer: SubscriptionProductIntroductoryOffer? { get }

    /// A Boolean value that indicates whether this is a Pro tier product.
    var isProTierProduct: Bool { get }

    /// Whether the user is eligible for an introductory offer.
    var isEligibleForFreeTrial: Bool { get }

    /// Checks the current free trial eligibility status without updating state.
    /// - Returns: The current eligibility status from the underlying product
    func checkFreshFreeTrialEligibility() async -> Bool

    /// Updates the stored free trial eligibility status by querying the underlying product.
    ///
    /// This method refreshes the `isEligibleForFreeTrial` property by fetching the current
    /// eligibility status from the underlying store product. This is typically called after
    /// events that might change trial eligibility, such as:
    /// - Completing a purchase
    /// - Restoring purchases
    /// - Account changes
    ///
    /// - Important: This method mutates the product state and should be called when you need
    ///   to ensure the stored eligibility status reflects the current App Store state.
    mutating func refreshFreeTrialEligibility() async

    /// Initiates a purchase of the subscription with the specified options.
    /// - Parameter options: A set of options to configure the purchase.
    /// - Returns: The result of the purchase attempt.
    /// - Throws: An error if the purchase fails.
    func purchase(options: Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult

    /// Reads from StoreKit on this device whether Apple will renew this subscription.
    /// - Returns: `true` if renewal is on, `false` if it is off, or `nil` if there is no subscription to it
    ///   on this device's Apple ID or its renewal info is unavailable.
    func willAutoRenew() async -> Bool?
}
@available(iOS 15.0, *)
struct AppStoreSubscriptionProduct: SubscriptionProduct {
    /// The underlying StoreKit Product
    private let product: any StoreProduct

    // MARK: - SubscriptionProduct Conformance

    /// The unique identifier of the product, forwarded from the underlying store product.
    public var id: String { product.id }
    /// The user-facing name of the product, forwarded from the underlying store product.
    public var displayName: String { product.displayName }
    /// The formatted price that should be displayed to users, forwarded from the underlying store product.
    public var displayPrice: String { product.displayPrice }
    /// A detailed description of the product, forwarded from the underlying store product.
    public var description: String { product.description }
    /// Indicates whether this is a monthly subscription, forwarded from the underlying store product.
    public var isMonthly: Bool { product.isMonthly }
    /// Indicates whether this is a yearly subscription, forwarded from the underlying store product.
    public var isYearly: Bool { product.isYearly }
    /// The introductory offer associated with this subscription, forwarded from the underlying store product.
    public var introductoryOffer: (any SubscriptionProductIntroductoryOffer)? {
        product.introductoryOffer
    }
    /// A Boolean value indicating whether this product has a free trial offer.
    public var hasIntroductoryFreeTrialOffer: Bool { product.hasIntroductoryFreeTrialOffer }

    /// User eligibility for free trial
    public var isEligibleForFreeTrial: Bool

    /// A Boolean value indicating whether this product relates to a pro tier, based on id convention.
    /// Ideally we would use the groupLevel parameter of the subscription but it's only available from macOS 13
    /// and we cannot use it for the production products since we can't add them until last minute and one of the non pro product would be at group level 1
    /// This is temporary for launch
    public var isProTierProduct: Bool { product.id.hasSuffix(StoreSubscriptionConstants.proTierIdentifier) }

    /// Creates an AppStoreSubscriptionProduct with eligibility state
    /// - Parameters:
    ///   - product: The StoreProduct to wrap
    ///   - freeTrialEligibility: Eligibility state (defaults to false)
    private init(product: any StoreProduct, freeTrialEligibility: Bool = false) {
        self.product = product
        self.isEligibleForFreeTrial = freeTrialEligibility
    }

    /// Creates an AppStoreSubscriptionProduct and asynchronously determines eligibility
    /// - Parameter product: The StoreProduct to wrap
    public static func create(product: any StoreProduct) async -> AppStoreSubscriptionProduct {
        let isEligible = await product.isEligibleForFreeTrial
        return AppStoreSubscriptionProduct(product: product, freeTrialEligibility: isEligible)
    }

    /// Checks the current free trial eligibility status without updating state
    /// - Returns: The current eligibility status from the underlying product
    public func checkFreshFreeTrialEligibility() async -> Bool {
        return await product.isEligibleForFreeTrial
    }

    /// Updates the stored free trial eligibility status by querying the underlying product.
    ///
    /// This implementation fetches the current eligibility from the underlying `StoreProduct`
    /// and updates the cached `isEligibleForFreeTrial` property. This ensures that the
    /// subscription product reflects the most current trial eligibility state from the App Store.
    ///
    /// - Note: This method is particularly important for maintaining accurate state after
    ///   purchases, as trial eligibility typically changes once a user has purchased a subscription.
    public mutating func refreshFreeTrialEligibility() async {
        self.isEligibleForFreeTrial = await product.isEligibleForFreeTrial
    }

    /// Initiates a purchase of the subscription with the specified options.
    /// - Parameter options: A set of options to configure the purchase.
    /// - Returns: The result of the purchase attempt.
    /// - Throws: An error if the purchase fails.
    public func purchase(options: Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult {
        return try await product.purchase(options: options)
    }

    public func willAutoRenew() async -> Bool? {
        await product.willAutoRenew()
    }
}

/// Protocol that captures the Product interface required by AppStoreSubscriptionProduct
@available(iOS 15.0, *)
protocol StoreProduct {
    /// The unique identifier of the store product.
    var id: String { get }
    /// The user-facing name of the product as it appears in the store.
    var displayName: String { get }
    /// The formatted price string that should be displayed to users, including currency symbols.
    var displayPrice: String { get }
    /// A detailed description of the product and its features.
    var description: String { get }
    /// A Boolean value indicating whether this is a monthly subscription product.
    var isMonthly: Bool { get }
    /// A Boolean value indicating whether this is a yearly subscription product.
    var isYearly: Bool { get }
    /// The introductory offer associated with this subscription product, if available.
    var introductoryOffer: (any SubscriptionProductIntroductoryOffer)? { get }
    /// A Boolean value indicating whether this product has a free trial offer.
    var hasIntroductoryFreeTrialOffer: Bool { get }
    /// Asynchronously determines whether the user is eligible for an introductory offer.
    var isEligibleForFreeTrial: Bool { get async }
    /// Initiates a purchase of the product with the specified options.
    /// - Parameter options: A set of options to configure the purchase behavior.
    /// - Returns: The result of the purchase attempt.
    /// - Throws: An error if the purchase fails or encounters issues.
    func purchase(options: Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult
    func willAutoRenew() async -> Bool?
}

/// Extends StoreKit's Product to conform to StoreProduct.
@available(iOS 15.0, *)
extension Product: StoreProduct {
    /// Determines if this is a monthly subscription by checking if the subscription period
    /// is exactly one month.
    public var isMonthly: Bool {
        guard let subscription else { return false }
        return subscription.subscriptionPeriod.unit == .month &&
        subscription.subscriptionPeriod.value == 1
    }

    /// Determines if this is a yearly subscription by checking if the subscription period
    /// is exactly one year.
    public var isYearly: Bool {
        guard let subscription else { return false }
        return subscription.subscriptionPeriod.unit == .year &&
        subscription.subscriptionPeriod.value == 1
    }

    /// Returns the introductory offer for this subscription if available.
    public var introductoryOffer: (any SubscriptionProductIntroductoryOffer)? {
        subscription?.introductoryOffer
    }

    /// A Boolean value indicating whether this product has a free trial offer.
    ///
    /// This property returns `true` if the subscription has an associated introductory offer marked as a free trial.
    /// If neither condition is met, the property returns `false`.
    public var hasIntroductoryFreeTrialOffer: Bool {
        return subscription?.introductoryOffer?.isFreeTrial ?? false
    }

    /// Asynchronously checks if the user is eligible for an introductory offer.
    public var isEligibleForFreeTrial: Bool {
        get async {
            guard hasIntroductoryFreeTrialOffer, let subscription else { return false }
            return await subscription.isEligibleForIntroOffer
        }
    }

    func willAutoRenew() async -> Bool? {
        let statuses = (try? await subscription?.status) ?? []
        let renewals = statuses.compactMap { status -> StoreKitRenewal? in
            guard let transaction = try? status.transaction.payloadValue,
                  let renewalInfo = try? status.renewalInfo.payloadValue else { return nil }
            return StoreKitRenewal(productID: transaction.productID,
                                   purchaseDate: transaction.purchaseDate,
                                   willAutoRenew: renewalInfo.willAutoRenew)
        }
        return Self.latestWillAutoRenew(for: id, in: renewals)
    }

    static func latestWillAutoRenew(for productID: String, in renewals: [StoreKitRenewal]) -> Bool? {
        renewals.filter { $0.productID == productID }.max { $0.purchaseDate < $1.purchaseDate }?.willAutoRenew
    }
}

struct StoreKitRenewal {
    let productID: String
    let purchaseDate: Date
    let willAutoRenew: Bool
}
