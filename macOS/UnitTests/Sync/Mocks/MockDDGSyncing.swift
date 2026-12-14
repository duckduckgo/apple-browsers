//
//  MockDDGSyncing.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import Combine
@_spi(Testing) import Persistence
@testable import DuckDuckGo_Privacy_Browser
@testable import DDGSync

class MockDDGSyncing: DDGSyncing {
    func createConnectionController(deviceName: String, deviceType: String, delegate: any SyncConnectionControllerDelegate, attemptTracker: SyncSetupAttemptTracker?) -> any SyncConnectionControlling {
        MockSyncConnectionControlling()
    }

    func transmitGeneratedExchangeInfo(_ exchangeCode: SyncCode.ExchangeKey, deviceName: String) async throws -> ExchangeInfo {
        .init(keyId: "", publicKey: .init(), secretKey: .init())
    }

    func transmitExchangeRecoveryKey(for exchangeMessage: ExchangeMessage) async throws {

    }

    func prepareThirdPartyRecoveryCode(purpose: String) async throws -> String {
        ""
    }

    func upgradeThirdPartyAccountToDefaultCredential(_ recoveryCode: String, deviceName: String, deviceType: String) async throws -> [RegisteredDevice] {
        []
    }

    var mainTokenRescopeResult: String?
    var mainTokenRescopeError: Error?
    private(set) var mainTokenRescopeScopes: [String] = []
    func mainTokenRescope(to scope: String) async throws -> String? {
        mainTokenRescopeScopes.append(scope)
        if let mainTokenRescopeError {
            throw mainTokenRescopeError
        }
        return mainTokenRescopeResult
    }

    func deleteAIChats(until: Date) async throws {
    }

    func deleteAIChats(chatIds: [String]) async throws {
    }

    func patchAIChats(updates: [AIChatUpdate]) async throws {
    }

    private(set) var setAIChatHistoryEnabledCalls: [Bool] = []
    func setAIChatHistoryEnabled(_ enabled: Bool) {
        setAIChatHistoryEnabledCalls.append(enabled)
        isAIChatHistoryEnabled = enabled
    }

    var isAIChatHistoryEnabled: Bool = false

    func setCustomOperations(_ operations: [any SyncCustomOperation]) {
    }

    var registeredDevices = [RegisteredDevice(id: "1", name: "Device 1", type: "desktop"), RegisteredDevice(id: "2", name: "Device 2", type: "mobile"), RegisteredDevice(id: "3", name: "Device 1", type: "desktop")]

    var dataProvidersSource: DataProvidersSource?

    @Published var featureFlags: SyncFeatureFlags = .all

    var featureFlagsPublisher: AnyPublisher<SyncFeatureFlags, Never> {
        $featureFlags.eraseToAnyPublisher()
    }

    @Published var authState: SyncAuthState = .inactive

    var authStatePublisher: AnyPublisher<SyncAuthState, Never> {
        $authState.eraseToAnyPublisher()
    }

    var account: SyncAccount?
    var recoveryCodeOverride: String?
    var recoveryCode: String? {
        recoveryCodeOverride ?? account?.legacyRecoveryCodeV1
    }

    var scheduler: Scheduling

    var syncDailyStats = SyncDailyStats(store: MockKeyValueStore())

    @Published var isSyncInProgress: Bool

    var isSyncInProgressPublisher: AnyPublisher<Bool, Never> {
        $isSyncInProgress.eraseToAnyPublisher()
    }

    init(dataProvidersSource: DataProvidersSource? = nil, authState: SyncAuthState, account: SyncAccount? = nil, scheduler: Scheduling = CapturingScheduler(), isSyncInProgress: Bool) {
        self.dataProvidersSource = dataProvidersSource
        self.authState = authState
        self.account = account
        self.scheduler = scheduler
        self.isSyncInProgress = isSyncInProgress
    }

    func initializeIfNeeded() {
    }

    func enableSyncFromPreservedAccount() async throws {
    }

    var removePreservedSyncAccountCallCount = 0
    var removePreservedSyncAccountError: Error?
    func removePreservedSyncAccount() throws {
        removePreservedSyncAccountCallCount += 1
        if let removePreservedSyncAccountError {
            throw removePreservedSyncAccountError
        }
    }

    var createAccountCallback: ((String, String) -> Void)?
    var createAccountError: Error?
    func createAccount(deviceName: String, deviceType: String) async throws {
        if let createAccountError {
            throw createAccountError
        }
        createAccountCallback?(deviceName, deviceType)
    }

    var stubLogin: [RegisteredDevice] = []
    lazy var spyLogin: (SyncCode.RecoveryKey, String, String) throws -> [RegisteredDevice] = { _, _, _ in
        return self.stubLogin
    }

    @Published var loginCalled: Bool = false
    func login(_ recoveryKey: SyncCode.RecoveryKey, deviceName: String, deviceType: String) async throws -> [RegisteredDevice] {
        loginCalled = true
        return try spyLogin(recoveryKey, deviceName, deviceType)
    }

    func remoteConnect() throws -> RemoteConnecting {
        return MockRemoteConnecting()
    }

    func transmitRecoveryKey(_ connectCode: SyncCode.ConnectCode) async throws {
    }

    var disconnectCalled = false
    var spyDisconnectCalled = { }
    func disconnect() async throws {
        disconnectCalled = true
        spyDisconnectCalled()
    }

    var disconnectDeviceCallback: ((String) -> Void)?
    var disconnectDeviceError: Error?
    func disconnect(deviceId: String) async throws {
        if let disconnectDeviceError {
            throw disconnectDeviceError
        }
        disconnectDeviceCallback?(deviceId)
    }

    var fetchDevicesCallback: (() -> Void)?
    func fetchDevices() async throws -> [RegisteredDevice] {
        fetchDevicesCallback?()
        return registeredDevices
    }

    var auditLogAccountIdentifierError: Error?

    func auditLogAccountIdentifier() throws -> String? {
        if let auditLogAccountIdentifierError { throw auditLogAccountIdentifierError }
        return account?.userId
    }

    func pollAuditLog() async throws -> Bool { false }
    var auditLogPollingAvailable = false

    func isAuditLogPollingAvailable(forAccountID accountID: String?) throws -> Bool {
        auditLogPollingAvailable && (accountID == nil || account?.userId == accountID)
    }

    var makeAuditLogReaderError: Error?

    @MainActor
    func makeAuditLogReader() throws -> any SyncAuditLogReading {
        if let makeAuditLogReaderError { throw makeAuditLogReaderError }
        return MockAuditLogReader()
    }

    private var auditLogReviewStates = [String: SyncAuditLogReviewState]()

    @Published var pendingLoginActivity: [SyncLoginEvent] = []
    private(set) var dismissedPendingLoginEventIDs: [Set<String>] = []
    var auditLogReviewStateError: Error?

    var pendingLoginEventsPublisher: AnyPublisher<[SyncLoginEvent], Never> { $pendingLoginActivity.eraseToAnyPublisher() }

    func pendingLoginEvents() throws -> [SyncLoginEvent] { pendingLoginActivity }

    func dismissPendingLoginEvents(withIDs ids: Set<String>) throws {
        dismissedPendingLoginEventIDs.append(ids)
        pendingLoginActivity.removeAll { ids.contains($0.id) }
    }

    func auditLogReviewState(for accountID: String) throws -> SyncAuditLogReviewState? {
        if let auditLogReviewStateError { throw auditLogReviewStateError }
        return auditLogReviewStates[accountID]
    }

    func setAuditLogReviewState(_ reviewState: SyncAuditLogReviewState, for accountID: String) throws {
        auditLogReviewStates[accountID] = reviewState
    }

    var updateDeviceNameCallback: ((String) -> Void)?
    var updateDeviceNameError: Error?
    func updateDeviceName(_ name: String) async throws -> [RegisteredDevice] {
        if let updateDeviceNameError {
            throw updateDeviceNameError
        }
        updateDeviceNameCallback?(name)
        return []
    }

    var deleteAccountCallback: (() -> Void)?
    var deleteAccountError: Error?
    func deleteAccount() async throws {
        if let deleteAccountError {
            throw deleteAccountError
        }
        deleteAccountCallback?()
    }

    func encryptAndBase64Encode(_ values: [String]) throws -> [String] {
        values
    }

    func base64DecodeAndDecrypt(_ values: [String]) throws -> [String] {
        values
    }

    var encryptAndBase64URLEncodeResult: [String]?
    var encryptAndBase64URLEncodeError: Error?
    private(set) var encryptAndBase64URLEncodeInputs: [[String]] = []
    func encryptAndBase64URLEncode(_ values: [String]) throws -> [String] {
        encryptAndBase64URLEncodeInputs.append(values)
        if let encryptAndBase64URLEncodeError {
            throw encryptAndBase64URLEncodeError
        }
        return encryptAndBase64URLEncodeResult ?? values
    }

    var base64URLDecodeAndDecryptResult: [String]?
    var base64URLDecodeAndDecryptError: Error?
    private(set) var base64URLDecodeAndDecryptInputs: [[String]] = []
    func base64URLDecodeAndDecrypt(_ values: [String]) throws -> [String] {
        base64URLDecodeAndDecryptInputs.append(values)
        if let base64URLDecodeAndDecryptError {
            throw base64URLDecodeAndDecryptError
        }
        return base64URLDecodeAndDecryptResult ?? values
    }

    var serverEnvironment: ServerEnvironment = .production

    func updateServerEnvironment(_ serverEnvironment: ServerEnvironment) {
    }
}

final class MockSyncConnectionControlling: SyncConnectionControlling {

    var cancelCalled = { }
    func cancel() async {
        cancelCalled()
    }

    var spyStartExchangeModelShouldGenerateURLBasedCode: Bool?
    var startExchangeModeStub: PairingInfo = .init(base64Code: "", deviceName: "")
    var startExchangeModeError: Error?
    func startExchangeMode() async throws -> PairingInfo {
        if let error = startExchangeModeError {
            throw error
        }
        return startExchangeModeStub
    }

    var spyStartConnectModeShouldGenerateURLBasedCode: Bool?
    var startConnectModeStub: PairingInfo = .init(base64Code: "", deviceName: "")
    var startConnectModeError: Error?
    var startConnectModeWillFinish: (() async -> Void)?
    func startConnectMode() async throws -> PairingInfo {
        if let willFinish = startConnectModeWillFinish {
            startConnectModeWillFinish = nil
            await willFinish()
        }
        if let error = startConnectModeError {
            throw error
        }
        return startConnectModeStub
    }

    var spyStartPairingModeInfo: PairingInfo?
    var stubStartPairingMode: Bool = true
    var startPairingModeCalled: (PairingInfo) -> Void = { _ in }
    func startPairingMode(_ pairingInfo: PairingInfo) async -> Bool {
        startPairingModeCalled(pairingInfo)
        spyStartPairingModeInfo = pairingInfo
        return stubStartPairingMode
    }

    var syncCodeEnteredCalled: (String, Bool, SyncCodeSource) -> Void = { _, _, _ in }
    var spySyncCodeEnteredCode: String?
    var spySyncCodeEnteredCanScanLegacyURLBarcodes: Bool?
    var spySyncCodeEnteredCodeSource: SyncCodeSource?
    var stubSyncCodeEntered: Bool = true
    func syncCodeEntered(code: String, canScanLegacyURLBarcodes: Bool, codeSource: SyncCodeSource) async -> Bool {
        spySyncCodeEnteredCode = code
        spySyncCodeEnteredCanScanLegacyURLBarcodes = canScanLegacyURLBarcodes
        spySyncCodeEnteredCodeSource = codeSource
        syncCodeEnteredCalled(code, canScanLegacyURLBarcodes, codeSource)
        return stubSyncCodeEntered
    }

    var loginAndShowDeviceConnectedCalled: (SyncCode.RecoveryKey, Bool) -> Void = { _, _ in }
    var spyLoginAndShowDeviceConnectedRecoveryKey: SyncCode.RecoveryKey?
    var spyLoginAndShowDeviceConnectedIsRecovery: Bool?
    var stubLoginAndShowDeviceConnectedError: Error?
    func loginAndShowDeviceConnected(recoveryKey: SyncCode.RecoveryKey, isRecovery: Bool) async throws {
        loginAndShowDeviceConnectedCalled(recoveryKey, isRecovery)
        spyLoginAndShowDeviceConnectedRecoveryKey = recoveryKey
        spyLoginAndShowDeviceConnectedIsRecovery = isRecovery
        if let error = stubLoginAndShowDeviceConnectedError {
            throw error
        }
    }
}

extension SyncAccount {
    static var mock: SyncAccount {
        SyncAccount(
            deviceId: "deviceId",
            deviceName: "deviceName",
            deviceType: "deviceType",
            userId: "userId",
            primaryKey: "primaryKey".data(using: .utf8)!,
            secretKey: "secretKey".data(using: .utf8)!,
            token: "token",
            state: .active
        )
    }
}

@MainActor
private final class MockAuditLogReader: SyncAuditLogReading {
    func nextPage() async throws -> SyncAuditLogPage { SyncAuditLogPage(events: [], hasMore: false) }
}
