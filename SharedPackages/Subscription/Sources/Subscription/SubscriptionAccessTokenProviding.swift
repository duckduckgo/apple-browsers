//
//  SubscriptionAccessTokenProviding.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

/// Provides the access token that authenticates requests to subscription services, such as the VPN, PIR and Duck.ai.
public protocol SubscriptionAccessTokenProviding {

    /// Returns a valid access token, refreshing it when it has expired or is about to.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when no token can be returned right now.
    func accessToken() async throws(SubscriptionTokenError) -> String
}
