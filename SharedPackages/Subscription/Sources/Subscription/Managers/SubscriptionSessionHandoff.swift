//
//  SubscriptionSessionHandoff.swift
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

/// A signed-in session exported by one process so that another process can adopt it, such as the app starting the VPN tunnel.
///
/// Create one with `SubscriptionManager.makeSessionHandoff()`, send its `data`, and pass the value rebuilt with
/// `init?(data:)` to `SubscriptionManager.adoptSession(_:)` on the other side.
public struct SubscriptionSessionHandoff: Equatable {
    /// The encoded session, to send to the adopting process.
    public let data: Data
    let tokenContainer: TokenContainer

    /// Rebuilds a handoff from the data another process sent.
    /// - Parameter data: The `data` of a handoff made by `SubscriptionManager.makeSessionHandoff()`.
    /// - Returns: nil when the data doesn't describe a session.
    public init?(data: Data) {
        guard let tokenContainer = try? TokenContainer(with: data as NSData) else {
            return nil
        }
        self.data = data
        self.tokenContainer = tokenContainer
    }

    init(tokenContainer: TokenContainer) throws {
        self.data = try JSONEncoder().encode(tokenContainer)
        self.tokenContainer = tokenContainer
    }
}

/// Why `SubscriptionManager.makeSessionHandoff()` failed.
public enum SubscriptionSessionHandoffError: Error, Equatable {
    /// The session couldn't be exported. Nothing was handed off.
    /// - Parameter error: `noTokenAvailable` when the user is signed out, `tokenTemporarilyUnavailable` when the token
    ///   can't be read, refreshed or encoded right now.
    case exportFailed(SubscriptionTokenError)
    /// The session was exported, but refreshing this process's token afterwards failed.
    /// - Parameter error: The failure of that refresh.
    case branchFailed(SubscriptionTokenError)
}
