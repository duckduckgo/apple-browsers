//
//  SyncAutoRestoreHandler.swift
//  DuckDuckGo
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

import AppExtensionTelemetry
import AppTelemetry
import DDGSync
import FeatureFlags_iOS
import PrivacyConfig
import SyncUI_iOS
import PixelKit

enum SyncAutoRestorePixelSource: String {
    case onboarding
    case settings
}

protocol SyncAutoRestoreSyncing {
    var account: SyncAccount? { get }
    var authState: SyncAuthState { get }
    func enableSyncFromPreservedAccount() async throws
}

extension DDGSync: SyncAutoRestoreSyncing {}

protocol SyncAutoRestoreHandling: SyncAutoRestoreProviding {
    func clearDecision()
    func isEligibleForAutoRestore() -> Bool
    @MainActor func restoreFromPreservedAccount(source: SyncAutoRestorePixelSource) async throws
}

final class SyncAutoRestoreHandler: SyncAutoRestoreHandling {

    static let sessionRestoreContextName = "session_restore"

    private let decisionManager: SyncAutoRestoreDecisionManaging
    private let syncService: SyncAutoRestoreSyncing
    private let syncSetupAttemptTracker: SyncSetupAttemptTracker
    private let featureFlagger: FeatureFlagger

    init(decisionManager: SyncAutoRestoreDecisionManaging,
         syncService: SyncAutoRestoreSyncing,
         syncSetupAttemptTracker: SyncSetupAttemptTracker,
         featureFlagger: FeatureFlagger) {
        self.decisionManager = decisionManager
        self.syncService = syncService
        self.syncSetupAttemptTracker = syncSetupAttemptTracker
        self.featureFlagger = featureFlagger
    }

    var isAutoRestoreFeatureEnabled: Bool {
        decisionManager.isAutoRestoreFeatureEnabled
    }

    func existingDecision() -> Bool? {
        decisionManager.existingDecision()
    }

    func persistDecision(_ decision: Bool) throws {
        try decisionManager.persistDecision(decision)
    }

    func clearDecision() {
        decisionManager.clearDecision()
    }

    func isEligibleForAutoRestore() -> Bool {
        evaluateAutoRestoreEligibility()
    }

    @MainActor
    func restoreFromPreservedAccount(source: SyncAutoRestorePixelSource) async throws {
        if source == .onboarding {
            syncSetupAttemptTracker.start(entryPoint: Self.sessionRestoreContextName,
                                          setupMode: .recovery,
                                          existingAccount: syncService.authState != .inactive,
                                          flowVersion: featureFlagger.syncSetupFlowVersion,
                                          uiVersion: .v2)
        }
        syncSetupAttemptTracker.recordStep(.preparingSync)
        let attemptID = syncSetupAttemptTracker.currentAttemptID
        do {
            try await syncService.enableSyncFromPreservedAccount()
            syncSetupAttemptTracker.end(SyncSetupWideEventData.Outcome(status: .success), ifCurrentAttemptIs: attemptID)
            PixelKit.fire(Pixel.Event.syncAutoRestoreSuccess, options: .parameters([PixelParameters.source: source.rawValue]))
        } catch {
            syncSetupAttemptTracker.end(with: Self.syncSetupFailure(for: error), underlyingError: error, ifCurrentAttemptIs: attemptID)
            PixelKit.fire(Pixel.Event.syncAutoRestoreFailure.withError(error), options: .parameters([PixelParameters.source: source.rawValue]))
            throw error
        }
    }

    private static func syncSetupFailure(for error: Error) -> SyncConnectionError {
        (error as? SyncError) == .failedToSetupEngine ? .unexpectedFailure : .localStorageFailed
    }

    private func evaluateAutoRestoreEligibility() -> Bool {
        guard decisionManager.isAutoRestoreFeatureEnabled else {
            return false
        }

        guard decisionManager.existingDecision() == true else {
            return false
        }

        guard syncService.account != nil else {
            return false
        }

        guard syncService.authState == .inactive else {
            return false
        }

        return true
    }
}
