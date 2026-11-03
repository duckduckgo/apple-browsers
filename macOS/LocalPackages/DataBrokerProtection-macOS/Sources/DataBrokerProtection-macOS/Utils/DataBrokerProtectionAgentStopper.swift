//
//  DataBrokerProtectionAgentStopper.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import os.log
import Common
import FoundationExtensions
import Freemium
import DataBrokerProtectionCore

/// The outcome of validating the agent's run prerequisites.
enum DataBrokerProtectionAgentRunState: Equatable {
    /// The prerequisites are met, or could not be checked, and the agent keeps running.
    case running
    /// The user is signed in to the main app, but the agent has no token session yet. The agent keeps running without starting jobs.
    case pausedForTenantSession
    /// The prerequisites are not met and the agent was stopped.
    case stopped
}

protocol DataBrokerProtectionAgentStopper {
    /// Whether the agent is waiting for a token session from the main app, which is still signed in.
    var isTenantSessionPending: Bool { get }

    /// Validates if the user is an active freemium user, OR if they have profile data, is authenticated, and has valid entitlement. If any of these conditions are not met, the agent will be stopped.
    /// When the user is not authenticated but `isTenantSessionPending` is true, the agent is paused instead of stopped.
    /// - Returns: The resulting run state of the agent.
    @discardableResult
    func validateRunPrerequisitesAndStopAgentIfNecessary() async -> DataBrokerProtectionAgentRunState

    /// Monitors the entitlement package. If the entitlement check returns false, and the user is NOT an active freemium user, the agent will be stopped.
    /// This function ensures that the agent is stopped if the user's subscription has expired, even if the browser is not active. Regularly checking for entitlement is required since notifications are not posted to agents.
    func monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: TimeInterval)
}

struct DefaultDataBrokerProtectionAgentStopper: DataBrokerProtectionAgentStopper {
    private let dataManager: DataBrokerProtectionDataManaging
    private let entitlementMonitor: DataBrokerProtectionEntitlementMonitoring
    private let authenticationManager: DataBrokerProtectionAuthenticationManaging
    private let pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>
    private let stopAction: DataProtectionStopAction
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManager
    private let isTenantSessionPendingProvider: () -> Bool
    private let pauseStore: UserDefaults
    private let now: () -> Date

    /// How long the agent stays paused waiting for a tenant session before it stops.
    static let maximumTenantSessionPause: TimeInterval = .hours(72)
    static let tenantSessionPauseStartKey = "com.duckduckgo.dbp.agent.tenantSessionPauseStart"

    private enum TenantSessionPause {
        case notPaused
        case paused
        case expired
    }

    /// - Parameters:
    ///   - isTenantSessionPending: Whether the agent is waiting for a token session from the main app, which is still signed in.
    ///   - pauseStore: The agent's own `UserDefaults`, where the start of the current pause is recorded.
    ///   - now: Returns the current date.
    init(dataManager: DataBrokerProtectionDataManaging,
         entitlementMonitor: DataBrokerProtectionEntitlementMonitoring,
         authenticationManager: DataBrokerProtectionAuthenticationManaging,
         pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>,
         stopAction: DataProtectionStopAction = DefaultDataProtectionStopAction(),
         freemiumDBPUserStateManager: FreemiumDBPUserStateManager,
         isTenantSessionPending: @escaping () -> Bool = { false },
         pauseStore: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.dataManager = dataManager
        self.entitlementMonitor = entitlementMonitor
        self.authenticationManager = authenticationManager
        self.pixelHandler = pixelHandler
        self.stopAction = stopAction
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.isTenantSessionPendingProvider = isTenantSessionPending
        self.pauseStore = pauseStore
        self.now = now
    }

    var isTenantSessionPending: Bool {
        isTenantSessionPendingProvider()
    }

    /// Checks PIR prerequisites and stops the agent if necessary
    ///
    /// Prerequisites are satisified if either:
    /// 1. The user is an active freemium user
    /// 2. The user has a subscription with valid entitlements
    ///
    /// When the user is not authenticated but a tenant session is pending, the agent is paused instead, for at most
    /// `maximumTenantSessionPause`.
    @discardableResult
    public func validateRunPrerequisitesAndStopAgentIfNecessary() async -> DataBrokerProtectionAgentRunState {

        do {
            let hasProfile = try dataManager.fetchProfile() != nil
            let isAuthenticated = await authenticationManager.isUserAuthenticated
            let didActivateFreemium = freemiumDBPUserStateManager.didActivate

            if !hasProfile {
                Logger.dataBrokerProtection.log("Prerequisites are invalid: no profile saved")
                stopAgent()
                return .stopped
            }

            switch tenantSessionPause(isAuthenticated: isAuthenticated) {
            case .paused:
                Logger.dataBrokerProtection.log("Not authenticated while signed in to the main app, pausing until a tenant session arrives")
                return .pausedForTenantSession
            case .expired:
                Logger.dataBrokerProtection.log("Prerequisites are invalid: paused for a tenant session for too long")
                stopAgent()
                return .stopped
            case .notPaused:
                break
            }

            if !isAuthenticated && !didActivateFreemium {
                Logger.dataBrokerProtection.log("Prerequisites are invalid: Not authenticated and did not activate freemium")
                stopAgent()
                return .stopped
            }

            if await satisfiesFreemiumPrerequisites() {
                Logger.dataBrokerProtection.log("User is Freemium")
                return .running
            }

            let hasValidEntitlement = try await authenticationManager.hasValidEntitlement()
            return stopAgentBasedOnEntitlementCheckResult(hasValidEntitlement ? .enabled : .disabled)

        } catch {
            Logger.dataBrokerProtection.error("Error validating prerequisites, error: \(error.localizedDescription, privacy: .public)")
            return stopAgentBasedOnEntitlementCheckResult(.error)
        }
    }

    public func monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: TimeInterval) {
        entitlementMonitor.start(checkEntitlementFunction: authenticationManager.hasValidEntitlement,
                                 interval: interval) { result in
            Task {
                let isAuthenticated = await authenticationManager.isUserAuthenticated
                switch tenantSessionPause(isAuthenticated: isAuthenticated) {
                case .paused:
                    Logger.dataBrokerProtection.log("Entitlement check skipped: paused until a tenant session arrives")
                    return
                case .expired:
                    Logger.dataBrokerProtection.log("Paused for a tenant session for too long")
                    stopAgent()
                    return
                case .notPaused:
                    break
                }
                if await satisfiesFreemiumPrerequisites() { return }
                stopAgentBasedOnEntitlementCheckResult(result)
            }
        }
    }

    private func satisfiesFreemiumPrerequisites() async -> Bool {
        let isAuthenticated = await authenticationManager.isUserAuthenticated
        let didActivateFreemium = freemiumDBPUserStateManager.didActivate
        return !isAuthenticated && didActivateFreemium
    }

    /// Records when a pause starts and clears the record when the agent is no longer paused.
    private func tenantSessionPause(isAuthenticated: Bool) -> TenantSessionPause {
        guard !isAuthenticated && isTenantSessionPending else {
            pauseStore.removeObject(forKey: Self.tenantSessionPauseStartKey)
            return .notPaused
        }
        let currentDate = now()
        guard let pauseStart = pauseStore.object(forKey: Self.tenantSessionPauseStartKey) as? Date else {
            pauseStore.set(currentDate, forKey: Self.tenantSessionPauseStartKey)
            return .paused
        }
        guard currentDate.timeIntervalSince(pauseStart) < Self.maximumTenantSessionPause else {
            pauseStore.removeObject(forKey: Self.tenantSessionPauseStartKey)
            return .expired
        }
        return .paused
    }

    private func stopAgent() {
        stopAction.stopAgent()
    }

    @discardableResult
    private func stopAgentBasedOnEntitlementCheckResult(_ result: DataBrokerProtectionEntitlementMonitorResult) -> DataBrokerProtectionAgentRunState {
        switch result {
        case .enabled:
            Logger.dataBrokerProtection.log("Valid entitlement")
            pixelHandler.fire(.entitlementCheckValid)
            return .running
        case .disabled:
            Logger.dataBrokerProtection.log("Invalid entitlement")
            pixelHandler.fire(.entitlementCheckInvalid)
            stopAgent()
            return .stopped
        case .error:
            Logger.dataBrokerProtection.log("Error when checking entitlement")
            /// We don't want to disable the agent in case of an error while checking for entitlements.
            /// Since this is a destructive action, the only situation that should cause the data to be deleted and the agent to be removed is .success(false)
            pixelHandler.fire(.entitlementCheckError)
            return .running
        }
    }
}

protocol DataProtectionStopAction {
    func stopAgent()
}

struct DefaultDataProtectionStopAction: DataProtectionStopAction {
    func stopAgent() {
        Logger.dataBrokerProtection.log("Stopping DataBrokerProtection Agent")
        exit(EXIT_SUCCESS)
    }
}
