//
//  SubscriptionDebugging.swift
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

/// What the debug menus reach that apps never use: the StoreKit manager and the raw token container.
@_spi(SubscriptionDebug)
public protocol SubscriptionDebugging {

    /// The StoreKit manager. Only processes built with StoreKit have one.
    @available(iOS 15.0, *)
    func storePurchaseManager() -> StorePurchaseManager

    /// Get a token container accordingly to the policy
    /// - Parameter policy: The policy that will be used to get the token, it effects the tokens source and validity
    /// - Returns: The TokenContainer
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///     `SubscriptionTokenError.tokenTemporarilyUnavailable` when the token can't be read, refreshed or created right now,
    ///     for example because of a network, server or keychain failure. The session is kept.
    @discardableResult
    func getTokenContainer(policy: AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> TokenContainer
}

@_spi(SubscriptionDebug)
extension SubscriptionPurchasing {

    /// The debug API of a subscription that `SubscriptionFactory` built.
    public var debugging: any SubscriptionDebugging {
        guard let debugging = self as? any SubscriptionDebugging else {
            preconditionFailure("The subscription wasn't built by SubscriptionFactory")
        }
        return debugging
    }
}
