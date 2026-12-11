//
//  StripePurchaseFlow.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import DDGError
import StoreKit
import os.log
import Networking
import Common
import FoundationExtensions
import WideEvent

public enum StripePurchaseFlowError: DDGError {
    case noProductsFound
    case accountCreationFailed(Error)
    case tieredProductsApiCallFailed(Error)
    case tieredProductsEmptyProductsFromAPI
    case tieredProductsEmptyAfterFiltering
    case tieredProductsTierCreationFailed
    case missingEntitlements

    public var description: String {
        switch self {
        case .noProductsFound: "No products found."
        case .accountCreationFailed(let error): "Account creation failed: \(error)"
        case .tieredProductsApiCallFailed(let error): "API call failed: \(error)"
        case .tieredProductsEmptyProductsFromAPI: "API returned empty products."
        case .tieredProductsEmptyAfterFiltering: "No products after filtering."
        case .tieredProductsTierCreationFailed: "Failed to create tiers."
        case .missingEntitlements: "Subscription completed but it isn't active or entitlements are missing"
        }
    }

    public static var errorDomain: String { "com.duckduckgo.subscription.StripePurchaseFlowError" }

    public var errorCode: Int {
        switch self {
        case .noProductsFound: 12700
        case .accountCreationFailed: 12701
        case .tieredProductsApiCallFailed: 12702
        case .tieredProductsEmptyProductsFromAPI: 12703
        case .tieredProductsEmptyAfterFiltering: 12704
        case .tieredProductsTierCreationFailed: 12705
        case .missingEntitlements: 12706
        }
    }

    public var underlyingError: (any Error)? {
        switch self {
        case .accountCreationFailed(let error): error
        case .tieredProductsApiCallFailed(let error): error
        default: nil
        }
    }

    public static func == (lhs: StripePurchaseFlowError, rhs: StripePurchaseFlowError) -> Bool {
        switch (lhs, rhs) {
        case (.noProductsFound, .noProductsFound):
            return true
        case let (.accountCreationFailed(lhsError), .accountCreationFailed(rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        case let (.tieredProductsApiCallFailed(lhsError), .tieredProductsApiCallFailed(rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        case (.tieredProductsEmptyProductsFromAPI, .tieredProductsEmptyProductsFromAPI):
            return true
        case (.tieredProductsEmptyAfterFiltering, .tieredProductsEmptyAfterFiltering):
            return true
        case (.tieredProductsTierCreationFailed, .tieredProductsTierCreationFailed):
            return true
        case (.missingEntitlements, .missingEntitlements):
            return true
        default:
            return false
        }
    }
}

public protocol StripePurchaseFlow {
    typealias PrepareResult = (purchaseUpdate: PurchaseUpdate, accountCreationDuration: WideEvent.MeasuredInterval?)

    func prepareSubscriptionPurchase(emailAccessToken: String?) async -> Result<PrepareResult, StripePurchaseFlowError>

    /// Activates the subscription after Stripe reports the payment as complete, by refreshing the token and fetching the subscription.
    /// Retries for about 10 seconds while the subscription isn't active or the token carries no entitlements.
    /// - Returns: The active subscription, or `StripePurchaseFlowError.missingEntitlements` when it isn't active with entitlements by then.
    func completeSubscriptionPurchase() async -> Result<DuckDuckGoSubscription, StripePurchaseFlowError>
}

final class DefaultStripePurchaseFlow: StripePurchaseFlow {
    /// The waits between attempts to activate the subscription, in seconds.
    static let activationRetryDelays: [TimeInterval] = [1, 2, 3, 4]

    private let subscriptionManager: any SubscriptionManager
    private let wait: (TimeInterval) async -> Void

    /// Creates the flow.
    /// - Parameters:
    ///   - subscriptionManager: The manager that refreshes the token and fetches the subscription.
    ///   - wait: Waits the given number of seconds between activation attempts.
    init(subscriptionManager: any SubscriptionManager,
         wait: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.subscriptionManager = subscriptionManager
        self.wait = wait
    }

    public func prepareSubscriptionPurchase(emailAccessToken: String?) async -> Result<PrepareResult, StripePurchaseFlowError> {
        Logger.subscription.log("Preparing subscription purchase")

        await subscriptionManager.signOut(notifyUI: false)

        if subscriptionManager.isUserAuthenticated {
            if let subscriptionExpired = await isSubscriptionExpired(),
               subscriptionExpired == true,
               let tokenContainer = try? await subscriptionManager.getTokenContainer(policy: .localValid) {
                return .success((purchaseUpdate: PurchaseUpdate.redirect(withToken: tokenContainer.accessToken), accountCreationDuration: nil))
            } else {
                return .success((purchaseUpdate: PurchaseUpdate.redirect(withToken: ""), accountCreationDuration: nil))
            }
        } else {
            do {
                // Create account
                var accountCreation = WideEvent.MeasuredInterval.startingNow()
                let tokenContainer = try await subscriptionManager.getTokenContainer(policy: .createIfNeeded)
                accountCreation.complete()

                return .success((purchaseUpdate: PurchaseUpdate.redirect(withToken: tokenContainer.accessToken), accountCreationDuration: accountCreation))
            } catch {
                Logger.subscriptionStripePurchaseFlow.error("Account creation failed: \(String(describing: error), privacy: .public)")
                return .failure(.accountCreationFailed(error))
            }
        }
    }

    private func isSubscriptionExpired() async -> Bool? {
        guard let subscription = try? await subscriptionManager.getSubscription(forceRefresh: true) else {
            return nil
        }
        return !subscription.isActive
    }

    public func completeSubscriptionPurchase() async -> Result<DuckDuckGoSubscription, StripePurchaseFlowError> {
        Logger.subscriptionStripePurchaseFlow.log("Completing subscription purchase")
        var delays = Self.activationRetryDelays[...]
        while true {
            if let subscription = await activeSubscriptionWithEntitlements() {
                NotificationCenter.default.post(name: .userDidPurchaseSubscription, object: self)
                return .success(subscription)
            }
            guard let delay = delays.popFirst() else { break }
            await wait(delay)
        }
        Logger.subscriptionStripePurchaseFlow.error("Subscription not active or entitlements missing after the purchase")
        return .failure(.missingEntitlements)
    }

    /// Refreshes the token and fetches the subscription.
    /// - Returns: The subscription when it's active and the token carries entitlements, otherwise nil.
    private func activeSubscriptionWithEntitlements() async -> DuckDuckGoSubscription? {
        do {
            let tokenContainer = try await subscriptionManager.getTokenContainer(policy: .localForceRefresh)
            guard let subscription = try await subscriptionManager.getSubscription(forceRefresh: true) else {
                Logger.subscriptionStripePurchaseFlow.log("No subscription yet")
                return nil
            }
            guard subscription.isActive, !tokenContainer.decodedAccessToken.subscriptionEntitlements.isEmpty else {
                Logger.subscriptionStripePurchaseFlow.log("Not activated yet. Subscription active: \(subscription.isActive, privacy: .public), has entitlements: \(!tokenContainer.decodedAccessToken.subscriptionEntitlements.isEmpty, privacy: .public)")
                return nil
            }
            return subscription
        } catch {
            Logger.subscriptionStripePurchaseFlow.error("Failed to activate the subscription: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
