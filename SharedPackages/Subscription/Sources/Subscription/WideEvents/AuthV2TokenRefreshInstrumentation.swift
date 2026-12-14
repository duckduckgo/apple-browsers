//
//  AuthV2TokenRefreshInstrumentation.swift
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
import Common
import Networking
import WideEvent

protocol AuthV2TokenRefreshInstrumenting: AnyObject {
    var eventMapping: EventMapping<OAuthClientRefreshEvent> { get }

    /// Completes the refresh flow that reached the invalid-token recovery.
    /// - Parameters:
    ///   - outcome: The recovery outcome.
    ///   - method: How the token was recovered, when a recovery strategy recovered it.
    ///   - backupOutcome: The outcome of the backup restore.
    ///   - error: The recovery error, used when `outcome` is `.failed`.
    ///   - signedOut: Whether the refresh ended with the user signed out.
    func completeInvalidTokenRecovery(outcome: TokenRecoveryOutcome,
                                      method: TokenRecoveryMethod?,
                                      backupOutcome: BackupRecoveryOutcome,
                                      error: Error?,
                                      signedOut: Bool)
}

public final class DefaultAuthV2TokenRefreshInstrumentation: AuthV2TokenRefreshInstrumenting {

    private let wideEvent: WideEventManaging
    private let isFeatureEnabled: () -> Bool
    private let shouldSuppressFailure: () -> Bool
    private let subscriptionCachingService: SubscriptionCachingService
    private let netpIsRunningProvider: () -> Bool?

    public convenience init(wideEvent: WideEventManaging,
                            isFeatureEnabled: @escaping () -> Bool,
                            shouldSuppressFailure: @escaping () -> Bool = { false },
                            netpIsRunningProvider: @escaping () -> Bool? = { nil }) {
        self.init(wideEvent: wideEvent,
                  isFeatureEnabled: isFeatureEnabled,
                  shouldSuppressFailure: shouldSuppressFailure,
                  subscriptionCachingService: DefaultSubscriptionCachingService(),
                  netpIsRunningProvider: netpIsRunningProvider)
    }

    init(wideEvent: WideEventManaging,
         isFeatureEnabled: @escaping () -> Bool,
         shouldSuppressFailure: @escaping () -> Bool = { false },
         subscriptionCachingService: SubscriptionCachingService,
         netpIsRunningProvider: @escaping () -> Bool? = { nil }) {
        self.wideEvent = wideEvent
        self.isFeatureEnabled = isFeatureEnabled
        self.shouldSuppressFailure = shouldSuppressFailure
        self.subscriptionCachingService = subscriptionCachingService
        self.netpIsRunningProvider = netpIsRunningProvider
    }

    public var eventMapping: EventMapping<OAuthClientRefreshEvent> {
        .init { [weak self] event, _, _, _ in
            self?.handle(event)
        }
    }

    func completeInvalidTokenRecovery(outcome: TokenRecoveryOutcome,
                                      method: TokenRecoveryMethod?,
                                      backupOutcome: BackupRecoveryOutcome,
                                      error: Error?,
                                      signedOut: Bool) {
        guard isFeatureEnabled(),
              let data = newestPendingRecoveryFlow() else {
            return
        }

        data.recoveryOutcome = outcome
        data.recoveryMethod = method
        data.backupOutcome = backupOutcome
        data.signedOut = signedOut

        switch outcome {
        case .succeeded:
            // A restore ran and produced a valid token: the refresh journey recovered.
            data.recoveryDuration?.complete()
            data.errorData = nil
            data.failingStep = nil
            wideEvent.completeFlow(data, status: .success(reason: nil), onComplete: { _, _ in })

        case .failed:
            // A restore ran but did not yield a valid token. Record its error if one was provided,
            // otherwise keep the original invalid-token error already on the flow.
            data.recoveryDuration?.complete()
            if let error {
                data.errorData = WideEventErrorData(error: error)
            }
            completeFailure(data)

        case .notAttempted:
            // The App Store restore didn't run (no handler, or the platform can't restore). As before
            // the backup token existed, drop the recovery latency and keep the original invalid-token
            // error/failing step that the flow already carries; `backupOutcome` reports any backup restore.
            data.recoveryDuration = nil
            completeFailure(data)
        }
    }

    private func handle(_ event: OAuthClientRefreshEvent) {
        guard isFeatureEnabled() else { return }

        switch event {
        case .tokenRefreshStarted(let refreshID, let trigger):
            let data = AuthV2TokenRefreshWideEventData(globalData: WideEventGlobalData(id: refreshID))
            data.failingStep = .tokenRead
            data.refreshTrigger = trigger
            data.subscriptionStatus = SubscriptionAutomaticSignOutPixelData.CachedSubscriptionStatus(status: subscriptionCachingService.cachedSubscriptionStatus)
            data.netpIsRunning = netpIsRunningProvider()
            wideEvent.startFlow(data)

        case .tokenRefreshRefreshingAccessToken(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.refreshTokenDuration = .startingNow()
                data.failingStep = .refreshAccessToken
            }

        case .tokenRefreshRefreshedAccessToken(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.refreshTokenDuration?.complete()
            }

        case .tokenRefreshFetchingJWKS(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.fetchJWKSDuration = .startingNow()
                data.failingStep = .fetchingJWKS
            }

        case .tokenRefreshFetchedJWKS(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.fetchJWKSDuration?.complete()
            }

        case .tokenRefreshVerifyingAccessToken(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.failingStep = .verifyingAccessToken
            }

        case .tokenRefreshVerifyingRefreshToken(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.failingStep = .verifyingRefreshToken
            }

        case .tokenRefreshSavingTokens(let refreshID):
            wideEvent.updateFlow(globalID: refreshID) { (data: inout AuthV2TokenRefreshWideEventData) in
                data.failingStep = .tokenWrite
            }

        case .tokenRefreshSucceeded(let refreshID):
            guard let data = wideEvent.getFlowData(AuthV2TokenRefreshWideEventData.self, globalID: refreshID) else { return }
            data.failingStep = nil
            wideEvent.completeFlow(data, status: .success(reason: nil), onComplete: { _, _ in })

        case .tokenRefreshFailed(let refreshID, let error):
            completeRefresh(refreshID: refreshID, error: error)
        }
    }

    private func completeRefresh(refreshID: String, error: Error) {
        guard let data = wideEvent.getFlowData(AuthV2TokenRefreshWideEventData.self, globalID: refreshID) else { return }

        data.errorData = WideEventErrorData(error: error)

        if case OAuthClientError.invalidTokenRequest = error,
           (data.refreshTrigger ?? .client) == .client {
            data.failingStep = .recoverInvalidToken
            data.recoveryDuration = .startingNow()
            wideEvent.updateFlow(data)
            return
        }

        // On a client refresh, `SubscriptionManager.getTokenContainer` signs the user out
        // unconditionally after an unknown-account failure, and only after this event has fired.
        if case OAuthClientError.unknownAccount = error,
           (data.refreshTrigger ?? .client) == .client {
            data.signedOut = true
        }

        wideEvent.updateFlow(data)
        completeFailure(data)
    }

    private func completeFailure(_ data: AuthV2TokenRefreshWideEventData) {
        if shouldSuppressFailure() {
            wideEvent.discardFlow(data)
        } else {
            wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
        }
    }

    private func newestPendingRecoveryFlow() -> AuthV2TokenRefreshWideEventData? {
        wideEvent.getAllFlowData(AuthV2TokenRefreshWideEventData.self)
            .filter { $0.failingStep == .recoverInvalidToken }
            .max { ($0.recoveryDuration?.start ?? .distantPast) < ($1.recoveryDuration?.start ?? .distantPast) }
    }
}
