//
//  MockDDGSyncing.swift
//  DuckDuckGo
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
@testable import BrowserServicesKit
@testable import DDGSync

final class MockDDGSyncing: DDGSyncing {
    var connectionControllerAttemptTracker: SyncSetupAttemptTracker?

    func createConnectionController(deviceName: String, deviceType: String, delegate: any SyncConnectionControllerDelegate, attemptTracker: SyncSetupAttemptTracker?) -> SyncConnectionControlling {
        connectionControllerAttemptTracker = attemptTracker
        return MockSyncConnectionControlling()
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

    func mainTokenRescope(to scope: String) async throws -> String? {
        nil
    }

    func deleteAIChats(until: Date) async throws {
    }
    
    func deleteAIChats(chatIds: [String]) async throws {
    }

    func patchAIChats(updates: [AIChatUpdate]) async throws {
    }

    func setAIChatHistoryEnabled(_ enabled: Bool) {
    }

    var isAIChatHistoryEnabled: Bool {
        false
    }

    func setCustomOperations(_ operations: [any SyncCustomOperation]) {
    }

    var registeredDevices = [
        RegisteredDevice(id: "1", name: "Device 1", type: "desktop"),
        RegisteredDevice(id: "2", name: "Device 2", type: "mobile"),
        RegisteredDevice(id: "3", name: "Device 1", type: "desktop")]
    var disconnectCalled = false
    var disconnectedDeviceIDs: [String] = []
    var disconnectDeviceError: Error?
    var onDisconnectDevice: ((String) -> Void)?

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

//    var syncDailyStats = SyncDailyStats(store: MockKeyValueStore())
    var syncDailyStats = SyncDailyStats()

    @Published var isSyncInProgress: Bool

    var isSyncInProgressPublisher: AnyPublisher<Bool, Never> {
        $isSyncInProgress.eraseToAnyPublisher()
    }

    convenience init() {
        self.init(authState: .active, isSyncInProgress: false)
    }

    init(dataProvidersSource: DataProvidersSource? = nil, authState: SyncAuthState, account: SyncAccount? = nil, scheduler: Scheduling = CapturingScheduler(), isSyncInProgress: Bool) {
        self.dataProvidersSource = dataProvidersSource
        self.authState = authState
        self.account = account
        self.scheduler = scheduler
        self.isSyncInProgress = isSyncInProgress
    }

    private(set) var initializeIfNeededCallCount = 0

    func initializeIfNeeded() {
        initializeIfNeededCallCount += 1
    }

    func enableSyncFromPreservedAccount() async throws {
    }

    var removePreservedSyncAccountCallCount = 0
    var removePreservedSyncAccountError: Error?
    var onRemovePreservedSyncAccount: (() -> Void)?
    func removePreservedSyncAccount() throws {
        removePreservedSyncAccountCallCount += 1
        onRemovePreservedSyncAccount?()
        if let removePreservedSyncAccountError {
            throw removePreservedSyncAccountError
        }
    }

    var createAccountError: Error?
    func createAccount(deviceName: String, deviceType: String) async throws {
        if let createAccountError {
            throw createAccountError
        }
    }

    var stubLogin: [RegisteredDevice] = []
    lazy var spyLogin: (SyncCode.RecoveryKey, String, String) throws -> [RegisteredDevice] = { _, _, _ in
        return self.stubLogin
    }

    func login(_ recoveryKey: SyncCode.RecoveryKey, deviceName: String, deviceType: String) async throws -> [RegisteredDevice] {
        return try spyLogin(recoveryKey, deviceName, deviceType)
    }

    func remoteConnect() throws -> RemoteConnecting {
        return MockRemoteConnecting()
    }

    func transmitRecoveryKey(_ connectCode: SyncCode.ConnectCode) async throws {
    }

    func disconnect() async throws {
        disconnectCalled = true
    }

    func disconnect(deviceId: String) async throws {
        disconnectedDeviceIDs.append(deviceId)
        onDisconnectDevice?(deviceId)
        if let disconnectDeviceError {
            throw disconnectDeviceError
        }
    }

    var fetchDevicesCallCount = 0
    var fetchDevicesError: Error?
    func fetchDevices() async throws -> [RegisteredDevice] {
        fetchDevicesCallCount += 1
        if let fetchDevicesError {
            throw fetchDevicesError
        }
        return registeredDevices
    }

    var auditLogPageStub = SyncAuditLogPage(events: [], hasMore: false)
    private(set) var auditLogReaderAccounts: [String?] = []
    private(set) var auditLogPageReadCount = 0

    var auditLogAccountIdentifierError: Error?

    func auditLogAccountIdentifier() throws -> String? {
        if let auditLogAccountIdentifierError { throw auditLogAccountIdentifierError }
        return account?.userId
    }

    var pollAuditLogHandler: (() async throws -> Bool)?
    private(set) var pollAuditLogCallCount = 0

    func pollAuditLog() async throws -> Bool {
        pollAuditLogCallCount += 1
        return try await pollAuditLogHandler?() ?? false
    }
    var isAuditLogPollingAvailableStub = false
    var isAuditLogPollingAvailableError: Error?

    func isAuditLogPollingAvailable(forAccountID accountID: String?) throws -> Bool {
        if let error = isAuditLogPollingAvailableError { throw error }
        return isAuditLogPollingAvailableStub && (accountID == nil || account?.userId == accountID)
    }

    @MainActor
    func makeAuditLogReader() throws -> any SyncAuditLogReading {
        auditLogReaderAccounts.append(account?.userId)
        return MockAuditLogReader { [self] in
            auditLogPageReadCount += 1
            return auditLogPageStub
        }
    }

    private var auditLogReviewStates = [String: SyncAuditLogReviewState]()
    var auditLogReviewStateError: Error?

    @Published var pendingLoginEventsStub: [SyncLoginEvent] = []
    var dismissedPendingLoginEventIDs: [Set<String>] = []
    var dismissPendingLoginEventsError: Error?
    var pendingLoginEventsPublisher: AnyPublisher<[SyncLoginEvent], Never> { $pendingLoginEventsStub.eraseToAnyPublisher() }
    func pendingLoginEvents() throws -> [SyncLoginEvent] { pendingLoginEventsStub }
    func dismissPendingLoginEvents(withIDs ids: Set<String>) throws {
        if let dismissPendingLoginEventsError { throw dismissPendingLoginEventsError }
        dismissedPendingLoginEventIDs.append(ids)
        pendingLoginEventsStub.removeAll { ids.contains($0.id) }
    }

    func auditLogReviewState(for accountID: String) throws -> SyncAuditLogReviewState? {
        if let auditLogReviewStateError { throw auditLogReviewStateError }
        return auditLogReviewStates[accountID]
    }

    func setAuditLogReviewState(_ reviewState: SyncAuditLogReviewState, for accountID: String) throws {
        auditLogReviewStates[accountID] = reviewState
    }

    func updateDeviceName(_ name: String) async throws -> [RegisteredDevice] {
        return []
    }

    func deleteAccount() async throws {
    }

    func encryptAndBase64Encode(_ values: [String]) throws -> [String] {
        values
    }

    func base64DecodeAndDecrypt(_ values: [String]) throws -> [String] {
        values
    }

    func encryptAndBase64URLEncode(_ values: [String]) throws -> [String] {
        values
    }

    func base64URLDecodeAndDecrypt(_ values: [String]) throws -> [String] {
        values
    }

    var serverEnvironment: ServerEnvironment = .production

    func updateServerEnvironment(_ serverEnvironment: ServerEnvironment) {
    }
}

final class MockSyncConnectionControlling: SyncConnectionControlling {
    
    func cancel() async {
    }

    var startExchangeModeError: Error?
    func startExchangeMode() async throws -> PairingInfo {
        if let startExchangeModeError {
            throw startExchangeModeError
        }
        return .init(base64Code: "", deviceName: "")
    }

    var startConnectModeError: Error?
    func startConnectMode() async throws -> PairingInfo {
        if let startConnectModeError {
            throw startConnectModeError
        }
        return .init(base64Code: "", deviceName: "")
    }

    func startPairingMode(_ pairingInfo: PairingInfo) async -> Bool {
        true
    }

    private(set) var syncCodeEnteredCalls: [(code: String, codeSource: SyncCodeSource)] = []
    func syncCodeEntered(code: String, canScanLegacyURLBarcodes: Bool, codeSource: SyncCodeSource) async -> Bool {
        syncCodeEnteredCalls.append((code, codeSource))
        return true
    }

    func loginAndShowDeviceConnected(recoveryKey: SyncCode.RecoveryKey, isRecovery: Bool) async throws {
    }
}

class CapturingScheduler: Scheduling {
    var notifyDataChangedCalled = false

    func notifyDataChanged() {
        notifyDataChangedCalled = true
    }

    func notifyAppLifecycleEvent() {
    }

    func requestSyncImmediately() {
    }

    func cancelSyncAndSuspendSyncQueue() {
    }

    func resumeSyncQueue() {
    }
}

struct MockRemoteConnecting: RemoteConnecting {
    var code: String = ""

    func pollForRecoveryKey() async throws -> SyncCode.RecoveryKey? {
        return nil
    }

    func stopPolling() {
    }
}

@MainActor
private final class MockAuditLogReader: SyncAuditLogReading {
    private let read: () -> SyncAuditLogPage

    init(read: @escaping () -> SyncAuditLogPage) { self.read = read }

    func nextPage() async throws -> SyncAuditLogPage { read() }
}
