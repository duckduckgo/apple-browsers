//
//  SubscriptionSessionExporting.swift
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

/// Exports the signed-in session for another process to adopt, such as the VPN agent handing its session to the tunnel.
public protocol SubscriptionSessionExporting {

    /// Exports the signed-in session for another process to adopt, then refreshes this process's token so the two
    /// stop sharing a refresh token.
    /// - Returns: A handoff holding a valid token, refreshed first when it has expired or is about to. When that refresh
    ///   rejects the exported token and the session is recovered, the handoff holds the recovered session instead.
    /// - Throws: `SubscriptionSessionHandoffError.exportFailed` when the session can't be exported, and
    ///   `SubscriptionSessionHandoffError.branchFailed` when it was exported but the refresh that follows fails,
    ///   including when it rejects the recovered session's token too.
    func makeSessionHandoff() async throws(SubscriptionSessionHandoffError) -> SubscriptionSessionHandoff
}
