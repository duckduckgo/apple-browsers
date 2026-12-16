//
//  SubscriptionSessionAdopting.swift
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

/// Adopts a session another process exported, such as the VPN tunnel adopting the browser's session.
public protocol SubscriptionSessionAdopting {

    /// Adopts a session another process exported with `makeSessionHandoff()`, then refreshes the token so the two
    /// processes stop sharing a refresh token.
    /// - Parameter handoff: The session to adopt.
    func adoptSession(_ handoff: SubscriptionSessionHandoff) async throws

    /// Removes this process's stored session, so later token reads throw `SubscriptionTokenError.noTokenAvailable`
    /// until a session is adopted again. Other processes and the server-side session are not affected.
    /// - Throws: The error from removing the stored token container.
    func removeSession() async throws
}
