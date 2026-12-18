//
//  AccountManager.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import DDGError
import DDGSyncCrypto
import Networking
import os.log

struct AccountManager: AccountManaging {

    /// Login access-credential scope. This is unrelated to protected-key purposes such as `ai_chats`.
    private static let defaultLoginScope = "sync"
    let endpoints: Endpoints
    let api: RemoteAPIRequestCreating
    let crypter: CryptingInternal
    private let auditLogEvents: EventMapping<SyncAuditLogReadEvent>?
    let registeredDeviceMapper: any RegisteredDeviceMapping
    let accountInfoKeys: (any AccountInfoKeyManaging)?
    let accountInfoKeyFactory: AccountInfoKeyFactory
    let deviceInfoCodec: DeviceInfoCoding
    let unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent>
    let isScopedAccessCredentialsEnabled: () -> Bool
    let canWriteUnifiedDeviceList: () -> Bool
    let canReadUnifiedDeviceList: () -> Bool

    init(endpoints: Endpoints,
         api: RemoteAPIRequestCreating,
         crypter: CryptingInternal,
         registeredDeviceMapper: (any RegisteredDeviceMapping)? = nil,
         accountInfoKeys: (any AccountInfoKeyManaging)? = nil,
         accountInfoKeyFactory: AccountInfoKeyFactory? = nil,
         deviceInfoCodec: DeviceInfoCoding = DeviceInfoCodec(),
         unifiedDeviceListEvents: EventMapping<UnifiedDeviceListEvent>? = nil,
         auditLogEvents: EventMapping<SyncAuditLogReadEvent>? = nil,
         isScopedAccessCredentialsEnabled: @escaping () -> Bool,
         canWriteUnifiedDeviceList: @escaping () -> Bool = { false },
         canReadUnifiedDeviceList: @escaping () -> Bool = { false }) {
        self.endpoints = endpoints
        self.api = api
        self.crypter = crypter
        self.registeredDeviceMapper = registeredDeviceMapper ?? RegisteredDeviceMapper(
            crypter: crypter,
            isScopedAccessCredentialsEnabled: isScopedAccessCredentialsEnabled,
            canReadUnifiedDeviceList: canReadUnifiedDeviceList)
        self.auditLogEvents = auditLogEvents
        self.accountInfoKeys = accountInfoKeys
        self.accountInfoKeyFactory = accountInfoKeyFactory ?? DefaultAccountInfoKeyFactory(crypter: crypter)
        self.deviceInfoCodec = deviceInfoCodec
        self.unifiedDeviceListEvents = unifiedDeviceListEvents ?? .noOp
        self.isScopedAccessCredentialsEnabled = isScopedAccessCredentialsEnabled
        self.canWriteUnifiedDeviceList = canWriteUnifiedDeviceList
        self.canReadUnifiedDeviceList = canReadUnifiedDeviceList
    }

    func createAccount(deviceName: String, deviceType: String) async throws -> AccountCreationResult {
        let deviceId = UUID().uuidString
        let userId = UUID().uuidString
        let password = UUID().uuidString

        let accountKeys = try crypter.createAccountCreationKeys(userId: userId, password: password)
        let encryptedDeviceName = try crypter.encryptAndBase64Encode(deviceName, using: accountKeys.primaryKey)
        let encryptedDeviceType = try crypter.encryptAndBase64Encode(deviceType, using: accountKeys.primaryKey)

        let hashedPassword = Data(accountKeys.passwordHash).base64EncodedString()
        let protectedEncryptionKey = Data(accountKeys.protectedSecretKey).base64EncodedString()
        let deviceInfoFields = makeDeviceInfoFieldsForSignup(deviceName: deviceName,
                                                             deviceType: deviceType,
                                                             accountSecretKey: Data(accountKeys.secretKey))

        let params = Signup.Parameters(
            userId: userId,
            hashedPassword: hashedPassword,
            protectedEncryptionKey: protectedEncryptionKey,
            deviceId: deviceId,
            deviceName: encryptedDeviceName,
            deviceType: encryptedDeviceType,
            credentialId: isScopedAccessCredentialsEnabled() ? SyncCredentialID.defaultCredential : nil,
            keys: deviceInfoFields?.keys,
            deviceInfo: deviceInfoFields?.deviceInfo
        )

        guard let paramJson = try? JSONEncoder.snakeCaseKeys.encode(params) else {
            fatalError()
        }

        let request = api.createUnauthenticatedJSONRequest(url: endpoints.signup, method: .post, json: paramJson)

        do {
            let response = try await request.execute()

            guard let body = response.data else {
                throw SyncError.noResponseBody
            }

            guard let result = try? JSONDecoder.snakeCaseKeys.decode(Signup.Result.self, from: body) else {
                throw SyncError.unableToDecodeResponse("Failed to decode signup result")
            }

            if deviceInfoFields != nil {
                unifiedDeviceListEvents.fire(.accountInfoKeyCreateSuccess)
                unifiedDeviceListEvents.fire(.ownRowDeviceInfoFirstWriteSuccess)
            }
            let account = SyncAccount(deviceId: deviceId,
                                      deviceName: deviceName,
                                      deviceType: deviceType,
                                      userId: userId,
                                      primaryKey: Data(accountKeys.primaryKey),
                                      secretKey: Data(accountKeys.secretKey),
                                      token: result.token,
                                      state: .active)
            return AccountCreationResult(account: account,
                                         didPublishDeviceInfo: deviceInfoFields != nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if deviceInfoFields != nil {
                unifiedDeviceListEvents.fire(
                    .accountInfoKeyCreateFailed(UnifiedDeviceListTelemetry.keyCreateRequestFailureReason(for: error)),
                    error: error)
            }
            throw error
        }
    }

    func login(_ recoveryKey: SyncCode.RecoveryKey, deviceName: String, deviceType: String) async throws -> LoginResult {
        let deviceId = UUID().uuidString
        let recoveryInfo = try crypter.extractLoginInfo(recoveryKey: recoveryKey)
        return try await login(recoveryInfo,
                               deviceId: deviceId,
                               deviceName: deviceName,
                               deviceType: deviceType)
    }

    func logout(deviceId: String, token: String) async throws {
        let params = LogoutDevice.Parameters(deviceId: deviceId)

        guard let paramJson = try? JSONEncoder.snakeCaseKeys.encode(params) else {
            fatalError()
        }

        let request = api.createAuthenticatedJSONRequest(url: endpoints.logoutDevice, method: .post, authToken: token, json: paramJson)

        let result = try await request.execute()

        guard let body = result.data else {
            throw SyncError.noResponseBody
        }

        guard let result = try? JSONDecoder.snakeCaseKeys.decode(LogoutDevice.Result.self, from: body) else {
            throw SyncError.unableToDecodeResponse("Failed to decode login result")
        }

        guard result.deviceId == deviceId else {
            throw SyncError.unexpectedResponseBody
        }
    }

    func fetchDevicesForAccount(_ account: SyncAccount) async throws -> RegisteredDeviceMappingResult {
        guard let token = account.token else {
            throw SyncError.noToken
        }
        let isUnifiedReadEnabled = canReadUnifiedDeviceList()

        let request = api.createAuthenticatedGetRequest(url: endpoints.devices, authToken: token)
        let result = try await request.execute()

        guard let body = result.data else {
            throw SyncError.noResponseBody
        }

        guard let result = try? JSONDecoder.snakeCaseKeys.decode(FetchDevicesResult.self, from: body) else {
            throw SyncError.unableToDecodeResponse("Failed to decode devices")
        }

        // Scoped access enabled: never auto-logout. Prefer entries_v2; otherwise map legacy entries with
        // decrypt-or-generic-fallback (undecryptable native -> "Unknown", undecryptable 3party -> "Browser").
        if isScopedAccessCredentialsEnabled() {
            let entries: [RegisteredDeviceEntry]
            if let entriesV2 = result.devices?.entriesV2, !entriesV2.isEmpty {
                entries = entriesV2
            } else {
                entries = result.devices?.entries ?? []
            }
            return await registeredDeviceMapper.registeredDevicesWithRepairState(
                from: entries,
                account: account,
                isUnifiedReadEnabled: isUnifiedReadEnabled)
        }

        // Legacy behaviour (scoped access disabled): invalid native devices are automatically logged out.
        var devices: [RegisteredDevice] = []
        if let entries = result.devices?.entries {
            for device in entries {
                if let registeredDevice = registeredDeviceMapper.registeredDevice(fromLegacyEntry: device, account: account) {
                    devices.append(registeredDevice)
                } else {
                    try await logout(deviceId: device.id, token: token)
                }
            }
        }
        return RegisteredDeviceMappingResult(
            devices: devices,
            needsCurrentDeviceInfoRepair: false,
            debugDevices: devices.map { RegisteredDeviceDebugInfo(device: $0, source: .legacy, deviceInfoIssue: nil) })
    }

    func fetchAuditLog(for account: SyncAccount, cursor: AuditLogCursor?, limit: Int? = nil) async throws -> AuditLogPage {
        guard let token = account.token else {
            throw SyncError.noToken
        }

        var parameters: [String: String] = [:]
        switch cursor {
        case .after(let value): parameters["after"] = value
        case .before(let value): parameters["before"] = value
        case nil: break
        }
        if let limit {
            parameters["limit"] = String(limit)
        }

        let request = api.createAuthenticatedGetRequest(url: endpoints.auditLog,
                                                        authToken: token,
                                                        parameters: parameters,
                                                        requirements: [.allowHTTPNotModified, .allowHTTPErrorResponse])
        let result: HTTPResult
        do {
            result = try await request.execute()
        } catch {
            recordAuditLogRequestFailure(error, isDependencyRequest: false)
            throw error
        }
        if result.response.httpStatus.isFailure {
            auditLogEvents?.fire(.fetchError(statusCode: result.response.statusCode))
            throw auditLogError(from: result)
        }

        guard let body = result.data else {
            throw SyncError.noResponseBody
        }

        let response: FetchAuditLogResult
        do {
            response = try JSONDecoder.snakeCaseKeys.decode(FetchAuditLogResult.self, from: body)
        } catch let error as DecodingError {
            Logger.sync.debug("Failed to decode audit log response: \(String(reflecting: error), privacy: .private)")
            throw AuditLogError.responseDecodingFailed
        }
        switch cursor {
        case .before?:
            // Backward pages may omit `after`; the next `before` cursor is also optional at the start of history.
            break
        case .after?, nil:
            guard response.auditLog.after != nil else {
                throw AuditLogError.missingRequiredAfterCursor
            }
        }
        try Task.checkCancellation()
        let entries = try await decodeAuditLogEntries(response.auditLog.entries, for: account)
        return AuditLogPage(entries: entries, after: response.auditLog.after, before: response.auditLog.before)
    }

    private func decodeAuditLogEntries(_ auditEntries: [AuditLogEntry], for account: SyncAccount) async throws -> [AuditLogEntryDecodingResult] {
        if auditEntries.contains(where: { $0.version != AuditLogEntry.supportedVersion }) {
            auditLogEvents?.fire(.unknownVersion)
        }
        let keyMaterial: AuditLogKeyMaterial?
        if auditEntries.contains(where: { $0.version == AuditLogEntry.supportedVersion }) {
            guard let accountInfoKeys else {
                auditLogEvents?.fire(.undecryptable(.keyNotFound))
                throw AuditLogError.accountInfoKeyUnavailable
            }
            // Load once for the page; key-ID mismatches remain per-entry unreadable outcomes.
            do {
                keyMaterial = try await accountInfoKeys.loadKeyForAuditLog(for: account)
            } catch let error as AccountInfoKeyManagerError {
                if !Task.isCancelled {
                    auditLogEvents?.fire(.undecryptable(.keyNotFound))
                }
                throw error
            } catch {
                recordAuditLogRequestFailure(error, isDependencyRequest: true)
                throw error
            }
        } else {
            keyMaterial = nil
        }
        let pagePasswordRecoveryCache = ThirdPartyPasswordRecoveryCache(recovery: keyMaterial?.passwordRecovery ?? .notAttempted)
        let decoder = AuditLogEntryDecoder(accountInfoKey: keyMaterial?.key,
                                           deviceMapper: registeredDeviceMapper,
                                           thirdPartyPasswordRecoveryCache: pagePasswordRecoveryCache)
        var entries = [AuditLogEntryDecodingResult]()
        entries.reserveCapacity(auditEntries.count)
        // Validate third-party passwords against each event's snapshots separately.
        // Process events sequentially because they share mutable page caches.
        for entry in auditEntries {
            try Task.checkCancellation()
            let result: AuditLogEntryDecodingResult
            do {
                result = try await decoder.decode(entry, for: account)
            } catch {
                recordAuditLogRequestFailure(error, isDependencyRequest: true)
                throw error
            }
            if let failure = result.decryptionFailure {
                auditLogEvents?.fire(.undecryptable(failure))
            }
            entries.append(result)
        }
        return entries
    }

    private func auditLogHTTPStatusCode(for error: Error) -> Int? {
        guard case SyncError.unexpectedStatusCode(let statusCode) = error else { return nil }
        return statusCode
    }

    private func recordAuditLogRequestFailure(_ error: Error, isDependencyRequest: Bool) {
        let requestError: Error
        if case APIRequest.Error.urlSession(let underlyingError) = error {
            requestError = underlyingError
        } else {
            requestError = error
        }

        let urlError = requestError as? URLError
        guard !Task.isCancelled, !(requestError is CancellationError), urlError?.code != .cancelled else { return }
        let status = auditLogHTTPStatusCode(for: requestError)
        // Dependency calls can also throw local errors while loading keys or mapping devices.
        guard !isDependencyRequest || status != nil || urlError != nil else { return }
        auditLogEvents?.fire(.fetchError(statusCode: status))
    }

    private func auditLogError(from response: HTTPResult) -> Error {
        if response.response.statusCode == 400, let data = response.data,
           let body = try? JSONDecoder().decode(AuditLogErrorResponse.self, from: data), body.error == "invalid_cursor" {
            return AuditLogError.invalidCursor
        }
        return SyncError.unexpectedStatusCode(response.response.statusCode)
    }

    func updateDevice(_ update: UpdateDevices.Update, for account: SyncAccount) async throws -> [RegisteredDevice] {
        guard let token = account.token else {
            throw SyncError.noToken
        }
        let isUnifiedReadEnabled = canReadUnifiedDeviceList()

        let parameters = UpdateDevices.Parameters(updates: [update])
        let requestJSON = try JSONEncoder.snakeCaseKeys.encode(parameters)
        let request = api.createAuthenticatedJSONRequest(url: endpoints.devices,
                                                         method: .patch,
                                                         authToken: token,
                                                         json: requestJSON)
        let response = try await request.execute()

        guard let body = response.data else {
            throw SyncError.noResponseBody
        }

        guard let result = try? JSONDecoder.snakeCaseKeys.decode(UpdateDevices.Result.self, from: body) else {
            throw SyncError.unableToDecodeResponse("Failed to decode devices update")
        }

        Logger.sync.debug("Sync-UnifiedDevices: device update PATCH succeeded")
        let entries: [RegisteredDeviceEntry]
        if isUnifiedReadEnabled, !result.devicesV2.isEmpty {
            entries = result.devicesV2
        } else {
            entries = result.devices
        }
        return await registeredDeviceMapper.registeredDevices(from: entries,
                                                              account: account,
                                                              isUnifiedReadEnabled: isUnifiedReadEnabled)
    }

    func deleteAccount(_ account: SyncAccount) async throws {
        guard let token = account.token else {
            throw SyncError.noToken
        }

        let request = api.createAuthenticatedJSONRequest(url: endpoints.deleteAccount, method: .post, authToken: token)
        let result = try await request.execute()
        let statusCode = result.response.statusCode

        guard statusCode == 204 else {
            throw SyncError.unexpectedStatusCode(statusCode)
        }
    }

    private func makeDeviceInfoFieldsForSignup(deviceName: String,
                                               deviceType: String,
                                               accountSecretKey: Data) -> (keys: [ProtectedKey], deviceInfo: String)? {
        guard canWriteUnifiedDeviceList() else {
            return nil
        }

        let keys: [ProtectedKey]
        do {
            keys = try accountInfoKeyFactory.makeProtectedKeys(accountSecretKey: accountSecretKey,
                                                               thirdPartyMainKey: nil)
        } catch {
            unifiedDeviceListEvents.fire(.accountInfoKeyCreateFailed(.mintFailed), error: error)
            let errorType = String(describing: type(of: error))
            Logger.sync.error("Sync-UnifiedDevices: failed to prepare account_info key for signup: \(errorType)")
            return nil
        }
        guard let protectedKey = keys.first else {
            unifiedDeviceListEvents.fire(.accountInfoKeyCreateFailed(.mintFailed))
            Logger.sync.error("Sync-UnifiedDevices: failed to prepare unified device info for signup: missing account_info protected key")
            return nil
        }

        let encryptedDeviceInfo: String
        do {
            encryptedDeviceInfo = try deviceInfoCodec.encrypt(DeviceInfo(name: deviceName, type: deviceType),
                                                              using: protectedKey)
        } catch {
            // Device info is additive, so local preparation failures must not block legacy signup.
            unifiedDeviceListEvents.fire(.ownRowDeviceInfoFirstWriteFailed(.encryptFailed), error: error)
            let errorType = String(describing: type(of: error))
            Logger.sync.error("Sync-UnifiedDevices: failed to encrypt unified device info for signup: \(errorType)")
            return nil
        }
        guard encryptedDeviceInfo.utf8.count <= DeviceInfo.maximumEncryptedLength else {
            unifiedDeviceListEvents.fire(.ownRowDeviceInfoFirstWriteFailed(.encryptFailed))
            Logger.sync.error("Sync-UnifiedDevices: failed to prepare unified device info for signup: encrypted payload exceeds the maximum length")
            return nil
        }
        Logger.sync.debug("Sync-UnifiedDevices: prepared account_info key and device_info for signup")
        return (keys: keys, deviceInfo: encryptedDeviceInfo)
    }

    private func login(_ info: ExtractedLoginInfo,
                       deviceId: String,
                       deviceName: String,
                       deviceType: String) async throws -> LoginResult {

        let isUnifiedReadEnabled = canReadUnifiedDeviceList()
        let encryptedDeviceName = try crypter.encryptAndBase64Encode(deviceName, using: info.primaryKey)
        let encryptedDeviceType = try crypter.encryptAndBase64Encode(deviceType, using: info.primaryKey)

        let params = Login.Parameters(
            userId: info.userId,
            hashedPassword: info.passwordHash.base64EncodedString(),
            deviceId: deviceId,
            deviceName: encryptedDeviceName,
            deviceType: encryptedDeviceType,
            scope: isScopedAccessCredentialsEnabled() ? Self.defaultLoginScope : nil
        )

        let paramJson = try JSONEncoder.snakeCaseKeys.encode(params)

        let request = api.createUnauthenticatedJSONRequest(url: endpoints.login, method: .post, json: paramJson)

        let result = try await request.execute()

        guard let body = result.data else {
            throw SyncError.noResponseBody
        }

        guard let result = try? JSONDecoder.snakeCaseKeys.decode(Login.Result.self, from: body) else {
            throw SyncError.unableToDecodeResponse("Failed to decode login result")
        }

        guard let protectedSecretKey = Data(base64Encoded: result.protectedEncryptionKey) else {
            throw SyncError.invalidDataInResponse("protected_key missing from response")
        }

        let token = result.token

        let secretKey = try crypter.extractSecretKey(protectedSecretKey: protectedSecretKey,
                                                     stretchedPrimaryKey: info.stretchedPrimaryKey)

        let account = SyncAccount(deviceId: deviceId,
                                  deviceName: deviceName,
                                  deviceType: deviceType,
                                  userId: info.userId,
                                  primaryKey: info.primaryKey,
                                  secretKey: secretKey,
                                  token: token,
                                  state: .addingNewDevice)
        let devices: [RegisteredDevice]
        if isUnifiedReadEnabled,
           let devicesV2 = result.devicesV2,
           !devicesV2.isEmpty {
            if devicesV2.contains(where: { $0.info != nil }),
               let accountInfoKeys,
               let protectedKeys = result.keys,
               !protectedKeys.isEmpty {
                do {
                    // Preloading uses only login response data; normal key loading handles missing credentials.
                    try await accountInfoKeys.preloadKey(from: protectedKeys,
                                                         accessCredentials: result.accessCredentials ?? [],
                                                         for: account)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Device info remains additive; normal key loading can still use cached or refreshed keys.
                }
            }
            devices = await registeredDeviceMapper.registeredDevices(from: devicesV2,
                                                                      account: account,
                                                                      isUnifiedReadEnabled: isUnifiedReadEnabled)
        } else {
            devices = result.devices.compactMap { device in
                registeredDeviceMapper.registeredDevice(fromDefaultCredentialLoginEntryWithID: device.id,
                                                        encryptedName: device.name,
                                                        encryptedType: device.type,
                                                        primaryKey: info.primaryKey)
            }
        }

        return LoginResult(account: account,
                           devices: devices,
                           keys: result.keys,
                           accessCredentials: result.accessCredentials)

    }

    struct Signup {

        struct Result: Decodable {
            let userId: String
            let token: String
        }

        struct Parameters: Encodable {
            let userId: String
            let hashedPassword: String
            let protectedEncryptionKey: String
            let deviceId: String
            let deviceName: String
            let deviceType: String
            let credentialId: String?
            let keys: [ProtectedKey]?
            let deviceInfo: String?
        }
    }

    struct Login {

        struct Result: Decodable {
            let devices: [Device]
            let devicesV2: [RegisteredDeviceEntry]?
            let token: String
            let protectedEncryptionKey: String
            let accessCredentials: [AccessCredential]?
            let keys: [ProtectedKey]?
        }

        struct Device: Decodable {
            let id: String
            let name: String
            let type: String?
        }

        struct Parameters: Encodable {
            let userId: String
            let hashedPassword: String
            let deviceId: String
            let deviceName: String
            let deviceType: String
            let scope: String?
        }

    }

    struct LogoutDevice {

        struct Result: Decodable {
            let deviceId: String
        }

        struct Parameters: Encodable {
            let deviceId: String
        }
    }

    struct FetchDevicesResult: Decodable {
        struct DeviceWrapper: Decodable {
            var lastModified: String?
            var entries: [RegisteredDeviceEntry]?
            var entriesV2: [RegisteredDeviceEntry]?
        }

        var devices: DeviceWrapper?
    }

    private struct FetchAuditLogResult: Decodable {
        let auditLog: AuditLogResponsePage
    }
}

enum AuditLogCursor {
    case after(String)
    case before(String)
}

enum AuditLogError: DDGError {
    case responseDecodingFailed
    case missingRequiredAfterCursor
    case accountInfoKeyUnavailable
    case invalidCursor
    case nonAdvancingAfterCursor

    static var errorDomain: String { "com.duckduckgo.sync.audit-log" }

    var errorCode: Int {
        switch self {
        case .responseDecodingFailed: 1
        case .missingRequiredAfterCursor: 2
        case .accountInfoKeyUnavailable: 3
        case .invalidCursor: 4
        case .nonAdvancingAfterCursor: 5
        }
    }

    var description: String {
        switch self {
        case .responseDecodingFailed: "Failed to decode the audit log response."
        case .missingRequiredAfterCursor: "Audit log response is missing the required after cursor."
        case .accountInfoKeyUnavailable: "The account-info key manager is unavailable for reading the audit log."
        case .invalidCursor: "The audit log cursor is invalid."
        case .nonAdvancingAfterCursor: "The audit log cursor did not advance after a non-empty page."
        }
    }
}

private struct AuditLogErrorResponse: Decodable {
    let error: String
}

private struct AuditLogResponsePage: Decodable {
    let entries: [AuditLogEntry]
    let after: String?
    let before: String?
}

struct AuditLogPage {
    let entries: [AuditLogEntryDecodingResult]
    let after: String?
    let before: String?
}

struct AuditLogEntry: Decodable {
    static let supportedVersion = "1"

    let id: String
    let version: String
    let payload: String
}

struct UpdateDevices {

    struct Parameters: Encodable {
        let updates: [Update]
    }

    struct Update: Encodable {
        let id: String
        let name: String?
        let type: String?
        /// Unlike name and type, nil omits this field and clears any stored device info.
        let info: String?
    }

    struct Result: Decodable {
        let devices: [RegisteredDeviceEntry]
        let devicesV2: [RegisteredDeviceEntry]
    }
}

extension SyncAccount {

    func updatingDeviceName(_ deviceName: String) -> SyncAccount {
        SyncAccount(deviceId: self.deviceId,
                    deviceName: deviceName,
                    deviceType: self.deviceType,
                    userId: self.userId,
                    primaryKey: self.primaryKey,
                    secretKey: self.secretKey,
                    token: self.token,
                    state: self.state)
    }

    func updatingState(_ state: SyncAuthState) -> SyncAccount {
        SyncAccount(deviceId: self.deviceId,
                    deviceName: self.deviceName,
                    deviceType: self.deviceType,
                    userId: self.userId,
                    primaryKey: self.primaryKey,
                    secretKey: self.secretKey,
                    token: self.token,
                    state: state)
    }
}
