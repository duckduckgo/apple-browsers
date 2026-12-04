//
//  Mocks.swift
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

import Combine
import Common
import Foundation
import Gzip
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
import Networking

@testable import DDGSync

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

extension RegisteredDevice {
    static var mock: RegisteredDevice {
        RegisteredDevice(id: "1", name: "2", type: "3")
    }
}

extension ProtectedKeyPublicKey {
    static var mock: ProtectedKeyPublicKey {
        ProtectedKeyPublicKey(alg: "RSA-OAEP-256",
                              e: "AQAB",
                              ext: true,
                              keyOps: ["encrypt"],
                              kty: "RSA",
                              n: "mod",
                              use: "enc")
    }
}

extension LoginResult {
    static var mock: LoginResult {
        LoginResult(account: .mock, devices: [.mock])
    }
}

class AccountManagingMock: AccountManaging {
    var createAccountCalls: [(deviceName: String, deviceType: String)] = []
    var createAccountStub = AccountCreationResult(account: .mock, didPublishDeviceInfo: false)
    var createAccountError: Error?
    func createAccount(deviceName: String, deviceType: String) async throws -> AccountCreationResult {
        createAccountCalls.append((deviceName: deviceName, deviceType: deviceType))
        if let error = createAccountError {
            throw error
        }
        return createAccountStub
    }

    func deleteAccount(_ account: SyncAccount) async throws {}

    var loginStub: LoginResult?
    var loginError: Error?
    var loginSpy: (SyncCode.RecoveryKey, String, String) -> Void = { _, _, _ in }
    var loginCalled: Bool = false
    var loginHandler: (() async throws -> Void)?
    func login(_ recoveryKey: SyncCode.RecoveryKey, deviceName: String, deviceType: String) async throws -> LoginResult {
        loginCalled = true
        loginSpy(recoveryKey, deviceName, deviceType)
        try await loginHandler?()
        if let error = loginError {
            throw error
        }
        return loginStub ?? .mock
    }

    var refreshTokenStub: LoginResult?
    var refreshTokenError: Error?
    var refreshTokenHandler: ((SyncAccount, String) async throws -> LoginResult)?
    var refreshTokenCalled: Bool = false
    func refreshToken(_ account: SyncAccount, deviceName: String) async throws -> LoginResult {
        refreshTokenCalled = true
        if let refreshTokenHandler {
            return try await refreshTokenHandler(account, deviceName)
        }
        if let refreshTokenError {
            throw refreshTokenError
        }
        return refreshTokenStub ?? .mock
    }

    var logoutCalls: [(deviceId: String, token: String)] = []
    var logoutError: Error?
    func logout(deviceId: String, token: String) async throws {
        logoutCalls.append((deviceId: deviceId, token: token))
        if let logoutError {
            throw logoutError
        }
    }

    var fetchAuditLogCalls: [(SyncAccount, AuditLogCursor?, Int?)] = []
    var fetchAuditLogStub = AuditLogPage(entries: [], after: "cursor", before: nil)
    var fetchAuditLogError: Error?
    var fetchAuditLogHandler: ((SyncAccount, AuditLogCursor?, Int?) async throws -> AuditLogPage)?
    func fetchAuditLog(for account: SyncAccount, cursor: AuditLogCursor?, limit: Int?) async throws -> AuditLogPage {
        fetchAuditLogCalls.append((account, cursor, limit))
        if let fetchAuditLogHandler {
            return try await fetchAuditLogHandler(account, cursor, limit)
        }
        if let fetchAuditLogError {
            throw fetchAuditLogError
        }
        return fetchAuditLogStub
    }

    var fetchDevicesForAccountCalls: [SyncAccount] = []
    var fetchDevicesForAccountStub = RegisteredDeviceMappingResult(devices: [.mock], needsCurrentDeviceInfoRepair: false)
    var fetchDevicesForAccountError: Error?
    var fetchDevicesForAccountHandler: ((SyncAccount) async throws -> RegisteredDeviceMappingResult)?
    func fetchDevicesForAccount(_ account: SyncAccount) async throws -> RegisteredDeviceMappingResult {
        fetchDevicesForAccountCalls.append(account)
        if let fetchDevicesForAccountHandler {
            return try await fetchDevicesForAccountHandler(account)
        }
        if let fetchDevicesForAccountError {
            throw fetchDevicesForAccountError
        }
        return fetchDevicesForAccountStub
    }

    var updateDeviceCalls: [(update: UpdateDevices.Update, account: SyncAccount)] = []
    var updateDeviceStub: [RegisteredDevice]?
    var updateDeviceError: Error?
    var updateDeviceHandler: ((UpdateDevices.Update, SyncAccount) async throws -> [RegisteredDevice])?
    func updateDevice(_ update: UpdateDevices.Update,
                      for account: SyncAccount) async throws -> [RegisteredDevice] {
        updateDeviceCalls.append((update: update, account: account))
        if let updateDeviceHandler {
            return try await updateDeviceHandler(update, account)
        }
        if let updateDeviceError {
            throw updateDeviceError
        }
        return updateDeviceStub ?? []
    }
}

final class SchedulerMock: SchedulingInternal {
    var isEnabled: Bool = false

    let startSyncPublisher: AnyPublisher<Void, Never>
    let cancelSyncPublisher: AnyPublisher<Void, Never>
    let resumeSyncPublisher: AnyPublisher<Void, Never>

    init() {
        startSyncPublisher = startSyncSubject.eraseToAnyPublisher()
        cancelSyncPublisher = cancelSyncSubject.eraseToAnyPublisher()
        resumeSyncPublisher = resumeSyncSubject.eraseToAnyPublisher()
    }

    func notifyDataChanged() {
        if isEnabled {
            startSyncSubject.send()
        }
    }

    func notifyAppLifecycleEvent() {
        if isEnabled {
            startSyncSubject.send()
        }
    }

    func requestSyncImmediately() {
        if isEnabled {
            startSyncSubject.send()
        }
    }

    func cancelSyncAndSuspendSyncQueue() {
        cancelSyncSubject.send()
    }

    func resumeSyncQueue() {
        resumeSyncSubject.send()
    }

    private var startSyncSubject = PassthroughSubject<Void, Never>()
    private var cancelSyncSubject = PassthroughSubject<Void, Never>()
    private var resumeSyncSubject = PassthroughSubject<Void, Never>()
}

class MockErrorHandler: EventMapping<SyncError> {

    private var _handledErrors: NSMutableArray?
    var handledErrors: [SyncError] {
        _handledErrors as? [SyncError] ?? []
    }

    convenience init() {
        let handledErrors = NSMutableArray()
        self.init { e, _, _, _ in
            handledErrors.add(e)
        }
        _handledErrors = handledErrors
    }
}

final class UnifiedDeviceListEventMappingMock: EventMapping<UnifiedDeviceListEvent> {

    private final class Storage {
        private let lock = NSLock()
        private var recordedEvents: [UnifiedDeviceListEvent] = []

        var events: [UnifiedDeviceListEvent] {
            lock.lock()
            defer { lock.unlock() }
            return recordedEvents
        }

        func append(_ event: UnifiedDeviceListEvent) {
            lock.lock()
            recordedEvents.append(event)
            lock.unlock()
        }
    }

    private let storage: Storage

    var events: [UnifiedDeviceListEvent] {
        storage.events
    }

    init() {
        let storage = Storage()
        self.storage = storage
        super.init { event, _, _, onComplete in
            storage.append(event)
            onComplete(nil)
        }
    }
}

extension DefaultInternalUserDecider {
    convenience init(mockedStore: MockInternalUserStoring = MockInternalUserStoring()) {
        self.init(store: mockedStore)
    }
}

class MockPrivacyConfiguration: PrivacyConfiguration {

    func isEnabled(featureKey: PrivacyFeature, versionProvider: AppVersionProvider, defaultValue: Bool) -> Bool { true }

    func stateFor(featureKey: PrivacyFeature, versionProvider: AppVersionProvider) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func isSubfeatureEnabled(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double, defaultValue: Bool) -> Bool {
        true
    }

    func stateFor(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func stateFor(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func cohorts(for subfeature: any PrivacySubfeature) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }

    func cohorts(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }

    func settings(for subfeature: any PrivacySubfeature) -> PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings? {
        return nil
    }

    func allSubfeatureSettings(for feature: PrivacyFeature) -> [SubfeatureID: PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings] {
        [:]
    }

    var identifier: String = "abcd"
    var version: String? = "123456789"
    var userUnprotectedDomains: [String] = []
    var tempUnprotectedDomains: [String] = []
    var trackerAllowlist: PrivacyConfigurationData.TrackerAllowlist = .init(json: ["state": "disabled"])!
    func exceptionsList(forFeature featureKey: PrivacyFeature) -> [String] { [] }
    func isFeature(_ feature: PrivacyFeature, enabledForDomain: String?) -> Bool { true }
    func isProtected(domain: String?) -> Bool { false }
    func isUserUnprotected(domain: String?) -> Bool { false }
    func isTempUnprotected(domain: String?) -> Bool { false }
    func isInExceptionList(domain: String?, forFeature featureKey: PrivacyFeature) -> Bool { false }
    func settings(for feature: PrivacyFeature) -> PrivacyConfigurationData.PrivacyFeature.FeatureSettings { .init() }
    func userEnabledProtection(forDomain: String) {}
    func userDisabledProtection(forDomain: String) {}
}

final class MockSyncDependencies: SyncDependencies, SyncDependenciesDebuggingSupport {

    var endpoints: Endpoints = Endpoints(baseURL: URL(string: "https://dev.null")!)
    var account: AccountManaging = AccountManagingMock()
    var scopedAccess: ScopedAccessCredentialManaging = ScopedAccessCredentialManagingMock()
    var accountInfoKeys: AccountInfoKeyManaging = AccountInfoKeyManagingMock()
    var api: RemoteAPIRequestCreating = RemoteAPIRequestCreatingMock()
    var payloadCompressor: SyncPayloadCompressing = SyncGzipPayloadCompressorMock()
    var secureStore: SecureStoring = SecureStorageStub()
    var crypter: CryptingInternal = CryptingMock()
    var scheduler: SchedulingInternal = SchedulerMock()
    var privacyConfigurationManager: PrivacyConfigurationManaging = MockPrivacyConfigurationManager(privacyConfig: MockPrivacyConfiguration())
    var errorEvents: EventMapping<SyncError> = MockErrorHandler()
    var unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent> = EventMapping { _, _, _, onComplete in
        onComplete(nil)
    }
    var shouldPreserveAccountWhenSyncDisabled: () -> Bool = { false }
    var isScopedAccessCredentialsEnabled: () -> Bool = { true }
    var isPairingV2ScanningEnabled: () -> Bool = { true }
    var isPairingV2CodeEnabled: () -> Bool = { true }
    var canUseExchangeV2Point1: () -> Bool = { false }
    var canSendExchangeChannelSecret: () -> Bool = { true }
    var canWriteUnifiedDeviceList: () -> Bool = { false }
    var canUsePatchEndpointForLegacyDeviceRename: () -> Bool = { true }
    var canReadUnifiedDeviceList: () -> Bool = { false }
    var isLoginAuditLogEnabled: () -> Bool = { false }
    lazy var syncFeatureFlags: any SyncFeatureFlagProviding = SyncFeatureFlagProvider(
        isScopedAccessCredentialsEnabled: { [weak self] in self?.isScopedAccessCredentialsEnabled() == true },
        isPairingV2ScanningEnabled: { [weak self] in self?.isPairingV2ScanningEnabled() == true },
        isPairingV2CodeEnabled: { [weak self] in self?.isPairingV2CodeEnabled() == true },
        canUseExchangeV2Point1: { [weak self] in self?.canUseExchangeV2Point1() == true },
        canSendExchangeChannelSecret: { [weak self] in self?.canSendExchangeChannelSecret() == true },
        canWriteUnifiedDeviceList: { [weak self] in self?.canWriteUnifiedDeviceList() == true },
        canUsePatchEndpointForLegacyDeviceRename: { [weak self] in self?.canUsePatchEndpointForLegacyDeviceRename() == true },
        canReadUnifiedDeviceList: { [weak self] in self?.canReadUnifiedDeviceList() == true },
        isLoginAuditLogEnabled: { [weak self] in self?.isLoginAuditLogEnabled() == true }
    )
    var keyValueStore: ThrowingKeyValueStoring = try! MockKeyValueFileStore()
    var legacyKeyValueStore: KeyValueStoring = MockKeyValueStore()

    var request = HTTPRequestingMock()

    init() {
        (api as! RemoteAPIRequestCreatingMock).request = request
    }

    var createRemoteConnectorStub: RemoteConnecting?
    func createRemoteConnector() throws -> RemoteConnecting {
        createRemoteConnectorStub ?? MockRemoteConnecting()
    }

    var createRemoteKeyExchangerStub: RemoteKeyExchanging?
    func createRemoteKeyExchanger() throws -> any RemoteKeyExchanging {
        createRemoteKeyExchangerStub ?? MockRemoteKeyExchanging()
    }

    var createRemoteExchangeRecoverer: RemoteExchangeRecovering?
    func createRemoteExchangeRecoverer(_ exchangeInfo: ExchangeInfo) throws -> any RemoteExchangeRecovering {
        createRemoteExchangeRecoverer ?? MockRemoteExchangeRecovering()
    }

    var createRecoveryTransmitterStub: RecoveryKeyTransmitting?
    func createRecoveryKeyTransmitter() throws -> RecoveryKeyTransmitting {
        createRecoveryTransmitterStub ?? MockRecoveryKeyTransmitting()
    }

    var createExchangePublicKeyTransmitterStub: ExchangePublicKeyTransmitting?
    func createExchangePublicKeyTransmitter() throws -> ExchangePublicKeyTransmitting {
        createExchangePublicKeyTransmitterStub ?? MockExchangePublicKeyTransmitting()
    }

    var createExchangeRecoveryKeyTransmitterStub: ExchangeRecoveryKeyTransmitting?
    func createExchangeRecoveryKeyTransmitter(exchangeMessage: ExchangeMessage) throws -> ExchangeRecoveryKeyTransmitting {
        createExchangeRecoveryKeyTransmitterStub ?? MockExchangeRecoveryKeyTransmitting()
    }

    var createPairingV2MessageExchangerStub: PairingV2MessageExchanging?
    var createPairingV2MessageExchangerCallCount = 0
    func createPairingV2MessageExchanger() -> PairingV2MessageExchanging {
        createPairingV2MessageExchangerCallCount += 1
        return createPairingV2MessageExchangerStub ?? PairingV2MessageExchangingMock()
    }

    var createThirdPartyAccountUpgradeCoordinatorStub: ThirdPartyAccountUpgradeCoordinating?
    func createThirdPartyAccountUpgradeCoordinator() -> ThirdPartyAccountUpgradeCoordinating {
        createThirdPartyAccountUpgradeCoordinatorStub ?? ThirdPartyAccountUpgradeCoordinatingMock()
    }

    var createDeviceInfoMigrationCoordinatorStub: DeviceInfoMigrationCoordinating?
    func createDeviceInfoMigrationCoordinator() -> DeviceInfoMigrationCoordinating {
        createDeviceInfoMigrationCoordinatorStub ?? DeviceInfoMigrationCoordinatingMock()
    }

    func updateServerEnvironment(_ serverEnvironment: ServerEnvironment) {}

    var createTokenRescopeStub: TokenRescoping?
    func createTokenRescope() -> any TokenRescoping {
        createTokenRescopeStub ?? MockTokenRescoping()
    }

    var createAIChatsStub: AIChatsHandling?
    func createAIChats() -> any AIChatsHandling {
        createAIChatsStub ?? MockAIChatsHandling()
    }

}

final class PairingV2MessageExchangingMock: PairingV2MessageExchanging {
    var openChannelCalls: [String] = []
    var openChannelAuthorizationSecrets: [String?] = []
    var openChannelHandler: ((String) async throws -> Void)?
    var sendCalls: [(messages: [PairingV2EncryptedMessage], channelID: String)] = []
    var sendAuthorizationSecrets: [String?] = []
    var sendHandler: (([PairingV2EncryptedMessage], String) async throws -> Void)?
    var sendError: Error?
    var fetchMessagesCalls: [(channelID: String, sequence: Int)] = []
    var fetchMessagesAuthorizationSecrets: [String?] = []
    var fetchMessagesHandler: ((String, Int) async throws -> [PairingV2SequencedMessage])?
    var fetchMessagesStub: [PairingV2SequencedMessage] = []
    var fetchMessagesError: Error?
    var closeChannelCalls: [String] = []
    var closeChannelAuthorizationSecrets: [String?] = []
    var closeChannelHandler: ((String) async throws -> Void)?

    func openChannel(_ channelID: String, authorizationSecret: String?) async throws {
        openChannelCalls.append(channelID)
        openChannelAuthorizationSecrets.append(authorizationSecret)
        try await openChannelHandler?(channelID)
    }

    func send(_ messages: [PairingV2EncryptedMessage], to channelID: String, authorizationSecret: String?) async throws {
        sendCalls.append((messages: messages, channelID: channelID))
        sendAuthorizationSecrets.append(authorizationSecret)
        if let sendError {
            throw sendError
        }
        if let sendHandler {
            try await sendHandler(messages, channelID)
        }
    }

    func fetchMessages(from channelID: String, after sequence: Int, authorizationSecret: String?) async throws -> [PairingV2SequencedMessage] {
        fetchMessagesCalls.append((channelID: channelID, sequence: sequence))
        fetchMessagesAuthorizationSecrets.append(authorizationSecret)
        if let fetchMessagesError {
            throw fetchMessagesError
        }
        if let fetchMessagesHandler {
            return try await fetchMessagesHandler(channelID, sequence)
        }
        return fetchMessagesStub
    }

    func closeChannel(_ channelID: String, authorizationSecret: String?) async throws {
        closeChannelCalls.append(channelID)
        closeChannelAuthorizationSecrets.append(authorizationSecret)
        try await closeChannelHandler?(channelID)
    }
}

final class AccountInfoKeyFactoryMock: AccountInfoKeyFactory {
    var makeProtectedKeysCalls: [(accountSecretKey: Data, thirdPartyMainKey: Data?)] = []
    var makeProtectedKeysStub: [ProtectedKey] = []
    var makeProtectedKeysError: Error?

    func makeProtectedKeys(accountSecretKey: Data, thirdPartyMainKey: Data?) throws -> [ProtectedKey] {
        makeProtectedKeysCalls.append((accountSecretKey: accountSecretKey, thirdPartyMainKey: thirdPartyMainKey))
        if let makeProtectedKeysError {
            throw makeProtectedKeysError
        }
        return makeProtectedKeysStub
    }
}

final class AccountInfoKeyManagingMock: AccountInfoKeyManaging {
    var loadKeyCalls: [SyncAccount] = []
    var loadKeyStub: AccountInfoKey?
    var loadKeyError: Error?
    func loadKey(for account: SyncAccount) async throws -> AccountInfoKey {
        loadKeyCalls.append(account)
        if let loadKeyError {
            throw loadKeyError
        }
        guard let loadKeyStub else {
            throw AccountInfoKeyManagerError.missingProtectedKey
        }
        return loadKeyStub
    }

    func loadKeyForAuditLog(for account: SyncAccount) async throws -> AuditLogKeyMaterial {
        AuditLogKeyMaterial(key: try await loadKey(for: account), passwordRecovery: .notAttempted)
    }

    var preloadKeyCalls: [(protectedKeys: [ProtectedKey], accessCredentials: [AccessCredential], account: SyncAccount)] = []
    var preloadKeyError: Error?
    func preloadKey(from protectedKeys: [ProtectedKey],
                    accessCredentials: [AccessCredential],
                    for account: SyncAccount) async throws {
        preloadKeyCalls.append((protectedKeys: protectedKeys,
                                accessCredentials: accessCredentials,
                                account: account))
        if let preloadKeyError {
            throw preloadKeyError
        }
    }

    var refreshKeyCalls: [SyncAccount] = []
    var refreshKeyStub: AccountInfoKey?
    var refreshKeyError: Error?
    func refreshKey(for account: SyncAccount) async throws -> AccountInfoKey {
        refreshKeyCalls.append(account)
        if let refreshKeyError {
            throw refreshKeyError
        }
        guard let refreshKeyStub else {
            throw AccountInfoKeyManagerError.missingProtectedKey
        }
        return refreshKeyStub
    }

    var clearCachedKeyCalls: [SyncAccount] = []
    var clearCachedKeyHandler: ((SyncAccount) -> Void)?
    func clearCachedKey(for account: SyncAccount) async {
        clearCachedKeyCalls.append(account)
        clearCachedKeyHandler?(account)
    }
}

final class ScopedAccessCredentialManagingMock: ScopedAccessCredentialManaging {

    var recoverScopedPasswordCalls: [(accessCredentials: [AccessCredential]?, primaryKey: Data, userID: String)] = []
    var recoverScopedPasswordStub: Data?
    var recoverScopedPasswordError: Error?
    func recoverScopedPassword(from accessCredentials: [AccessCredential]?, primaryKey: Data, userID: String) throws -> Data? {
        recoverScopedPasswordCalls.append((accessCredentials: accessCredentials, primaryKey: primaryKey, userID: userID))
        if let recoverScopedPasswordError {
            throw recoverScopedPasswordError
        }
        return recoverScopedPasswordStub
    }

    var ensureThirdPartyScopedPasswordCalls: [(account: SyncAccount, purpose: String)] = []
    var ensureThirdPartyScopedPasswordStub: EnsuredThirdPartyCredential?
    var ensureThirdPartyScopedPasswordError: Error?
    func ensureThirdPartyScopedPassword(for account: SyncAccount,
                                        purpose: String,
                                        cachedScopedPassword: () throws -> Data?) async throws -> EnsuredThirdPartyCredential {
        ensureThirdPartyScopedPasswordCalls.append((account: account, purpose: purpose))
        if let ensureThirdPartyScopedPasswordError {
            throw ensureThirdPartyScopedPasswordError
        }
        if let ensureThirdPartyScopedPasswordStub {
            return ensureThirdPartyScopedPasswordStub
        }
        return EnsuredThirdPartyCredential(scopedPassword: try cachedScopedPassword() ?? Data(repeating: 1, count: 32),
                                           protectedKeysToCache: [])
    }

    var ensureAccountInfoProtectedKeysCalls: [SyncAccount] = []
    var ensureAccountInfoProtectedKeysStub: [ProtectedKey] = []
    var ensureAccountInfoProtectedKeysError: Error?
    var ensureAccountInfoProtectedKeysHandler: ((SyncAccount) async throws -> [ProtectedKey])?
    func ensureAccountInfoProtectedKeys(for account: SyncAccount) async throws -> [ProtectedKey] {
        ensureAccountInfoProtectedKeysCalls.append(account)
        if let ensureAccountInfoProtectedKeysHandler {
            return try await ensureAccountInfoProtectedKeysHandler(account)
        }
        if let ensureAccountInfoProtectedKeysError {
            throw ensureAccountInfoProtectedKeysError
        }
        return ensureAccountInfoProtectedKeysStub
    }

    var makeRecoveryCodeCalls: [(account: SyncAccount, scopedPassword: Data)] = []
    var makeRecoveryCodeStub: String?
    func makeRecoveryCode(for account: SyncAccount, scopedPassword: Data) -> String? {
        makeRecoveryCodeCalls.append((account: account, scopedPassword: scopedPassword))
        if let makeRecoveryCodeStub {
            return makeRecoveryCodeStub
        }
        guard !scopedPassword.isEmpty else {
            return nil
        }
        let payload = SyncCode.RecoveryKeyV2(
            userId: account.userId,
            secret: Base64URL.encode(scopedPassword),
            cid: SyncCode.RecoveryKeyV2.thirdPartyCredentialId,
            v: SyncCode.RecoveryKeyV2.currentVersion
        )
        guard let json = try? SyncCode(recovery: .v2(payload)).toJSON() else {
            return nil
        }
        return Base64URL.encode(json)
    }

    var fetchAccessCredentialsCalls: [SyncAccount] = []
    var fetchAccessCredentialsStub: [AccessCredential] = []
    var fetchAccessCredentialsError: Error?
    func fetchAccessCredentials(_ account: SyncAccount) async throws -> [AccessCredential] {
        fetchAccessCredentialsCalls.append(account)
        if let fetchAccessCredentialsError {
            throw fetchAccessCredentialsError
        }
        return fetchAccessCredentialsStub
    }

    var fetchProtectedKeysCalls: [SyncAccount] = []
    var fetchProtectedKeysStub: [ProtectedKey] = []
    var fetchProtectedKeysError: Error?
    var fetchProtectedKeysHandler: (() async throws -> [ProtectedKey])?
    func fetchProtectedKeys(_ account: SyncAccount) async throws -> [ProtectedKey] {
        fetchProtectedKeysCalls.append(account)
        if let fetchProtectedKeysError {
            throw fetchProtectedKeysError
        }
        if let fetchProtectedKeysHandler { return try await fetchProtectedKeysHandler() }
        return fetchProtectedKeysStub
    }

    var setKeysIfAbsentCalls: [(purpose: String, keys: [ProtectedKey], account: SyncAccount)] = []
    var setKeysIfAbsentStub: [ProtectedKey] = []
    var setKeysIfAbsentError: Error?
    func setKeysIfAbsent(purpose: String, keys: [ProtectedKey], for account: SyncAccount) async throws -> [ProtectedKey] {
        setKeysIfAbsentCalls.append((purpose: purpose, keys: keys, account: account))
        if let setKeysIfAbsentError {
            throw setKeysIfAbsentError
        }
        return setKeysIfAbsentStub
    }
}

final class ThirdPartyAccountUpgradeCoordinatingMock: ThirdPartyAccountUpgradeCoordinating {
    var upgradeThirdPartyAccountCalls: [(recoveryCode: String, deviceName: String, deviceType: String)] = []
    var upgradeThirdPartyAccountStub = UpgradedThirdPartyAccount(account: .mock,
                                                                devices: [.mock],
                                                                scopedPassword: Data(repeating: 1, count: 32),
                                                                protectedKeys: [])
    var upgradeThirdPartyAccountError: Error?

    func upgradeThirdPartyAccountToDefaultCredential(_ recoveryCode: String,
                                                     deviceName: String,
                                                     deviceType: String) async throws -> UpgradedThirdPartyAccount {
        upgradeThirdPartyAccountCalls.append((recoveryCode: recoveryCode, deviceName: deviceName, deviceType: deviceType))
        if let upgradeThirdPartyAccountError {
            throw upgradeThirdPartyAccountError
        }
        return upgradeThirdPartyAccountStub
    }
}

final class DeviceInfoMigrationCoordinatingMock: DeviceInfoMigrationCoordinating {

    struct Call {
        let account: SyncAccount
    }

    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private var recordedRepairCalls: [Call] = []
    private var recordedRenameCalls: [(name: String, account: SyncAccount, mode: DeviceInfoRenameMode)] = []
    private var recordedSuccessfulUnifiedWriteCalls: [Call] = []
    private var recordedResetCallCount = 0
    var hasCompletedMigrationStub = false
    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }
    var repairCalls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRepairCalls
    }
    var resetCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedResetCallCount
    }
    var renameCalls: [(name: String, account: SyncAccount, mode: DeviceInfoRenameMode)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRenameCalls
    }
    var successfulUnifiedWriteCalls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recordedSuccessfulUnifiedWriteCalls
    }
    var migrateCurrentDeviceHandler: (() async -> Void)?
    var repairCurrentDeviceInfoHandler: (() async -> Void)?
    var renameCurrentDeviceStub: [RegisteredDevice] = []
    var renameCurrentDeviceError: Error?
    var renameCurrentDeviceHandler: (() async throws -> [RegisteredDevice])?

    func migrateCurrentDeviceIfNeeded(for account: SyncAccount) async {
        let handler = record(Call(account: account))
        await handler?()
    }

    func repairCurrentDeviceInfo(for account: SyncAccount) async {
        let handler = recordRepair(Call(account: account))
        await handler?()
    }

    func renameCurrentDevice(to name: String,
                             for account: SyncAccount,
                             mode: DeviceInfoRenameMode) async throws -> [RegisteredDevice] {
        let result = recordRename(name: name, account: account, mode: mode)
        if let handler = result.handler {
            return try await handler()
        }
        if let error = result.error {
            throw error
        }
        return result.stub
    }

    private func recordRename(name: String,
                              account: SyncAccount,
                              mode: DeviceInfoRenameMode) -> (handler: (() async throws -> [RegisteredDevice])?, error: Error?, stub: [RegisteredDevice]) {
        lock.lock()
        defer { lock.unlock() }
        recordedRenameCalls.append((name: name, account: account, mode: mode))
        return (renameCurrentDeviceHandler, renameCurrentDeviceError, renameCurrentDeviceStub)
    }

    func hasCompletedMigration(for account: SyncAccount) -> Bool {
        hasCompletedMigrationStub
    }

    func recordSuccessfulUnifiedWrite(for account: SyncAccount) {
        lock.lock()
        recordedSuccessfulUnifiedWriteCalls.append(Call(account: account))
        lock.unlock()
    }

    func reset() {
        lock.lock()
        recordedResetCallCount += 1
        lock.unlock()
    }

    private func record(_ call: Call) -> (() async -> Void)? {
        lock.lock()
        recordedCalls.append(call)
        let handler = migrateCurrentDeviceHandler
        lock.unlock()
        return handler
    }

    private func recordRepair(_ call: Call) -> (() async -> Void)? {
        lock.lock()
        recordedRepairCalls.append(call)
        let handler = repairCurrentDeviceInfoHandler
        lock.unlock()
        return handler
    }
}

final class MockRemoteConnecting: RemoteConnecting {
    var code: String = ""

    var pollForRecoveryKeyCalled = 0
    var pollForRecoveryKeyError: Error?
    var pollForRecoveryKeyStub: SyncCode.RecoveryKey?
    func pollForRecoveryKey() async throws -> SyncCode.RecoveryKey? {
        if let error = pollForRecoveryKeyError {
            throw error
        }
        pollForRecoveryKeyCalled += 1
        return pollForRecoveryKeyStub
    }

    var stopPollingCalled = 0
    func stopPolling() {
        stopPollingCalled += 1
    }
}

final class MockRemoteKeyExchanging: RemoteKeyExchanging {
    var code: String
    var pollForPublicKeyCalled = 0
    var pollForPublicKeyResult: ExchangeMessage?
    var pollForPublicKeyError: Error?
    var stopPollingCalled = 0
    var stopPollingCallback: (() -> Void) = { }

    init(code: String = "", pollResult: ExchangeMessage? = nil) {
        self.code = code
        self.pollForPublicKeyResult = pollResult
    }

    func pollForPublicKey() async throws -> ExchangeMessage? {
        pollForPublicKeyCalled += 1
        if let error = pollForPublicKeyError { throw error }
        return pollForPublicKeyResult
    }

    func stopPolling() {
        stopPollingCalled += 1
        stopPollingCallback()
    }
}

final class MockRecoveryKeyTransmitting: RecoveryKeyTransmitting {
    var sendCalled = 0
    var sendSpy: SyncCode.ConnectCode?
    var sendError: Error?
    func send(_ code: SyncCode.ConnectCode) async throws {
        if let error = sendError {
            throw error
        }
        sendCalled += 1
        sendSpy = code
    }
}

final class MockExchangePublicKeyTransmitting: ExchangePublicKeyTransmitting {

    var sendGeneratedExchangeInfoCalled = 0
    var sendGeneratedExchangeInfoError: Error?
    var sendGeneratedExchangeInfoStub: ExchangeInfo?
    func sendGeneratedExchangeInfo(_ code: SyncCode.ExchangeKey, deviceName: String) async throws -> ExchangeInfo {
        if let sendGeneratedExchangeInfoError { throw sendGeneratedExchangeInfoError }
        sendGeneratedExchangeInfoCalled += 1
        return sendGeneratedExchangeInfoStub ?? ExchangeInfo(keyId: "", publicKey: .init(), secretKey: .init())
    }
}

final class MockExchangeRecoveryKeyTransmitting: ExchangeRecoveryKeyTransmitting {

    var sendCalled = 0
    var sendError: Error?
    var sendHandler: (() async -> Void)?
    func send() async throws {
        await sendHandler?()
        guard sendError == nil else { throw sendError! }
        sendCalled += 1
    }
}

final class MockTokenRescoping: TokenRescoping {

    private(set) var rescopeCalls: [(scope: String, token: String)] = []
    var rescopeResult: String?
    var rescopeError: Error?

    func rescope(scope: String, token: String) async throws -> String? {
        rescopeCalls.append((scope: scope, token: token))
        if let rescopeError {
            throw rescopeError
        }
        return rescopeResult
    }
}

final class MockAIChatsHandling: AIChatsHandling {

    private(set) var deleteCalls: [(until: Date, token: String)] = []
    private(set) var deleteChatIdsCalls: [(chatIds: [String], token: String)] = []
    private(set) var patchCalls: [(updates: [AIChatUpdate], token: String)] = []
    var deleteError: Error?
    var patchError: Error?

    func delete(until: Date, token: String) async throws {
        deleteCalls.append((until: until, token: token))
        if let deleteError {
            throw deleteError
        }
    }

    func delete(chatIds: [String], token: String) async throws {
        deleteChatIdsCalls.append((chatIds: chatIds, token: token))
        if let deleteError {
            throw deleteError
        }
    }

    func patch(updates: [AIChatUpdate], token: String) async throws {
        patchCalls.append((updates: updates, token: token))
        if let patchError {
            throw patchError
        }
    }
}

final class MockDataProvidersSource: DataProvidersSource {
    var dataProviders: [DataProviding] = []

    private(set) var makeDataProvidersCallCount = 0

    func makeDataProviders() -> [DataProviding] {
        makeDataProvidersCallCount += 1
        return dataProviders
    }
}

class HTTPRequestingMock: HTTPRequesting {

    init(result: HTTPResult = .init(data: Data(), response: HTTPURLResponse())) {
        self.result = result
    }

    var executeCallCount = 0
    var error: Error?
    var result: HTTPResult

    func execute() async throws -> HTTPResult {
        executeCallCount += 1
        if let error {
            throw error
        }
        return result
    }
}

final class SequencedHTTPRequestingMock: HTTPRequestingMock {
    private var results: [HTTPResult]

    init(results: [HTTPResult]) {
        self.results = results
        super.init(result: results.last ?? .init(data: Data(), response: HTTPURLResponse()))
    }

    override func execute() async throws -> HTTPResult {
        executeCallCount += 1
        if let error {
            throw error
        }
        if results.count > 1 {
            return results.removeFirst()
        }
        return results.first ?? result
    }
}

class RemoteAPIRequestCreatingMock: RemoteAPIRequestCreating {
    var createRequestCallCount = 0
    var createRequestCallArgs: [CreateRequestCallArgs] = []
    var request: HTTPRequesting = HTTPRequestingMock()
    var fakeRequests: [URL: HTTPRequestingMock] = [:]
    private let lock = NSLock()

    struct CreateRequestCallArgs: Equatable {
        let url: URL
        let method: Networking.APIRequest.HTTPMethod
        let headers: [String: String]
        let parameters: [String: String]
        let body: Data?
        let contentType: String?
        let requirements: APIResponseRequirements
    }

    func createRequest(url: URL, method: Networking.APIRequest.HTTPMethod, headers: [String: String], parameters: [String: String],
                       body: Data?, contentType: String?, requirements: APIResponseRequirements) -> HTTPRequesting {
        lock.lock()
        defer { lock.unlock() }
        createRequestCallCount += 1
        createRequestCallArgs.append(CreateRequestCallArgs(url: url, method: method, headers: headers, parameters: parameters,
                                                           body: body, contentType: contentType, requirements: requirements))
        return fakeRequests[url] ?? request
    }
}

class InspectableSyncRequestMaker: SyncRequestMaking {

    struct MakePatchRequestCallArgs {
        let result: SyncRequest
        let clientTimestamp: Date
        let isCompressed: Bool
    }

    func makeGetRequest(with result: SyncRequest) throws -> HTTPRequesting {
        try requestMaker.makeGetRequest(with: result)
    }

    func makePatchRequest(with result: SyncRequest, clientTimestamp: Date, isCompressed: Bool) throws -> HTTPRequesting {
        lock.lock()
        defer { lock.unlock() }

        makePatchRequestCallCount += 1
        makePatchRequestCallArgs.append(.init(result: result, clientTimestamp: clientTimestamp, isCompressed: isCompressed))
        return try requestMaker.makePatchRequest(with: result, clientTimestamp: clientTimestamp, isCompressed: isCompressed)
    }

    let requestMaker: SyncRequestMaker
    private let lock = NSLock()

    init(requestMaker: SyncRequestMaker) {
        self.requestMaker = requestMaker
    }

    var makePatchRequestCallCount = 0
    var makePatchRequestCallArgs: [MakePatchRequestCallArgs] = []
}

class SyncGzipPayloadCompressorMock: SyncPayloadCompressing {
    var error: Error?

    func compress(_ payload: Data) throws -> Data {
        if let error {
            throw error
        }
        return try payload.gzipped()
    }
}

struct CryptingMock: CryptingInternal, Sendable {

    var _encryptAndBase64Encode: @Sendable (String) throws -> String = { "encrypted_\($0)" }
    var _base64DecodeAndDecrypt: @Sendable (String) throws -> String = { $0.dropping(prefix: "encrypted_") }
    var _extractLoginInfo: @Sendable (SyncCode.RecoveryKey) throws -> ExtractedLoginInfo = { _ in
        ExtractedLoginInfo(userId: "user", primaryKey: Data(), passwordHash: Data(), stretchedPrimaryKey: Data())
    }
    var _createAccountCreationKeys: @Sendable (String, String) throws -> AccountCreationKeys = { _, _ in
        AccountCreationKeys(primaryKey: Data(), secretKey: Data(), protectedSecretKey: Data(), passwordHash: Data())
    }
    var _extractSecretKey: @Sendable (Data, Data) throws -> Data = { _, _ in Data() }

    func fetchSecretKey() throws -> Data {
        .init()
    }

    func encrypt(_ value: Data, using secretKey: Data) throws -> Data {
        // Test helper: treat input as UTF-8 if possible, otherwise pass through.
        if let string = String(data: value, encoding: .utf8) {
            return try encrypt(string, using: secretKey)
        }
        return Data(Base64URL.encode(value).utf8)
    }

    func decryptData(_ value: Data, using secretKey: Data) throws -> Data {
        if let string = String(data: value, encoding: .utf8), let decoded = Base64URL.decode(string) {
            return decoded
        }
        // Test helper: decrypt to UTF-8 string and return UTF-8 bytes.
        return Data(try decrypt(value, using: secretKey).utf8)
    }

    func encrypt(_ value: String, using secretKey: Data) throws -> Data {
        Data(try _encryptAndBase64Encode(value).utf8)
    }

    func decrypt(_ value: Data, using secretKey: Data) throws -> String {
        guard let string = String(data: value, encoding: .utf8) else {
            throw SyncError.failedToDecryptValue("bytes could not be converted to string")
        }
        return try _base64DecodeAndDecrypt(string)
    }

    func encryptAndBase64Encode(_ value: String) throws -> String {
        try _encryptAndBase64Encode(value)
    }

    func base64DecodeAndDecrypt(_ value: String) throws -> String {
        try _base64DecodeAndDecrypt(value)
    }

    func encryptAndBase64Encode(_ value: String, using secretKey: Data) throws -> String {
        try _encryptAndBase64Encode(value)
    }

    func base64DecodeAndDecrypt(_ value: String, using secretKey: Data) throws -> String {
        try _base64DecodeAndDecrypt(value)
    }

    func seal(_ data: Data, secretKey: Data) throws -> Data {
        data
    }

    func unseal(encryptedData: Data, publicKey: Data, secretKey: Data) throws -> Data {
        encryptedData
    }

    func jwtSeal(_ data: Data, secretKey key: Data) throws -> Data {
        data
    }

    func jwtUnseal(_ data: Data, secretKey key: Data) throws -> Data {
        data
    }

    func createAccountCreationKeys(userId: String, password: String) throws -> AccountCreationKeys {
        try _createAccountCreationKeys(userId, password)
    }

    func extractLoginInfo(recoveryKey: SyncCode.RecoveryKey) throws -> ExtractedLoginInfo {
        try _extractLoginInfo(recoveryKey)
    }

    func extractSecretKey(protectedSecretKey: Data, stretchedPrimaryKey: Data) throws -> Data {
        try _extractSecretKey(protectedSecretKey, stretchedPrimaryKey)
    }

    func prepareForConnect() throws -> ConnectInfo {
        ConnectInfo(deviceID: "1234", publicKey: Data(), secretKey: Data())
    }

    func prepareForExchange() throws -> ExchangeInfo {
        ExchangeInfo(keyId: "1234", publicKey: Data(), secretKey: Data())
    }
}

class SyncMetadataStoreMock: SyncMetadataStore {
    struct FeatureInfo: Equatable {
        var timestamp: String?
        var localTimestamp: Date?
        var state: FeatureSetupState
    }

    var features: [String: FeatureInfo] = [:]

    func isFeatureRegistered(named name: String) -> Bool {
        features.keys.contains(name)
    }

    func registerFeature(named name: String, setupState: FeatureSetupState) throws {
        features[name] = .init(state: setupState)
    }

    func deregisterFeature(named name: String) throws {
        features.removeValue(forKey: name)
    }

    func timestamp(forFeatureNamed name: String) -> String? {
        features[name]?.timestamp
    }

    func updateTimestamp(_ timestamp: String?, forFeatureNamed name: String) {
        features[name]?.timestamp = timestamp
    }

    func localTimestamp(forFeatureNamed name: String) -> Date? {
        features[name]?.localTimestamp
    }

    func state(forFeatureNamed name: String) -> FeatureSetupState {
        features[name]?.state ?? .readyToSync
    }

    func updateLocalTimestamp(_ localTimestamp: Date?, forFeatureNamed name: String) {
        features[name]?.localTimestamp = localTimestamp
    }

    func update(_ serverTimestamp: String?, _ localTimestamp: Date?, _ state: FeatureSetupState, forFeatureNamed name: String) {
        features[name]?.state = state
        features[name]?.timestamp = serverTimestamp
        features[name]?.localTimestamp = localTimestamp
    }
}

class DataProvidingMock: DataProvider {

    init(feature: Feature, syncDidUpdateData: @escaping () -> Void = {}) {
        super.init(feature: feature, metadataStore: SyncMetadataStoreMock(), syncDidUpdateData: syncDidUpdateData)
    }

    var _prepareForFirstSync: () throws -> Void = {}
    var _fetchChangedObjects: (Crypting) async throws -> [Syncable] = { _ in return [] }
    var handleInitialSyncResponse: ([Syncable], Date, String?, Crypting) async throws -> Void = { _, _, _, _ in }
    var handleSyncResponse: ([Syncable], [Syncable], Date, String?, Crypting) async throws -> Void = { _, _, _, _, _ in }
    var _handleSyncError: (Error) -> Void = { _ in }

    override func prepareForFirstSync() throws {
        try _prepareForFirstSync()
    }

    override func fetchChangedObjects(encryptedUsing crypter: Crypting) async throws -> [Syncable] {
        try await _fetchChangedObjects(crypter)
    }

    override func handleInitialSyncResponse(received: [Syncable], clientTimestamp: Date, serverTimestamp: String?, crypter: Crypting) async throws {
        try await handleInitialSyncResponse(received, clientTimestamp, serverTimestamp, crypter)
        updateSyncTimestamps(server: serverTimestamp, local: clientTimestamp)
    }

    override func handleSyncResponse(sent: [Syncable], received: [Syncable], clientTimestamp: Date, serverTimestamp: String?, crypter: Crypting) async throws {
        try await handleSyncResponse(sent, received, clientTimestamp, serverTimestamp, crypter)
        updateSyncTimestamps(server: serverTimestamp, local: clientTimestamp)
    }

    override func handleSyncError(_ error: Error) {
        _handleSyncError(error)
    }
}
