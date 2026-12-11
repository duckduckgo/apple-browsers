//
//  SubscriptionTokenError.swift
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

import DDGError
import Foundation

/// Why a subscription token couldn't be returned.
public enum SubscriptionTokenError: DDGError {
    /// The user is signed out: `isUserAuthenticated` is already false. An `.authenticationChanged` update is not guaranteed.
    case noTokenAvailable
    /// No token can be returned right now, but the session and the last known entitlements are kept.
    /// - Parameter underlying: The failure that prevented getting the token, such as a network, server or keychain error.
    case tokenTemporarilyUnavailable(underlying: Error)

    public static func == (lhs: SubscriptionTokenError, rhs: SubscriptionTokenError) -> Bool {
        switch (lhs, rhs) {
        case (.noTokenAvailable, .noTokenAvailable):
            return true
        case (.tokenTemporarilyUnavailable(let lhsError), .tokenTemporarilyUnavailable(let rhsError)):
            let lhsError = lhsError as NSError
            let rhsError = rhsError as NSError
            return lhsError.domain == rhsError.domain && lhsError.code == rhsError.code
        default:
            return false
        }
    }

    public var description: String {
        switch self {
        case .noTokenAvailable: "No token available"
        case .tokenTemporarilyUnavailable(let underlying): "Token temporarily unavailable: \(String(describing: underlying))"
        }
    }

    /// The same domain as `SubscriptionManagerError`, whose codes 12000 and 12001 these cases take over.
    public static var errorDomain: String { "com.duckduckgo.subscription.SubscriptionManagerError" }

    public var errorCode: Int {
        switch self {
        case .noTokenAvailable: 12000
        case .tokenTemporarilyUnavailable: 12001
        }
    }

    public var underlyingError: (any Error)? {
        switch self {
        case .noTokenAvailable: nil
        case .tokenTemporarilyUnavailable(let underlying): underlying
        }
    }
}
