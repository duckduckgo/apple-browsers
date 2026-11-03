//
//  TenantSessionState.swift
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

/// How tenants obtain their token session.
public enum TenantSessionMode: String {
    /// Tenants read the main app's token container.
    case shared
    /// Tenants keep their own token container.
    case owned
}

/// Tenant session state kept in `UserDefaults` shared by the main app and the tenants: the subscription app group on macOS,
/// the VPN app group on iOS.
public final class TenantSessionState: @unchecked Sendable {

    /// Why a token container must not be used.
    public enum StaleReason: Equatable {
        /// Its refresh token was issued at or before the last sign-out cut-off.
        case predatesSignOut
        /// It belongs to another account than the one the main app is signed in to.
        case anotherAccount
    }

    private enum Keys {
        static let mode = "com.duckduckgo.subscription.tenantSessionMode"
        static let accountExternalID = "com.duckduckgo.subscription.accountExternalID"
        static let signOutEpoch = "com.duckduckgo.subscription.signOutEpoch"

        static func needsSession(_ tenant: SubscriptionTenant) -> String {
            "com.duckduckgo.subscription.\(tenant.rawValue).needsSession"
        }

        static func hasAdopted(_ tenant: SubscriptionTenant) -> String {
            "com.duckduckgo.subscription.\(tenant.rawValue).hasAdopted"
        }

        static func adoptedEpoch(_ tenant: SubscriptionTenant) -> String {
            "com.duckduckgo.subscription.\(tenant.rawValue).adoptedEpoch"
        }
    }

    private let userDefaults: UserDefaults

    /// - Parameter userDefaults: The `UserDefaults` shared by the main app and the tenants.
    public init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    /// How tenants obtain their token session. `.shared` when unset. Written by the main app only.
    public var mode: TenantSessionMode {
        get { userDefaults.string(forKey: Keys.mode).flatMap(TenantSessionMode.init(rawValue:)) ?? .shared }
        set { userDefaults.set(newValue.rawValue, forKey: Keys.mode) }
    }

    /// The external ID of the account the main app is signed in to, or nil when not recorded. Written by the main app only.
    public var accountExternalID: String? {
        get { userDefaults.string(forKey: Keys.accountExternalID) }
        set { userDefaults.set(newValue, forKey: Keys.accountExternalID) }
    }

    /// The cut-off recorded at the last sign-out, or nil when none was recorded.
    public var signOutCutoff: Date? {
        userDefaults.object(forKey: SubscriptionSharedDefaultsKeys.signOutCutoff) as? Date
    }

    /// Stores `cutoff` as `signOutCutoff` in this state's `UserDefaults`. Used by the main app only, to copy the cut-off its
    /// token backup recorded. When both use the same `UserDefaults`, this rewrites the same value.
    /// - Parameter cutoff: The cut-off recorded at the last sign-out, or nil to remove it.
    public func publishSignOutCutoff(_ cutoff: Date?) {
        userDefaults.set(cutoff, forKey: SubscriptionSharedDefaultsKeys.signOutCutoff)
    }

    /// How many times the main app removed its token session. 0 when never recorded.
    public var signOutEpoch: Int {
        userDefaults.integer(forKey: Keys.signOutEpoch)
    }

    /// Adds 1 to `signOutEpoch`. Used by the main app only, when it removes its token session.
    public func incrementSignOutEpoch() {
        userDefaults.set(signOutEpoch + 1, forKey: Keys.signOutEpoch)
    }

    /// The `signOutEpoch` recorded when `tenant` last stored a token container from the main app. 0 when never recorded.
    public func adoptedEpoch(_ tenant: SubscriptionTenant) -> Int {
        userDefaults.integer(forKey: Keys.adoptedEpoch(tenant))
    }

    /// Records the `signOutEpoch` at which `tenant` stored its token container. Written by the tenant.
    /// - Parameters:
    ///   - epoch: The `signOutEpoch` when the tenant stored its token container.
    ///   - tenant: The tenant the epoch belongs to.
    public func setAdoptedEpoch(_ epoch: Int, for tenant: SubscriptionTenant) {
        userDefaults.set(epoch, forKey: Keys.adoptedEpoch(tenant))
    }

    /// Whether `tenant` is waiting for a token container from the main app.
    public func needsSession(_ tenant: SubscriptionTenant) -> Bool {
        userDefaults.bool(forKey: Keys.needsSession(tenant))
    }

    /// Records whether `tenant` is waiting for a token container from the main app. Written by the tenant.
    /// - Parameters:
    ///   - value: Whether the tenant needs a session.
    ///   - tenant: The tenant the flag belongs to.
    public func setNeedsSession(_ value: Bool, for tenant: SubscriptionTenant) {
        userDefaults.set(value, forKey: Keys.needsSession(tenant))
    }

    /// Whether `tenant` has adopted a token container from its inbox since tenants last shared the main app's token container.
    public func hasAdopted(_ tenant: SubscriptionTenant) -> Bool {
        userDefaults.bool(forKey: Keys.hasAdopted(tenant))
    }

    /// Records whether `tenant` has adopted a token container from its inbox. Written by the tenant.
    /// - Parameters:
    ///   - value: Whether the tenant has adopted a token container.
    ///   - tenant: The tenant the flag belongs to.
    public func setHasAdopted(_ value: Bool, for tenant: SubscriptionTenant) {
        userDefaults.set(value, forKey: Keys.hasAdopted(tenant))
    }

    /// Records the account of the main app's new current token container as `accountExternalID`, increments `signOutEpoch` when
    /// the container was removed, then posts `.authorityChanged`. Used by the main app when its token session changes.
    /// - Parameters:
    ///   - container: The main app's new current token container, or nil when it was removed.
    ///   - signaling: Used to post `.authorityChanged`.
    public func mainAppSessionDidChange(to container: TokenContainer?, signaling: TenantSessionSignaling) {
        accountExternalID = container?.decodedAccessToken.externalID
        if container == nil {
            incrementSignOutEpoch()
        }
        signaling.post(.authorityChanged)
    }

    /// Whether `container` must not be used.
    /// - Parameter container: The token container to check.
    /// - Returns: `.predatesSignOut` when its refresh token was issued at or before `signOutCutoff`, `.anotherAccount` when
    ///   `accountExternalID` is set and differs from the container's account, otherwise nil.
    public func isStale(_ container: TokenContainer) -> StaleReason? {
        if let signOutCutoff, container.decodedRefreshToken.issuedAtDate <= signOutCutoff {
            return .predatesSignOut
        }
        if let accountExternalID, accountExternalID != container.decodedAccessToken.externalID {
            return .anotherAccount
        }
        return nil
    }
}
