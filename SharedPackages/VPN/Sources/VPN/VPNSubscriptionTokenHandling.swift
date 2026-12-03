//
//  VPNSubscriptionTokenHandling.swift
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

import Common
import Subscription

/// The subscription token handling the packet tunnel needs, including adopting the session the app hands off at startup.
public protocol VPNSubscriptionTokenHandling: SubscriptionTokenHandling {
    /// Adopts a session the app exported with `SubscriptionManager.makeSessionHandoff()`.
    /// - Parameter handoff: The session to adopt.
    func adoptSession(_ handoff: SubscriptionSessionHandoff) async throws
}

extension DefaultSubscriptionManager: VPNSubscriptionTokenHandling {}
