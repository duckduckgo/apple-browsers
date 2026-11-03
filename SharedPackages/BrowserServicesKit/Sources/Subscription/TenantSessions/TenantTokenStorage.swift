//
//  TenantTokenStorage.swift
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
import Foundation
import Networking
import os.log

/// Events reported by `TenantTokenStorage`.
public enum TenantSessionEvent: Equatable {
    /// The tenant moved the token container the main app left in its inbox to its owned item.
    case adoptedFromInbox
    /// The owned token container was deleted because it was issued or stored before the last sign-out.
    case droppedForSignOut
    /// The owned token container was deleted because it belongs to another account than the main app's.
    case droppedForAnotherAccount
    /// The tenant started waiting for a token container from the main app.
    case needsSessionSet
    /// The tenant stopped waiting for a token container from the main app.
    case needsSessionCleared
    /// The tenant cleared its own session state because tenants share the main app's token container again.
    case revertedToShared
}

/// The token storage of a tenant process.
///
/// `reconcile()` decides which stored session is served, and is the only place that adopts the inbox, drops stale containers or
/// reverts to the shared session. `getTokenContainer()` reads the served session and `saveTokenContainer(_:)` writes it.
///
/// In `.shared` mode the main app's token container is served. In `.owned` mode the tenant's owned container is served; before
/// the tenant's first adoption, a missing owned container falls back to the main app's container, and after it, no session is served.
///
/// `getTokenContainer()` can be called from any thread.
public final class TenantTokenStorage: TokenStorageReconciling {

    private enum Source {
        /// The main app's token container, in `.shared` mode.
        case shared
        /// The tenant's owned token container.
        case owned
        /// The main app's token container, served in `.owned` mode until the tenant's first adoption.
        case sharedFallback
        /// No session.
        case none
    }

    private let tenant: SubscriptionTenant
    private let owned: any AuthTokenStoring
    private let inbox: any AuthTokenStoring
    private let shared: any AuthTokenStoring
    private let state: TenantSessionState
    private let eventMapping: EventMapping<TenantSessionEvent>?
    private let signaling: (any TenantSessionSignaling)?

    private let lock = NSLock()
    private var cachedSource: Source?
    private var sharedCleanupPending = true

    /// - Parameters:
    ///   - tenant: The tenant this storage belongs to.
    ///   - owned: The tenant's own token container item. Only this tenant writes it.
    ///   - inbox: The item the main app uses to hand the tenant a token container. This storage only deletes it.
    ///   - shared: The main app's token container item.
    ///   - state: The tenant session state, in the `UserDefaults` shared with the tenants.
    ///   - eventMapping: Receives the events this storage reports.
    ///   - signaling: Used to post `.tenantNeedsSession` when the tenant starts waiting for a token container. Defaults to none.
    public init(tenant: SubscriptionTenant,
                owned: any AuthTokenStoring,
                inbox: any AuthTokenStoring,
                shared: any AuthTokenStoring,
                state: TenantSessionState,
                eventMapping: EventMapping<TenantSessionEvent>?,
                signaling: (any TenantSessionSignaling)? = nil) {
        self.tenant = tenant
        self.owned = owned
        self.inbox = inbox
        self.shared = shared
        self.state = state
        self.eventMapping = eventMapping
        self.signaling = signaling
    }

    /// Updates which stored session is served.
    ///
    /// In `.shared` mode, deletes the owned container and the inbox and clears the tenant's session state, logging and ignoring errors.
    /// In `.owned` mode, adopts a valid inbox container, deletes stale inbox and owned containers, and records whether the tenant needs
    /// a session.
    /// - Throws: The read or write error of the owned item or the inbox, in `.owned` mode.
    public func reconcile() throws {
        switch state.mode {
        case .shared:
            revertToSharedIfNeeded()
            setCachedSource(.shared)
        case .owned:
            lock.withLock { sharedCleanupPending = true }
            setCachedSource(try reconcileOwnedMode())
        }
    }

    /// Returns the served session's token container. Read errors are rethrown unchanged.
    public func getTokenContainer() throws -> TokenContainer? {
        switch try currentSource() {
        case .shared, .sharedFallback:
            return try shared.getTokenContainer()
        case .owned:
            return try owned.getTokenContainer()
        case .none:
            return nil
        }
    }

    /// Writes `tokenContainer` to the served session's item.
    ///
    /// Saving nil while the owned container is served deletes it and serves no session. Saving nil while the main app's container is
    /// served as a fallback leaves it in place. Saving a container while no session is served writes the owned item and serves it.
    public func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        switch try currentSource() {
        case .shared:
            try shared.saveTokenContainer(tokenContainer)
        case .sharedFallback:
            if let tokenContainer {
                try shared.saveTokenContainer(tokenContainer)
            } else {
                Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) ignored a request to delete the main app's token container")
                updateNeedsSession(true)
            }
        case .owned:
            if let tokenContainer {
                try owned.saveTokenContainer(tokenContainer)
            } else {
                updateNeedsSession(true)
                try owned.saveTokenContainer(nil)
                setCachedSource(Source.none)
            }
        case .none:
            if let tokenContainer {
                try owned.saveTokenContainer(tokenContainer)
                recordAdoption()
                updateNeedsSession(false)
                setCachedSource(.owned)
            } else {
                updateNeedsSession(true)
            }
        }
    }

    // MARK: - Private

    /// Returns the cached source, or computes it and caches it unless `reconcile()` or a save cached one meanwhile.
    private func currentSource() throws -> Source {
        if let cachedSource = lock.withLock({ cachedSource }) {
            return cachedSource
        }
        let source: Source
        switch state.mode {
        case .shared:
            source = .shared
        case .owned:
            if let ownedContainer = try owned.getTokenContainer(), staleReason(ofOwned: ownedContainer) == nil {
                source = .owned
            } else {
                source = state.hasAdopted(tenant) ? .none : .sharedFallback
            }
        }
        return lock.withLock {
            if let cachedSource {
                return cachedSource
            }
            cachedSource = source
            return source
        }
    }

    private func setCachedSource(_ source: Source) {
        lock.withLock { cachedSource = source }
    }

    private func reconcileOwnedMode() throws -> Source {
        if let inboxContainer = try inbox.getTokenContainer() {
            if let staleReason = state.isStale(inboxContainer) {
                try deleteInbox(ifItHolds: inboxContainer)
                Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) discarded its inbox token container: \(String(describing: staleReason), privacy: .public)")
            } else {
                try owned.saveTokenContainer(inboxContainer)
                try deleteInbox(ifItHolds: inboxContainer)
                recordAdoption()
                Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) adopted its inbox token container")
                updateNeedsSession(false)
                eventMapping?.fire(.adoptedFromInbox)
                return .owned
            }
        }

        if let ownedContainer = try owned.getTokenContainer() {
            guard let staleReason = staleReason(ofOwned: ownedContainer) else {
                return .owned
            }
            updateNeedsSession(true)
            try owned.saveTokenContainer(nil)
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) dropped its owned token container: \(String(describing: staleReason), privacy: .public)")
            switch staleReason {
            case .predatesSignOut: eventMapping?.fire(.droppedForSignOut)
            case .anotherAccount: eventMapping?.fire(.droppedForAnotherAccount)
            }
        }

        updateNeedsSession(true)
        return state.hasAdopted(tenant) ? .none : .sharedFallback
    }

    /// Whether the owned container must not be used: it fails `TenantSessionState.isStale(_:)`, or it was stored before the main
    /// app's last sign-out.
    private func staleReason(ofOwned container: TokenContainer) -> TenantSessionState.StaleReason? {
        if let staleReason = state.isStale(container) {
            return staleReason
        }
        return state.adoptedEpoch(tenant) < state.signOutEpoch ? .predatesSignOut : nil
    }

    private func recordAdoption() {
        state.setAdoptedEpoch(state.signOutEpoch, for: tenant)
        state.setHasAdopted(true, for: tenant)
    }

    private enum CleanupOutcome {
        case nothingToDelete, deleted, failed
    }

    private func revertToSharedIfNeeded() {
        guard lock.withLock({ cachedSource != .shared || sharedCleanupPending }) else {
            return
        }
        let outcomes = [bestEffortDelete(owned, name: "owned"), bestEffortDelete(inbox, name: "inbox")]
        var reverted = outcomes.contains(.deleted)
        if state.hasAdopted(tenant) {
            state.setHasAdopted(false, for: tenant)
            reverted = true
        }
        if state.needsSession(tenant) {
            updateNeedsSession(false)
            reverted = true
        }
        lock.withLock { sharedCleanupPending = outcomes.contains(.failed) }
        if reverted {
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) reverted to the main app's token container")
            eventMapping?.fire(.revertedToShared)
        }
    }

    private func bestEffortDelete(_ storage: any AuthTokenStoring, name: String) -> CleanupOutcome {
        do {
            guard let container = try storage.getTokenContainer() else {
                return .nothingToDelete
            }
            guard try storage.getTokenContainer()?.refreshToken == container.refreshToken else {
                return .nothingToDelete
            }
            try storage.saveTokenContainer(nil)
            return .deleted
        } catch {
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) could not clean up its \(name, privacy: .public) token container: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    private func deleteInbox(ifItHolds container: TokenContainer) throws {
        guard try inbox.getTokenContainer()?.refreshToken == container.refreshToken else {
            return
        }
        try inbox.saveTokenContainer(nil)
    }

    private func updateNeedsSession(_ value: Bool) {
        guard state.needsSession(tenant) != value else {
            return
        }
        state.setNeedsSession(value, for: tenant)
        eventMapping?.fire(value ? .needsSessionSet : .needsSessionCleared)
        if value {
            signaling?.post(.tenantNeedsSession)
        }
    }
}
