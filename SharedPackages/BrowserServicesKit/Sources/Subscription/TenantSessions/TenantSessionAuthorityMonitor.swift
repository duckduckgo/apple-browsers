//
//  TenantSessionAuthorityMonitor.swift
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

import Combine
import Foundation
import Networking
import os.log

/// Re-reads a tenant's token container each time the main app posts `.authorityChanged`, and reports when the tenant has no session left.
///
/// Observes for its whole lifetime. Signals are ignored unless tenants keep their own token container.
public final class TenantSessionAuthorityMonitor {

    private let state: TenantSessionState
    private let getTokenContainer: @Sendable (AuthTokensCachePolicy) async throws -> TokenContainer
    private let onSessionMissing: @Sendable () async -> Void
    private var observation: AnyCancellable?

    /// - Parameters:
    ///   - state: The tenant session state in the subscription app-group `UserDefaults`.
    ///   - signaling: Delivers `.authorityChanged`.
    ///   - getTokenContainer: Reads the tenant's token container with the given policy, for example `SubscriptionManager.getTokenContainer(policy:)`.
    ///   - onSessionMissing: Called when the read finds no token container.
    public init(state: TenantSessionState,
                signaling: any TenantSessionSignaling,
                getTokenContainer: @escaping @Sendable (AuthTokensCachePolicy) async throws -> TokenContainer,
                onSessionMissing: @escaping @Sendable () async -> Void) {
        self.state = state
        self.getTokenContainer = getTokenContainer
        self.onSessionMissing = onSessionMissing
        observation = signaling.observe(.authorityChanged) { [weak self] in
            Task { await self?.checkSession() }
        }
    }

    /// In `.owned` mode, reads the token container with the `.local` policy and calls `onSessionMissing` when there is none.
    /// Other read errors are logged and ignored.
    func checkSession() async {
        guard state.mode == .owned else { return }

        do {
            _ = try await getTokenContainer(.local)
        } catch SubscriptionManagerError.noTokenAvailable, OAuthClientError.missingTokenContainer {
            Logger.subscriptionTokensManagement.log("Tenant session missing after an authority change")
            await onSessionMissing()
        } catch {
            Logger.subscriptionTokensManagement.log("Tenant session check after an authority change failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
