//
//  TenantTunnelSessionRecord.swift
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

/// What a tenant that mints the token session of its tunnel remembers about that session: the account it was minted for, and
/// whether the tunnel's next start must delete it.
///
/// Values are kept in memory and in `UserDefaults`, so they survive a relaunch of the tenant.
public final class TenantTunnelSessionRecord: @unchecked Sendable {

    private enum Keys {
        static let lastMintedExternalID = "com.duckduckgo.subscription.tunnelSession.lastMintedExternalID"
        static let isResetPending = "com.duckduckgo.subscription.tunnelSession.isResetPending"
    }

    private let userDefaults: UserDefaults
    private let lock = NSLock()
    private var cachedLastMintedExternalID: String?
    private var cachedIsResetPending: Bool

    /// - Parameter userDefaults: The tenant's own `UserDefaults`.
    public init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
        cachedLastMintedExternalID = userDefaults.string(forKey: Keys.lastMintedExternalID)
        cachedIsResetPending = userDefaults.bool(forKey: Keys.isResetPending)
    }

    /// The account of the token session last minted for the tunnel, or nil when none was recorded.
    public var lastMintedExternalID: String? {
        lock.withLock { cachedLastMintedExternalID }
    }

    /// Whether the tunnel's next start must delete the tunnel's token session.
    public var isResetPending: Bool {
        lock.withLock { cachedIsResetPending }
    }

    /// Records the token session minted for the tunnel, which replaces the tunnel's previous session, so no reset is pending anymore.
    /// - Parameter container: The token container sent to the tunnel.
    public func recordMinted(_ container: TokenContainer) {
        let externalID = container.decodedAccessToken.externalID
        lock.withLock {
            cachedLastMintedExternalID = externalID
            cachedIsResetPending = false
        }
        userDefaults.set(externalID, forKey: Keys.lastMintedExternalID)
        userDefaults.set(false, forKey: Keys.isResetPending)
    }

    /// Records that the tunnel's next start must delete the tunnel's token session.
    public func requestReset() {
        lock.withLock { cachedIsResetPending = true }
        userDefaults.set(true, forKey: Keys.isResetPending)
    }

    /// Records that a start asked the tunnel to delete its token session, so the tunnel holds no session.
    public func didSendReset() {
        lock.withLock {
            cachedLastMintedExternalID = nil
            cachedIsResetPending = false
        }
        userDefaults.removeObject(forKey: Keys.lastMintedExternalID)
        userDefaults.set(false, forKey: Keys.isResetPending)
    }

    /// Whether the tunnel must be restarted after the tenant adopted a token session, so the tunnel gets a session for the adopted account.
    /// - Parameters:
    ///   - adoptedExternalID: The account of the adopted token session, or nil when unknown.
    ///   - isTunnelConnected: Whether the tunnel is connected.
    /// - Returns: `true` when the tunnel is connected and the adopted account differs from the recorded one. `false` when either account
    ///   is unknown.
    public func shouldRestartTunnel(adoptedExternalID: String?, isTunnelConnected: Bool) -> Bool {
        guard isTunnelConnected, let adoptedExternalID, let lastMintedExternalID else {
            return false
        }
        return adoptedExternalID != lastMintedExternalID
    }
}
