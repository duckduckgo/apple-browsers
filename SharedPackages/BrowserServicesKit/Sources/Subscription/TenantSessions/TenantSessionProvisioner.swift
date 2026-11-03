//
//  TenantSessionProvisioner.swift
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
import Common
import Foundation
import Networking
import os.log

public enum TenantSessionProvisionerEvent {
    /// Why a tenant that needs a token container was not given one.
    public enum SkipReason: Equatable {
        /// Its inbox still holds a token container.
        case inboxNotEmpty
        /// Its inbox or owned item could not be read.
        case readFailed
    }

    /// New token containers were written to the inboxes of `tenants`.
    case provisioned(tenants: [SubscriptionTenant])
    /// Minting `requested` token containers failed, so no inbox was written.
    case mintFailed(requested: Int, error: Error)
    /// A tenant that needs a token container was not given one this time.
    case skipped(SubscriptionTenant, reason: SkipReason)
}

public enum TenantSessionProvisionerError: Error {
    /// The minter returned another number of token containers than requested.
    case unexpectedSessionCount(requested: Int, received: Int)
}

/// Gives each tenant in use its own token container, minted from the main app's session. Used by the main app only.
public actor TenantSessionProvisioner {

    private let minter: TenantSessionMinting
    private let mainAppStorage: any AuthTokenStoring
    private let state: TenantSessionState
    private let signaling: TenantSessionSignaling
    private let tenantsInUse: @Sendable () async -> [SubscriptionTenant]
    private let isEnabled: @Sendable () -> Bool
    private let inboxStorage: (SubscriptionTenant) -> any AuthTokenStoring
    private let ownedStorage: (SubscriptionTenant) -> any AuthTokenStoring
    private let eventMapping: EventMapping<TenantSessionProvisionerEvent>?

    private var ongoingProvisioning: Task<Void, Never>?
    private var isFollowUpPending = false

    /// - Parameters:
    ///   - minter: Mints the tenants' token containers.
    ///   - mainAppStorage: The main app's token container item. Only read.
    ///   - state: The tenant session state, in the `UserDefaults` shared with the tenants.
    ///   - signaling: Used to post `.authorityChanged`.
    ///   - tenantsInUse: Returns the tenants that are installed or enabled on this device.
    ///   - isEnabled: Whether tenants keep their own token container. When false, tenants share the main app's token container.
    ///   - inboxStorage: Returns a tenant's inbox. Only this provisioner writes it.
    ///   - ownedStorage: Returns a tenant's owned item. Only read.
    ///   - eventMapping: Receives the events this provisioner reports.
    public init(minter: TenantSessionMinting,
                mainAppStorage: any AuthTokenStoring,
                state: TenantSessionState,
                signaling: TenantSessionSignaling,
                tenantsInUse: @escaping @Sendable () async -> [SubscriptionTenant],
                isEnabled: @escaping @Sendable () -> Bool,
                inboxStorage: @escaping (SubscriptionTenant) -> any AuthTokenStoring,
                ownedStorage: @escaping (SubscriptionTenant) -> any AuthTokenStoring,
                eventMapping: EventMapping<TenantSessionProvisionerEvent>?) {
        self.minter = minter
        self.mainAppStorage = mainAppStorage
        self.state = state
        self.signaling = signaling
        self.tenantsInUse = tenantsInUse
        self.isEnabled = isEnabled
        self.inboxStorage = inboxStorage
        self.ownedStorage = ownedStorage
        self.eventMapping = eventMapping
    }

    /// Updates the tenant session mode and gives a token container to each tenant in use that needs one.
    ///
    /// First records the account of the main app's token container as `TenantSessionState.accountExternalID` when none is recorded.
    /// When disabled, sets the mode to `.shared`. When enabled, sets the mode to `.owned`, then mints one token container for each tenant
    /// in use whose inbox is empty and that either needs a session or has no owned token container, in a single mint, and writes each
    /// to its tenant's inbox. A tenant whose inbox or owned item can't be read is skipped. When the mint fails, no inbox is written.
    /// Posts `.authorityChanged` once, after the inbox writes, when the mode changed or an inbox was written.
    /// A call made while another is running waits for it and returns, and one more run starts once it ends. Calls made during the same run
    /// queue a single follow-up run, which they don't wait for.
    public func provisionIfNeeded() async {
        if let ongoingProvisioning {
            isFollowUpPending = true
            await ongoingProvisioning.value
            return
        }
        await startProvisioning().value
    }

    /// Calls `provisionIfNeeded()` each time a tenant posts `.tenantNeedsSession`.
    /// - Parameter signaling: Used to observe `.tenantNeedsSession`.
    /// - Returns: A cancellable that stops the observation when cancelled or deallocated.
    public nonisolated func provisionOnTenantNeedsSession(observing signaling: TenantSessionSignaling) -> AnyCancellable {
        signaling.observe(.tenantNeedsSession) { [weak self] in
            Task {
                await self?.provisionIfNeeded()
            }
        }
    }

    /// Calls `provisionIfNeeded()` in a detached task each time `publisher` emits a value, without waiting for it.
    /// - Parameter publisher: Emits when tenants may need a token container, for example when a tenant is installed or enabled.
    /// - Returns: A cancellable that stops the observation when cancelled or deallocated.
    public nonisolated func provisionOnEachValue<P: Publisher>(of publisher: P) -> AnyCancellable where P.Failure == Never {
        publisher.sink { [weak self] _ in
            Task.detached {
                await self?.provisionIfNeeded()
            }
        }
    }

    // MARK: - Private

    private func startProvisioning() -> Task<Void, Never> {
        let task = Task {
            await provision()
            finishProvisioning()
        }
        ongoingProvisioning = task
        return task
    }

    private func finishProvisioning() {
        ongoingProvisioning = nil
        guard isFollowUpPending else {
            return
        }
        isFollowUpPending = false
        _ = startProvisioning()
    }

    private func provision() async {
        seedAccountMarkerIfNeeded()
        let mode: TenantSessionMode = isEnabled() ? .owned : .shared
        let modeChanged = state.mode != mode
        if modeChanged {
            state.mode = mode
            Logger.subscriptionTokensManagement.log("Tenant session mode set to \(mode.rawValue, privacy: .public)")
        }
        defer {
            if modeChanged {
                signaling.post(.authorityChanged)
            }
        }
        guard mode == .owned else {
            return
        }

        let needing = await tenantsNeedingSession()
        guard !needing.isEmpty else {
            return
        }

        let sessions: [TokenContainer]
        do {
            sessions = try await minter.mintTenantSessions(count: needing.count)
            guard sessions.count == needing.count else {
                throw TenantSessionProvisionerError.unexpectedSessionCount(requested: needing.count, received: sessions.count)
            }
        } catch {
            Logger.subscriptionTokensManagement.error("Failed to mint \(needing.count, privacy: .public) tenant sessions: \(String(describing: error), privacy: .public)")
            eventMapping?.fire(.mintFailed(requested: needing.count, error: error))
            return
        }

        var provisioned: [SubscriptionTenant] = []
        for (tenant, session) in zip(needing, sessions) where writeInbox(of: tenant, with: session) {
            provisioned.append(tenant)
        }
        guard !provisioned.isEmpty else {
            return
        }
        Logger.subscriptionTokensManagement.log("Provisioned tenant sessions: \(provisioned.map(\.rawValue), privacy: .public)")
        eventMapping?.fire(.provisioned(tenants: provisioned))
        if !modeChanged {
            signaling.post(.authorityChanged)
        }
    }

    private func seedAccountMarkerIfNeeded() {
        guard state.accountExternalID == nil else {
            return
        }
        do {
            guard let externalID = try mainAppStorage.getTokenContainer()?.decodedAccessToken.externalID else {
                return
            }
            state.accountExternalID = externalID
            Logger.subscriptionTokensManagement.log("Recorded the main app's account for tenant sessions")
        } catch {
            Logger.subscriptionTokensManagement.error("Failed to read the main app's token container: \(String(describing: error), privacy: .public)")
        }
    }

    private func tenantsNeedingSession() async -> [SubscriptionTenant] {
        var needing: [SubscriptionTenant] = []
        for tenant in await tenantsInUse() where !needing.contains(tenant) {
            do {
                guard try state.needsSession(tenant) || ownedStorage(tenant).getTokenContainer() == nil else {
                    continue
                }
                guard try inboxStorage(tenant).getTokenContainer() == nil else {
                    Logger.subscriptionTokensManagement.log("Tenant \(tenant.rawValue, privacy: .public) still has a token container in its inbox")
                    eventMapping?.fire(.skipped(tenant, reason: .inboxNotEmpty))
                    continue
                }
                needing.append(tenant)
            } catch {
                Logger.subscriptionTokensManagement.error("Failed to read the token containers of tenant \(tenant.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
                eventMapping?.fire(.skipped(tenant, reason: .readFailed))
            }
        }
        return needing
    }

    /// Writes `session` to `tenant`'s inbox if the inbox is still empty.
    /// - Returns: Whether `session` was written.
    private func writeInbox(of tenant: SubscriptionTenant, with session: TokenContainer) -> Bool {
        let inbox = inboxStorage(tenant)
        let isEmpty: Bool
        do {
            isEmpty = try inbox.getTokenContainer() == nil
        } catch {
            Logger.subscriptionTokensManagement.error("Failed to read the inbox of tenant \(tenant.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            eventMapping?.fire(.skipped(tenant, reason: .readFailed))
            return false
        }
        guard isEmpty else {
            Logger.subscriptionTokensManagement.log("Tenant \(tenant.rawValue, privacy: .public) inbox was filled while minting, discarding its new session")
            eventMapping?.fire(.skipped(tenant, reason: .inboxNotEmpty))
            return false
        }
        do {
            try inbox.saveTokenContainer(session)
            return true
        } catch {
            Logger.subscriptionTokensManagement.error("Failed to write the inbox of tenant \(tenant.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }
}

/// Starts tenant provisioning when the main app stores a new token session. It is created before the provisioner, so the main app's
/// `sessionDidChange` closure can use it.
public final class TenantSessionProvisioningTrigger: @unchecked Sendable {

    private let lock = NSLock()
    private var storedProvisioner: TenantSessionProvisioner?

    public init() {}

    /// The provisioner to start. Nil until the main app creates it.
    public var provisioner: TenantSessionProvisioner? {
        get { lock.withLock { storedProvisioner } }
        set { lock.withLock { storedProvisioner = newValue } }
    }

    /// Starts `provisioner`'s `provisionIfNeeded()` in a detached task when `container` is not nil, without waiting for it.
    /// - Parameter container: The main app's new current token container, or nil when it was removed.
    /// - Returns: The started task, or nil when there is no container or no provisioner.
    @discardableResult
    public func mainAppSessionDidChange(to container: TokenContainer?) -> Task<Void, Never>? {
        guard container != nil, let provisioner else {
            return nil
        }
        return Task.detached {
            await provisioner.provisionIfNeeded()
        }
    }
}
