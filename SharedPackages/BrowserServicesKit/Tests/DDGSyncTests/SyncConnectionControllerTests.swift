//
//  SyncConnectionControllerTests.swift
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

import XCTest
import Combine
import Persistence
import PrivacyConfig
import Common
@_spi(Testing) import WideEvent
@testable import DDGSync

// MARK: - Remote Polling Mocks

final class MockRemoteExchangeRecovering: RemoteExchangeRecovering {
    var pollForRecoveryKeyCalled = 0
    var pollForRecoveryKeyResult: SyncCode.RecoveryKey?
    var pollForRecoveryKeyError: Error?
    var stopPollingCalled = 0

    func pollForRecoveryKey() async throws -> SyncCode.RecoveryKey? {
        pollForRecoveryKeyCalled += 1
        if let error = pollForRecoveryKeyError { throw error }
        return pollForRecoveryKeyResult
    }

    func stopPolling() {
        stopPollingCalled += 1
    }
}

// MARK: - Delegate Mock

final class MockSyncConnectionControllerDelegate: SyncConnectionControllerDelegate {
    var didBeginTransmittingRecoveryKeyCalled = { }
    var didFinishTransmittingRecoveryKeyCalled = { }
    var didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange: Bool?
    var didReceiveRecoveryKeyCalled = { }
    var didRecognizeScannedCodeCalled = { }
    var willPerformServerSyncOperationCalled = { }
    var didCreateSyncAccountCalled = { }
    var didCreateSyncAccountShouldShowSyncEnabled: Bool?
    var didCompleteAccountConnectionValue: Bool?
    var didCompleteLoginDevices: [RegisteredDevice]?
    var didCompletePairingWithAlreadyConnectedAccountCalled = { }
    var didCompletePairingWithAlreadyConnectedAccountSetupRole: SyncSetupRole?
    var pairingV2JoinStatuses: [PairingV2JoinStatus] = []
    var didFindTwoAccountsDuringRecoveryCalled: SyncCode.RecoveryKey?
    var didFindTwoAccountsDuringRecoveryShouldPromptBeforeSwitchingAccounts: Bool?
    var didFindTwoAccountsDuringRecoveryShouldDeferEndingFlow: Bool?
    var didSwitchAccountsDuringRecovery = false
    var didFinishReportingAccountSwitchCalled = { }
    var didErrorCalled = { }
    var didErrorErrors: (error: SyncConnectionError, underlyingError: Error?)?
    var shouldContinueServerSyncOperation = true
    var shouldAllowPairingV2PeerToJoin = true
    var allowPairingV2PeerToJoinHandler: (() async -> Bool)?
    var dismissPairingV2ConfirmationCalled = { }
    var dismissPairingV2ConfirmationHandler: (() async -> Void)?
    var shouldJoinPairingV2Peer = true
    var willPerformServerSyncOperationCallCount = 0

    func controllerWillBeginTransmittingRecoveryKey() async {
        didBeginTransmittingRecoveryKeyCalled()
    }

    func controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: Bool) {
        didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange = shouldWaitForDevicesToChange
        didFinishTransmittingRecoveryKeyCalled()
    }

    func controllerDidReceiveRecoveryKey() {
        didReceiveRecoveryKeyCalled()
    }

    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) async {
        didRecognizeScannedCodeCalled()
    }

    func controllerWillPerformServerSyncOperation(setupRole _: SyncSetupRole) async -> Bool {
        willPerformServerSyncOperationCallCount += 1
        willPerformServerSyncOperationCalled()
        return shouldContinueServerSyncOperation
    }

    func controllerShouldAllowPairingV2PeerToJoin(peerName _: String?, peerKind _: PairingV2DeviceKind) async -> Bool {
        if let allowPairingV2PeerToJoinHandler {
            return await allowPairingV2PeerToJoinHandler()
        }
        return shouldAllowPairingV2PeerToJoin
    }

    func controllerDismissPairingV2Confirmation() async {
        dismissPairingV2ConfirmationCalled()
        await dismissPairingV2ConfirmationHandler?()
    }

    func controllerShouldJoinPairingV2Peer(peerName _: String?, peerKind _: PairingV2DeviceKind) async -> Bool {
        shouldJoinPairingV2Peer
    }

    func controllerDidCreateSyncAccount(shouldShowSyncEnabled: Bool) {
        didCreateSyncAccountShouldShowSyncEnabled = shouldShowSyncEnabled
        didCreateSyncAccountCalled()
    }

    func controllerDidCompleteAccountConnection(shouldShowSyncEnabled: Bool, setupSource: SyncSetupSource, codeSource: SyncCodeSource) {
        didCompleteAccountConnectionValue = shouldShowSyncEnabled
    }

    func controllerDidCompleteLogin(registeredDevices: [RegisteredDevice], isRecovery: Bool, setupRole: SyncSetupRole) {
        didCompleteLoginDevices = registeredDevices
    }

    func controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: SyncSetupRole) {
        didCompletePairingWithAlreadyConnectedAccountSetupRole = setupRole
        didCompletePairingWithAlreadyConnectedAccountCalled()
    }

    func controllerDidUpdatePairingV2JoinStatus(_ status: PairingV2JoinStatus) {
        pairingV2JoinStatuses.append(status)
    }

    func controllerDidFindTwoAccountsDuringRecovery(_ recoveryKey: SyncCode.RecoveryKey,
                                                    setupRole: SyncSetupRole,
                                                    shouldPromptBeforeSwitchingAccounts: Bool,
                                                    shouldDeferEndingFlow: Bool) async -> Bool {
        didFindTwoAccountsDuringRecoveryCalled = recoveryKey
        didFindTwoAccountsDuringRecoveryShouldPromptBeforeSwitchingAccounts = shouldPromptBeforeSwitchingAccounts
        didFindTwoAccountsDuringRecoveryShouldDeferEndingFlow = shouldDeferEndingFlow
        return didSwitchAccountsDuringRecovery
    }

    func controllerDidFinishReportingAccountSwitch(didSucceed _: Bool) {
        didFinishReportingAccountSwitchCalled()
    }

    func controllerDidError(_ error: SyncConnectionError, underlyingError: (any Error)?, setupRole: SyncSetupRole) async {
        didErrorErrors = (error, underlyingError)
        didErrorCalled()
    }
}

// MARK: - Test Suite

@_spi(Testing) import Networking

final class SyncConnectionControllerTests: XCTestCase {

    private static let validExchangeCode: String = "eyJleGNoYW5nZV9rZXkiOnsicHVibGljX2tleSI6InlcL2xScDZjOUtUVnNHT0ZXS2djblYrQlE4RlFMUFBxNmplVzRtUzE2OUNRPSIsImtleV9pZCI6IjAwRkY1NDNELUMzMjctNDMzNS1CM0NBLTU1MUQyOTUxOTNGQSJ9fQ=="
    private static let validConnectCode: String = "eyJjb25uZWN0Ijp7ImRldmljZV9pZCI6IjdFMTU2NTIyLTk0MDktNEZFOS1BRkY2LUFBNTM4MzIwRDhENCIsInNlY3JldF9rZXkiOiJsN1MxZFBVNkZXUW5oVkczK0dnVjhmaEY4SVRKbE1KZG1xTTRVYkY3eTNrPSJ9fQ=="
    private static let validRecoveryCode: String = "eyJyZWNvdmVyeSI6eyJ1c2VyX2lkIjoiMUE0QjBCRUUtMDA2Qy00QjdELUI1MjQtNDBBNzc0RERFNDM0IiwicHJpbWFyeV9rZXkiOiJjU3d1R3FmbTJpbmNcL1JYRW4yTjVxT0x0RllBRU5MY0UwN0lLWFk3ZFI0TT0ifX0="
    private static let cachedPeerKeyPair: Result<PairingV2KeyPair, Error> = Result {
        try PairingV2KeyPairFactory.makeKeyPair(channelID: "peer-channel")
    }
    private static let pairingV2PollingTimeout: TimeInterval = 5
    private static let pairingV2PollIntervalNanoseconds: UInt64 = 1_000_000
    private var controller: SyncConnectionController!
    private var syncService: DDGSync!
    private var delegate: MockSyncConnectionControllerDelegate!
    private var dependencies: MockSyncDependencies!
    private var attemptWideEvent: WideEventMock!
    private var attemptTracker: SyncSetupAttemptTracker!
    private static let deviceName = "TestDeviceName"
    private static let deviceType = "TestDeviceType"

    @MainActor
    override func setUp() {
        super.setUp()
        resetControllerUnderTest()
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        controller = nil
        syncService = nil
        delegate = nil
        dependencies = nil
        super.tearDown()
    }

    // MARK: startExchangeMode

    func test_startExchangeMode_returnsExpectedPairingInfo() async throws {
        let expectedExchangeCode = "TestExchangerCode"
        let mockRemoteKeyExchanger: MockRemoteKeyExchanging = .init()
        dependencies.createRemoteKeyExchangerStub = mockRemoteKeyExchanger
        mockRemoteKeyExchanger.code = expectedExchangeCode
        let pairingInfo = try await controller.startExchangeMode()

        XCTAssertEqual(pairingInfo.base64Code, expectedExchangeCode)
        XCTAssertEqual(pairingInfo.deviceName, Self.deviceName)
    }

    func test_startExchangeMode_whenPairingV2CodeEnabled_returnsV2PairingInfo() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let pairingInfo = try await controller.startExchangeMode()
        let url = try XCTUnwrap(URL(string: pairingInfo.base64Code))
        let payload = try XCTUnwrap(PairingV2QRCodePayload(url: url))

        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertEqual(messageExchanger.openChannelCalls, [payload.channelId])
        XCTAssertEqual(pairingInfo.toURL(baseURL: URL(string: "https://example.com")!), url)
    }

    func test_startExchangeMode_whenChannelSecretFlagEnabled_authenticatesExchangeChannel() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canSendExchangeChannelSecret = { true }
        dependencies.canUseExchangeV2Point1 = { false }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let pairingInfo = try await controller.startExchangeMode()
        let payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        XCTAssertEqual(payload.version, "2")
        XCTAssertEqual(messageExchanger.openChannelAuthorizationSecrets.count, 1)
        XCTAssertNotNil(messageExchanger.openChannelAuthorizationSecrets[0])
        await controller.cancel()
    }

    func test_startExchangeMode_whenExchangeV21FlagEnabled_authenticatesExchangeChannel() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canSendExchangeChannelSecret = { false }
        dependencies.canUseExchangeV2Point1 = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let pairingInfo = try await controller.startExchangeMode()
        let payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        XCTAssertEqual(payload.version, "2.1")
        XCTAssertEqual(messageExchanger.openChannelAuthorizationSecrets.count, 1)
        XCTAssertNotNil(messageExchanger.openChannelAuthorizationSecrets[0])
        await controller.cancel()
    }

    func test_startExchangeMode_whenBothExchangeAuthenticationFlagsDisabled_doesNotAuthenticateExchangeChannel() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canSendExchangeChannelSecret = { false }
        dependencies.canUseExchangeV2Point1 = { false }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        _ = try await controller.startExchangeMode()

        XCTAssertEqual(messageExchanger.openChannelAuthorizationSecrets.count, 1)
        XCTAssertNil(messageExchanger.openChannelAuthorizationSecrets[0])
        await controller.cancel()
    }

    func test_startExchangeMode_whenVersionFlagChangesDuringChannelCreation_usesSnapshotUntilNextSession() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canSendExchangeChannelSecret = { false }
        var isV21Enabled = true
        var versionFlagReadCount = 0
        dependencies.canUseExchangeV2Point1 = {
            versionFlagReadCount += 1
            return isV21Enabled
        }
        let exchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = exchanger
        exchanger.openChannelHandler = { _ in isV21Enabled = false }

        let firstPairingInfo = try await controller.startExchangeMode()
        let firstPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: firstPairingInfo.base64Code))))

        XCTAssertEqual(firstPayload.version, "2.1")
        XCTAssertEqual(versionFlagReadCount, 1)
        XCTAssertNotNil(try XCTUnwrap(exchanger.openChannelAuthorizationSecrets.first))
        await controller.cancel()

        let secondPairingInfo = try await controller.startExchangeMode()
        let secondPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: secondPairingInfo.base64Code))))

        XCTAssertEqual(secondPayload.version, "2")
        XCTAssertEqual(versionFlagReadCount, 2)
        XCTAssertNil(try XCTUnwrap(exchanger.openChannelAuthorizationSecrets.last))
        await controller.cancel()
    }

    @MainActor
    func test_syncCodeEntered_whenVersionFlagChangesDuringChannelCreation_helloUsesLocalSnapshot() async throws {
        dependencies.canSendExchangeChannelSecret = { false }
        var isV21Enabled = true
        var versionFlagReadCount = 0
        dependencies.canUseExchangeV2Point1 = {
            versionFlagReadCount += 1
            return isV21Enabled
        }
        let exchanger = PairingV2MessageExchangingMock()
        exchanger.fetchMessagesError = PairingV2Error.cancelled
        exchanger.openChannelHandler = { _ in isV21Enabled = false }
        dependencies.createPairingV2MessageExchangerStub = exchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(version: "2", channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: XCTUnwrap(URL(string: "https://duckduckgo.com")))

        _ = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let envelope = try XCTUnwrap(exchanger.sendCalls.first?.messages.first)
        let message = try PairingV2MessageCrypto().decrypt(envelope, privateKey: peerKeyPair.privateKey)
        guard case .hello(let hello) = message else {
            return XCTFail("Expected hello")
        }
        XCTAssertEqual(hello.version, "2.1")
        XCTAssertEqual(envelope.version, "2")
        XCTAssertEqual(versionFlagReadCount, 1)
        XCTAssertNotNil(try XCTUnwrap(exchanger.openChannelAuthorizationSecrets.first))
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2KeyGenerationFails_throwsPresenterGenerateCodeFailure() async throws {
        resetControllerUnderTest(makePairingV2KeyPair: { throw TestError.nilValue })
        dependencies.isPairingV2CodeEnabled = { true }

        let failure = await pairingFailure {
            _ = try await controller.startExchangeMode()
        }

        XCTAssertEqual(failure?.context, PairingV2FailureContext(stage: .presenterGenerateCode, kind: nil))
        XCTAssertNotNil(failure?.underlyingError as? TestError)
    }

    func test_startExchangeMode_whenPairingV2ChannelOpenFails_throwsPresenterOpenFailure() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.openChannelHandler = { _ in
            throw PairingV2RelayRequestError(kind: .httpError, underlyingError: SyncError.unexpectedStatusCode(503))
        }
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let failure = await pairingFailure {
            _ = try await controller.startExchangeMode()
        }

        XCTAssertEqual(failure?.context, PairingV2FailureContext(stage: .presenterOpenOwnChannel, kind: .httpError))
        XCTAssertEqual(failure?.underlyingError as? SyncError, .unexpectedStatusCode(503))
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2QRCodeURLCreationFails_throwsPresenterGenerateCodeFailureAndClosesChannel() async throws {
        resetControllerUnderTest(createPairingV2QRCodeURL: { _ in throw TestError.nilValue })
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let failure = await pairingFailure {
            _ = try await controller.startExchangeMode()
        }

        XCTAssertEqual(failure?.context, PairingV2FailureContext(stage: .presenterGenerateCode, kind: nil))
        XCTAssertNotNil(failure?.underlyingError as? TestError)
        XCTAssertEqual(messageExchanger.closeChannelCalls.count, 1)
    }

    func test_startExchangeMode_whenPairingV2CodeEnabledAndPairingV2ScanningDisabled_returnsLegacyPairingInfo() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.isPairingV2ScanningEnabled = { false }
        let expectedExchangeCode = "TestExchangerCode"
        let mockRemoteKeyExchanger: MockRemoteKeyExchanging = .init()
        dependencies.createRemoteKeyExchangerStub = mockRemoteKeyExchanger
        mockRemoteKeyExchanger.code = expectedExchangeCode

        let pairingInfo = try await controller.startExchangeMode()

        XCTAssertEqual(pairingInfo.base64Code, expectedExchangeCode)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 0)
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2ScannerIsActive_cancelsScannerCoordinator() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let didOpenScannerChannel = expectation(description: "scanner channel opened")
        let didCloseScannerChannel = expectation(description: "scanner channel closed")
        var scannerChannelID: String?
        messageExchanger.openChannelHandler = { channelID in
            if scannerChannelID == nil {
                scannerChannelID = channelID
                didOpenScannerChannel.fulfill()
            }
        }
        messageExchanger.closeChannelHandler = { channelID in
            if channelID == scannerChannelID {
                didCloseScannerChannel.fulfill()
            }
        }

        let scannerTask = Task {
            await self.controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)
        }
        await fulfillment(of: [didOpenScannerChannel], timeout: 5)
        let openedScannerChannelID = try XCTUnwrap(scannerChannelID)

        _ = try await controller.startExchangeMode()

        await fulfillment(of: [didCloseScannerChannel], timeout: 5)
        XCTAssertTrue(messageExchanger.closeChannelCalls.contains(openedScannerChannelID))
        await controller.cancel()
        _ = await scannerTask.value
    }

    func test_startExchangeMode_whenConnectModeIsActive_stopsConnectPolling() async throws {
        let remoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = remoteConnector
        _ = try await controller.startConnectMode()

        let remoteExchanger = MockRemoteKeyExchanging()
        dependencies.createRemoteKeyExchangerStub = remoteExchanger
        _ = try await controller.startExchangeMode()

        XCTAssertEqual(remoteConnector.stopPollingCalled, 1)
    }

    @MainActor
    func test_startExchangeMode_whenLegacyConnectModeIsActiveAndPairingV2CodeEnabled_stopsConnectPolling() async throws {
        let remoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = remoteConnector
        _ = try await controller.startConnectMode()

        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        _ = try await controller.startExchangeMode()

        XCTAssertEqual(remoteConnector.stopPollingCalled, 1)
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2PresenterIsActiveAndPairingV2CodeDisabled_cancelsPresenterCoordinator() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let presenterInfo = try await controller.startExchangeMode()
        let presenterPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: presenterInfo.base64Code))))

        dependencies.isPairingV2CodeEnabled = { false }
        let remoteExchanger = MockRemoteKeyExchanging()
        dependencies.createRemoteKeyExchangerStub = remoteExchanger
        _ = try await controller.startExchangeMode()

        XCTAssertTrue(messageExchanger.closeChannelCalls.contains(presenterPayload.channelId))
    }

    func test_startExchangeMode_whenPairingV2CodeEnabledAndScopedAccessDisabled_returnsV2PairingInfo() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.isScopedAccessCredentialsEnabled = { false }
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let pairingInfo = try await controller.startExchangeMode()
        let url = try XCTUnwrap(URL(string: pairingInfo.base64Code))
        let payload = try XCTUnwrap(PairingV2QRCodePayload(url: url))

        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertEqual(messageExchanger.openChannelCalls, [payload.channelId])
        XCTAssertEqual(pairingInfo.toURL(baseURL: URL(string: "https://example.com")!), url)
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2PresenterCompletes_notifiesDelegate() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else {
                return []
            }
            if sequence == 0 {
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            }
            return try Self.encryptedPresenterPeerMessages(messages: [
                .recoveryCodeRequest(
                    .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                          name: "Peer",
                          kind: .ddg)
                )
            ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
        }

        let willBeginTransmitting = expectation(description: "will begin transmitting")
        delegate.didBeginTransmittingRecoveryKeyCalled = {
            willBeginTransmitting.fulfill()
        }
        let didFinishTransmitting = expectation(description: "did finish transmitting")
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            didFinishTransmitting.fulfill()
        }
        let didCloseChannel = expectation(description: "did close channel")
        messageExchanger.closeChannelHandler = { _ in
            didCloseChannel.fulfill()
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [willBeginTransmitting, didFinishTransmitting], timeout: 5)
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, true)
        await fulfillment(of: [didCloseChannel], timeout: 5)
        XCTAssertFalse(messageExchanger.closeChannelCalls.isEmpty)
    }

    @MainActor
    func test_startExchangeMode_whenPeerCancelsPendingConfirmation_notifiesCancellationBeforeRelayCleanupFinishes() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let confirmationPresented = expectation(description: "confirmation presented")
        let cancellationReported = expectation(description: "peer cancellation reported")
        let byeStarted = expectation(description: "teardown bye started")
        let allowByeToFinish = expectation(description: "allow teardown bye to finish")
        let channelClosed = expectation(description: "local channel closed after bye")
        messageExchanger.sendHandler = { messages, _ in
            let crypto = PairingV2MessageCrypto()
            for message in messages {
                if case .bye(let bye) = try crypto.decrypt(message, privateKey: peerKeyPair.privateKey) {
                    XCTAssertEqual(bye.reason, .done)
                    byeStarted.fulfill()
                    await self.fulfillment(of: [allowByeToFinish], timeout: 10)
                }
            }
        }
        messageExchanger.closeChannelHandler = { _ in
            channelClosed.fulfill()
        }
        var confirmationContinuation: CheckedContinuation<Bool, Never>?
        defer { confirmationContinuation?.resume(returning: false) }
        var events: [String] = []
        delegate.allowPairingV2PeerToJoinHandler = {
            await withCheckedContinuation { continuation in
                confirmationContinuation = continuation
                events.append("presented")
                confirmationPresented.fulfill()
            }
        }
        delegate.dismissPairingV2ConfirmationCalled = {
            events.append("dismissed")
            confirmationContinuation?.resume(returning: false)
            confirmationContinuation = nil
        }
        delegate.didBeginTransmittingRecoveryKeyCalled = {
            events.append("began transmitting")
        }
        delegate.didErrorCalled = {
            events.append("cancelled")
            cancellationReported.fulfill()
        }

        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else { return [] }
            if sequence == 0 {
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey, version: "2.1")),
                    .recoveryCodeRequest(.init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                                               name: "Peer", kind: .ddg))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            }
            await self.fulfillment(of: [confirmationPresented], timeout: 5)
            return try Self.encryptedPresenterPeerMessages(messages: [
                .bye(.init(reason: .cancelled))
            ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))
        await fulfillment(of: [byeStarted, cancellationReported], timeout: 5)

        XCTAssertEqual(events, ["presented", "dismissed", "cancelled"])
        XCTAssertEqual(delegate.didErrorErrors?.error, .syncCancelledFromOtherDevice)
        XCTAssertNil(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange)
        XCTAssertTrue(messageExchanger.closeChannelCalls.isEmpty)
        allowByeToFinish.fulfill()
        await fulfillment(of: [channelClosed], timeout: 5)
        XCTAssertEqual(messageExchanger.closeChannelCalls, [try XCTUnwrap(payload).channelId])
        let sentMessages = try messageExchanger.sendCalls.flatMap(\.messages).map {
            try PairingV2MessageCrypto().decrypt($0, privateKey: peerKeyPair.privateKey)
        }
        XCTAssertFalse(sentMessages.contains {
            if case .recoveryCodeResponse = $0 { return true }
            return false
        })
    }

    @MainActor
    func test_startExchangeMode_whenCancelledWhilePairingV2ErrorIsClosingSession_doesNotReportLateError() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let confirmationPresented = expectation(description: "confirmation presented")
        let cancelledDuringErrorHandling = expectation(description: "flow cancelled while the error is handled")
        var confirmationContinuation: CheckedContinuation<Bool, Never>?
        defer { confirmationContinuation?.resume(returning: false) }
        delegate.allowPairingV2PeerToJoinHandler = {
            await withCheckedContinuation { continuation in
                confirmationContinuation = continuation
                confirmationPresented.fulfill()
            }
        }
        delegate.dismissPairingV2ConfirmationHandler = { [controller] in
            confirmationContinuation?.resume(returning: false)
            confirmationContinuation = nil
            await controller?.cancel()
            cancelledDuringErrorHandling.fulfill()
        }
        let didError = expectation(description: "stale error is not reported")
        didError.isInverted = true
        delegate.didErrorCalled = {
            didError.fulfill()
        }

        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else { return [] }
            if sequence == 0 {
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey, version: "2.1")),
                    .recoveryCodeRequest(.init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                                               name: "Peer", kind: .ddg))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            }
            await self.fulfillment(of: [confirmationPresented], timeout: 5)
            throw PairingV2RelayRequestError(kind: .httpError, underlyingError: SyncError.unexpectedStatusCode(500))
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [cancelledDuringErrorHandling], timeout: 5)
        await fulfillment(of: [didError], timeout: 0.5)
    }

    @MainActor
    func test_startExchangeMode_whenV21PresenterCompletes_doesNotWaitForDeviceListChange() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else {
                return []
            }
            switch sequence {
            case 0:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID,
                                 publicKey: peerKeyPair.publicKey,
                                 version: PairingV2ProtocolVersion.v2Point1.rawValue))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            case 1:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .recoveryCodeRequest(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                              name: "Peer",
                              kind: .ddg)
                    )
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            case 2:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .recoveryCodeDone(.init(reason: .success))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            default:
                return []
            }
        }

        let didFinishTransmitting = expectation(description: "did finish transmitting")
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            didFinishTransmitting.fulfill()
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [didFinishTransmitting], timeout: 5)
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, false)
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2PresenterCompletesForThirdPartyPeer_doesNotWaitForDeviceListChange() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else {
                return []
            }
            if sequence == 0 {
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            }
            return try Self.encryptedPresenterPeerMessages(messages: [
                .recoveryCodeRequest(
                    .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                          name: "Peer",
                          kind: .thirdParty)
                )
            ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
        }

        let didFinishTransmitting = expectation(description: "did finish transmitting")
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            didFinishTransmitting.fulfill()
        }
        let didCloseChannel = expectation(description: "did close channel")
        messageExchanger.closeChannelHandler = { _ in
            didCloseChannel.fulfill()
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [didFinishTransmitting], timeout: 5)
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, false)
        await fulfillment(of: [didCloseChannel], timeout: 5)
        XCTAssertFalse(messageExchanger.closeChannelCalls.isEmpty)
    }

    @MainActor
    func test_startExchangeMode_whenV21PresenterWaitsForJoinStatus_notifiesJoinStatuses() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        var payload: PairingV2QRCodePayload?
        let recoveryCodeResponseLock = NSLock()
        var hasSentRecoveryCodeResponse = false
        messageExchanger.sendHandler = { messages, _ in
            let crypto = PairingV2MessageCrypto()
            for message in messages {
                guard let decrypted = try crypto.decrypt(message, privateKey: peerKeyPair.privateKey) else { continue }
                if case .recoveryCodeResponse = decrypted {
                    recoveryCodeResponseLock.withLock { hasSentRecoveryCodeResponse = true }
                }
            }
        }
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else {
                return []
            }
            switch sequence {
            case 0:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID,
                                 publicKey: peerKeyPair.publicKey,
                                 version: PairingV2ProtocolVersion.v2Point1.rawValue))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            case 1:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .recoveryCodeRequest(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                              name: "Peer",
                              kind: .ddg)
                    )
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            case 2:
                guard recoveryCodeResponseLock.withLock({ hasSentRecoveryCodeResponse }) else { return [] }
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .bye(.init(reason: .done))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            case 3:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .recoveryCodeDone(.init(reason: .success))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            default:
                return []
            }
        }

        let didFinishTransmitting = expectation(description: "did finish transmitting")
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            didFinishTransmitting.fulfill()
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [didFinishTransmitting], timeout: 5)
        XCTAssertEqual(delegate.pairingV2JoinStatuses, [.waiting, .unknown])
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, false)
    }

    @MainActor
    func test_startExchangeMode_whenPairingV2PresenterDetectsSameAccount_notifiesAlreadyConnected() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        var payload: PairingV2QRCodePayload?
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload else {
                return []
            }
            if sequence == 0 {
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            }
            return try Self.encryptedPresenterPeerMessages(messages: [
                .recoveryCodeAvailable(
                    .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                          name: "Peer",
                          kind: .ddg,
                          userId: SyncAccount.mock.userId)
                )
            ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
        }

        let didCompleteAlreadyConnected = expectation(description: "did complete already connected")
        delegate.didCompletePairingWithAlreadyConnectedAccountCalled = {
            didCompleteAlreadyConnected.fulfill()
        }
        var didBeginTransmittingRecoveryKey = false
        delegate.didBeginTransmittingRecoveryKeyCalled = {
            didBeginTransmittingRecoveryKey = true
        }
        let didCloseChannel = expectation(description: "did close channel")
        messageExchanger.closeChannelHandler = { _ in
            didCloseChannel.fulfill()
        }

        let pairingInfo = try await controller.startExchangeMode()
        payload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))

        await fulfillment(of: [didCompleteAlreadyConnected], timeout: 5)
        guard case .sharer = delegate.didCompletePairingWithAlreadyConnectedAccountSetupRole else {
            XCTFail("Expected already-connected completion for sharer role")
            return
        }
        XCTAssertNil(delegate.didErrorErrors)
        XCTAssertFalse(didBeginTransmittingRecoveryKey)
        await fulfillment(of: [didCloseChannel], timeout: 5)
        XCTAssertFalse(messageExchanger.closeChannelCalls.isEmpty)
    }

    @MainActor
    func test_startExchangeMode_pollSucceeds_transmitsRecoveryKey() async throws {
        // Mock exchanger creation
        givenExchangerPollForPublicKeySucceeds()

        let exchangeRecoveryKeyTransmitter = MockExchangeRecoveryKeyTransmitting()
        dependencies.createExchangeRecoveryKeyTransmitterStub = exchangeRecoveryKeyTransmitter

        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            expectation.fulfill()
        }

        _ = try await controller.startExchangeMode()

        await fulfillment(of: [expectation], timeout: 5)

        XCTAssertEqual(exchangeRecoveryKeyTransmitter.sendCalled, 1)
    }

    @MainActor
    func test_startExchangeMode_pollSucceeds_stopsExchangerPolling() async throws {
        let remoteExchanger = MockRemoteKeyExchanging()
        givenExchangerPollForPublicKeySucceeds(remoteExchanger)

        let exchangeRecoveryKeyTransmitter = MockExchangeRecoveryKeyTransmitting()
        dependencies.createExchangeRecoveryKeyTransmitterStub = exchangeRecoveryKeyTransmitter

        let expectation = self.expectation(description: "Exchanger poll completes")
        remoteExchanger.stopPollingCallback = {
            expectation.fulfill()
        }

        _ = try await controller.startExchangeMode()

        await fulfillment(of: [expectation], timeout: 5)

        XCTAssertEqual(remoteExchanger.stopPollingCalled, 1)
    }

    func test_startExchangeMode_pollFails_sendsError() async throws {
        // Mock exchanger creation
        let remoteExchanger = MockRemoteKeyExchanging()
        dependencies.createRemoteKeyExchangerStub = remoteExchanger
        remoteExchanger.pollForPublicKeyError = SyncError.unableToDecodeResponse("")

        let error = try await waitForError {
            _ = try await self.controller.startExchangeMode()
        }

        XCTAssertEqual(error, SyncConnectionError.failedToFetchPublicKey)
    }

    func test_startExchangeMode_recoveryKeyTransmitFails_sendsError() async throws {
        // Mock exchanger creation
        givenExchangerPollForPublicKeySucceeds()

        let exchangeRecoveryKeyTransmitter = MockExchangeRecoveryKeyTransmitting()
        dependencies.createExchangeRecoveryKeyTransmitterStub = exchangeRecoveryKeyTransmitter
        exchangeRecoveryKeyTransmitter.sendError = SyncError.unableToDecodeResponse("")

        let error = try await waitForError {
            _ = try await self.controller.startExchangeMode()
        }

        XCTAssertEqual(error, SyncConnectionError.failedToTransmitExchangeRecoveryKey)
    }

    @MainActor
    func test_startExchangeMode_recoveryKeyTransmitFails_doesNotNotifyFinish() async throws {
        let remoteExchanger = MockRemoteKeyExchanging()
        givenExchangerPollForPublicKeySucceeds(remoteExchanger)

        let exchangeRecoveryKeyTransmitter = MockExchangeRecoveryKeyTransmitting()
        exchangeRecoveryKeyTransmitter.sendError = SyncError.unableToDecodeResponse("")
        dependencies.createExchangeRecoveryKeyTransmitterStub = exchangeRecoveryKeyTransmitter

        let didErrorExpectation = expectation(description: "Delegate receives transmit error")
        delegate.didErrorCalled = {
            didErrorExpectation.fulfill()
        }

        let didFinishExpectation = expectation(description: "Delegate should not report transmit success")
        didFinishExpectation.isInverted = true
        delegate.didFinishTransmittingRecoveryKeyCalled = {
            didFinishExpectation.fulfill()
        }

        _ = try await controller.startExchangeMode()

        await fulfillment(of: [didErrorExpectation], timeout: 5.0)
        await fulfillment(of: [didFinishExpectation], timeout: 0.1)
        XCTAssertEqual(delegate.didErrorErrors?.error, .failedToTransmitExchangeRecoveryKey)
        XCTAssertEqual(remoteExchanger.stopPollingCalled, 1)
    }

    @MainActor
    func test_startExchangeMode_whenCancelledWhileTransmittingRecoveryKey_doesNotReportLateError() async throws {
        givenExchangerPollForPublicKeySucceeds()
        let exchangeRecoveryKeyTransmitter = MockExchangeRecoveryKeyTransmitting()
        exchangeRecoveryKeyTransmitter.sendError = SyncError.unableToDecodeResponse("")
        let transmitStarted = expectation(description: "transmit started")
        let releaseTransmit = expectation(description: "release transmit")
        exchangeRecoveryKeyTransmitter.sendHandler = {
            transmitStarted.fulfill()
            await self.fulfillment(of: [releaseTransmit], timeout: 5)
        }
        dependencies.createExchangeRecoveryKeyTransmitterStub = exchangeRecoveryKeyTransmitter
        let didError = expectation(description: "stale error is not reported")
        didError.isInverted = true
        delegate.didErrorCalled = {
            didError.fulfill()
        }

        _ = try await controller.startExchangeMode()
        await fulfillment(of: [transmitStarted], timeout: 5)
        await controller.cancel()
        releaseTransmit.fulfill()

        await fulfillment(of: [didError], timeout: 0.5)
    }

    func test_startExchangeMode_whenCancelled_doesNotPollAfterStopping() async throws {
        let remoteExchanger = MockRemoteKeyExchanging()
        var pollsBeforeLastStop = 0
        remoteExchanger.stopPollingCallback = {
            pollsBeforeLastStop = remoteExchanger.pollForPublicKeyCalled
        }
        dependencies.createRemoteKeyExchangerStub = remoteExchanger

        _ = try await controller.startExchangeMode()
        await controller.cancel()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertGreaterThan(remoteExchanger.stopPollingCalled, 0)
        XCTAssertEqual(remoteExchanger.pollForPublicKeyCalled, pollsBeforeLastStop)
    }

    private func givenExchangerPollForPublicKeySucceeds(_ exchanger: MockRemoteKeyExchanging = MockRemoteKeyExchanging()) {
        let expectedMessage = ExchangeMessage(keyId: "keyID", publicKey: .init(), deviceName: "")
        exchanger.pollForPublicKeyResult = expectedMessage
        dependencies.createRemoteKeyExchangerStub = exchanger
    }

    // MARK: startConnectMode

    func test_startConnectMode_returnsExpectedPairingInfo() async throws {
        let expectedConnectorCode = "TestConnectorCode"
        let mockRemoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = mockRemoteConnector
        mockRemoteConnector.code = expectedConnectorCode

        let pairingInfo = try await controller.startConnectMode()

        XCTAssertEqual(pairingInfo.base64Code, expectedConnectorCode)
        XCTAssertEqual(pairingInfo.deviceName, Self.deviceName)
    }

    func test_startConnectMode_whenExchangeModeIsActive_stopsExchangePolling() async throws {
        let remoteExchanger = MockRemoteKeyExchanging()
        dependencies.createRemoteKeyExchangerStub = remoteExchanger
        _ = try await controller.startExchangeMode()

        let remoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = remoteConnector
        _ = try await controller.startConnectMode()

        XCTAssertEqual(remoteExchanger.stopPollingCalled, 1)
    }

    func test_startConnectMode_whenPairingV2CodeEnabled_returnsV2PairingInfo() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger

        let pairingInfo = try await controller.startConnectMode()
        let url = try XCTUnwrap(URL(string: pairingInfo.base64Code))
        let payload = try XCTUnwrap(PairingV2QRCodePayload(url: url))

        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertEqual(messageExchanger.openChannelCalls, [payload.channelId])
        XCTAssertEqual(pairingInfo.toURL(baseURL: URL(string: "https://example.com")!), url)
    }

    @MainActor
    func test_startConnectMode_pollSucceeds_informsDelegate() async throws {
        let remoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = remoteConnector
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: "", primaryKey: Data())

        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didReceiveRecoveryKeyCalled = {
            expectation.fulfill()
        }

        _ = try await controller.startConnectMode()

        await fulfillment(of: [expectation], timeout: 5)
    }

    func test_startConnectMode_pollSucceeds_logsIn() async throws {
        let remoteConnector = MockRemoteConnecting()
        let userId = "TestUserId"
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: userId, primaryKey: Data())
        dependencies.createRemoteConnectorStub = remoteConnector
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let expectation = self.expectation(description: "Exchanger poll completes")
        var spiedKey: SyncCode.RecoveryKey?
        mockAccountManager.loginSpy = { recoveryKey, _, _ in
            spiedKey = recoveryKey
            expectation.fulfill()
        }

        _ = try await controller.startConnectMode()

        await fulfillment(of: [expectation], timeout: 5)

        XCTAssertEqual(spiedKey?.userId, userId)
    }

    @MainActor
    func test_startConnectMode_pollSucceeds_whenDelegateBlocksServerOperation_doesNotLogIn() async throws {
        let remoteConnector = MockRemoteConnecting()
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: "test", primaryKey: Data())
        dependencies.createRemoteConnectorStub = remoteConnector

        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        delegate.shouldContinueServerSyncOperation = false
        let willPerformServerOperation = expectation(description: "Delegate asked whether server operation should continue")
        delegate.willPerformServerSyncOperationCalled = {
            willPerformServerOperation.fulfill()
        }

        _ = try await controller.startConnectMode()

        await fulfillment(of: [willPerformServerOperation], timeout: 5)

        XCTAssertEqual(delegate.willPerformServerSyncOperationCallCount, 1)
        XCTAssertFalse(mockAccountManager.loginCalled)
    }

    func test_startConnectMode_pollingFails_sendsError() async throws {
        let remoteConnector = MockRemoteConnecting()
        remoteConnector.pollForRecoveryKeyError = SyncError.failedToPrepareForConnect("")
        dependencies.createRemoteConnectorStub = remoteConnector

        let error = try await waitForError {
            _ = try await self.controller.startConnectMode()
        }

        XCTAssertEqual(error, SyncConnectionError.failedToFetchConnectRecoveryKey)
    }

    func test_startConnectMode_loginFails_sendsError() async throws {
        let remoteConnector = MockRemoteConnecting()
        dependencies.createRemoteConnectorStub = remoteConnector
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: "", primaryKey: Data())

        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")

        let error = try await waitForError {
            _ = try await self.controller.startConnectMode()
        }

        XCTAssertEqual(error, SyncConnectionError.failedToLogIn)
    }

    @MainActor
    func test_startConnectMode_whenNewFlowStartsWhileLoggingIn_doesNotReportLateError() async throws {
        let remoteConnector = MockRemoteConnecting()
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: "", primaryKey: Data())
        dependencies.createRemoteConnectorStub = remoteConnector
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")
        let loginStarted = expectation(description: "login started")
        let releaseLogin = expectation(description: "release login")
        mockAccountManager.loginHandler = {
            loginStarted.fulfill()
            await self.fulfillment(of: [releaseLogin], timeout: 5)
        }
        dependencies.account = mockAccountManager
        let didError = expectation(description: "stale error is not reported")
        didError.isInverted = true
        delegate.didErrorCalled = {
            didError.fulfill()
        }

        _ = try await controller.startConnectMode()
        await fulfillment(of: [loginStarted], timeout: 5)
        dependencies.createRemoteKeyExchangerStub = MockRemoteKeyExchanging()
        _ = try await controller.startExchangeMode()
        releaseLogin.fulfill()

        await fulfillment(of: [didError], timeout: 0.5)
        XCTAssertTrue(mockAccountManager.loginCalled)
    }

    // MARK: - Helper Functions

    private func createPairingInfo(code: String, deviceName: String = "Test") -> PairingInfo {
        PairingInfo(base64Code: code, deviceName: deviceName)
    }

    private func makePeerKeyPair(channelID: String = "peer-channel") throws -> PairingV2KeyPair {
        let cached = try Self.cachedPeerKeyPair.get()
        return PairingV2KeyPair(channelID: channelID, publicKey: cached.publicKey, privateKey: cached.privateKey)
    }

    private static func makeRecoveryCodeV2(credentialId: String,
                                           secret: String = "rUzlGqLLlbonAC_zIeh1nrCmuDsDAn6UooUUDz-6x3o",
                                           version: String = SyncCode.RecoveryKeyV2.currentVersion) throws -> String {
        let payload = SyncCode.RecoveryKeyV2(
            userId: "test-user-id",
            secret: secret,
            cid: credentialId,
            v: version
        )
        return Base64URL.encode(try SyncCode(recovery: .v2(payload)).toJSON())
    }

    // MARK: - startPairingMode Tests

    func test_startPairingMode_whenAlreadyInFlight_returnsFalse() async {
        // Simulate in-flight operation
        _ = await controller.startPairingMode(PairingInfo(base64Code: Self.validExchangeCode, deviceName: "Test"))

        let result = await controller.startPairingMode(PairingInfo(base64Code: Self.validExchangeCode, deviceName: "Test"))
        XCTAssertEqual(result, false)
    }

    @MainActor
    func test_startPairingMode_withInvalidCode_returnsFailure() async throws {
        let result = await controller.startPairingMode(PairingInfo(base64Code: "invalid_base64", deviceName: "Test"))
        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(result, false)
        XCTAssertEqual(error, .unableToRecognizeCode)
    }

    @MainActor
    func test_startPairingMode_withValidExchangeCode_notifiesDelegate() async {
        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didRecognizeScannedCodeCalled = {
            expectation.fulfill()
        }

        _ = await controller.startPairingMode(PairingInfo(base64Code: Self.validExchangeCode, deviceName: "Test"))

        await fulfillment(of: [expectation], timeout: 5)
    }

    @MainActor
    func test_startPairingMode_withRecoveryCode_returnsFailure() async throws {
        let result = await controller.startPairingMode(createPairingInfo(code: Self.validRecoveryCode))
        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(result, false)
        XCTAssertEqual(error, .unableToRecognizeCode)
    }

    // MARK: - startPairingMode exchange

    func test_startPairingMode_withExchangeCode_transmitsGeneratedExchangeInfo() async {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        await controller.startPairingMode(createPairingInfo(code: Self.validExchangeCode))

        XCTAssertEqual(mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoCalled, 1)
    }

    @MainActor
    func test_startPairingMode_withExchangeCode_whenTransmitFails_notifiesError() async throws {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoError = SyncError.unableToDecodeResponse("")
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        await controller.startPairingMode(createPairingInfo(code: Self.validExchangeCode))

        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(error, .failedToTransmitExchangeKey)
    }

    func test_startPairingMode_withExchangeCode_createsExchangeRecoverer() async {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        let exchangeInfo = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoStub = exchangeInfo
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        let mockExchangeRecoverer = MockRemoteExchangeRecovering()
        dependencies.createRemoteExchangeRecoverer = mockExchangeRecoverer

        await controller.startPairingMode(createPairingInfo(code: Self.validExchangeCode))

        XCTAssertEqual(mockExchangeRecoverer.pollForRecoveryKeyCalled, 1)
    }

    // MARK: - startPairingMode connect

    @MainActor
    func test_startPairingMode_withConnectCode_whenNoAccount_createsAccount() async throws {
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didCreateSyncAccountCalled = {
            expectation.fulfill()
        }

        await controller.startPairingMode(createPairingInfo(code: Self.validConnectCode))

        await fulfillment(of: [expectation], timeout: 5)
    }

    @MainActor
    func test_startPairingMode_withConnectCode_whenAccountCreationThrows_notifiesError() async throws {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.createAccountError = SyncError.failedToDecryptValue("")
        dependencies.account = mockAccountManager

        let error = try await waitForError {
            await self.controller.startPairingMode(self.createPairingInfo(code: Self.validConnectCode))
        }
        XCTAssertEqual(error, .failedToCreateAccount)
    }

    @MainActor
    func test_startPairingMode_withConnectCode_whenDelegateBlocksServerOperation_doesNotTransmitRecoveryKey() async {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter
        delegate.shouldContinueServerSyncOperation = false

        let result = await controller.startPairingMode(createPairingInfo(code: Self.validConnectCode))

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.willPerformServerSyncOperationCallCount, 1)
        XCTAssertEqual(mockRecoveryKeyTransmitter.sendCalled, 0)
        XCTAssertNil(delegate.didCompleteAccountConnectionValue)
    }

    func test_startPairingMode_withConnectCode_transmitsRecoveryKey() async {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.startPairingMode(createPairingInfo(code: Self.validConnectCode))

        XCTAssertEqual(mockRecoveryKeyTransmitter.sendCalled, 1)
    }

    @MainActor
    func test_startPairingMode_withConnectCode_whenTransmitFails_notifiesError() async throws {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        mockRecoveryKeyTransmitter.sendError = SyncError.unableToDecodeResponse("")
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.startPairingMode(createPairingInfo(code: Self.validConnectCode))

        let error = delegate.didErrorErrors?.error
        XCTAssertEqual(error, .failedToTransmitConnectRecoveryKey)
    }

    func test_startPairingMode_withConnectCode_whenSuccessful_notifiesCompletion() async throws {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.startPairingMode(createPairingInfo(code: Self.validConnectCode))

        let didComplete = await delegate.didCompleteAccountConnectionValue
        XCTAssertNotNil(didComplete)
    }

    // MARK: - syncCodeEntered Tests

    func test_syncCodeEntered_whenAlreadyInFlight_returnsFalse() async {
        // Simulate in-flight operation
        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let result = await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)
        XCTAssertEqual(result, false)
    }

    @MainActor
    func test_syncCodeEntered_withInvalidCode_returnsFailure() async throws {
        let result = await controller.syncCodeEntered(code: "invalid_base64", canScanLegacyURLBarcodes: true, codeSource: .pastedCode)
        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(result, false)
        XCTAssertEqual(error, .unableToRecognizeCode)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndUrlScanningDisabled_startsPairingV2() async throws {
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: false, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndNoAccount_startsPairingV2() async throws {
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_whenPairingV2PollingFails_sendsErrorBye() async throws {
        dependencies.canUseExchangeV2Point1 = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        let peerKeyPair = try makePeerKeyPair()
        let errorByeSent = expectation(description: "error bye sent")
        messageExchanger.sendHandler = { messages, _ in
            let decryptedMessages = try messages.compactMap {
                try PairingV2MessageCrypto().decrypt($0, privateKey: peerKeyPair.privateKey)
            }
            guard let bye = decryptedMessages.first(where: { message in
                if case .bye = message { return true }
                return false
            }) else { return }
            XCTAssertEqual(bye, .bye(.init(reason: .error)))
            errorByeSent.fulfill()
        }
        messageExchanger.fetchMessagesError = PairingV2RelayRequestError(kind: .httpError,
                                                                         underlyingError: SyncError.unexpectedStatusCode(500))
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let payload = PairingV2QRCodePayload(version: "2.1", channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: XCTUnwrap(URL(string: "https://duckduckgo.com")))

        _ = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        await fulfillment(of: [errorByeSent], timeout: 5)
        XCTAssertEqual(delegate.didErrorErrors?.error, .pairingV2OperationFailure(.init(stage: .scannerPollOwnChannel, kind: .httpError)))
    }

    @MainActor
    func test_syncCodeEntered_whenPairingV2PollingTimesOut_sendsErrorBye() async throws {
        resetControllerUnderTest(pairingV2PollingTimeout: 0)
        dependencies.canUseExchangeV2Point1 = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        let peerKeyPair = try makePeerKeyPair()
        let errorByeSent = expectation(description: "error bye sent")
        messageExchanger.sendHandler = { messages, _ in
            let decryptedMessages = try messages.compactMap {
                try PairingV2MessageCrypto().decrypt($0, privateKey: peerKeyPair.privateKey)
            }
            guard let bye = decryptedMessages.first(where: { message in
                if case .bye = message { return true }
                return false
            }) else { return }
            XCTAssertEqual(bye, .bye(.init(reason: .error)))
            errorByeSent.fulfill()
        }
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let payload = PairingV2QRCodePayload(version: "2.1", channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: XCTUnwrap(URL(string: "https://duckduckgo.com")))

        _ = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        await fulfillment(of: [errorByeSent], timeout: 5)
        XCTAssertEqual(delegate.didErrorErrors?.error, .pairingV2SessionTimedOut(timeoutStage: .waitingForPeerStatus))
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlWhenPresenterIsActive_cancelsPresenterCoordinator() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let presenterInfo = try await controller.startExchangeMode()
        let presenterPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: presenterInfo.base64Code))))
        let peerKeyPair = try makePeerKeyPair()
        let scannerPayload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let scannerURL = try scannerPayload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)
        let didClosePresenterChannel = expectation(description: "presenter channel closed")
        didClosePresenterChannel.assertForOverFulfill = false
        messageExchanger.closeChannelHandler = { channelID in
            guard channelID == presenterPayload.channelId else {
                return
            }
            didClosePresenterChannel.fulfill()
        }

        messageExchanger.fetchMessagesHandler = { channelID, _ in
            // Keep the presenter polling until the scanner flow cancels it.
            guard channelID == presenterPayload.channelId else {
                throw PairingV2Error.cancelled
            }
            return []
        }
        let result = await controller.syncCodeEntered(code: scannerURL.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        await fulfillment(of: [didClosePresenterChannel], timeout: 5)
        XCTAssertTrue(messageExchanger.closeChannelCalls.contains(presenterPayload.channelId))
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withLegacyExchangeCodeWhenPairingV2PresenterIsActive_cancelsPresenterCoordinator() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let presenterInfo = try await controller.startExchangeMode()
        let presenterPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: presenterInfo.base64Code))))
        let didClosePresenterChannel = expectation(description: "presenter channel closed")
        didClosePresenterChannel.assertForOverFulfill = false
        messageExchanger.closeChannelHandler = { channelID in
            guard channelID == presenterPayload.channelId else {
                return
            }
            didClosePresenterChannel.fulfill()
        }

        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter
        let result = await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        await fulfillment(of: [didClosePresenterChannel], timeout: 5)
        XCTAssertTrue(messageExchanger.closeChannelCalls.contains(presenterPayload.channelId))
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndPairingV2ScanningDisabled_returnsUnableToRecognizeCodeBeforeStartingPairingV2() async throws {
        dependencies.isPairingV2ScanningEnabled = { false }
        let payload = PairingV2QRCodePayload(channelId: "channel-1", publicKey: "public-key")
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 0)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
        XCTAssertNil(delegate.didErrorErrors?.underlyingError)
    }

    @MainActor
    func test_syncCodeEntered_withUnsupportedMajorPairingV2Url_returnsUpdateRequiredBeforeStartingPairingV2() async throws {
        let payload = PairingV2QRCodePayload(version: "3.0", channelId: "channel-1", publicKey: "public-key")
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 0)
        XCTAssertEqual(delegate.didErrorErrors?.error, .updateRequired(detectedDuring: .codeRead))
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2Error, .unsupportedVersion("3.0"))
    }

    @MainActor
    func test_syncCodeEntered_withUnsupportedMajorPairingV2UrlAndPairingV2ScanningDisabled_returnsUnableToRecognizeCode() async throws {
        dependencies.isPairingV2ScanningEnabled = { false }
        let payload = PairingV2QRCodePayload(version: "3.0", channelId: "channel-1", publicKey: "public-key")
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 0)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
        XCTAssertNil(delegate.didErrorErrors?.underlyingError)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndScopedAccessCredentialsDisabled_startsPairingV2() async throws {
        dependencies.isScopedAccessCredentialsEnabled = { false }
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair(channelID: "channel-1")
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(dependencies.createPairingV2MessageExchangerCallCount, 1)
        XCTAssertEqual(messageExchanger.openChannelCalls.count, 1)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_whenPairingV2KeyGenerationFails_notifiesScannerGenerateKeysFailure() async throws {
        resetControllerUnderTest(makePairingV2KeyPair: { throw TestError.nilValue })
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(
            delegate.didErrorErrors?.error,
            .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerGenerateKeys, kind: nil))
        )
        XCTAssertNotNil(delegate.didErrorErrors?.underlyingError as? TestError)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndPairingV2Cancelled_returnsFailureWithoutError() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.cancelled
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndRelayUnavailableOnSend_notifiesScannerHelloFailure() async throws {
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.sendError = PairingV2Error.relayChannelUnavailable
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(
            delegate.didErrorErrors?.error,
            .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerSendHello, kind: .unavailable))
        )
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2Error, .relayChannelUnavailable)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlAndRelayExpired_notifiesScannerPollFailure() async throws {
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2Error.relayChannelExpired
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(
            delegate.didErrorErrors?.error,
            .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerPollOwnChannel, kind: .expired))
        )
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2Error, .relayChannelExpired)
    }

    @MainActor
    func test_syncCodeEntered_withPairingV2Errors_notifiesExpectedPixelContractError() async throws {
        let testCases: [(error: PairingV2Error, expectedError: SyncConnectionError, description: String)] = [
            (.recoveryCodePreparationFailed, .recoveryCodePreparationFailed, "recovery code preparation failure"),
            (.missingThirdPartyCredential, .missingThirdPartyCredential, "missing 3party credential"),
            (.undecryptableThirdPartyCredential, .undecryptableThirdPartyCredential, "undecryptable 3party credential"),
            (.accountCreationFailed, .accountCreationFailed, "account creation failure"),
            (.accountExtendFailed, .accountExtendFailed, "account extend failure"),
            (.recoveryCodeSendFailed, .transportFailure, "recovery code send failure"),
            (.missingThirdPartyKey, .missingThirdPartyKey, "missing 3party key"),
            (.localStorageFailed, .localStorageFailed, "local storage failure"),
            (.invalidCredentials, .invalidCredentials, "invalid credentials"),
            (.loginFailed, .transportFailure, "login failure"),
            (.upgradeFailed, .accountUpgradeFailed, "account upgrade failure"),
            (.peerCancelled, .syncCancelledFromOtherDevice, "peer cancellation"),
            (.nativeCredentialAlreadyPresent, .thirdPartyAccountAlreadyUpgraded, "native credential already present"),
            (.recoveryCodeDenied, .syncCancelledFromOtherDevice, "recovery code denied"),
            (.recoveryCodeUnavailable, .peerRecoveryCodeUnavailable, "peer recovery code unavailable"),
            (.unsupportedVersion("3.0"), .updateRequired(detectedDuring: .pairingSession), "unsupported future version"),
            (.unsupportedVersion("not-a-version"), .unreadablePairingMessage, "malformed version"),
            (.v2ScanningDisabled, .unableToRecognizeCode, "V2 scanning disabled"),
            (.unknownCode, .unableToRecognizeCode, "unknown code"),
            (.unsupportedFlow("unsupported-flow"), .unableToRecognizeCode, "unsupported flow"),
            (.secondHello, .unexpectedSecondHello, "second hello"),
            (.unexpectedEvent(.helloAfterPeerStatus), .unexpectedEvent, "unexpected event"),
            (.pairingSessionNotReady(.peerPublicKey), .pairingSessionNotReady, "pairing session not ready"),
            (
                .relayChannelUnavailable,
                .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerPollOwnChannel, kind: .unavailable)),
                "relay channel unavailable"
            ),
            (
                .relayChannelExpired,
                .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerPollOwnChannel, kind: .expired)),
                "relay channel expired"
            )
        ]

        for testCase in testCases {
            resetControllerUnderTest()
            let messageExchanger = PairingV2MessageExchangingMock()
            messageExchanger.fetchMessagesError = testCase.error
            dependencies.createPairingV2MessageExchangerStub = messageExchanger
            let peerKeyPair = try makePeerKeyPair()
            let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
            let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

            let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

            XCTAssertFalse(result, testCase.description)
            XCTAssertEqual(delegate.didErrorErrors?.error, testCase.expectedError, testCase.description)
            if testCase.error == .relayChannelUnavailable || testCase.error == .relayChannelExpired {
                XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2Error, testCase.error, testCase.description)
            } else {
                XCTAssertNil(delegate.didErrorErrors?.underlyingError, testCase.description)
            }
        }
    }

    func test_syncSetupFailureReason_forConnectionErrors_matchesPixelContract() {
        let testCases: [(error: SyncConnectionError, expectedReason: String?, description: String)] = [
            (.failedToLogIn, SyncSetupFailureReason.v1Failure, "legacy login failure"),
            (.failedToFetchPublicKey, SyncSetupFailureReason.v1Failure, "legacy public key fetch failure"),
            (.failedToTransmitExchangeRecoveryKey, SyncSetupFailureReason.v1Failure, "legacy exchange recovery key transmit failure"),
            (.failedToFetchConnectRecoveryKey, SyncSetupFailureReason.v1Failure, "legacy connect recovery key fetch failure"),
            (.failedToTransmitExchangeKey, SyncSetupFailureReason.v1Failure, "legacy exchange key transmit failure"),
            (.failedToFetchExchangeRecoveryKey, SyncSetupFailureReason.v1Failure, "legacy exchange recovery key fetch failure"),
            (.failedToTransmitConnectRecoveryKey, SyncSetupFailureReason.v1Failure, "legacy connect recovery key transmit failure"),
            (.pollingForRecoveryKeyTimedOut, SyncSetupFailureReason.v1Failure, "legacy recovery key polling timeout"),
            (.failedToCreateAccount, SyncSetupFailureReason.v1Failure, "legacy account creation failure"),
            (.invalidCredentials, SyncSetupFailureReason.invalidCredentials, "invalid credentials"),
            (.pairingV2SessionTimedOut(timeoutStage: .loggingIn), SyncSetupFailureReason.sessionTimeout, "Pairing V2 session timeout"),
            (.updateRequired(detectedDuring: .codeRead), SyncSetupFailureReason.needsUpgrade, "update required when reading the code"),
            (.updateRequired(detectedDuring: .pairingSession), SyncSetupFailureReason.needsUpgrade, "update required during the pairing session"),
            (.unsupportedThirdPartyRecoveryCode, SyncSetupFailureReason.incompatibleCode, "unsupported 3party recovery code"),
            (.thirdPartyAccountAlreadyUpgraded, SyncSetupFailureReason.alreadyUpgraded, "3party account already upgraded"),
            (.unableToRecognizeCode, SyncSetupFailureReason.unrecognizedCode, "unable to recognize code"),
            (.unreadablePairingMessage, SyncSetupFailureReason.unrecognizedCode, "unreadable pairing message"),
            (.accountCreationFailed, SyncSetupFailureReason.accountCreationFailed, "Pairing V2 account creation failure"),
            (.accountUpgradeFailed, SyncSetupFailureReason.accountUpgradeFailed, "Pairing V2 account upgrade failure"),
            (.transportFailure, SyncSetupFailureReason.transportFailure, "Pairing V2 transport failure"),
            (.protocolError, SyncSetupFailureReason.protocolError, "Pairing V2 protocol error"),
            (.syncCancelledFromOtherDevice, nil, "sync cancelled from other device"),
            (.unexpectedSecondHello, SyncSetupFailureReason.unexpectedSecondHello, "unexpected second hello"),
            (.unexpectedEvent, SyncSetupFailureReason.unexpectedEvent, "unexpected event"),
            (.pairingSessionNotReady, SyncSetupFailureReason.pairingSessionNotReady, "pairing session not ready"),
            (
                .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerPollOwnChannel, kind: .networkError)),
                SyncSetupFailureReason.relayChannelFailure,
                "Pairing V2 relay failure"
            ),
            (
                .pairingV2OperationFailure(PairingV2FailureContext(stage: .scannerGenerateKeys, kind: nil)),
                SyncSetupFailureReason.unexpectedFailure,
                "Pairing V2 local generation failure"
            ),
            (.relayChannelUnavailable, SyncSetupFailureReason.relayChannelUnavailable, "relay channel unavailable"),
            (.recoveryCodePreparationFailed, SyncSetupFailureReason.recoveryCodePreparationFailed, "recovery code preparation failure"),
            (.peerRecoveryCodeUnavailable, SyncSetupFailureReason.peerRecoveryCodeUnavailable, "peer recovery code unavailable"),
            (.unexpectedFailure, SyncSetupFailureReason.unexpectedFailure, "unexpected failure"),
            (.missingThirdPartyCredential, SyncSetupFailureReason.missingThirdPartyCredential, "missing 3party credential"),
            (.undecryptableThirdPartyCredential, SyncSetupFailureReason.undecryptableThirdPartyCredential, "undecryptable 3party credential"),
            (.accountExtendFailed, SyncSetupFailureReason.accountExtendFailed, "account extend failure"),
            (.missingThirdPartyKey, SyncSetupFailureReason.missingThirdPartyKey, "missing 3party key"),
            (.localStorageFailed, SyncSetupFailureReason.localStorageFailed, "local storage failure")
        ]

        for testCase in testCases {
            XCTAssertEqual(testCase.error.syncSetupFailureReason, testCase.expectedReason, testCase.description)
        }
    }

    func test_syncSetupTimeoutStage_forConnectionErrors_matchesPixelContract() {
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .waitingForPeerHello).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.waitingForPeerHello.rawValue
        )
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .waitingForPeerStatus).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.waitingForPeerStatus.rawValue
        )
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .waitingForConfirmation).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.waitingForConfirmation.rawValue
        )
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .waitingForRecoveryCode).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.waitingForRecoveryCode.rawValue
        )
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .waitingForHostConfirmation).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.waitingForRecoveryCode.rawValue
        )
        XCTAssertEqual(
            SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: .loggingIn).syncSetupTimeoutStage,
            SyncSetupTimeoutStage.loggingIn.rawValue
        )
        XCTAssertNil(SyncConnectionError.pairingV2SessionTimedOut(timeoutStage: nil).syncSetupTimeoutStage)
        XCTAssertNil(SyncConnectionError.transportFailure.syncSetupTimeoutStage)
    }

    @MainActor
    func test_syncCodeEntered_withV2SameAccount_notifiesAlreadyConnected() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .ddg,
                              userId: SyncAccount.mock.userId)
                    )
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)
        let didCloseChannel = expectation(description: "did close channel")
        messageExchanger.closeChannelHandler = { _ in
            didCloseChannel.fulfill()
        }

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        guard case .receiver(.exchange, .pastedCode) = delegate.didCompletePairingWithAlreadyConnectedAccountSetupRole else {
            XCTFail("Expected already-connected completion for exchange receiver role")
            return
        }
        XCTAssertNil(delegate.didErrorErrors)
        XCTAssertNil(delegate.didCompleteLoginDevices)
        XCTAssertNil(delegate.didCompleteAccountConnectionValue)
        await fulfillment(of: [didCloseChannel], timeout: 5)
        XCTAssertFalse(messageExchanger.closeChannelCalls.isEmpty)
    }

    @MainActor
    func test_syncCodeEntered_withV2ThirdPartyRecoveryCodeRequestAndNoAccount_defersSyncEnabledUIUntilTransmitCompletion() async throws {
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeRequest(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                              name: "Peer",
                              kind: .thirdParty)
                    )
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        XCTAssertEqual(delegate.didCreateSyncAccountShouldShowSyncEnabled, false)
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, false)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withV2UrlWithInvalidPublicKey_notifiesUnableToRecognizeCode() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        dependencies.createPairingV2MessageExchangerStub = PairingV2MessageExchangingMock()
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: "not-a-public-key")
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2MessageCryptoError, .invalidPublicKey)
    }

    @MainActor
    func test_syncCodeEntered_withV2MessageCryptoError_notifiesUnreadablePairingMessage() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2MessageCryptoError.unsupportedProtectedHeader
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unreadablePairingMessage)
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2MessageCryptoError, .unsupportedProtectedHeader)
    }

    @MainActor
    func test_syncCodeEntered_withUnsupportedMajorV2MessageCryptoError_notifiesUpdateRequired() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2MessageCryptoError.unsupportedVersion("3.0")
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .updateRequired(detectedDuring: .pairingSession))
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2MessageCryptoError, .unsupportedVersion("3.0"))
    }

    @MainActor
    func test_syncCodeEntered_withMalformedVersionV2MessageCryptoError_notifiesUnreadablePairingMessage() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.fetchMessagesError = PairingV2MessageCryptoError.unsupportedVersion("not-a-version")
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unreadablePairingMessage)
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? PairingV2MessageCryptoError, .unsupportedVersion("not-a-version"))
    }

    @MainActor
    func test_syncCodeEntered_withV2RecoveryCodePreparationFailure_notifiesPreparationError() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let scopedAccess = try XCTUnwrap(dependencies.scopedAccess as? ScopedAccessCredentialManagingMock)
        scopedAccess.ensureThirdPartyScopedPasswordError = SyncError.failedToEncryptValue("")
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .thirdParty,
                              userId: "other-user")
                    )
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .recoveryCodePreparationFailed)
        XCTAssertNil(delegate.didErrorErrors?.underlyingError)
    }

    @MainActor
    func test_syncCodeEntered_withV2RecoveryCodeSendFailure_notifiesTransportFailure() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        messageExchanger.sendHandler = { _, _ in
            if messageExchanger.sendCalls.count > 4 {
                throw SyncError.failedToEncryptValue("")
            }
        }
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .thirdParty,
                              userId: "other-user")
                    )
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.didErrorErrors?.error, .transportFailure)
        XCTAssertNil(delegate.didErrorErrors?.underlyingError)
    }

    @MainActor
    func test_syncCodeEntered_withV2DifferentNativeAccount_notifiesTwoAccountsDuringRecovery() async throws {
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .ddg,
                              userId: "other-user")
                    ),
                    .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertNotNil(delegate.didFindTwoAccountsDuringRecoveryCalled)
        XCTAssertEqual(delegate.didFindTwoAccountsDuringRecoveryShouldPromptBeforeSwitchingAccounts, false)
        XCTAssertEqual(delegate.didFindTwoAccountsDuringRecoveryShouldDeferEndingFlow, false)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withV21DifferentNativeAccount_reportsSuccessfulSwitchBeforeCompleting() async throws {
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        delegate.didSwitchAccountsDuringRecovery = true
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .ddg,
                              userId: "other-user")
                    ),
                    .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(version: "2.1", channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)
        var didSendRecoveryCodeDone = false
        messageExchanger.sendHandler = { messages, _ in
            if try messages.contains(where: {
                try PairingV2MessageCrypto().decrypt($0, privateKey: peerKeyPair.privateKey) ==
                    .recoveryCodeDone(.init(reason: .success))
            }) {
                didSendRecoveryCodeDone = true
            }
        }
        var didFinishReportingAccountSwitch = false
        delegate.didFinishReportingAccountSwitchCalled = {
            didFinishReportingAccountSwitch = true
            XCTAssertTrue(didSendRecoveryCodeDone)
        }

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        XCTAssertEqual(delegate.didFindTwoAccountsDuringRecoveryShouldPromptBeforeSwitchingAccounts, false)
        XCTAssertEqual(delegate.didFindTwoAccountsDuringRecoveryShouldDeferEndingFlow, true)
        XCTAssertTrue(didFinishReportingAccountSwitch)
        XCTAssertTrue(didSendRecoveryCodeDone)
        XCTAssertEqual(delegate.pairingV2JoinStatuses, [.waiting])
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_whenV21ScannerHostWaitsForJoinStatus_notifiesJoinStatuses() async throws {
        dependencies.canUseExchangeV2Point1 = { true }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let recoveryCodeResponseLock = NSLock()
        var hasSentRecoveryCodeResponse = false
        messageExchanger.sendHandler = { messages, _ in
            let crypto = PairingV2MessageCrypto()
            for message in messages {
                guard let decrypted = try crypto.decrypt(message, privateKey: peerKeyPair.privateKey) else { continue }
                if case .recoveryCodeResponse = decrypted {
                    recoveryCodeResponseLock.withLock { hasSentRecoveryCodeResponse = true }
                }
            }
        }
        messageExchanger.fetchMessagesHandler = { _, sequence in
            switch sequence {
            case 0:
                return try self.encryptedPeerMessages(
                    [
                        .recoveryCodeRequest(
                            .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest,
                                  name: "Peer",
                                  kind: .ddg)
                        )
                    ],
                    messageExchanger: messageExchanger,
                    peerKeyPair: peerKeyPair,
                    initialSequence: sequence
                )
            case 1:
                guard recoveryCodeResponseLock.withLock({ hasSentRecoveryCodeResponse }) else { return [] }
                return try self.encryptedPeerMessages(
                    [.bye(.init(reason: .done))],
                    messageExchanger: messageExchanger,
                    peerKeyPair: peerKeyPair,
                    initialSequence: sequence
                )
            case 2:
                return try self.encryptedPeerMessages(
                    [.recoveryCodeDone(.init(reason: .success))],
                    messageExchanger: messageExchanger,
                    peerKeyPair: peerKeyPair,
                    initialSequence: sequence
                )
            default:
                return []
            }
        }
        let payload = PairingV2QRCodePayload(version: PairingV2ProtocolVersion.v2Point1.rawValue,
                                             channelId: peerKeyPair.channelID,
                                             publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        XCTAssertEqual(delegate.pairingV2JoinStatuses, [.waiting, .unknown])
        XCTAssertEqual(delegate.didFinishTransmittingRecoveryKeyShouldWaitForDevicesToChange, false)
        XCTAssertNil(delegate.didErrorErrors)
    }

    @MainActor
    func test_syncCodeEntered_withV2NativeLoginSecureStoreFailure_notifiesLocalStorageFailed() async throws {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToWriteSecureStore(status: -1)
        dependencies.account = mockAccountManager
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, _ in
            try self.encryptedPeerMessages(
                [
                    .recoveryCodeAvailable(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable,
                              name: "Peer",
                              kind: .ddg,
                              userId: "other-user")
                    ),
                    .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: URL(string: "https://duckduckgo.com")!)

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertTrue(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .localStorageFailed)
        XCTAssertNil(delegate.didErrorErrors?.underlyingError)
    }

    @MainActor
    func test_syncCodeEntered_withValidExchangeCode_notifiesDelegate() async {
        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didRecognizeScannedCodeCalled = {
            expectation.fulfill()
        }

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        await fulfillment(of: [expectation], timeout: 5)
    }

    @MainActor
    func test_syncCodeEntered_withValidURL_extractsAndUsesCode() async {
        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didRecognizeScannedCodeCalled = {
            expectation.fulfill()
        }

        let url = "https://duckduckgo.com/sync/pairing/#&code=\(Self.validExchangeCode)&deviceName=TestDevice"
        await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        await fulfillment(of: [expectation], timeout: 5)
    }

    // MARK: - syncCodeEntered exchange

    func test_syncCodeEntered_withExchangeCode_transmitsGeneratedExchangeInfo() async {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertEqual(mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoCalled, 1)
    }

    @MainActor
    func test_syncCodeEntered_withExchangeCode_whenTransmitFails_notifiesError() async throws {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoError = SyncError.unableToDecodeResponse("")
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let error = delegate.didErrorErrors?.error
        XCTAssertEqual(error, .failedToTransmitExchangeKey)
    }

    func test_syncCodeEntered_withExchangeCode_createsExchangeRecoverer() async {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        let exchangeInfo = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoStub = exchangeInfo
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        let mockExchangeRecoverer = MockRemoteExchangeRecovering()
        dependencies.createRemoteExchangeRecoverer = mockExchangeRecoverer

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertEqual(mockExchangeRecoverer.pollForRecoveryKeyCalled, 1)
    }

    func test_syncCodeEntered_withExchangeCode_whenRecoveryKeyReceived_logsIn() async {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        let exchangeInfo = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoStub = exchangeInfo
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        let mockExchangeRecoverer = MockRemoteExchangeRecovering()
        let recoveryKey = SyncCode.RecoveryKey(userId: "testUser", primaryKey: Data())
        mockExchangeRecoverer.pollForRecoveryKeyResult = recoveryKey
        dependencies.createRemoteExchangeRecoverer = mockExchangeRecoverer

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let devices = await delegate.didCompleteLoginDevices
        XCTAssertNotNil(devices)
    }

    @MainActor
    func test_syncCodeEntered_withExchangeCode_whenRecoveryKeyPollFails_notifiesError() async throws {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        let exchangeInfo = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoStub = exchangeInfo
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        let mockExchangeRecoverer = MockRemoteExchangeRecovering()
        mockExchangeRecoverer.pollForRecoveryKeyError = SyncError.unableToDecodeResponse("")
        dependencies.createRemoteExchangeRecoverer = mockExchangeRecoverer

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(error, .failedToFetchExchangeRecoveryKey)
    }

    @MainActor
    func test_syncCodeEntered_withExchangeCode_whenLoginFails_notifiesError() async throws {
        let mockExchangePublicKeyTransmitter = MockExchangePublicKeyTransmitting()
        let exchangeInfo = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        mockExchangePublicKeyTransmitter.sendGeneratedExchangeInfoStub = exchangeInfo
        dependencies.createExchangePublicKeyTransmitterStub = mockExchangePublicKeyTransmitter

        let mockExchangeRecoverer = MockRemoteExchangeRecovering()
        let recoveryKey = SyncCode.RecoveryKey(userId: "testUser", primaryKey: Data())
        mockExchangeRecoverer.pollForRecoveryKeyResult = recoveryKey
        dependencies.createRemoteExchangeRecoverer = mockExchangeRecoverer

        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")
        dependencies.account = mockAccountManager

        await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(error, .failedToLogIn)
    }

    // MARK: - syncCodeEntered recovery

    func test_syncCodeEntered_withRecoveryCode_attemptsLogin() async {
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(mockAccountManager.loginCalled)
    }

    func test_syncCodeEntered_withDefaultCredentialV2RecoveryCode_attemptsLogin() async throws {
        let secret = Data("default credential primary key".utf8)
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential,
                                                       secret: Base64URL.encode(secret))
        let mockAccountManager = AccountManagingMock()
        var receivedRecoveryKey: SyncCode.RecoveryKey?
        mockAccountManager.loginSpy = { recoveryKey, _, _ in
            receivedRecoveryKey = recoveryKey
        }
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        XCTAssertTrue(mockAccountManager.loginCalled)
        XCTAssertEqual(receivedRecoveryKey?.userId, "test-user-id")
        XCTAssertEqual(receivedRecoveryKey?.primaryKey, secret)
    }

    @MainActor
    func test_syncCodeEntered_withDefaultCredentialV2RecoveryCodeWhenPairingV2ScanningDisabled_returnsUnableToRecognizeCode() async throws {
        dependencies.isPairingV2ScanningEnabled = { false }
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential)
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertFalse(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
    }

    @MainActor
    func test_syncCodeEntered_withUnsupportedDefaultCredentialV2RecoveryCodeVersion_returnsUpdateRequired() async throws {
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential, version: "3.0")
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertFalse(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .updateRequired(detectedDuring: .codeRead))
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? SyncCode.RecoveryCodeVersionError, .unsupported("3.0"))
    }

    @MainActor
    func test_syncCodeEntered_withUnsupportedDefaultCredentialV2RecoveryCodeVersionWhenPairingV2ScanningDisabled_returnsUnableToRecognizeCode() async throws {
        dependencies.isPairingV2ScanningEnabled = { false }
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential, version: "3.0")
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertFalse(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
    }

    @MainActor
    func test_syncCodeEntered_withMalformedDefaultCredentialV2RecoveryCodeVersion_returnsUnableToRecognizeCode() async throws {
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential, version: "invalid")
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertFalse(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unableToRecognizeCode)
        XCTAssertEqual(delegate.didErrorErrors?.underlyingError as? SyncCode.RecoveryCodeVersionError, .malformed("invalid"))
    }

    @MainActor
    func test_syncCodeEntered_withDefaultCredentialV2RecoveryCodeWhenScopedAccessCredentialsDisabled_attemptsLogin() async throws {
        let secret = Data("default credential primary key".utf8)
        dependencies.isScopedAccessCredentialsEnabled = { false }
        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCredentialID.defaultCredential,
                                                       secret: Base64URL.encode(secret))
        let mockAccountManager = AccountManagingMock()
        var receivedRecoveryKey: SyncCode.RecoveryKey?
        mockAccountManager.loginSpy = { recoveryKey, _, _ in
            receivedRecoveryKey = recoveryKey
        }
        dependencies.account = mockAccountManager

        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        XCTAssertTrue(mockAccountManager.loginCalled)
        XCTAssertEqual(receivedRecoveryKey?.userId, "test-user-id")
        XCTAssertEqual(receivedRecoveryKey?.primaryKey, secret)
    }

    @MainActor
    func test_syncCodeEntered_withRecoveryCodeWhenPairingV2PresenterIsActive_cancelsPresenterCoordinator() async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let presenterInfo = try await controller.startExchangeMode()
        let presenterPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: presenterInfo.base64Code))))

        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager
        let result = await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        XCTAssertTrue(messageExchanger.closeChannelCalls.contains(presenterPayload.channelId))
    }

    @MainActor
    func test_syncCodeEntered_withRecoveryCode_whenDelegateBlocksServerOperation_doesNotAttemptLogin() async {
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager
        delegate.shouldContinueServerSyncOperation = false

        let result = await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertEqual(delegate.willPerformServerSyncOperationCallCount, 1)
        XCTAssertFalse(mockAccountManager.loginCalled)
    }

    @MainActor
    func test_syncCodeEntered_withRecoveryCode_whenLoginFails_notifiesError() async throws {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")
        dependencies.account = mockAccountManager

        await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let error = delegate.didErrorErrors?.error

        XCTAssertEqual(error, .failedToLogIn)
    }

    @MainActor
    func test_syncCodeEntered_withRecoveryCode_whenCancelledAndAccountAddedWhileLoggingIn_doesNotSwitchAccounts() async throws {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")
        let loginStarted = expectation(description: "login started")
        let releaseLogin = expectation(description: "release login")
        mockAccountManager.loginHandler = {
            loginStarted.fulfill()
            await self.fulfillment(of: [releaseLogin], timeout: 5)
        }
        dependencies.account = mockAccountManager
        let didError = expectation(description: "stale error is not reported")
        didError.isInverted = true
        delegate.didErrorCalled = {
            didError.fulfill()
        }

        let codeHandling = Task {
            await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)
        }
        await fulfillment(of: [loginStarted], timeout: 5)
        await controller.cancel()
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        releaseLogin.fulfill()
        let didLogIn = await codeHandling.value

        await fulfillment(of: [didError], timeout: 0.5)
        XCTAssertFalse(didLogIn)
        XCTAssertNil(delegate.didFindTwoAccountsDuringRecoveryCalled)
    }

    func test_syncCodeEntered_withRecoveryCode_whenAccountExists_notifiesTwoAccounts() async {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.loginError = SyncError.failedToDecryptValue("")
        dependencies.account = mockAccountManager
        try? dependencies.secureStore.persistAccount(SyncAccount.mock)

        await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let twoAccountsKey = await delegate.didFindTwoAccountsDuringRecoveryCalled
        let shouldPromptBeforeSwitchingAccounts = await delegate.didFindTwoAccountsDuringRecoveryShouldPromptBeforeSwitchingAccounts
        let shouldDeferEndingFlow = await delegate.didFindTwoAccountsDuringRecoveryShouldDeferEndingFlow
        XCTAssertNotNil(twoAccountsKey)
        XCTAssertEqual(shouldPromptBeforeSwitchingAccounts, true)
        XCTAssertEqual(shouldDeferEndingFlow, false)
    }

    @MainActor
    func test_syncCodeEntered_withThirdPartyV2RecoveryCode_returnsFailure() async throws {
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        let recoveryCode = try Self.makeRecoveryCodeV2(credentialId: SyncCode.RecoveryKeyV2.thirdPartyCredentialId)
        let result = await controller.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertFalse(result)
        XCTAssertFalse(mockAccountManager.loginCalled)
        XCTAssertEqual(delegate.didErrorErrors?.error, .unsupportedThirdPartyRecoveryCode)
    }

    // MARK: - syncCodeEntered connect

    @MainActor
    func test_syncCodeEntered_withConnectCode_whenNoAccount_createsAccount() async {
        let expectation = self.expectation(description: "Exchanger poll completes")
        delegate.didCreateSyncAccountCalled = {
            expectation.fulfill()
        }

        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager

        await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        await fulfillment(of: [expectation], timeout: 5)
    }

    @MainActor
    func test_syncCodeEntered_withConnectCode_whenAccountCreationThrows_notifiesError() async throws {
        let mockAccountManager = AccountManagingMock()
        mockAccountManager.createAccountError = SyncError.failedToDecryptValue("")
        dependencies.account = mockAccountManager

        let error = try await waitForError {
            await self.controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)
        }
        XCTAssertEqual(error, .failedToCreateAccount)
    }

    func test_syncCodeEntered_withConnectCode_transmitsRecoveryKey() async {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertEqual(mockRecoveryKeyTransmitter.sendCalled, 1)
    }

    @MainActor
    func test_syncCodeEntered_withConnectCode_whenTransmitFails_notifiesError() async throws {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        mockRecoveryKeyTransmitter.sendError = SyncError.unableToDecodeResponse("")
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let error = delegate.didErrorErrors?.error
        XCTAssertEqual(error, .failedToTransmitConnectRecoveryKey)
    }

    @MainActor
    func test_syncCodeEntered_withConnectCode_whenSuccessful_notifiesCompletion() async {
        let mockRecoveryKeyTransmitter = MockRecoveryKeyTransmitting()
        dependencies.createRecoveryTransmitterStub = mockRecoveryKeyTransmitter

        await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        let didComplete = delegate.didCompleteAccountConnectionValue
        XCTAssertNotNil(didComplete)
    }

    @MainActor
    func test_attempt_recoveryCodeEnteredAfterPairing_reportsConnectMethodAndDropsPeer() async throws {
        startAttempt()
        dependencies.account = AccountManagingMock()
        attemptTracker.recordPeer(role: .host, kind: .ddg)
        attemptTracker.recordFlowVersion(.v1)
        attemptTracker.recordHostAwaitingJoiner()

        await controller.syncCodeEntered(code: Self.validRecoveryCode, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        let attempt = try XCTUnwrap(attemptWideEvent.started.last as? SyncSetupWideEventData)
        XCTAssertEqual(attempt.pixelParameters()["feature.data.ext.connect_method"], "scan_code")
        XCTAssertNil(attempt.pixelParameters()["feature.data.ext.role"])
        XCTAssertNil(attempt.pixelParameters()["feature.data.ext.peer_kind"])
        XCTAssertNil(attempt.pixelParameters()["feature.data.ext.peer_outcome"])
        XCTAssertEqual(attempt.pixelParameters()["feature.data.ext.flow_version"], "v2.1")
        XCTAssertEqual(attempt.pixelParameters()["feature.data.ext.setup_mode"], "recovery")
        XCTAssertEqual(attempt.pixelParameters()["feature.data.ext.initial_setup_mode"], "multi_device")
        XCTAssertEqual(attempt.steps.last, .preparingSync)
    }

    @MainActor
    func test_attempt_v1CodeBlockedBeforeServerOperation_recordsConnectMethodAndV1() async throws {
        for code in [Self.validExchangeCode, Self.validConnectCode] {
            startAttempt()
            delegate.shouldContinueServerSyncOperation = false

            let result = await controller.syncCodeEntered(code: code, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

            XCTAssertFalse(result)
            let attempt = try XCTUnwrap(attemptWideEvent.started.last as? SyncSetupWideEventData)
            XCTAssertEqual(attempt.connectMethod, .pasteCode)
            XCTAssertEqual(attempt.flowVersion, .v1)
        }
    }

    @MainActor
    func test_attempt_v2CodeBlockedBeforeServerOperation_recordsConnectMethod() async throws {
        startAttempt()
        let (_, peerKeyPair) = try givenPairingV2Joiner()
        delegate.shouldContinueServerSyncOperation = false
        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2.rawValue, peerKeyPair: peerKeyPair)

        let result = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertFalse(result)
        let attempt = try XCTUnwrap(attemptWideEvent.started.last as? SyncSetupWideEventData)
        XCTAssertEqual(attempt.connectMethod, .scanCode)
        XCTAssertEqual(attempt.flowVersion, .v21)
    }

    @MainActor
    func test_attempt_v2PairingErrorWithoutUnderlyingError_sendsThePairingErrorAsErrorData() async throws {
        startAttempt()
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesError = PairingV2Error.secondHello
        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2.rawValue, peerKeyPair: peerKeyPair)

        _ = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)
        let reported = try XCTUnwrap(delegate.didErrorErrors)
        XCTAssertNil(reported.underlyingError)
        attemptTracker.end(with: reported.error, underlyingError: reported.underlyingError)

        let (data, status) = try XCTUnwrap(attemptWideEvent.completions.last)
        XCTAssertEqual(status, .failure)
        XCTAssertEqual(data.errorData?.domain, (PairingV2Error.secondHello as NSError).domain)
        XCTAssertEqual(data.errorData?.code, (PairingV2Error.secondHello as NSError).code)
    }

    @MainActor
    func test_attempt_v2JoinerWithRecoveryCodeReleasedBeforeConfirming_goesStraightToPreparingSync() async throws {
        startAttempt()
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard sequence == 0 else { return [] }
            return try self.encryptedPeerMessages(
                [
                    Self.hostRecoveryCodeAvailable,
                    .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }

        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2.rawValue, peerKeyPair: peerKeyPair)

        let result = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        try assertOpenAttempt(role: "joiner", peerKind: "ddg", connectMethod: "scan_code", flowVersion: "v2",
                              steps: "started,confirmation_screen,sync_confirmation,preparing_sync")
    }

    @MainActor
    func test_attempt_v1ExchangeHost_endsAsSuccessAfterSendingCode() async throws {
        startAttempt()
        givenExchangerPollForPublicKeySucceeds()
        dependencies.createExchangeRecoveryKeyTransmitterStub = MockExchangeRecoveryKeyTransmitting()
        let didEnd = expectationForAttemptEnd()

        _ = try await controller.startExchangeMode()
        await fulfillment(of: [didEnd], timeout: 5)

        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "show_code", flowVersion: "v1", peerOutcome: "unknown",
                                   steps: "started,preparing_code,code_accepted_by_other_device,preparing_sync")
    }

    @MainActor
    func test_attempt_v1ConnectJoiner_reportsPairingFactsAndSteps() async throws {
        startAttempt()
        let remoteConnector = MockRemoteConnecting()
        remoteConnector.pollForRecoveryKeyStub = SyncCode.RecoveryKey(userId: "TestUserId", primaryKey: Data())
        dependencies.createRemoteConnectorStub = remoteConnector
        let mockAccountManager = AccountManagingMock()
        dependencies.account = mockAccountManager
        let didLogIn = expectation(description: "did log in")
        mockAccountManager.loginSpy = { _, _, _ in
            didLogIn.fulfill()
        }

        _ = try await controller.startConnectMode()
        await fulfillment(of: [didLogIn], timeout: 5)

        try assertOpenAttempt(role: "joiner", peerKind: "ddg", connectMethod: "show_code", flowVersion: "v1",
                              steps: "started,preparing_code,code_accepted_by_other_device,preparing_sync")
    }

    @MainActor
    func test_attempt_v1ExchangeJoiner_reportsPairingFactsAndSteps() async throws {
        startAttempt()
        let publicKeyTransmitter = MockExchangePublicKeyTransmitting()
        publicKeyTransmitter.sendGeneratedExchangeInfoStub = ExchangeInfo(keyId: "test", publicKey: Data(), secretKey: Data())
        dependencies.createExchangePublicKeyTransmitterStub = publicKeyTransmitter
        let exchangeRecoverer = MockRemoteExchangeRecovering()
        exchangeRecoverer.pollForRecoveryKeyResult = SyncCode.RecoveryKey(userId: "testUser", primaryKey: Data())
        dependencies.createRemoteExchangeRecoverer = exchangeRecoverer

        let result = await controller.syncCodeEntered(code: Self.validExchangeCode, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        try assertOpenAttempt(role: "joiner", peerKind: "ddg", connectMethod: "scan_code", flowVersion: "v1",
                              steps: "started,preparing_sync")
    }

    @MainActor
    func test_attempt_v1ConnectHostWithoutAccount_endsAsSuccessAfterSendingCode() async throws {
        startAttempt()
        dependencies.account = AccountManagingMock()
        dependencies.createRecoveryTransmitterStub = MockRecoveryKeyTransmitting()

        let result = await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .deepLink)

        XCTAssertTrue(result)
        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "link", flowVersion: "v1", peerOutcome: "unknown",
                                   steps: "started,preparing_sync,account_created")
    }

    @MainActor
    func test_attempt_v1ConnectHostWhenTransmitFails_staysOpen() async throws {
        startAttempt()
        dependencies.account = AccountManagingMock()
        let transmitter = MockRecoveryKeyTransmitting()
        transmitter.sendError = SyncError.noResponseBody
        dependencies.createRecoveryTransmitterStub = transmitter

        let result = await controller.syncCodeEntered(code: Self.validConnectCode, canScanLegacyURLBarcodes: true, codeSource: .deepLink)

        XCTAssertFalse(result)
        XCTAssertTrue(attemptWideEvent.completions.isEmpty)
        XCTAssertNil((attemptWideEvent.started.last as? SyncSetupWideEventData)?.peerOutcome)
    }

    @MainActor
    func test_attempt_v2ScannerHostForThirdPartyPeer_endsAsSuccessAfterSendingCode() async throws {
        startAttempt()
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard sequence == 0 else { return [] }
            return try self.encryptedPeerMessages(
                [
                    .recoveryCodeRequest(
                        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest, name: "Peer", kind: .thirdParty)
                    )
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }
        let payload = PairingV2QRCodePayload(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        let url = try payload.toURL(baseURL: XCTUnwrap(URL(string: "https://duckduckgo.com")))

        let result = await controller.syncCodeEntered(code: url.absoluteString, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        try assertEndedHostAttempt(peerKind: "3party", connectMethod: "scan_code", flowVersion: "v2", peerOutcome: "unknown",
                                   steps: "started,confirmation_screen,sync_confirmation,preparing_sync,account_created")
    }

    @MainActor
    func test_attempt_v2PresenterHost_endsAsSuccessRightAfterSendingCode() async throws {
        startAttempt()
        let didEnd = expectationForAttemptEnd()

        try await startPresenterHost(peerVersion: PairingV2ProtocolVersion.v2.rawValue, canUseExchangeV2Point1: false, joinerMessages: [])
        await fulfillment(of: [didEnd], timeout: 5)

        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "show_code", flowVersion: "v2", peerOutcome: "unknown",
                                   steps: "started,preparing_code,code_accepted_by_other_device,confirmation_screen,sync_confirmation,preparing_sync")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenJoinerSucceeds_endsWithPeerOutcomeSuccess() async throws {
        try await assertV21PresenterHostEnds(afterJoinerSends: [.recoveryCodeDone(.init(reason: .success))], peerOutcome: "success")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenJoinerFailsToLogIn_endsWithPeerOutcomeFailure() async throws {
        try await assertV21PresenterHostEnds(afterJoinerSends: [.recoveryCodeDone(.init(reason: .loginFailed))], peerOutcome: "failure")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenJoinerBacksOut_endsWithPeerOutcomeCancelled() async throws {
        try await assertV21PresenterHostEnds(afterJoinerSends: [.bye(.init(reason: .cancelled))], peerOutcome: "cancelled")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenJoinerSaysDoneBeforeReporting_waitsForTheReport() async throws {
        try await assertV21PresenterHostEnds(afterJoinerSends: [.bye(.init(reason: .done)), .recoveryCodeDone(.init(reason: .success))],
                                             peerOutcome: "success")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenJoinerLeavesWithAnUnknownReason_endsWithPeerOutcomeUnknown() async throws {
        try await assertV21PresenterHostEnds(afterJoinerSends: [.bye(.init(reason: .unknown("gone")))], peerOutcome: "unknown")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whenSessionTimesOutWithoutReport_endsWithPeerOutcomeUnknown() async throws {
        startAttempt(pairingV2PollingTimeout: 1)
        let didEnd = expectationForAttemptEnd()

        try await startPresenterHost(peerVersion: PairingV2ProtocolVersion.v2Point1.rawValue, canUseExchangeV2Point1: true, joinerMessages: [])
        await fulfillment(of: [didEnd], timeout: 5)

        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "show_code", flowVersion: "v2.1", peerOutcome: "unknown",
                                   steps: "started,preparing_code,code_accepted_by_other_device,confirmation_screen,sync_confirmation,preparing_sync,host_awaiting_joiner")
    }

    @MainActor
    func test_attempt_v21PresenterHost_whileJoinerNeverReports_awaitsJoinerUntilUserCloses() async throws {
        startAttempt()
        let isAwaitingJoiner = expectation(description: "host awaiting joiner")
        isAwaitingJoiner.assertForOverFulfill = false
        attemptWideEvent.onUpdate = { data in
            guard (data as? SyncSetupWideEventData)?.steps.last == .hostAwaitingJoiner else { return }
            isAwaitingJoiner.fulfill()
        }

        try await startPresenterHost(peerVersion: PairingV2ProtocolVersion.v2Point1.rawValue, canUseExchangeV2Point1: true, joinerMessages: [])
        await fulfillment(of: [isAwaitingJoiner], timeout: 5)
        attemptWideEvent.onUpdate = nil

        try assertOpenAttempt(role: "host", peerKind: "ddg", connectMethod: "show_code", flowVersion: "v2.1",
                              steps: "started,preparing_code,code_accepted_by_other_device,confirmation_screen,sync_confirmation,preparing_sync,host_awaiting_joiner")

        await controller.cancel()
        attemptTracker.end(.userClosed)

        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "show_code", flowVersion: "v2.1", peerOutcome: "unknown",
                                   steps: "started,preparing_code,code_accepted_by_other_device,confirmation_screen,sync_confirmation,preparing_sync,host_awaiting_joiner")
    }

    @MainActor
    func test_attempt_v2JoinerConfirmingBeforeHost_waitsForConfirmationThenPreparesSync() async throws {
        startAttempt()
        let lock = NSLock()
        var isWaitingForConfirmation = false
        attemptWideEvent.onUpdate = { data in
            guard (data as? SyncSetupWideEventData)?.steps.last == .waitingForConfirmation else { return }
            lock.withLock { isWaitingForConfirmation = true }
        }
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            switch sequence {
            case 0:
                return try self.encryptedPeerMessages([Self.hostRecoveryCodeAvailable],
                                                      messageExchanger: messageExchanger,
                                                      peerKeyPair: peerKeyPair)
            case 1:
                guard lock.withLock({ isWaitingForConfirmation }) else { return [] }
                return try self.encryptedPeerMessages([Self.hostRecoveryCodeConfirmed, .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))],
                                                      messageExchanger: messageExchanger,
                                                      peerKeyPair: peerKeyPair,
                                                      initialSequence: sequence)
            default:
                return []
            }
        }

        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2.rawValue, peerKeyPair: peerKeyPair)

        let result = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .pastedCode)

        XCTAssertTrue(result)
        try assertOpenAttempt(role: "joiner", peerKind: "ddg", connectMethod: "paste_code", flowVersion: "v2",
                              steps: "started,confirmation_screen,sync_confirmation,waiting_for_confirmation,preparing_sync")
    }

    @MainActor
    func test_attempt_v21JoinerAfterHostConfirmed_goesStraightToPreparingSync() async throws {
        startAttempt()
        dependencies.canUseExchangeV2Point1 = { true }
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard sequence == 0 else { return [] }
            return try self.encryptedPeerMessages(
                [
                    Self.hostRecoveryCodeAvailable,
                    .recoveryCodeAwaitingConfirmation(.init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAwaitingConfirmation)),
                    Self.hostRecoveryCodeConfirmed,
                    .recoveryCodeResponse(.init(recoveryCode: Self.validRecoveryCode))
                ],
                messageExchanger: messageExchanger,
                peerKeyPair: peerKeyPair
            )
        }

        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2Point1.rawValue, peerKeyPair: peerKeyPair)

        let result = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)

        XCTAssertTrue(result)
        try assertOpenAttempt(role: "joiner", peerKind: "ddg", connectMethod: "scan_code", flowVersion: "v2.1",
                              steps: "started,confirmation_screen,sync_confirmation,preparing_sync")
    }

    @MainActor
    func test_attempt_v2JoinerTimingOutBeforeHostConfirmed_endsCancelledWaitingForConfirmation() async throws {
        startAttempt(pairingV2PollingTimeout: 1)
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard sequence == 0 else { return [] }
            return try self.encryptedPeerMessages([Self.hostRecoveryCodeAvailable], messageExchanger: messageExchanger, peerKeyPair: peerKeyPair)
        }

        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2.rawValue, peerKeyPair: peerKeyPair)

        let error = try await waitForError {
            _ = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)
        }
        attemptTracker.end(with: error, underlyingError: nil)

        let (data, status) = try XCTUnwrap(attemptWideEvent.completions.last)
        XCTAssertEqual(status, .cancelled)
        XCTAssertEqual(data.pixelParameters().filter { Self.outcomeKeys.contains($0.key) }, [
            "feature.data.ext.status_reason": "session_timeout",
            "feature.data.ext.timeout_stage": "waiting_for_confirmation",
            "feature.data.ext.last_step": "waiting_for_confirmation"
        ])
    }

    @MainActor
    func test_attempt_v21JoinerTimingOutAfterHostConfirmed_endsFailedWaitingForRecoveryCode() async throws {
        startAttempt(pairingV2PollingTimeout: 1)
        dependencies.canUseExchangeV2Point1 = { true }
        let (messageExchanger, peerKeyPair) = try givenPairingV2Joiner()
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard sequence == 0 else { return [] }
            return try self.encryptedPeerMessages([Self.hostRecoveryCodeAvailable, Self.hostRecoveryCodeConfirmed],
                                                  messageExchanger: messageExchanger,
                                                  peerKeyPair: peerKeyPair)
        }

        let url = try pairingV2URL(version: PairingV2ProtocolVersion.v2Point1.rawValue, peerKeyPair: peerKeyPair)

        let error = try await waitForError {
            _ = await controller.syncCodeEntered(code: url, canScanLegacyURLBarcodes: true, codeSource: .qrCode)
        }
        attemptTracker.end(with: error, underlyingError: nil)

        let (data, status) = try XCTUnwrap(attemptWideEvent.completions.last)
        XCTAssertEqual(status, .failure)
        XCTAssertEqual(data.pixelParameters().filter { Self.outcomeKeys.contains($0.key) }, [
            "feature.data.ext.status_reason": "session_timeout",
            "feature.data.ext.timeout_stage": "waiting_for_recovery_code",
            "feature.data.ext.last_step": "preparing_sync"
        ])
        XCTAssertEqual(data.errorData?.domain, (SyncError.pollingDidTimeOut as NSError).domain)
        XCTAssertEqual(data.errorData?.code, (SyncError.pollingDidTimeOut as NSError).code)
    }

    private static let outcomeKeys: Set<String> = [
        "feature.data.ext.status_reason",
        "feature.data.ext.timeout_stage",
        "feature.data.ext.last_step"
    ]

    private static let hostRecoveryCodeAvailable = PairingV2ApplicationMessage.recoveryCodeAvailable(
        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeAvailable, name: "Peer", kind: .ddg, userId: "other-user")
    )

    private static let hostRecoveryCodeConfirmed = PairingV2ApplicationMessage.recoveryCodeConfirmed(
        .init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeConfirmed)
    )

    @MainActor
    private func startAttempt(pairingV2PollingTimeout: TimeInterval? = nil) {
        attemptWideEvent = WideEventMock()
        attemptTracker = SyncSetupAttemptTracker(wideEvent: attemptWideEvent, isEnabled: { true })
        attemptTracker.start(entryPoint: "settings_page", setupMode: .multiDevice, existingAccount: false, flowVersion: .v21, uiVersion: .v2)
        resetControllerUnderTest(pairingV2PollingTimeout: pairingV2PollingTimeout, attemptTracker: attemptTracker)
    }

    private func givenPairingV2Joiner() throws -> (PairingV2MessageExchangingMock, PairingV2KeyPair) {
        dependencies.account = AccountManagingMock()
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        return (messageExchanger, try makePeerKeyPair())
    }

    private func pairingV2URL(version: String, peerKeyPair: PairingV2KeyPair) throws -> String {
        let payload = PairingV2QRCodePayload(version: version, channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey)
        return try payload.toURL(baseURL: XCTUnwrap(URL(string: "https://duckduckgo.com"))).absoluteString
    }

    @MainActor
    private func assertV21PresenterHostEnds(afterJoinerSends joinerMessages: [PairingV2ApplicationMessage],
                                            peerOutcome: String,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) async throws {
        startAttempt()
        let didEnd = expectationForAttemptEnd()

        try await startPresenterHost(peerVersion: PairingV2ProtocolVersion.v2Point1.rawValue, canUseExchangeV2Point1: true, joinerMessages: joinerMessages)
        await fulfillment(of: [didEnd], timeout: 5)

        try assertEndedHostAttempt(peerKind: "ddg", connectMethod: "show_code", flowVersion: "v2.1", peerOutcome: peerOutcome,
                                   steps: "started,preparing_code,code_accepted_by_other_device,confirmation_screen,sync_confirmation,preparing_sync,host_awaiting_joiner",
                                   file: file, line: line)
    }

    @MainActor
    private func startPresenterHost(peerVersion: String,
                                    canUseExchangeV2Point1: Bool,
                                    joinerMessages: [PairingV2ApplicationMessage]) async throws {
        dependencies.isPairingV2CodeEnabled = { true }
        dependencies.canUseExchangeV2Point1 = { canUseExchangeV2Point1 }
        try dependencies.secureStore.persistAccount(SyncAccount.mock)
        let messageExchanger = PairingV2MessageExchangingMock()
        dependencies.createPairingV2MessageExchangerStub = messageExchanger
        let peerKeyPair = try makePeerKeyPair()
        let lock = NSLock()
        var payload: PairingV2QRCodePayload?
        var hasSentRecoveryCode = false
        messageExchanger.sendHandler = { messages, _ in
            let sentRecoveryCode = try messages.contains {
                guard case .recoveryCodeResponse = try PairingV2MessageCrypto().decrypt($0, privateKey: peerKeyPair.privateKey) else { return false }
                return true
            }
            if sentRecoveryCode {
                lock.withLock { hasSentRecoveryCode = true }
            }
        }
        messageExchanger.fetchMessagesHandler = { _, sequence in
            guard let payload = lock.withLock({ payload }) else { return [] }
            switch sequence {
            case 0:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .hello(.init(channelId: peerKeyPair.channelID, publicKey: peerKeyPair.publicKey, version: peerVersion))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair)
            case 1:
                return try Self.encryptedPresenterPeerMessages(messages: [
                    .recoveryCodeRequest(.init(type: PairingV2ApplicationMessage.MessageType.recoveryCodeRequest, name: "Peer", kind: .ddg))
                ], presenterPayload: payload, peerKeyPair: peerKeyPair, initialSequence: sequence)
            case 2:
                guard lock.withLock({ hasSentRecoveryCode }) else { return [] }
                return try Self.encryptedPresenterPeerMessages(messages: joinerMessages,
                                                               presenterPayload: payload,
                                                               peerKeyPair: peerKeyPair,
                                                               initialSequence: sequence)
            default:
                return []
            }
        }
        let pairingInfo = try await controller.startExchangeMode()
        let presenterPayload = try XCTUnwrap(PairingV2QRCodePayload(url: try XCTUnwrap(URL(string: pairingInfo.base64Code))))
        lock.withLock { payload = presenterPayload }
    }

    @MainActor
    private func expectationForAttemptEnd() -> XCTestExpectation {
        let didEnd = expectation(description: "attempt ended")
        attemptWideEvent.onComplete = { _, _ in
            didEnd.fulfill()
        }
        return didEnd
    }

    @MainActor
    private func assertEndedHostAttempt(peerKind: String,
                                        connectMethod: String,
                                        flowVersion: String,
                                        peerOutcome: String,
                                        steps: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) throws {
        XCTAssertEqual(attemptWideEvent.completions.count, 1, file: file, line: line)
        let (data, status) = try XCTUnwrap(attemptWideEvent.completions.first, file: file, line: line)
        XCTAssertEqual(status, .success, file: file, line: line)
        let parameters = data.pixelParameters()
        let expected = [
            "feature.data.ext.role": "host",
            "feature.data.ext.peer_kind": peerKind,
            "feature.data.ext.connect_method": connectMethod,
            "feature.data.ext.flow_version": flowVersion,
            "feature.data.ext.peer_outcome": peerOutcome,
            "feature.data.ext.steps": steps
        ]
        XCTAssertEqual(parameters.filter { expected.keys.contains($0.key) }, expected, file: file, line: line)
        XCTAssertNil(parameters["feature.data.ext.status_reason"], file: file, line: line)
    }

    @MainActor
    private func assertOpenAttempt(role: String,
                                   peerKind: String,
                                   connectMethod: String,
                                   flowVersion: String,
                                   steps: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) throws {
        let attempt = try XCTUnwrap(attemptWideEvent.started.last as? SyncSetupWideEventData, file: file, line: line)
        let expected = [
            "feature.data.ext.role": role,
            "feature.data.ext.peer_kind": peerKind,
            "feature.data.ext.connect_method": connectMethod,
            "feature.data.ext.flow_version": flowVersion,
            "feature.data.ext.steps": steps
        ]
        XCTAssertEqual(attempt.pixelParameters().filter { expected.keys.contains($0.key) }, expected, file: file, line: line)
        XCTAssertTrue(attemptWideEvent.completions.isEmpty, file: file, line: line)
    }

    enum TestError: Error {
        case nilValue
    }

    private static func encryptedPresenterPeerMessages(messages: [PairingV2ApplicationMessage],
                                                       presenterPayload: PairingV2QRCodePayload,
                                                       peerKeyPair: PairingV2KeyPair,
                                                       initialSequence: Int = 0) throws -> [PairingV2SequencedMessage] {
        let crypto = PairingV2MessageCrypto()
        return try messages.enumerated().map { index, message in
            let encryptedMessage = try crypto.encrypt(message, recipientPublicKey: presenterPayload.publicKey, senderChannelID: peerKeyPair.channelID)
            return PairingV2SequencedMessage(seq: initialSequence + index + 1, version: encryptedMessage.version, payload: encryptedMessage.payload)
        }
    }

    private func encryptedPeerMessages(_ messages: [PairingV2ApplicationMessage],
                                       messageExchanger: PairingV2MessageExchangingMock,
                                       peerKeyPair: PairingV2KeyPair,
                                       initialSequence: Int = 0,
                                       file: StaticString = #filePath,
                                       line: UInt = #line) throws -> [PairingV2SequencedMessage] {
        let crypto = PairingV2MessageCrypto()
        let encryptedHello = try XCTUnwrap(messageExchanger.sendCalls.first?.messages.first, file: file, line: line)
        let decryptedHello = try XCTUnwrap(try crypto.decrypt(encryptedHello, privateKey: peerKeyPair.privateKey), file: file, line: line)
        guard case .hello(let hello) = decryptedHello else {
            XCTFail("Expected initial Pairing V2 hello message", file: file, line: line)
            return []
        }

        return try messages.enumerated().map { index, message in
            let encryptedMessage = try crypto.encrypt(message, recipientPublicKey: hello.publicKey, senderChannelID: peerKeyPair.channelID)
            return PairingV2SequencedMessage(seq: initialSequence + index + 1, version: encryptedMessage.version, payload: encryptedMessage.payload)
        }
    }

    @MainActor
    private func waitForError(
        performing action: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws -> SyncConnectionError {
        let errorExpectation = expectation(description: "didError called")
        delegate.didErrorCalled = {
            errorExpectation.fulfill()
        }
        try await action()
        await fulfillment(of: [errorExpectation], timeout: 5)
        return try XCTUnwrap(delegate.didErrorErrors?.error, file: file, line: line)
    }

    private func pairingFailure(operation: () async throws -> Void) async -> PairingV2OperationFailure? {
        do {
            try await operation()
            XCTFail("Expected PairingV2OperationFailure")
            return nil
        } catch let operationFailure as PairingV2OperationFailure {
            return operationFailure
        } catch {
            XCTFail("Expected PairingV2OperationFailure, got \(error)")
            return nil
        }
    }

    @MainActor
    private func resetControllerUnderTest(
        pairingV2PollingTimeout: TimeInterval? = nil,
        attemptTracker: SyncSetupAttemptTracker? = nil,
        makePairingV2KeyPair: @escaping () throws -> PairingV2KeyPair = { try PairingV2KeyPairFactory.makeKeyPair() },
        createPairingV2QRCodeURL: @escaping (PairingV2QRCodePayload) throws -> URL = {
            try $0.toURL(baseURL: URL(string: "https://duckduckgo.com")!)
        }
    ) {
        dependencies = MockSyncDependencies()
        dependencies.isPairingV2CodeEnabled = { false }
        syncService = DDGSync(dataProvidersSource: MockDataProvidersSource(), dependencies: dependencies)
        delegate = MockSyncConnectionControllerDelegate()
        controller = SyncConnectionController(deviceName: Self.deviceName,
                                              deviceType: Self.deviceType,
                                              delegate: delegate,
                                              attemptTracker: attemptTracker,
                                              syncService: syncService,
                                              dependencies: dependencies,
                                              pairingV2PollingTimeout: pairingV2PollingTimeout ?? Self.pairingV2PollingTimeout,
                                              pairingV2PollIntervalNanoseconds: Self.pairingV2PollIntervalNanoseconds,
                                              makePairingV2KeyPair: makePairingV2KeyPair,
                                              createPairingV2QRCodeURL: createPairingV2QRCodeURL)
    }
}
