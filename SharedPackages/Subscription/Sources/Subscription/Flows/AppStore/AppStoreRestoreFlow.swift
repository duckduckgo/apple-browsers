//
//  AppStoreRestoreFlow.swift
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

public enum AppStoreRestoreFlowError: DDGError {
    case missingAccountOrTransactions
    case pastTransactionAuthenticationError
    case failedToObtainAccessToken
    case failedToFetchAccountDetails
    case failedToFetchSubscriptionDetails
    case subscriptionExpired

    public var description: String {
        switch self {
        case .missingAccountOrTransactions: "No account or past transactions found"
        case .pastTransactionAuthenticationError: "Failed to authenticate with past Apple ID transaction"
        case .failedToObtainAccessToken: "Unable to obtain access token from authentication service"
        case .failedToFetchAccountDetails: "Failed to retrieve account details from server"
        case .failedToFetchSubscriptionDetails: "Unable to fetch subscription information from server"
        case .subscriptionExpired: "The subscription associated with this account has expired"
        }
    }

    public static var errorDomain: String { "com.duckduckgo.subscription.AppStoreRestoreFlowErrorV2" }

    public var errorCode: Int {
        switch self {
        case .missingAccountOrTransactions: 13000
        case .pastTransactionAuthenticationError: 13001
        case .failedToObtainAccessToken: 13002
        case .failedToFetchAccountDetails: 13003
        case .failedToFetchSubscriptionDetails: 13004
        case .subscriptionExpired: 13005
        }
    }
}

@available(iOS 15.0, *)
public protocol AppStoreRestoreFlow {
    @discardableResult func restoreAccountFromPastPurchase() async -> Result<String, AppStoreRestoreFlowError>

    /// Syncs the user's transactions with the App Store, then restores the account from the most recent one.
    ///
    /// Call this only when the user asks to restore a purchase: syncing can ask them to sign in to their Apple Account.
    /// If the sync fails or the user dismisses the sign-in, the restore uses the transactions already on the device.
    /// - Parameter wideEventData: The restore wide event to record the sync outcome on, if the caller tracks one.
    /// - Returns: The JWS representation of the restored transaction, or the reason the restore failed.
    @discardableResult func syncAndRestoreAccountFromPastPurchase(wideEventData: SubscriptionRestoreWideEventData?) async -> Result<String, AppStoreRestoreFlowError>

    func restoreSubscriptionAfterExpiredRefreshToken() async throws
}

@available(iOS 15.0, *)
final class DefaultAppStoreRestoreFlow: AppStoreRestoreFlow {
    private let subscriptionManager: any SubscriptionManager
    private let storePurchaseManager: any StorePurchaseManager
    private let pendingTransactionHandler: PendingTransactionHandling?

    init(subscriptionManager: any SubscriptionManager,
         storePurchaseManager: any StorePurchaseManager,
         pendingTransactionHandler: PendingTransactionHandling? = nil) {
        self.subscriptionManager = subscriptionManager
        self.storePurchaseManager = storePurchaseManager
        self.pendingTransactionHandler = pendingTransactionHandler
    }

    @discardableResult
    public func restoreAccountFromPastPurchase() async -> Result<String, AppStoreRestoreFlowError> {
        Logger.subscriptionAppStoreRestoreFlow.log("Restoring account from past purchase")

        // Clear subscription Cache
        subscriptionManager.clearSubscriptionCache()

        guard let lastTransactionJWSRepresentation = await storePurchaseManager.mostRecentTransaction() else {
            Logger.subscriptionAppStoreRestoreFlow.error("Missing last transaction")
            return .failure(.missingAccountOrTransactions)
        }

        let wasSignedIn = subscriptionManager.isUserAuthenticated
        do {
            if let subscription = try await subscriptionManager.getSubscriptionFrom(lastTransactionJWSRepresentation: lastTransactionJWSRepresentation),
               subscription.isActive {
                pendingTransactionHandler?.handleSubscriptionActivated()
                return .success(lastTransactionJWSRepresentation)
            } else {
                Logger.subscriptionAppStoreRestoreFlow.error("Subscription expired")
                // Removing all traces of the subscription and the account. Only a user who was signed in sees a sign-out
                await subscriptionManager.signOut(notifyUI: wasSignedIn)
                return .failure(.subscriptionExpired)
            }
        } catch {
            Logger.subscriptionAppStoreRestoreFlow.error("Error activating past transaction: \(error, privacy: .public)")
            return .failure(.pastTransactionAuthenticationError)
        }
    }

    @discardableResult
    public func syncAndRestoreAccountFromPastPurchase(wideEventData: SubscriptionRestoreWideEventData?) async -> Result<String, AppStoreRestoreFlowError> {
        Logger.subscriptionAppStoreRestoreFlow.log("Syncing with the App Store before restoring")

        do {
            try await storePurchaseManager.syncAppleIDAccount()
            wideEventData?.recordAppStoreSync(error: nil)
        } catch {
            Logger.subscriptionAppStoreRestoreFlow.error("App Store sync failed, restoring from local transactions: \(error, privacy: .public)")
            wideEventData?.recordAppStoreSync(error: error)
        }

        return await restoreAccountFromPastPurchase()
    }

    public func restoreSubscriptionAfterExpiredRefreshToken() async throws {
        Logger.subscriptionAppStoreRestoreFlow.log("Restoring subscription after expired refresh token")

        guard let lastTransactionJWSRepresentation = await storePurchaseManager.mostRecentTransaction() else {
            Logger.subscriptionAppStoreRestoreFlow.error("Missing last transaction")
            throw AppStoreRestoreFlowError.missingAccountOrTransactions
        }

        // The activation caches the restored subscription; the cache is cleared only when the account has none,
        // so a failed attempt keeps the cached subscription
        if try await subscriptionManager.getSubscriptionFrom(lastTransactionJWSRepresentation: lastTransactionJWSRepresentation) == nil {
            subscriptionManager.clearSubscriptionCache()
        }
    }
}
