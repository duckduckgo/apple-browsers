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

protocol DataBrokerProtectionAgentStopper {
    /// Validates that the user has profile data and is either an active freemium user or has a token with the PIR entitlement.
    /// The agent is stopped when there is no profile, or when the token lacks the PIR entitlement. With no token at all, the agent stops without deleting data; it keeps running when the token can't be read for another reason.
    func validateRunPrerequisitesAndStopAgentIfNecessary() async

    /// Monitors the entitlement package. If the token lacks the PIR entitlement, and the user is NOT an active freemium user, the agent will be stopped.
    /// With no token at all, it stops without deleting data; it keeps running when the token can't be read for another reason.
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
    private let featureFlagger: EntitlementCheckErrorHandlingFeatureFlagging

    init(dataManager: DataBrokerProtectionDataManaging,
         entitlementMonitor: DataBrokerProtectionEntitlementMonitoring,
         authenticationManager: DataBrokerProtectionAuthenticationManaging,
         pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>,
         stopAction: DataProtectionStopAction = DefaultDataProtectionStopAction(),
         freemiumDBPUserStateManager: FreemiumDBPUserStateManager,
         featureFlagger: EntitlementCheckErrorHandlingFeatureFlagging) {
        self.dataManager = dataManager
        self.entitlementMonitor = entitlementMonitor
        self.authenticationManager = authenticationManager
        self.pixelHandler = pixelHandler
        self.stopAction = stopAction
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.featureFlagger = featureFlagger
    }

    /// Checks PIR prerequisites and stops the agent if necessary
    ///
    /// Prerequisites are satisified if either:
    /// 1. The user is an active freemium user
    /// 2. The user has a subscription with valid entitlements
    /// With no token at all, the agent stops without deleting data; when the token can't be read for another reason, it keeps running.
    public func validateRunPrerequisitesAndStopAgentIfNecessary() async {

        do {
            let hasProfile = try dataManager.fetchProfile() != nil

            if !hasProfile {
                Logger.dataBrokerProtection.log("Prerequisites are invalid: no profile saved")
                stopAgent()
                return
            }

            if !featureFlagger.isEntitlementCheckErrorHandlingOn,
               await !authenticationManager.isUserAuthenticated,
               !freemiumDBPUserStateManager.didActivate {
                Logger.dataBrokerProtection.log("Prerequisites are invalid: Not authenticated and did not activate freemium")
                stopAgent()
                return
            }

            if await satisfiesFreemiumPrerequisites() {
                Logger.dataBrokerProtection.log("User is Freemium")
                return
            }

            stopAgentBasedOnEntitlementCheckResult(await authenticationManager.entitlementStatus())

        } catch {
            Logger.dataBrokerProtection.error("Error validating prerequisites, error: \(error.localizedDescription, privacy: .public)")
            stopAgentBasedOnEntitlementCheckResult(.error(.profileRead))
        }
    }

    public func monitorEntitlementAndStopAgentIfEntitlementIsInvalidAndUserIsNotFreemium(interval: TimeInterval) {
        entitlementMonitor.start(checkEntitlementFunction: authenticationManager.entitlementStatus,
                                 interval: interval) { result in
            Task {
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

    private func stopAgent() {
        stopAction.stopAgent()
    }

    private func stopAgentBasedOnEntitlementCheckResult(_ result: DataBrokerProtectionEntitlementStatus) {
        switch result {
        case .enabled:
            Logger.dataBrokerProtection.log("Valid entitlement")
            pixelHandler.fire(.entitlementCheckValid)
        case .disabled:
            Logger.dataBrokerProtection.log("Invalid entitlement")
            pixelHandler.fire(.entitlementCheckInvalid)
            stopAgent()
        case .error(let reason):
            Logger.dataBrokerProtection.log("Error when checking entitlement: \(reason.rawValue, privacy: .public)")
            /// We don't want to disable the agent in case of an error while checking for entitlements.
            /// Since this is a destructive action, the only situation that should cause the data to be deleted and the agent to be removed is .success(false)
            pixelHandler.fire(.entitlementCheckError(reason: reason))
            if reason == .noToken && featureFlagger.isEntitlementCheckErrorHandlingOn {
                stopAgent()
            }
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
