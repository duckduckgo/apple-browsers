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
    /// The owned token container was deleted because it was issued before the last sign-out.
    case droppedForSignOut
    /// The owned token container was deleted because it belongs to another account than the main app's.
    case droppedForAnotherAccount
    /// The tenant started waiting for a token container from the main app.
    case needsSessionSet
    /// The tenant stopped waiting for a token container from the main app.
    case needsSessionCleared
    /// The owned token container was deleted because tenants share the main app's token container again.
    case revertedToShared
}

/// The token storage of a tenant process.
///
/// In `.shared` mode it reads and writes the main app's token container. In `.owned` mode it adopts the container the main app
/// leaves in the tenant's inbox, keeps it in the tenant's owned item, and falls back to the main app's container until one arrives.
public final class TenantTokenStorage: AuthTokenStoring {

    private let tenant: SubscriptionTenant
    private let owned: any AuthTokenStoring
    private let inbox: any AuthTokenStoring
    private let shared: any AuthTokenStoring
    private let state: TenantSessionState
    private let eventMapping: EventMapping<TenantSessionEvent>?

    /// - Parameters:
    ///   - tenant: The tenant this storage belongs to.
    ///   - owned: The tenant's own token container item. Only this tenant writes it.
    ///   - inbox: The item the main app uses to hand the tenant a token container. This storage only deletes it.
    ///   - shared: The main app's token container item.
    ///   - state: The tenant session state in the subscription app-group `UserDefaults`.
    ///   - eventMapping: Receives the events this storage reports.
    public init(tenant: SubscriptionTenant,
                owned: any AuthTokenStoring,
                inbox: any AuthTokenStoring,
                shared: any AuthTokenStoring,
                state: TenantSessionState,
                eventMapping: EventMapping<TenantSessionEvent>?) {
        self.tenant = tenant
        self.owned = owned
        self.inbox = inbox
        self.shared = shared
        self.state = state
        self.eventMapping = eventMapping
    }

    /// Returns the token container the tenant should use. Read errors from the storages holding the served session are rethrown
    /// unchanged; in `.shared` mode, errors from the owned item are logged and ignored.
    public func getTokenContainer() throws -> TokenContainer? {
        switch state.mode {
        case .shared:
            deleteOwnedContainerIfPresent()
            return try shared.getTokenContainer()
        case .owned:
            try adoptInboxIfAvailable()
            if let ownedContainer = try owned.getTokenContainer() {
                guard let staleReason = state.isStale(ownedContainer) else {
                    return ownedContainer
                }
                try owned.saveTokenContainer(nil)
                Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) dropped its owned token container: \(String(describing: staleReason), privacy: .public)")
                updateNeedsSession(true)
                switch staleReason {
                case .predatesSignOut: eventMapping?.fire(.droppedForSignOut)
                case .anotherAccount: eventMapping?.fire(.droppedForAnotherAccount)
                }
                return nil
            }
            updateNeedsSession(true)
            return try shared.getTokenContainer()
        }
    }

    /// Saves `tokenContainer` where the tenant's current session lives. Saving nil in `.owned` mode never deletes the main app's
    /// token container.
    public func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        switch state.mode {
        case .shared:
            try shared.saveTokenContainer(tokenContainer)
        case .owned:
            if try owned.getTokenContainer() != nil {
                try owned.saveTokenContainer(tokenContainer)
                if tokenContainer == nil {
                    updateNeedsSession(true)
                }
            } else if let tokenContainer {
                try shared.saveTokenContainer(tokenContainer)
            } else {
                Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) ignored a request to delete the main app's token container")
                updateNeedsSession(true)
            }
        }
    }

    private func deleteOwnedContainerIfPresent() {
        let ownedContainer: TokenContainer?
        do {
            ownedContainer = try owned.getTokenContainer()
        } catch {
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) could not read its owned token container: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard ownedContainer != nil else {
            return
        }
        do {
            try owned.saveTokenContainer(nil)
        } catch {
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) could not delete its owned token container: \(error.localizedDescription, privacy: .public)")
            return
        }
        Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) deleted its owned token container, tenants share the main app's again")
        eventMapping?.fire(.revertedToShared)
    }

    private func adoptInboxIfAvailable() throws {
        guard let inboxContainer = try inbox.getTokenContainer() else {
            return
        }
        if let staleReason = state.isStale(inboxContainer) {
            try deleteInbox(ifItHolds: inboxContainer)
            Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) discarded its inbox token container: \(String(describing: staleReason), privacy: .public)")
            return
        }
        try owned.saveTokenContainer(inboxContainer)
        try deleteInbox(ifItHolds: inboxContainer)
        Logger.subscriptionTokensManagement.log("Tenant \(self.tenant.rawValue, privacy: .public) adopted its inbox token container")
        updateNeedsSession(false)
        eventMapping?.fire(.adoptedFromInbox)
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
    }
}
