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

    /// Returns the signed-in account as the stored token describes it, without refreshing the token.
    /// When no token is stored, restores it from the backup if possible.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when the stored token can't be read right now.
    func account() async throws(SubscriptionTokenError) -> SubscriptionAccount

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
}

extension SubscriptionAccountManaging {

    /// Signs the user out as ``signOut(notifyUI:userInitiated:)`` does, recording the sign-out as not initiated by the user.
    public func signOut(notifyUI: Bool) async {
        await signOut(notifyUI: notifyUI, userInitiated: false)
    }
}
