//
//  SyncSetupWideEventDefinitionTests.swift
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

import Foundation
import Testing
@testable import DDGSync
@testable import DuckDuckGo

@Suite("Sync setup wide event definition")
struct SyncSetupWideEventDefinitionTests {

    private typealias Event = SyncSetupWideEventData

    private static let schemaURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../PixelDefinitions/wide_events/generated_schemas")
        .appendingPathComponent("ios-sync-setup-\(SyncSetupWideEventData.metadata.version).json")

    private static func schemaEnum(_ path: [String]) throws -> Set<String> {
        var node = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
        for key in path {
            let properties = try #require(node["properties"] as? [String: Any])
            node = try #require(properties[key] as? [String: Any])
        }
        return Set(try #require(node["enum"] as? [String]))
    }

    private static func extEnum(_ field: String) throws -> Set<String> {
        try schemaEnum(["feature", "data", "ext", field])
    }

    private static let connectionErrors: [SyncConnectionError] = {
        let timeoutStages: [SyncSetupTimeoutStage?] = [
            .waitingForPeerHello, .waitingForPeerStatus, .waitingForConfirmation, .waitingForRecoveryCode,
            .waitingForHostConfirmation, .waitingForJoinStatus, .loggingIn, nil
        ]
        let operationFailures: [PairingV2FailureKind?] = [.unavailable, .expired, .httpError, .networkError, nil]
        return [
            .unableToRecognizeCode, .unreadablePairingMessage,
            .updateRequired(detectedDuring: .codeRead), .updateRequired(detectedDuring: .pairingSession),
            .unsupportedThirdPartyRecoveryCode, .thirdPartyAccountAlreadyUpgraded, .syncCancelledFromOtherDevice,
            .failedToFetchPublicKey, .failedToTransmitExchangeRecoveryKey, .failedToFetchConnectRecoveryKey, .failedToLogIn,
            .failedToTransmitExchangeKey, .failedToFetchExchangeRecoveryKey, .failedToCreateAccount,
            .failedToTransmitConnectRecoveryKey, .accountCreationFailed, .accountUpgradeFailed, .protocolError,
            .pollingForRecoveryKeyTimedOut, .unexpectedSecondHello, .unexpectedEvent, .pairingSessionNotReady,
            .relayChannelUnavailable, .recoveryCodePreparationFailed, .peerRecoveryCodeUnavailable, .transportFailure,
            .unexpectedFailure, .missingThirdPartyCredential, .undecryptableThirdPartyCredential, .accountExtendFailed,
            .missingThirdPartyKey, .localStorageFailed, .invalidCredentials
        ]
        + timeoutStages.map { .pairingV2SessionTimedOut(timeoutStage: $0) }
        + operationFailures.map { .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerPollOwnChannel, kind: $0)) }
    }()

    private static let outcomes: [Event.Outcome] = connectionErrors.map(\.syncSetupWideEventOutcome) + [
        .alreadyPaired, .accountSwitchBlocked, .userClosed, .userClosedSyncThisDeviceFallback, .deviceAuthCancelled,
        .deviceAuthUnavailable, .deviceAuthError, .syncConfirmationDenied, .accountSwitchDeclined, .alreadySignedIn
    ]

    @available(iOS 16, *)
    @Test("Every status reason the code sends is in the definition", .timeLimit(.minutes(1)))
    func statusReasons() throws {
        let sent = Set(outcomesStatusReasons() + [Event.StatusReason.appRestart, Event.StatusReason.duplicated])
        #expect(sent.subtracting(try Self.extEnum("status_reason")).isEmpty)
    }

    @available(iOS 16, *)
    @Test("Every timeout stage the code sends is in the definition", .timeLimit(.minutes(1)))
    func timeoutStages() throws {
        let sent = Set(Self.outcomes.compactMap(\.timeoutStage))
        #expect(!sent.isEmpty)
        #expect(sent.subtracting(try Self.extEnum("timeout_stage")).isEmpty)
    }

    @available(iOS 16, *)
    @Test("Every step is in the last_step enum", .timeLimit(.minutes(1)))
    func steps() throws {
        let sent = Set(Event.Step.allCases.map(\.rawValue))
        #expect(sent.subtracting(try Self.extEnum("last_step")).isEmpty)
    }

    @available(iOS 16, *)
    @Test("Every enum field value is in the definition", .timeLimit(.minutes(1)))
    func enumFields() throws {
        let fields: [(String, [String])] = [
            ("setup_mode", Event.SetupMode.allCases.map(\.rawValue)),
            ("initial_setup_mode", Event.SetupMode.allCases.map(\.rawValue)),
            ("connect_method", Event.ConnectMethod.allCases.map(\.rawValue)),
            ("role", Event.Role.allCases.map(\.rawValue)),
            ("peer_kind", Event.PeerKind.allCases.map(\.rawValue)),
            ("peer_outcome", Event.PeerOutcome.allCases.map(\.rawValue)),
            ("flow_version", Event.FlowVersion.allCases.map(\.rawValue)),
            ("ui_version", Event.UIVersion.allCases.map(\.rawValue)),
            ("camera_permission", Event.CameraPermission.allCases.map(\.rawValue))
        ]
        for (field, values) in fields {
            #expect(Set(values).subtracting(try Self.extEnum(field)).isEmpty, "\(field)")
        }
    }

    @available(iOS 16, *)
    @Test("Every context name the app sends is in the definition", .timeLimit(.minutes(1)))
    func contextNames() throws {
        typealias Source = SyncSettingsViewController.SourceConstants
        let sent: Set<String> = [
            Source.dataImportSummary, Source.dataImportSummarySyncPromotion, Source.bookmarksPromotion,
            Source.passwordsPromotion, Source.aiChatPromotion, Source.bookmarksAnotherDevicePromotion,
            Source.passwordsAnotherDevicePromotion, Source.passwordsImportPromotion, Source.passwordsImportPromotionAutofillSettings,
            Source.passwordsImportPromotionDataImportHub, Source.settingsPage,
            Source.remoteMessage, Source.aiChat, Source.aiChatHistory, Source.syncRecoveryPromptContextName,
            Source.deepLinkContextName, SyncPairingURL.duckCom.rawValue, SyncPairingURL.duckAI.rawValue,
            SyncAutoRestoreHandler.sessionRestoreContextName
        ]
        #expect(sent.subtracting(try Self.schemaEnum(["context", "name"])).isEmpty)
    }

    private func outcomesStatusReasons() -> [String] {
        Self.outcomes.compactMap(\.statusReason)
    }
}
