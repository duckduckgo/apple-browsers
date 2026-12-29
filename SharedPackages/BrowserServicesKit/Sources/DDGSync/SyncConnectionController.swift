//
//  SyncConnectionController.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import WideEvent

@MainActor
public protocol SyncConnectionControllerDelegate: AnyObject {
    func controllerWillBeginTransmittingRecoveryKey() async
    func controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: Bool)

    func controllerDidReceiveRecoveryKey()

    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource) async
    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) async

    func controllerWillPerformServerSyncOperation(setupRole: SyncSetupRole) async -> Bool
    func controllerShouldAllowPairingV2PeerToJoin(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool
    func controllerShouldJoinPairingV2Peer(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool
    func controllerDismissPairingV2Confirmation() async

    func controllerDidUpdatePairingV2JoinStatus(_ status: PairingV2JoinStatus)
    func controllerDidSendPairingV2JoinReport(_ report: PairingV2JoinReport)

    func controllerDidCreateSyncAccount(shouldShowSyncEnabled: Bool)
    func controllerDidCompleteAccountConnection(shouldShowSyncEnabled: Bool, setupSource: SyncSetupSource, codeSource: SyncCodeSource)

    func controllerDidCompleteLogin(registeredDevices: [RegisteredDevice], isRecovery: Bool, setupRole: SyncSetupRole)
    func controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: SyncSetupRole)

    @discardableResult
    func controllerDidFindTwoAccountsDuringRecovery(_ recoveryKey: SyncCode.RecoveryKey,
                                                    setupRole: SyncSetupRole,
                                                    shouldPromptBeforeSwitchingAccounts: Bool,
                                                    shouldDeferEndingFlow: Bool) async -> Bool
    func controllerDidFinishReportingAccountSwitch(didSucceed: Bool)

    func controllerDidError(_ error: SyncConnectionError, underlyingError: Error?, setupRole: SyncSetupRole) async
}

public enum SyncConnectionError: Error, Equatable {
    case unableToRecognizeCode
    case unreadablePairingMessage
    case updateRequired(detectedDuring: SyncSetupErrorStage)
    case unsupportedThirdPartyRecoveryCode
    case thirdPartyAccountAlreadyUpgraded
    case syncCancelledFromOtherDevice

    case failedToFetchPublicKey
    case failedToTransmitExchangeRecoveryKey
    case failedToFetchConnectRecoveryKey
    case failedToLogIn

    case failedToTransmitExchangeKey
    case failedToFetchExchangeRecoveryKey

    case failedToCreateAccount
    case failedToTransmitConnectRecoveryKey

    case accountCreationFailed
    case accountUpgradeFailed
    case protocolError

    case pollingForRecoveryKeyTimedOut
    case pairingV2SessionTimedOut(timeoutStage: SyncSetupTimeoutStage?)

    case unexpectedSecondHello
    case unexpectedEvent
    case pairingSessionNotReady
    case pairingV2OperationFailure(PairingV2FailureContext)
    case relayChannelUnavailable
    case recoveryCodePreparationFailed
    case peerRecoveryCodeUnavailable
    case transportFailure
    case unexpectedFailure
    case missingThirdPartyCredential
    case undecryptableThirdPartyCredential
    case accountExtendFailed
    case missingThirdPartyKey
    case localStorageFailed
    case invalidCredentials
}

public enum SyncSetupErrorStage: Equatable, Sendable {
    case codeRead
    case pairingSession
}

public enum SyncSetupTimeoutStage: String, Equatable, Sendable {
    case waitingForPeerHello = "waiting_for_peer_hello"
    case waitingForPeerStatus = "waiting_for_peer_status"
    case waitingForConfirmation = "waiting_for_confirmation"
    case waitingForRecoveryCode = "waiting_for_recovery_code"
    case waitingForHostConfirmation = "waiting_for_host_confirmation"
    case waitingForJoinStatus = "waiting_for_join_status"
    case loggingIn = "logging_in"
}

enum SyncSetupFailureReason {
    static let v1Failure = "v1_failure"
    static let sessionTimeout = "session_timeout"
    static let needsUpgrade = "needs_upgrade"
    static let incompatibleCode = "incompatible_code"
    static let alreadyUpgraded = "already_upgraded"
    static let unrecognizedCode = "unrecognized_code"
    static let accountCreationFailed = "account_creation_failed"
    static let accountUpgradeFailed = "account_upgrade_failed"
    static let invalidCredentials = "invalid_credentials"
    static let protocolError = "protocol_error"
    static let transportFailure = "transport_failure"
    static let unexpectedSecondHello = "unexpected_second_hello"
    static let unexpectedEvent = "unexpected_event"
    static let pairingSessionNotReady = "pairing_session_not_ready"
    static let relayChannelFailure = "relay_channel_failure"
    static let relayChannelUnavailable = "relay_channel_unavailable"
    static let recoveryCodePreparationFailed = "recovery_code_preparation_failed"
    static let peerRecoveryCodeUnavailable = "peer_recovery_code_unavailable"
    static let unexpectedFailure = "unexpected_failure"
    static let missingThirdPartyCredential = "missing_3party_credential"
    static let undecryptableThirdPartyCredential = "undecryptable_3party_credential"
    static let accountExtendFailed = "account_extend_failed"
    static let missingThirdPartyKey = "missing_3party_key"
    static let localStorageFailed = "local_storage_failed"
}

public extension SyncConnectionError {

    init(loginError: Error, fallback: SyncConnectionError = .failedToLogIn) {
        switch loginError as? SyncError {
        case .unexpectedStatusCode(401):
            self = .invalidCredentials
        case .failedToWriteSecureStore:
            self = .localStorageFailed
        default:
            self = fallback
        }
    }

    var syncSetupFailureReason: String? {
        switch self {
        // These cases are emitted by the legacy V1 exchange/connect flow and are intentionally bucketed together.
        case .failedToLogIn,
                .failedToFetchPublicKey,
                .failedToTransmitExchangeRecoveryKey,
                .failedToFetchConnectRecoveryKey,
                .failedToTransmitExchangeKey,
                .failedToFetchExchangeRecoveryKey,
                .failedToTransmitConnectRecoveryKey,
                .pollingForRecoveryKeyTimedOut,
                .failedToCreateAccount:
            return SyncSetupFailureReason.v1Failure
        case .invalidCredentials:
            return SyncSetupFailureReason.invalidCredentials
        case .pairingV2SessionTimedOut:
            return SyncSetupFailureReason.sessionTimeout
        case .updateRequired:
            return SyncSetupFailureReason.needsUpgrade
        case .unsupportedThirdPartyRecoveryCode:
            return SyncSetupFailureReason.incompatibleCode
        case .thirdPartyAccountAlreadyUpgraded:
            return SyncSetupFailureReason.alreadyUpgraded
        case .unableToRecognizeCode, .unreadablePairingMessage:
            return SyncSetupFailureReason.unrecognizedCode
        case .accountCreationFailed:
            return SyncSetupFailureReason.accountCreationFailed
        case .accountUpgradeFailed:
            return SyncSetupFailureReason.accountUpgradeFailed
        case .transportFailure:
            return SyncSetupFailureReason.transportFailure
        case .protocolError:
            return SyncSetupFailureReason.protocolError
        case .syncCancelledFromOtherDevice:
            return nil
        case .unexpectedSecondHello:
            return SyncSetupFailureReason.unexpectedSecondHello
        case .unexpectedEvent:
            return SyncSetupFailureReason.unexpectedEvent
        case .pairingSessionNotReady:
            return SyncSetupFailureReason.pairingSessionNotReady
        case .pairingV2OperationFailure(let context):
            return context.kind == nil ? SyncSetupFailureReason.unexpectedFailure : SyncSetupFailureReason.relayChannelFailure
        case .relayChannelUnavailable:
            return SyncSetupFailureReason.relayChannelUnavailable
        case .recoveryCodePreparationFailed:
            return SyncSetupFailureReason.recoveryCodePreparationFailed
        case .peerRecoveryCodeUnavailable:
            return SyncSetupFailureReason.peerRecoveryCodeUnavailable
        case .unexpectedFailure:
            return SyncSetupFailureReason.unexpectedFailure
        case .missingThirdPartyCredential:
            return SyncSetupFailureReason.missingThirdPartyCredential
        case .undecryptableThirdPartyCredential:
            return SyncSetupFailureReason.undecryptableThirdPartyCredential
        case .accountExtendFailed:
            return SyncSetupFailureReason.accountExtendFailed
        case .missingThirdPartyKey:
            return SyncSetupFailureReason.missingThirdPartyKey
        case .localStorageFailed:
            return SyncSetupFailureReason.localStorageFailed
        }
    }

    var syncSetupWideEventOutcome: SyncSetupWideEventData.Outcome {
        typealias Outcome = SyncSetupWideEventData.Outcome
        typealias StatusReason = SyncSetupWideEventData.StatusReason
        switch self {
        case .unableToRecognizeCode,
                .unsupportedThirdPartyRecoveryCode,
                .updateRequired(detectedDuring: .codeRead):
            return Outcome(status: .cancelled, statusReason: StatusReason.codeRejected)
        case .updateRequired(detectedDuring: .pairingSession),
                .peerRecoveryCodeUnavailable:
            return Outcome(status: .cancelled, statusReason: syncSetupFailureReason)
        case .thirdPartyAccountAlreadyUpgraded:
            return Outcome(status: .cancelled, statusReason: StatusReason.alreadyUpgraded)
        case .syncCancelledFromOtherDevice:
            return Outcome(status: .cancelled, statusReason: StatusReason.peerLeft)
        case .pairingV2SessionTimedOut(let stage):
            switch stage {
            case .waitingForJoinStatus:
                return Outcome(status: .success)
            case .waitingForPeerHello, .waitingForConfirmation:
                return Outcome(status: .cancelled, statusReason: SyncSetupFailureReason.sessionTimeout, timeoutStage: stage?.rawValue)
            case .waitingForHostConfirmation:
                return Outcome(status: .cancelled,
                               statusReason: SyncSetupFailureReason.sessionTimeout,
                               timeoutStage: SyncSetupTimeoutStage.waitingForConfirmation.rawValue)
            case .waitingForPeerStatus, .waitingForRecoveryCode, .loggingIn, nil:
                return Outcome(status: .failure,
                               statusReason: SyncSetupFailureReason.sessionTimeout,
                               timeoutStage: stage?.rawValue ?? SyncSetupWideEventData.unknownTimeoutStage)
            }
        default:
            return Outcome(status: .failure, statusReason: syncSetupFailureReason)
        }
    }

    var syncSetupTimeoutStage: String? {
        switch self {
        case .pairingV2SessionTimedOut(.waitingForHostConfirmation):
            return SyncSetupTimeoutStage.waitingForRecoveryCode.rawValue
        case .pairingV2SessionTimedOut(let timeoutStage):
            return timeoutStage?.rawValue
        default:
            return nil
        }
    }

    var pairingV2FailureContext: PairingV2FailureContext? {
        guard case .pairingV2OperationFailure(let context) = self else {
            return nil
        }
        return context
    }
}

public protocol SyncConnectionControlling {
    /**
     Returns a device ID, public key and secret key ready for display and allows callers attempt to fetch the transmitted public key
     */
    func startExchangeMode() async throws -> PairingInfo

    /**
     Returns a device id and temporary secret key ready for display and allows callers attempt to fetch the transmitted recovery key.
     */
    func startConnectMode() async throws -> PairingInfo

    /**
     Cancels any in-flight connection flows
     */
    func cancel() async

    @discardableResult
    func startPairingMode(_ pairingInfo: PairingInfo) async -> Bool

    /**
     Handles a scanned or pasted key and starts excange, recovery or connect flow
     */
    @discardableResult
    func syncCodeEntered(code: String, canScanLegacyURLBarcodes: Bool, codeSource: SyncCodeSource) async -> Bool
}

private struct SyncConnectionFlow: Equatable {
    let generation: UInt64
}

private actor SyncConnectionState {
    private var _flow = SyncConnectionFlow(generation: 0)
    private var _isCodeHandlingInFlight: Bool = false
    private var _exchanger: RemoteKeyExchanging?
    private var _connector: RemoteConnecting?
    private var _pairingV2Coordinator: PairingV2Coordinator?
    private var _pairingV2PresenterPollingTask: Task<Void, Never>?

    func setCodeHandlingInFlight(_ value: Bool) {
        _isCodeHandlingInFlight = value
    }

    func isCodeHandlingInFlight() -> Bool {
        return _isCodeHandlingInFlight
    }

    func setExchanger(_ exchanger: RemoteKeyExchanging?) {
        _exchanger = exchanger
    }

    func setConnector(_ connector: RemoteConnecting?) {
        _connector = connector
    }

    func replacePairingV2Coordinator(with coordinator: PairingV2Coordinator) async {
        await cancelPairingV2()
        _pairingV2Coordinator = coordinator
    }

    func setPairingV2PresenterPollingTask(_ task: Task<Void, Never>, for coordinator: PairingV2Coordinator) {
        guard _pairingV2Coordinator === coordinator else {
            task.cancel()
            return
        }

        _pairingV2PresenterPollingTask?.cancel()
        _pairingV2PresenterPollingTask = task
    }

    func isActivePairingV2Coordinator(_ coordinator: PairingV2Coordinator) -> Bool {
        _pairingV2Coordinator === coordinator
    }

    func clearPairingV2Coordinator(_ coordinator: PairingV2Coordinator) {
        guard _pairingV2Coordinator === coordinator else {
            return
        }
        _pairingV2PresenterPollingTask = nil
        _pairingV2Coordinator = nil
    }

    func stopConnectMode() {
        _connector?.stopPolling()
        _connector = nil
    }

    func stopExchangeMode() {
        _exchanger?.stopPolling()
        _exchanger = nil
    }

    func cancelPairingV2() async {
        let coordinator = _pairingV2Coordinator
        _pairingV2Coordinator = nil
        _pairingV2PresenterPollingTask?.cancel()
        _pairingV2PresenterPollingTask = nil

        await coordinator?.cancel()
    }

    func isCurrentFlow(_ flow: SyncConnectionFlow) -> Bool {
        _flow == flow
    }

    @discardableResult
    func prepareForNewFlow() async -> SyncConnectionFlow {
        _flow = SyncConnectionFlow(generation: _flow.generation + 1)
        let flow = _flow
        stopConnectMode()
        stopExchangeMode()
        await cancelPairingV2()
        return flow
    }
}

public class SyncConnectionController: SyncConnectionControlling {
    private static let pairingURLBase = URL(string: "https://duckduckgo.com")!

    private let deviceName: String
    private let deviceType: String
    private let syncService: DDGSyncing
    private let dependencies: SyncDependencies
    private let pairingV2PollingTimeout: TimeInterval
    private let pairingV2PollIntervalNanoseconds: UInt64
    private let makePairingV2KeyPair: () throws -> PairingV2KeyPair
    private let createPairingV2QRCodeURL: (PairingV2QRCodePayload) throws -> URL

    private weak var delegate: SyncConnectionControllerDelegate?
    private let attemptTracker: SyncSetupAttemptTracker?

    private let state = SyncConnectionState()

    private var isPairingV2PresentationEnabled: Bool {
        isPairingV2ScanningEnabled && dependencies.syncFeatureFlags.isPairingV2CodeEnabled()
    }

    private var isPairingV2ScanningEnabled: Bool {
        dependencies.syncFeatureFlags.isPairingV2ScanningEnabled()
    }

    init(deviceName: String,
         deviceType: String,
         delegate: SyncConnectionControllerDelegate? = nil,
         attemptTracker: SyncSetupAttemptTracker? = nil,
         syncService: DDGSyncing,
         dependencies: SyncDependencies,
         pairingV2PollingTimeout: TimeInterval = PairingV2PollingDefaults.sessionTimeout,
         pairingV2PollIntervalNanoseconds: UInt64 = PairingV2PollingDefaults.pollIntervalNanoseconds,
         makePairingV2KeyPair: @escaping () throws -> PairingV2KeyPair = { try PairingV2KeyPairFactory.makeKeyPair() },
         createPairingV2QRCodeURL: @escaping (PairingV2QRCodePayload) throws -> URL = {
             try $0.toURL(baseURL: SyncConnectionController.pairingURLBase)
         }) {
        self.deviceName = deviceName
        self.deviceType = deviceType
        self.syncService = syncService
        self.delegate = delegate
        self.attemptTracker = attemptTracker
        self.dependencies = dependencies
        self.pairingV2PollingTimeout = pairingV2PollingTimeout
        self.pairingV2PollIntervalNanoseconds = pairingV2PollIntervalNanoseconds
        self.makePairingV2KeyPair = makePairingV2KeyPair
        self.createPairingV2QRCodeURL = createPairingV2QRCodeURL
    }

    public func startExchangeMode() async throws -> PairingInfo {
        guard !isPairingV2PresentationEnabled else {
            return try await startPairingV2PresenterMode()
        }

        await reportV1CodePreparation()
        let flow = await state.prepareForNewFlow()
        let exchanger = try remoteExchange()
        await state.setExchanger(exchanger)
        startExchangePolling(exchanger, flow: flow)
        let pairingInfo = PairingInfo(base64Code: exchanger.code, deviceName: deviceName)
        return pairingInfo
    }

    public func startConnectMode() async throws -> PairingInfo {
        guard !isPairingV2PresentationEnabled else {
            return try await startPairingV2PresenterMode()
        }

        await reportV1CodePreparation()
        let flow = await state.prepareForNewFlow()
        let connector = try remoteConnect()
        await state.setConnector(connector)
        startConnectPolling(connector, flow: flow)
        let pairingInfo = PairingInfo(base64Code: connector.code, deviceName: deviceName)
        return pairingInfo
    }

    public func cancel() async {
        await state.setCodeHandlingInFlight(false)
        await state.prepareForNewFlow()
    }

    @discardableResult
    public func startPairingMode(_ pairingInfo: PairingInfo) async -> Bool {
        let syncCodeSource = SyncCodeSource.deepLink
        return await startPairingMode(pairingInfo, codeSource: syncCodeSource)
    }

    private func startPairingMode(_ pairingInfo: PairingInfo, codeSource: SyncCodeSource) async -> Bool {
        let syncCode: SyncCode
        do {
            syncCode = try SyncCode.decodeBase64String(pairingInfo.base64Code)
        } catch {
            await delegate?.controllerDidError(syncCodeDecodingConnectionError(for: error), underlyingError: error, setupRole: .receiver(.unknown, codeSource))
            return false
        }

        if let exchangeKey = syncCode.exchangeKey {
            let setupRole: SyncSetupRole = .receiver(.exchange, codeSource)
            await delegate?.controllerDidRecognizeCode(setupSource: .exchange, codeSource: codeSource, codeVersion: .v1)
            await reportV1CodeRecognized(codeSource: codeSource)
            guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
                return false
            }
            let flow = await state.prepareForNewFlow()
            return await handleExchangeKey(exchangeKey, codeSource: codeSource, flow: flow)
        } else if let connectKey = syncCode.connect {
            let setupRole: SyncSetupRole = .receiver(.connect, codeSource)
            await delegate?.controllerDidRecognizeCode(setupSource: .connect, codeSource: codeSource, codeVersion: .v1)
            await reportV1CodeRecognized(codeSource: codeSource)
            guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
                return false
            }
            let flow = await state.prepareForNewFlow()
            return await handleConnectKey(connectKey, codeSource: codeSource, flow: flow)
        } else {
            await delegate?.controllerDidRecognizeCode(setupSource: .recovery, codeSource: codeSource, codeVersion: .v1)
            await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: nil, setupRole: .receiver(.unknown, codeSource))
            return false
        }
    }

    @discardableResult
    public func syncCodeEntered(code: String, canScanLegacyURLBarcodes: Bool, codeSource: SyncCodeSource) async -> Bool {
        guard !(await state.isCodeHandlingInFlight()) else {
            return false
        }
        await state.setCodeHandlingInFlight(true)
        defer {
            Task {
                await state.setCodeHandlingInFlight(false)
            }
        }

        if let result = await handleURLCode(code, canScanLegacyURLBarcodes: canScanLegacyURLBarcodes, codeSource: codeSource) {
            return result
        }

        do {
            let syncCode = try SyncCode.decodeBase64String(code)
            return await handleDecodedSyncCode(syncCode, codeSource: codeSource)
        } catch {
            // Very important that this returning blocks further execution as it could be a camera scanning continuously
            // and therefore call this multiple times.
            await delegate?.controllerDidError(syncCodeDecodingConnectionError(for: error), underlyingError: error, setupRole: .receiver(.unknown, codeSource))
            return false
        }
    }

    private func handleURLCode(_ code: String, canScanLegacyURLBarcodes: Bool, codeSource: SyncCodeSource) async -> Bool? {
        guard let url = URL(string: code) else {
            return nil
        }

        if let pairingV2Payload = PairingV2QRCodePayload(url: url) {
            return await handlePairingV2(qrPayload: pairingV2Payload, codeSource: codeSource)
        }

        if let unsupportedVersion = PairingV2QRCodePayload.unsupportedMajorVersion(in: url) {
            return await handleUnsupportedPairingV2Version(unsupportedVersion, codeSource: codeSource)
        }

        guard canScanLegacyURLBarcodes, let pairingInfo = PairingInfo(url: url) else {
            return nil
        }

        return await startPairingMode(pairingInfo, codeSource: codeSource)
    }

    private func handleUnsupportedPairingV2Version(_ unsupportedVersion: String, codeSource: SyncCodeSource) async -> Bool {
        let setupRole: SyncSetupRole = .receiver(.exchange, codeSource)
        guard isPairingV2ScanningEnabled else {
            await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: nil, setupRole: setupRole)
            return false
        }

        await delegate?.controllerDidError(.updateRequired(detectedDuring: .codeRead), underlyingError: PairingV2Error.unsupportedVersion(unsupportedVersion), setupRole: setupRole)
        return false
    }

    private func handleDecodedSyncCode(_ syncCode: SyncCode, codeSource: SyncCodeSource) async -> Bool {
        if let exchangeKey = syncCode.exchangeKey {
            let setupRole: SyncSetupRole = .receiver(.exchange, codeSource)
            await delegate?.controllerDidRecognizeCode(setupSource: .exchange, codeSource: codeSource, codeVersion: .v1)
            await reportV1CodeRecognized(codeSource: codeSource)
            guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
                return false
            }
            let flow = await state.prepareForNewFlow()
            return await handleExchangeKey(exchangeKey, codeSource: codeSource, flow: flow)
        } else if let recovery = syncCode.recovery {
            return await handleRecoveryCode(recovery, codeSource: codeSource)
        } else if let connectKey = syncCode.connect {
            let setupRole: SyncSetupRole = .receiver(.connect, codeSource)
            await delegate?.controllerDidRecognizeCode(setupSource: .connect, codeSource: codeSource, codeVersion: .v1)
            await reportV1CodeRecognized(codeSource: codeSource)
            guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
                return false
            }
            let flow = await state.prepareForNewFlow()
            return await handleConnectKey(connectKey, codeSource: codeSource, flow: flow)
        } else {
            // We shouldn't ever really reach this point
            assertionFailure("Shouldn't be able to parse SyncCode without any of the supported keys")
            await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: nil, setupRole: .receiver(.unknown, codeSource))
            return false
        }
    }

    private func startPairingV2PresenterMode() async throws -> PairingInfo {
        await attemptTracker?.recordStep(.preparingCode)
        let flow = await state.prepareForNewFlow()
        let coordinator = makePairingV2Coordinator()
        let payload = try await coordinator.startPresenting()
        let url: URL
        do {
            url = try createPairingV2QRCodeURL(payload)
        } catch {
            await coordinator.cancel()
            throw PairingV2OperationFailure(generationStage: .presenterGenerateCode, underlyingError: error)
        }

        await state.replacePairingV2Coordinator(with: coordinator)
        startPairingV2PresenterPolling(coordinator, flow: flow)

        return PairingInfo(pairingV2URL: url, deviceName: deviceName)
    }

    private func handlePairingV2(qrPayload: PairingV2QRCodePayload, codeSource: SyncCodeSource) async -> Bool {
        let setupRole: SyncSetupRole = .receiver(.exchange, codeSource)
        guard isPairingV2ScanningEnabled else {
            await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: nil, setupRole: setupRole)
            return false
        }
        await delegate?.controllerDidRecognizeCode(setupSource: .exchange, codeSource: codeSource, codeVersion: .v2)
        await attemptTracker?.recordConnectMethod(SyncSetupWideEventData.ConnectMethod(codeSource))
        guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
            return false
        }

        let flow = await state.prepareForNewFlow()
        let coordinator = makePairingV2Coordinator()
        await state.replacePairingV2Coordinator(with: coordinator)
        defer {
            Task {
                await self.state.clearPairingV2Coordinator(coordinator)
            }
        }

        var errorStage = SyncSetupErrorStage.codeRead
        do {
            try await coordinator.startScanning(qrPayload: qrPayload)
            errorStage = .pairingSession
            let completion = try await pollPairingV2UntilFinished(coordinator)
            await handlePairingV2Completion(completion, coordinator: coordinator, setupRole: setupRole)
            return true
        } catch SyncError.accountAlreadyExists where coordinator.supportsRecoveryCodeDone {
            guard await state.isCurrentFlow(flow) else {
                return false
            }
            let shouldEndFlowAfterReporting = coordinator.pendingRecoveryKey != nil
            let didSwitchAccounts = await handlePairingV2AccountAlreadyExists(coordinator, setupRole: setupRole, flow: flow)
            do {
                try await coordinator.completeAccountSwitch(didSucceed: didSwitchAccounts)
            } catch {
                await handlePairingV2PollingError(error, detectedDuring: .pairingSession, coordinator: coordinator, setupRole: setupRole, flow: flow)
                if shouldEndFlowAfterReporting, await state.isCurrentFlow(flow) {
                    await delegate?.controllerDidFinishReportingAccountSwitch(didSucceed: false)
                }
                return false
            }
            if shouldEndFlowAfterReporting, await state.isCurrentFlow(flow) {
                await delegate?.controllerDidFinishReportingAccountSwitch(didSucceed: didSwitchAccounts)
            }
            return didSwitchAccounts
        } catch {
            await handlePairingV2PollingError(error, detectedDuring: errorStage, coordinator: coordinator, setupRole: setupRole, flow: flow)
            return false
        }
    }

    private func startPairingV2PresenterPolling(_ coordinator: PairingV2Coordinator, flow: SyncConnectionFlow) {
        let task = Task { @MainActor in
            defer {
                Task {
                    await self.state.clearPairingV2Coordinator(coordinator)
                }
            }

            let setupRole = SyncSetupRole.sharer
            var didNotifyPeerConnected = false
            do {
                let completion = try await pollPairingV2UntilFinished(coordinator) { state in
                    guard !didNotifyPeerConnected && self.shouldDismissPairingV2PresenterCode(for: state) else {
                        return
                    }
                    didNotifyPeerConnected = true
                    await self.delegate?.controllerWillBeginTransmittingRecoveryKey()
                }
                await handlePairingV2Completion(completion, coordinator: coordinator, setupRole: setupRole)
            } catch {
                await handlePairingV2PollingError(error, detectedDuring: .pairingSession, coordinator: coordinator, setupRole: setupRole, flow: flow)
            }
        }

        Task {
            await state.setPairingV2PresenterPollingTask(task, for: coordinator)
        }
    }

    private func handlePairingV2PollingError(_ error: Error,
                                             detectedDuring stage: SyncSetupErrorStage,
                                             coordinator: PairingV2Coordinator,
                                             setupRole: SyncSetupRole,
                                             flow: SyncConnectionFlow) async {
        if let pairingV2Error = error as? PairingV2Error, pairingV2Error == .cancelled {
            return
        }

        guard await state.isActivePairingV2Coordinator(coordinator) else {
            return
        }
        await attemptTracker?.stopAwaitingJoiner()

        let timeoutStage: SyncSetupTimeoutStage?
        if let syncError = error as? SyncError, syncError == .pollingDidTimeOut {
            timeoutStage = self.timeoutStage(for: coordinator.state)
        } else {
            timeoutStage = nil
        }

        await coordinator.closeAfterLocalError()

        if let operationFailure = error as? PairingV2OperationFailure {
            await reportError(.pairingV2OperationFailure(operationFailure.context), underlyingError: operationFailure.underlyingError, setupRole: setupRole, flow: flow)
        } else if let syncError = error as? SyncError {
            await handlePairingV2SyncError(syncError, timeoutStage: timeoutStage, coordinator: coordinator, setupRole: setupRole, flow: flow)
        } else if let pairingV2Error = error as? PairingV2Error {
            await reportError(pairingV2ConnectionError(for: pairingV2Error), underlyingError: nil, failureDetail: pairingV2Error, setupRole: setupRole, flow: flow)
        } else if let cryptoError = error as? PairingV2MessageCryptoError {
            await reportError(pairingV2CryptoConnectionError(for: cryptoError, detectedDuring: stage), underlyingError: cryptoError, setupRole: setupRole, flow: flow)
        } else {
            await reportError(.unexpectedFailure, underlyingError: error, setupRole: setupRole, flow: flow)
        }
    }

    private func handlePairingV2SyncError(_ error: SyncError,
                                          timeoutStage: SyncSetupTimeoutStage?,
                                          coordinator: PairingV2Coordinator,
                                          setupRole: SyncSetupRole,
                                          flow: SyncConnectionFlow) async {
        switch error {
        case .pollingDidTimeOut:
            await reportError(.pairingV2SessionTimedOut(timeoutStage: timeoutStage), underlyingError: nil, failureDetail: error, setupRole: setupRole, flow: flow)
        case .accountAlreadyExists:
            _ = await handlePairingV2AccountAlreadyExists(coordinator, setupRole: setupRole, flow: flow)
        default:
            await reportError(.transportFailure, underlyingError: error, setupRole: setupRole, flow: flow)
        }
    }

    private func timeoutStage(for state: PairingV2State) -> SyncSetupTimeoutStage? {
        switch state {
        case .waitingForPeerHello:
            return .waitingForPeerHello
        case .waitingForPeerStatus:
            return .waitingForPeerStatus
        case .hostWaitingForConfirmation,
                .joinerWaitingForConfirmation:
            return .waitingForConfirmation
        case .hostPreparingRecoveryCode,
                .hostSendingRecoveryCode:
            return .waitingForRecoveryCode
        case .joinerWaitingForRecoveryCode(let session):
            return session.hasHostConfirmed ? .waitingForRecoveryCode : .waitingForHostConfirmation
        case .hostWaitingForJoinStatus,
                .hostJoinOutcomeUnknown:
            return .waitingForJoinStatus
        case .joinerLoggingIn:
            return .loggingIn
        case .idle,
                .completed,
                .failed:
            return nil
        }
    }

    private func handlePairingV2AccountAlreadyExists(_ coordinator: PairingV2Coordinator,
                                                     setupRole: SyncSetupRole,
                                                     flow: SyncConnectionFlow) async -> Bool {
        guard await state.isCurrentFlow(flow) else {
            return false
        }
        if let recoveryKey = coordinator.pendingRecoveryKey {
            return await delegate?.controllerDidFindTwoAccountsDuringRecovery(
                recoveryKey,
                setupRole: setupRole,
                shouldPromptBeforeSwitchingAccounts: false,
                shouldDeferEndingFlow: coordinator.supportsRecoveryCodeDone
            ) ?? false
        } else {
            await reportError(.failedToLogIn, underlyingError: SyncError.accountAlreadyExists, setupRole: setupRole, flow: flow)
            return false
        }
    }

    private func pairingV2CryptoConnectionError(for error: PairingV2MessageCryptoError,
                                                detectedDuring stage: SyncSetupErrorStage) -> SyncConnectionError {
        switch error {
        case .unsupportedVersion(let version):
            return unsupportedVersionConnectionError(for: version, supportedMajor: PairingV2ProtocolVersion.supportedMajor, detectedDuring: stage)
        default:
            return stage == .codeRead ? .unableToRecognizeCode : .unreadablePairingMessage
        }
    }

    private func pollPairingV2UntilFinished(_ coordinator: PairingV2Coordinator,
                                            onDidPoll: ((PairingV2State) async -> Void)? = nil) async throws -> PairingV2State.Completion {
        var lastReportedJoinStatus: PairingV2JoinStatus?
        return try await coordinator.pollUntilFinished(
            timeout: pairingV2PollingTimeout,
            pollInterval: pairingV2PollIntervalNanoseconds) { state in
            if let status = coordinator.joinStatus, status != lastReportedJoinStatus {
                lastReportedJoinStatus = status
                await self.delegate?.controllerDidUpdatePairingV2JoinStatus(status)
            }
            await onDidPoll?(state)
        }
    }

    private func handlePairingV2Completion(_ completion: PairingV2State.Completion,
                                           coordinator: PairingV2Coordinator,
                                           setupRole: SyncSetupRole) async {
        switch completion {
        case .loggedIn:
            await delegate?.controllerDidCompleteLogin(registeredDevices: coordinator.completedRegisteredDevices ?? [], isRecovery: false, setupRole: setupRole)
        case .recoveryCodeSent(let credentialKind):
            let shouldWaitForDevicesToChange = credentialKind == .ddg && !coordinator.supportsRecoveryCodeDone
            await delegate?.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: shouldWaitForDevicesToChange)
        case .alreadyConnected:
            await delegate?.controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: setupRole)
        }
    }

    private func shouldDismissPairingV2PresenterCode(for state: PairingV2State) -> Bool {
        switch state {
        case .hostPreparingRecoveryCode,
             .hostSendingRecoveryCode,
             .hostWaitingForJoinStatus,
             .hostJoinOutcomeUnknown,
             .joinerWaitingForRecoveryCode,
             .joinerLoggingIn,
             .completed(.recoveryCodeSent),
             .completed(.loggedIn):
            return true
        case .idle,
             .waitingForPeerHello,
             .waitingForPeerStatus,
             .hostWaitingForConfirmation,
             .joinerWaitingForConfirmation,
             .completed(.alreadyConnected),
             .failed:
            return false
        }
    }

    func loginAndShowDeviceConnected(recoveryKey: SyncCode.RecoveryKey, isRecovery: Bool, setupRole: SyncSetupRole) async throws {
        let registeredDevices = try await syncService.login(recoveryKey, deviceName: deviceName, deviceType: deviceType)
        await delegate?.controllerDidCompleteLogin(registeredDevices: registeredDevices, isRecovery: isRecovery, setupRole: setupRole)
    }

    private func remoteConnect() throws -> RemoteConnecting {
        try dependencies.createRemoteConnector()
    }

    private func remoteExchange() throws -> RemoteKeyExchanging {
        try dependencies.createRemoteKeyExchanger()
    }

    private func startExchangePolling(_ exchanger: RemoteKeyExchanging, flow: SyncConnectionFlow) {
        Task { @MainActor in
            guard await state.isCurrentFlow(flow) else {
                return
            }
            let exchangeMessage: ExchangeMessage
            do {
                guard let message = try await exchanger.pollForPublicKey() else {
                    // Polling likely cancelled
                    return
                }
                exchangeMessage = message
            } catch {
                await reportError(.failedToFetchPublicKey, underlyingError: error, setupRole: .sharer, flow: flow)
                return
            }

            await reportV1Peer(role: .host, connectMethod: .showCode)
            attemptTracker?.recordStep(.codeAcceptedByOtherDevice)
            attemptTracker?.recordStep(.preparingSync)
            await delegate?.controllerWillBeginTransmittingRecoveryKey()
            do {
                try await syncService.transmitExchangeRecoveryKey(for: exchangeMessage)
            } catch {
                await reportError(.failedToTransmitExchangeRecoveryKey, underlyingError: error, setupRole: .sharer, flow: flow)
                exchanger.stopPolling()
                return
            }

            attemptTracker?.endAsHost(peerOutcome: .unknown)
            delegate?.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: true)
            exchanger.stopPolling()
        }
    }

    private func startConnectPolling(_ connector: RemoteConnecting, flow: SyncConnectionFlow) {
        Task { @MainActor in
            guard await state.isCurrentFlow(flow) else {
                return
            }
            let recoveryKey: SyncCode.RecoveryKey
            do {
                guard let key = try await connector.pollForRecoveryKey() else {
                    // Polling likely cancelled
                    return
                }
                recoveryKey = key
            } catch {
                await reportError(.failedToFetchConnectRecoveryKey, underlyingError: error, setupRole: .sharer, flow: flow)
                return
            }

            await reportV1Peer(role: .joiner, connectMethod: .showCode)
            attemptTracker?.recordStep(.codeAcceptedByOtherDevice)
            delegate?.controllerDidReceiveRecoveryKey()

            guard await shouldContinueServerSyncOperation(setupRole: .sharer) else {
                return
            }
            attemptTracker?.recordStep(.preparingSync)

            do {
                try await loginAndShowDeviceConnected(recoveryKey: recoveryKey, isRecovery: false, setupRole: .sharer)
            } catch {
                await reportError(SyncConnectionError(loginError: error), underlyingError: error, setupRole: .sharer, flow: flow)
            }
        }
    }

    private func handleExchangeKey(_ exchangeKey: SyncCode.ExchangeKey, codeSource: SyncCodeSource, flow: SyncConnectionFlow) async -> Bool {
        let exchangeInfo: ExchangeInfo
        let setupRole: SyncSetupRole = .receiver(.exchange, codeSource)
        await reportV1Peer(role: .joiner, connectMethod: SyncSetupWideEventData.ConnectMethod(codeSource))
        await attemptTracker?.recordStep(.preparingSync)
        do {
            exchangeInfo = try await self.syncService.transmitGeneratedExchangeInfo(exchangeKey, deviceName: deviceName)
        } catch {
            await reportError(.failedToTransmitExchangeKey, underlyingError: error, setupRole: setupRole, flow: flow)
            return false
        }

        do {
            guard let recoveryKey = try await self.remoteExchangeRecoverer(exchangeInfo: exchangeInfo).pollForRecoveryKey() else {
                // Polling likelly cancelled.
                return false
            }
            return await handleRecoveryKey(recoveryKey, isRecovery: false, setupRole: setupRole, flow: flow)
        } catch SyncError.pollingDidTimeOut {
            await reportError(.pollingForRecoveryKeyTimedOut, underlyingError: nil, setupRole: setupRole, flow: flow)
            return false
        } catch {
            await reportError(.failedToFetchExchangeRecoveryKey, underlyingError: error, setupRole: setupRole, flow: flow)
            return false
        }
    }

    private func remoteExchangeRecoverer(exchangeInfo: ExchangeInfo) throws -> RemoteExchangeRecovering {
        return try dependencies.createRemoteExchangeRecoverer(exchangeInfo)
    }

    private func handleRecoveryCode(_ recovery: SyncCode.Recovery, codeSource: SyncCodeSource) async -> Bool {
        let setupRole: SyncSetupRole = .receiver(.recovery, codeSource)

        if case .v2(let recoveryKey) = recovery {
            guard isPairingV2ScanningEnabled else {
                await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: nil, setupRole: setupRole)
                return false
            }
            guard recoveryKey.cid != SyncCode.RecoveryKeyV2.thirdPartyCredentialId else {
                await delegate?.controllerDidError(.unsupportedThirdPartyRecoveryCode, underlyingError: nil, setupRole: setupRole)
                return false
            }
        }

        let recoveryKey: SyncCode.RecoveryKey
        do {
            recoveryKey = try recovery.defaultCredentialRecoveryKey()
        } catch {
            await delegate?.controllerDidError(.unableToRecognizeCode, underlyingError: error, setupRole: .receiver(.unknown, codeSource))
            return false
        }

        await delegate?.controllerDidRecognizeCode(setupSource: .recovery, codeSource: codeSource, codeVersion: recovery.syncSetupCodeVersion)
        await attemptTracker?.recordRecoveryCodeEntered(connectMethod: SyncSetupWideEventData.ConnectMethod(codeSource))
        guard await shouldContinueServerSyncOperation(setupRole: setupRole) else {
            return false
        }
        let flow = await state.prepareForNewFlow()
        await attemptTracker?.recordStep(.preparingSync)
        return await handleRecoveryKey(recoveryKey, isRecovery: true, setupRole: setupRole, flow: flow)
    }

    private func handleRecoveryKey(_ recoveryKey: SyncCode.RecoveryKey,
                                   isRecovery: Bool,
                                   setupRole: SyncSetupRole,
                                   flow: SyncConnectionFlow) async -> Bool {
        do {
            try await loginAndShowDeviceConnected(recoveryKey: recoveryKey, isRecovery: isRecovery, setupRole: setupRole)
            return true
        } catch {
            await handleRecoveryCodeLoginError(recoveryKey: recoveryKey, error: error, setupRole: setupRole, flow: flow)
            return false
        }
    }

    private func handleConnectKey(_ connectKey: SyncCode.ConnectCode, codeSource: SyncCodeSource, flow: SyncConnectionFlow) async -> Bool {
        var shouldShowSyncEnabled = true
        await reportV1Peer(role: .host, connectMethod: SyncSetupWideEventData.ConnectMethod(codeSource))
        await attemptTracker?.recordStep(.preparingSync)

        if syncService.account == nil {
            do {
                try await syncService.createAccount(deviceName: deviceName, deviceType: deviceType)
                await attemptTracker?.recordStep(.accountCreated)
                await delegate?.controllerDidCreateSyncAccount(shouldShowSyncEnabled: true)
                shouldShowSyncEnabled = false
            } catch {
                Task {
                    await reportError(.failedToCreateAccount, underlyingError: error, setupRole: .receiver(.connect, codeSource), flow: flow)
                }
                return false
            }
        }
        do {
            try await syncService.transmitRecoveryKey(connectKey)
            await attemptTracker?.endAsHost(peerOutcome: .unknown)
            await delegate?.controllerDidCompleteAccountConnection(shouldShowSyncEnabled: shouldShowSyncEnabled, setupSource: .connect, codeSource: codeSource)
        } catch {
            await reportError(.failedToTransmitConnectRecoveryKey, underlyingError: error, setupRole: .receiver(.connect, codeSource), flow: flow)
            return false
        }

        return true
    }

    private func handleRecoveryCodeLoginError(recoveryKey: SyncCode.RecoveryKey,
                                              error: Error,
                                              setupRole: SyncSetupRole,
                                              flow: SyncConnectionFlow) async {
        guard await state.isCurrentFlow(flow) else {
            return
        }
        if syncService.account != nil {
            await delegate?.controllerDidFindTwoAccountsDuringRecovery(
                recoveryKey,
                setupRole: setupRole,
                shouldPromptBeforeSwitchingAccounts: true,
                shouldDeferEndingFlow: false)
        } else {
            await reportError(SyncConnectionError(loginError: error), underlyingError: error, setupRole: setupRole, flow: flow)
        }
    }

    private func reportError(_ error: SyncConnectionError,
                             underlyingError: Error?,
                             failureDetail: Error? = nil,
                             setupRole: SyncSetupRole,
                             flow: SyncConnectionFlow) async {
        guard await state.isCurrentFlow(flow) else {
            return
        }
        if let failureDetail {
            await attemptTracker?.recordFailureDetail(failureDetail)
        }
        await delegate?.controllerDidError(error, underlyingError: underlyingError, setupRole: setupRole)
    }

    private func reportV1CodePreparation() async {
        await attemptTracker?.recordFlowVersion(.v1)
        await attemptTracker?.recordStep(.preparingCode)
    }

    private func reportV1CodeRecognized(codeSource: SyncCodeSource) async {
        await attemptTracker?.recordFlowVersion(.v1)
        await attemptTracker?.recordConnectMethod(SyncSetupWideEventData.ConnectMethod(codeSource))
    }

    private func reportV1Peer(role: SyncSetupWideEventData.Role, connectMethod: SyncSetupWideEventData.ConnectMethod) async {
        await attemptTracker?.recordFlowVersion(.v1)
        await attemptTracker?.recordPeer(role: role, kind: .ddg)
        await attemptTracker?.recordConnectMethod(connectMethod)
    }

    private func shouldContinueServerSyncOperation(setupRole: SyncSetupRole) async -> Bool {
        await delegate?.controllerWillPerformServerSyncOperation(setupRole: setupRole) ?? true
    }

    private func makePairingV2Coordinator() -> PairingV2Coordinator {
        let canUseExchangeV2Point1 = dependencies.syncFeatureFlags.canUseExchangeV2Point1()
        let joinStatusDeadline = PairingV2PollingDefaults.resolvedJoinStatusDeadline(
            from: dependencies.privacyConfigurationManager.privacyConfig.settings(for: .sync)
        )
        return PairingV2Coordinator(
            syncService: syncService,
            messageExchanger: dependencies.createPairingV2MessageExchanger(),
            deviceName: deviceName,
            deviceType: deviceType,
            flags: PairingV2RolloutFlags(isV2ScanningEnabled: isPairingV2ScanningEnabled,
                                         isV2CodeEnabled: isPairingV2PresentationEnabled),
            canSendExchangeChannelSecret: dependencies.syncFeatureFlags.canSendExchangeChannelSecret(),
            advertisedVersion: canUseExchangeV2Point1 ? .v2Point1 : .v2,
            confirmationDelegate: self,
            joinStatusDeadline: joinStatusDeadline,
            makeKeyPair: makePairingV2KeyPair
        )
    }

    private func pairingV2ConnectionError(for error: PairingV2Error) -> SyncConnectionError {
        switch error {
        case .recoveryCodePreparationFailed:
            return .recoveryCodePreparationFailed
        case .missingThirdPartyCredential:
            return .missingThirdPartyCredential
        case .undecryptableThirdPartyCredential:
            return .undecryptableThirdPartyCredential
        case .accountCreationFailed:
            return .accountCreationFailed
        case .accountExtendFailed:
            return .accountExtendFailed
        case .recoveryCodeSendFailed:
            return .transportFailure
        case .missingThirdPartyKey:
            return .missingThirdPartyKey
        case .localStorageFailed:
            return .localStorageFailed
        case .invalidCredentials:
            return .invalidCredentials
        case .loginFailed:
            return .transportFailure
        case .peerDisconnected:
            return .transportFailure
        case .peerCancelled:
            return .syncCancelledFromOtherDevice
        case .upgradeFailed:
            return .accountUpgradeFailed
        case .nativeCredentialAlreadyPresent:
            return .thirdPartyAccountAlreadyUpgraded
        case .recoveryCodeDenied:
            return .syncCancelledFromOtherDevice
        case .recoveryCodeUnavailable:
            return .peerRecoveryCodeUnavailable
        case .unsupportedVersion(let version):
            return unsupportedVersionConnectionError(for: version, supportedMajor: PairingV2ProtocolVersion.supportedMajor, detectedDuring: .pairingSession)
        case .v2ScanningDisabled, .unknownCode, .unsupportedFlow:
            return .unableToRecognizeCode
        case .secondHello:
            return .unexpectedSecondHello
        case .unexpectedEvent:
            return .unexpectedEvent
        case .pairingSessionNotReady:
            return .pairingSessionNotReady
        case .relayChannelUnavailable, .relayChannelExpired:
            return .relayChannelUnavailable
        case .cancelled:
            return .syncCancelledFromOtherDevice
        }
    }

    private func syncCodeDecodingConnectionError(for error: Error) -> SyncConnectionError {
        guard let error = error as? SyncCode.RecoveryCodeVersionError,
              case .unsupported(let version) = error else {
            return .unableToRecognizeCode
        }
        guard isPairingV2ScanningEnabled else {
            return .unableToRecognizeCode
        }
        return unsupportedVersionConnectionError(for: version, supportedMajor: SyncCode.Recovery.supportedMajor, detectedDuring: .codeRead)
    }

    private func unsupportedVersionConnectionError(for version: String,
                                                   supportedMajor: Int,
                                                   detectedDuring stage: SyncSetupErrorStage) -> SyncConnectionError {
        guard let major = SyncProtocolVersion.parseMajor(version),
              major > supportedMajor else {
            return stage == .codeRead ? .unableToRecognizeCode : .unreadablePairingMessage
        }
        return .updateRequired(detectedDuring: stage)
    }
}

private extension SyncCode.Recovery {

    var syncSetupCodeVersion: SyncSetupCodeVersion {
        switch self {
        case .v1:
            return .v1
        case .v2:
            return .v2
        }
    }
}

@MainActor
public extension SyncConnectionControllerDelegate {
    func controllerDidRecognizeCode(setupSource _: SyncSetupSource, codeSource _: SyncCodeSource) async {
    }

    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion _: SyncSetupCodeVersion) async {
        await controllerDidRecognizeCode(setupSource: setupSource, codeSource: codeSource)
    }

    func controllerWillPerformServerSyncOperation(setupRole _: SyncSetupRole) async -> Bool {
        true
    }

    func controllerShouldAllowPairingV2PeerToJoin(peerName _: String?, peerKind _: PairingV2DeviceKind) async -> Bool {
        false
    }

    func controllerShouldJoinPairingV2Peer(peerName _: String?, peerKind _: PairingV2DeviceKind) async -> Bool {
        false
    }

    func controllerDismissPairingV2Confirmation() async {
    }

    func controllerDidUpdatePairingV2JoinStatus(_ status: PairingV2JoinStatus) {
    }

    func controllerDidSendPairingV2JoinReport(_ report: PairingV2JoinReport) {
    }

    func controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole _: SyncSetupRole) {
    }

    func controllerDidFinishReportingAccountSwitch(didSucceed _: Bool) {
    }
}

extension SyncConnectionController: PairingV2ConfirmationDelegate {

    func pairingV2CoordinatorShouldAllowPeerToJoin(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        await reportConfirmationScreen(role: .host, peerKind: peerKind)
        let isConfirmed = await delegate?.controllerShouldAllowPairingV2PeerToJoin(peerName: peerName, peerKind: peerKind) ?? false
        await reportConfirmation(isConfirmed)
        return isConfirmed
    }

    func pairingV2CoordinatorShouldJoinPeer(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        await reportConfirmationScreen(role: .joiner, peerKind: peerKind)
        let isConfirmed = await delegate?.controllerShouldJoinPairingV2Peer(peerName: peerName, peerKind: peerKind) ?? false
        await reportConfirmation(isConfirmed)
        return isConfirmed
    }

    func pairingV2CoordinatorDismissConfirmation() async {
        await delegate?.controllerDismissPairingV2Confirmation()
    }

    func pairingV2CoordinatorDidCreateSyncAccount(credentialKind: PairingV2DeviceKind) async {
        await attemptTracker?.recordStep(.accountCreated)
        await delegate?.controllerDidCreateSyncAccount(shouldShowSyncEnabled: credentialKind == .ddg)
    }

    func pairingV2CoordinatorDidSendJoinReport(_ report: PairingV2JoinReport) async {
        await delegate?.controllerDidSendPairingV2JoinReport(report)
    }

    func pairingV2CoordinatorDidChangeState(_ state: PairingV2State, negotiatedVersion: PairingV2ProtocolVersion) async {
        switch state {
        case .waitingForPeerStatus(let session):
            await attemptTracker?.recordFlowVersion(SyncSetupWideEventData.FlowVersion(negotiatedVersion))
            if session.localClient.isPresenter {
                await attemptTracker?.recordConnectMethod(.showCode)
                await attemptTracker?.recordStep(.codeAcceptedByOtherDevice)
            }
        case .hostWaitingForConfirmation(let session, _):
            await reportPeer(role: .host, session: session)
        case .joinerWaitingForConfirmation(let session):
            await reportPeer(role: .joiner, session: session)
        case .hostPreparingRecoveryCode, .joinerLoggingIn:
            await attemptTracker?.recordStep(.preparingSync)
        case .joinerWaitingForRecoveryCode(let session):
            await attemptTracker?.recordStep(session.hasHostConfirmed ? .preparingSync : .waitingForConfirmation)
        case .hostWaitingForJoinStatus:
            await attemptTracker?.recordHostAwaitingJoiner()
        case .completed(.recoveryCodeSent):
            await attemptTracker?.endAsHost(peerOutcome: .unknown)
        default:
            break
        }
    }

    func pairingV2CoordinatorDidReceiveJoinerMessage(_ message: PairingV2ApplicationMessage) async {
        guard let peerOutcome = SyncSetupWideEventData.PeerOutcome(joinerMessage: message) else {
            return
        }
        await attemptTracker?.recordJoinerOutcome(peerOutcome)
    }

    private func reportPeer(role: SyncSetupWideEventData.Role, session: PairingV2Session) async {
        guard let peerKind = session.peerStatus?.kind else {
            return
        }
        await attemptTracker?.recordPeer(role: role, kind: SyncSetupWideEventData.PeerKind(peerKind))
    }

    private func reportConfirmationScreen(role: SyncSetupWideEventData.Role, peerKind: PairingV2DeviceKind) async {
        await attemptTracker?.recordPeer(role: role, kind: SyncSetupWideEventData.PeerKind(peerKind))
        await attemptTracker?.recordStep(.confirmationScreen)
    }

    private func reportConfirmation(_ isConfirmed: Bool) async {
        guard isConfirmed else {
            return
        }
        await attemptTracker?.recordStep(.syncConfirmation)
    }
}

private extension SyncSetupWideEventData.ConnectMethod {

    init(_ codeSource: SyncCodeSource) {
        switch codeSource {
        case .qrCode:
            self = .scanCode
        case .pastedCode:
            self = .pasteCode
        case .deepLink:
            self = .link
        }
    }
}

private extension SyncSetupWideEventData.PeerKind {

    init(_ kind: PairingV2DeviceKind) {
        switch kind {
        case .ddg:
            self = .ddg
        case .thirdParty:
            self = .thirdParty
        }
    }
}

private extension SyncSetupWideEventData.PeerOutcome {

    init?(joinerMessage: PairingV2ApplicationMessage) {
        switch joinerMessage {
        case .recoveryCodeDone(let message):
            switch message.reason {
            case .success:
                self = .success
            case .loginFailed, .scopeRejected:
                self = .failure
            case .unknown:
                self = .unknown
            }
        case .bye(let message):
            switch message.reason {
            case .cancelled:
                self = .cancelled
            case .error:
                self = .failure
            case .unknown:
                self = .unknown
            case .done:
                return nil
            }
        default:
            return nil
        }
    }
}

private extension SyncSetupWideEventData.FlowVersion {

    init(_ version: PairingV2ProtocolVersion) {
        self = version >= .v2Point1 ? .v21 : .v2
    }
}
