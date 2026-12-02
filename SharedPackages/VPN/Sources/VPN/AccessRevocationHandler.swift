//
//  AccessRevocationHandler.swift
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

/// Coordinates access-revocation messaging and shutdown decisions; callers retain tunnel cancellation.
@MainActor
final class AccessRevocationHandler {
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
    private let hasStartedSuccessfully: @MainActor () -> Bool
    private let stopMonitors: @MainActor () async -> Void
    private let enterReasserting: @MainActor () -> Void
    private let waitForNotification: @MainActor () async throws -> Void

    init(defaults: UserDefaults,
         startupGuard: VPNStartupGuard,
         notificationsPresenter: VPNNotificationsPresenting,
         onDemandController: OnDemandControlling,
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
        self.hasStartedSuccessfully = hasStartedSuccessfully
        self.stopMonitors = stopMonitors
        self.enterReasserting = enterReasserting
        self.waitForNotification = waitForNotification
    }

    /// Returns whether on-demand was disabled successfully; the caller decides whether to cancel the tunnel.
    func handleAccessRevoked(dueTo error: Error, notification: AuthNotification) async -> Bool {
        if notification == .subscriptionExpired {
            defaults.enableEntitlementMessaging() // Show an alert and notification in the main app
        }

        notification.present(with: notificationsPresenter)

        // Give the notification a chance to show up, even if the wait is cancelled.
        try? await waitForNotification()

        return await shutdown(dueTo: error)
    }

    /// Disables on-demand without presenting a notification or cancelling the tunnel.
    /// Returns false after blocking automatic startup if disabling on-demand fails.
    func shutdown(dueTo error: Error) async -> Bool {
        Logger.networkProtection.log("Shutting down due to: \(error.localizedDescription, privacy: .public)")

        do {
            try await onDemandController.disableOnDemandIfSupportedByOS()

            return true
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

            return false
        }
    }
}
