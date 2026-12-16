//
//  SubscriptionAccount.swift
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

/// The signed-in subscription account, as the stored token describes it.
public struct SubscriptionAccount: Equatable {
    /// The account's email address, or nil when the account has none.
    public let email: String?
    /// The account's identifier on the subscription backend.
    public let externalID: String
    /// The entitlements the stored token grants.
    public let entitlements: [SubscriptionEntitlement]

    /// - Parameters:
    ///   - email: The account's email address, or nil when the account has none.
    ///   - externalID: The account's identifier on the subscription backend.
    ///   - entitlements: The entitlements the stored token grants.
    public init(email: String?, externalID: String, entitlements: [SubscriptionEntitlement]) {
        self.email = email
        self.externalID = externalID
        self.entitlements = entitlements
    }

    init(_ tokenContainer: TokenContainer) {
        self.init(email: tokenContainer.decodedAccessToken.email,
                  externalID: tokenContainer.decodedAccessToken.externalID,
                  entitlements: tokenContainer.decodedAccessToken.subscriptionEntitlements)
    }
}
