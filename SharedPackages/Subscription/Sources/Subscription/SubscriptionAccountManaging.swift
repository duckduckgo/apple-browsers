//
//  SubscriptionAccountManaging.swift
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

/// The signed-in account, and what the user can do with it from the subscription settings.
public protocol SubscriptionAccountManaging {

    /// The user email
    var userEmail: String? { get }

    /// Returns the signed-in account as the stored token describes it.
    /// When no token is stored, restores it from the backup if possible.
    /// - Parameter forceRefresh: When `true`, first refreshes the token so the account reflects what the server has now, for example
    ///   after the user changed their email on the web. If the refresh fails, returns the account from the stored token.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when the stored token can't be read right now.
    @discardableResult
    func account(forceRefresh: Bool) async throws(SubscriptionTokenError) -> SubscriptionAccount

    func getCustomerPortalURL() async throws -> URL

    func getWithdrawalEligibility() async throws -> WithdrawalEligibility

    func withdrawSubscription() async throws -> WithdrawSubscriptionResponse

    /// Sign out the user, clear and invalidate the access token and clear the subscription cache
    func signOut(notifyUI: Bool, userInitiated: Bool) async

    /// Tries to get an authentication token and the subscription. The app calls it at launch.
    func loadInitialData() async

    /// Restores the current token from the backup when none is stored, then refreshes the cached subscription.
    /// Does nothing when a token is stored, no recovery is configured, or the restore fails.
    func restoreMissingTokenIfPossible() async

    /// Checks whether a purchase waiting for activation is now active, by refreshing the token and fetching the subscription.
    /// Does nothing unless `isActivationPending` is true. Concurrent calls share one check.
    /// - Parameter userInitiated: Whether the user asked for the check. Checks the app starts on its own run at most once a minute.
    func activatePendingSubscriptionIfNeeded(userInitiated: Bool) async
}

extension SubscriptionAccountManaging {

    /// Checks a pending activation as ``activatePendingSubscriptionIfNeeded(userInitiated:)`` does, as a check the app started on its own.
    public func activatePendingSubscriptionIfNeeded() async {
        await activatePendingSubscriptionIfNeeded(userInitiated: false)
    }

    /// Signs the user out as ``signOut(notifyUI:userInitiated:)`` does, recording the sign-out as not initiated by the user.
    public func signOut(notifyUI: Bool) async {
        await signOut(notifyUI: notifyUI, userInitiated: false)
    }
}

extension SubscriptionAccountManaging {

    /// Returns the signed-in account as the stored token describes it, without refreshing the token.
    /// - Throws: The errors of `account(forceRefresh:)`.
    @discardableResult
    public func account() async throws(SubscriptionTokenError) -> SubscriptionAccount {
        try await account(forceRefresh: false)
    }
}
