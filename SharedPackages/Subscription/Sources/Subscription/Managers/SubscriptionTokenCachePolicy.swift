//
//  SubscriptionTokenCachePolicy.swift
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

/// How a failed token request was asked to use the stored token, as reported by the token error pixels.
public enum SubscriptionTokenCachePolicy: Equatable, CustomStringConvertible {
    /// The stored token, as it is.
    case local
    /// The stored token, refreshed first if it has expired.
    case localValid
    /// The stored token, refreshed whether or not it has expired.
    case localForceRefresh
    /// The stored token, or a new account when there is none.
    case createIfNeeded

    /// The value the pixels send for the policy.
    public var description: String {
        switch self {
        case .local: return "Local"
        case .localValid: return "Local valid"
        case .localForceRefresh: return "Local force refresh"
        case .createIfNeeded: return "Create if needed"
        }
    }

    init(_ policy: AuthTokensCachePolicy) {
        switch policy {
        case .local: self = .local
        case .localValid: self = .localValid
        case .localForceRefresh: self = .localForceRefresh
        case .createIfNeeded: self = .createIfNeeded
        }
    }
}
