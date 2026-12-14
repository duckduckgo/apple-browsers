//
//  TunnelShutdownCoordinator.swift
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

import ConcurrencyExtensions
import Foundation
import os.log

/// Owns shutdown sequencing in the tunnel extension; the provider supplies the underlying tunnel operations.
@MainActor
final class TunnelShutdownCoordinator {
    enum OnDemandDisableOutcome: Equatable {
        case onDemandDisabled
        case onDemandDisableFailed
    }

    enum AuthNotification {
        case subscriptionExpired
        /// The tunnel couldn't start because no auth token is stored.
        case signedOut

        func present(with presenter: VPNNotificationsPresenting) {
            switch self {
            case .subscriptionExpired:
                presenter.showEntitlementNotification()
            case .signedOut:
                presenter.showSignedOutNotification()
            }
        }
    }

    private let defaults: UserDefaults
    private let startupGuard: VPNStartupGuard
    private let notificationsPresenter: VPNNotificationsPresenting
    private let onDemandController: OnDemandControlling
    private let cancelTunnel: @MainActor (Error) async -> Void
    private let hasStartedSuccessfully: @MainActor () -> Bool
    private let stopMonitors: @MainActor () async -> Void
    private let enterReasserting: @MainActor () -> Void
    private let waitForNotification: @MainActor () async throws -> Void

    init(defaults: UserDefaults,
         startupGuard: VPNStartupGuard,
         notificationsPresenter: VPNNotificationsPresenting,
         onDemandController: OnDemandControlling,
         cancelTunnel: @escaping @MainActor (Error) async -> Void,
         hasStartedSuccessfully: @escaping @MainActor () -> Bool,
         stopMonitors: @escaping @MainActor () async -> Void,
         enterReasserting: @escaping @MainActor () -> Void,
         waitForNotification: @escaping @MainActor () async throws -> Void = {
             try await Task.sleep(interval: .seconds(5))
         }) {
        self.defaults = defaults
        self.startupGuard = startupGuard
        self.notificationsPresenter = notificationsPresenter
        self.onDemandController = onDemandController
        self.cancelTunnel = cancelTunnel
        self.hasStartedSuccessfully = hasStartedSuccessfully
        self.stopMonitors = stopMonitors
        self.enterReasserting = enterReasserting
        self.waitForNotification = waitForNotification
    }

    /// Notifies the user, then disables on-demand before cancelling the tunnel with the original error.
    /// If disabling fails, applies the fallback without cancelling. Callers must not cancel again afterward.
    func shutdownRunningTunnel(dueTo error: Error, notification: AuthNotification) async {
        await presentNotification(notification)

        if await disableOnDemandOrApplyFallback(dueTo: error) == .onDemandDisabled {
            await cancelTunnel(error)
        }
    }

    /// Handles a start that will fail, without ever cancelling the tunnel, even after an earlier successful start.
    /// A notification includes the presentation delay; omitting it skips both notification and delay.
    /// The caller uses the outcome to decide startup backoff and completes the failed start with its original error.
    func handleFailedStart(dueTo error: Error, notification: AuthNotification? = nil) async -> OnDemandDisableOutcome {
        if let notification {
            await presentNotification(notification)
        }

        return await disableOnDemandOrApplyFallback(dueTo: error)
    }

    private func presentNotification(_ notification: AuthNotification) async {
        if notification == .subscriptionExpired {
            defaults.enableEntitlementMessaging() // Show an alert and notification in the main app
        }

        notification.present(with: notificationsPresenter)

        // Give the notification a chance to show up; a cancelled wait still proceeds to shutdown handling.
        try? await waitForNotification()
    }

    /// Failure always persists the automatic-start block before stopping monitors and entering reasserting.
    /// Monitor and reasserting actions apply only if the tunnel has previously started successfully.
    private func disableOnDemandOrApplyFallback(dueTo error: Error) async -> OnDemandDisableOutcome {
        Logger.networkProtection.log("Shutting down due to: \(error.localizedDescription, privacy: .public)")

        do {
            try await onDemandController.disableOnDemandIfSupportedByOS()

            return .onDemandDisabled
        } catch {
            Logger.networkProtection.debug("Shutdown cancelled, probably because the OS does not support disabling on-demand: \(error.localizedDescription, privacy: .public)")

            // Subscription recovery must not undo this guard if the extension process restarts.
            startupGuard.blockStartup()

            if hasStartedSuccessfully() {
                // We don't want to be firing monitoring pixels for failures from this point onward...
                await stopMonitors()

                // Let the user know something is wrong so they can manually stop the VPN.
                enterReasserting()
            }

            return .onDemandDisableFailed
        }
    }
}
