//
//  SubscriptionTokenCachePolicyTests.swift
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

import Networking
import Testing
@testable import Subscription

@Suite("Subscription token cache policy")
struct SubscriptionTokenCachePolicyTests {

    @available(iOS 16, macOS 13, *)
    @Test("Each Auth policy maps to the policy with the same pixel value",
          .timeLimit(.minutes(1)),
          arguments: [
            (AuthTokensCachePolicy.local, SubscriptionTokenCachePolicy.local, "Local"),
            (.localValid, .localValid, "Local valid"),
            (.localForceRefresh, .localForceRefresh, "Local force refresh"),
            (.createIfNeeded, .createIfNeeded, "Create if needed")
          ])
    func mapsAuthPolicy(authPolicy: AuthTokensCachePolicy, expected: SubscriptionTokenCachePolicy, pixelValue: String) {
        let policy = SubscriptionTokenCachePolicy(authPolicy)

        #expect(policy == expected)
        #expect(policy.description == pixelValue)
        #expect(policy.description == authPolicy.description)
    }
}
