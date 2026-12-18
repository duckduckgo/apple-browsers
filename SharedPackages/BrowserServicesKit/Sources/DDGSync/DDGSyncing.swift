//
//  DDGSyncing.swift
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

import Combine
import DDGSyncCrypto
import Foundation

public enum SyncAuthState: String, Sendable, Codable {
    /// Sync engine is not initialized.
    case initializing
    /// Sync is not enabled.
    case inactive
    /// Sync is in progress of adding a new device to an existing account.
    case addingNewDevice
    /// User is logged in to sync.
    case active
}

/**
 This protocol should be implemented by clients to feed DDGSync with the list of syncable data providers.
 */
public protocol DataProvidersSource: AnyObject {
    /**
     Clients should implement this method and return data providers for all types of syncable data.

     This function is called whenever sync account setup is finished
     and initial sync operation is ready to be performed.
     */
    func makeDataProviders() -> [DataProviding]
}

public protocol DDGSyncing: DDGSyncingDebuggingSupport {

    var dataProvidersSource: DataProvidersSource? { get set }

    /**
     Describes current availability of sync features.
     */
    var featureFlags: SyncFeatureFlags { get }

    /**
     Emits changes to current availability of sync features
     */
    var featureFlagsPublisher: AnyPublisher<SyncFeatureFlags, Never> { get }

    /**
     Describes current state of sync account.

     Must be different than `initializing` to guarantee that querying state info works as expected.
     */
    var authState: SyncAuthState { get }

    /**
     Emits changes to current state of sync account.
     */
    var authStatePublisher: AnyPublisher<SyncAuthState, Never> { get }

    /**
     The currently logged in sync account. Returns nil if client is not authenticated
     */
    var account: SyncAccount? { get }

    /**
     Recovery code for the currently logged in sync account.
     */
    var recoveryCode: String? { get }

    /**
     Used to trigger Sync by the client app.

     Sync is not started directly, but instead its schedule is handled internally based on input events.
     Clients should use `scheduler` and `Scheduling` API to notify Sync about app events, such as making
     changes to syncable data or lifecycle-related events.
     */
    var scheduler: Scheduling { get }

    /**
     Used to aggregate success and error stats of sync operations.
     */
    var syncDailyStats: SyncDailyStats { get }

    /**
     Returns true if there is an ongoing sync operation.
     */
    var isSyncInProgress: Bool { get }

    /**
     Emits boolean values representing current sync operation status.
     */
    var isSyncInProgressPublisher: AnyPublisher<Bool, Never> { get }

    /**
     Emits the result of each completed Sync operation.
     */
    var syncOperationResultPublisher: AnyPublisher<Result<Void, Error>, Never> { get }

    /**
     Initializes Sync object, loads account info and prepares internal state.
     */
    func initializeIfNeeded()

    /**
     Enables Sync using a preserved account when Sync is currently inactive.
     */
    func enableSyncFromPreservedAccount() async throws

    /**
     Removes an inactive preserved Sync account.

     This does not send logout/delete requests to Sync servers and is intended as a fallback
     when a remote disconnect attempt fails.
     */
    func removePreservedSyncAccount() throws

    /**
     Creates an account.

     Account creation has the following flow:
     * Create a device id, user id and password (UUIDs - future versions will support passing these in)
     * Generate secure keys
     * Call /signup endpoint
     * Store Primary Key, Secret Key, User Id and JWT token

     Notes:
     * The primary key in combination with the user id, is the recovery code.  This can be used to (re)connect devices.
     * The JWT token contains the authorisation required to call an endpoint.  If a device is removed from sync the token will be invalidated on the server and subsequent calls will fail.

     */
    func createAccount(deviceName: String, deviceType: String) async throws

    /**
     Logs in to an existing account using a recovery key.
     */
    func login(_ recoveryKey: SyncCode.RecoveryKey, deviceName: String, deviceType: String) async throws -> [RegisteredDevice]

    /**
     Returns a device id and temporary secret key ready for display and allows callers attempt to fetch the transmitted recovery key.
     */
    func remoteConnect() throws -> RemoteConnecting

    /**
     Sends this device's recovery key to the server encrypted using supplied key
     */
    func transmitRecoveryKey(_ connectCode: SyncCode.ConnectCode) async throws

    /**
     Creates controller to manage connecting to another device
     */
    func createConnectionController(deviceName: String,
                                    deviceType: String,
                                    delegate: SyncConnectionControllerDelegate,
                                    attemptTracker: SyncSetupAttemptTracker?) -> SyncConnectionControlling

    /**
     Sends this device's public key to the server encrypted using supplied key
     Step B from https://app.asana.com/0/0/1209571867429615
     */
    func transmitGeneratedExchangeInfo(_ exchangeCode: SyncCode.ExchangeKey, deviceName: String) async throws -> ExchangeInfo

    /**
     Sends this device's recovery key to the server encrypted using supplied key
     Step D from https://app.asana.com/0/0/1209571867429615
     */
    func transmitExchangeRecoveryKey(for exchangeMessage: ExchangeMessage) async throws

    /**
     Creates a scoped recovery code for a third-party client pairing flow.
     */
    func prepareThirdPartyRecoveryCode(purpose: String) async throws -> String

    /**
     Upgrades a third-party account recovery code into a default DDG Sync account.
     */
    func upgradeThirdPartyAccountToDefaultCredential(_ recoveryCode: String, deviceName: String, deviceType: String) async throws -> [RegisteredDevice]

    /**
     Rescopes the Main Token into given scope to allow data access for models/endpoints associated with that scope.
     */
    func mainTokenRescope(to scope: String) async throws -> String?

    /**
     Deletes AI Chat data up to the provided timestamp.

     - Parameter until: Date (UTC) up to which server should delete AI Chats.
     */
    func deleteAIChats(until: Date) async throws

    /**
     Deletes multiple AI Chats by their IDs in a single request.

     - Parameter chatIds: An array of unique identifiers for the chats to delete.
     */
    func deleteAIChats(chatIds: [String]) async throws

    /**
     Submits per-chat attribute updates (currently only `pinned`) to the AI chat sync patch
     endpoint so other signed-in devices pick up the change.

     - Parameter updates: An array of attribute changes, one per chat.
     */
    func patchAIChats(updates: [AIChatUpdate]) async throws

    /**
     Persists whether AI Chat History is enabled in the AI Chat frontend.

     This value is intended for client apps to gate AI Chat server-side deletion behavior when mirroring local clears.
     */
    func setAIChatHistoryEnabled(_ enabled: Bool)

    /**
     Returns whether AI Chat History is enabled in the AI Chat frontend.
     */
    var isAIChatHistoryEnabled: Bool { get }

    /**
     Registers additional operations to be executed as part of a scheduled sync run.
     */
    func setCustomOperations(_ operations: [any SyncCustomOperation])

    /**
     Disconnect this client from the sync service. Removes all local info, but leaves in places bookmarks, etc.
     */
    func disconnect() async throws

    /**
     Disconnect the specified device from the sync service.

     - Parameter deviceId: ID of the device to be disconnected.
     */
    func disconnect(deviceId: String) async throws

    /**
     Fetch the devices associated with thtis account.
     */
    func fetchDevices() async throws -> [RegisteredDevice]

    /**
     Polls the audit log without initializing or resuming normal Sync. Returns false if disabled or another poll is running.
     */
    func pollAuditLog() async throws -> Bool

    /**
     Returns whether persisted account state and current flags allow audit polling, independently of engine readiness.
     If an account ID is supplied, the stored account must also match it.
     */
    func isAuditLogPollingAvailable(forAccountID accountID: String?) throws -> Bool

    /**
     Creates a reader bound to the current account for one Device Activity screen visit.
     */
    @MainActor
    func makeAuditLogReader() throws -> any SyncAuditLogReading

    /// Returns the current Sync account ID, or nil if there is no account.
    /// Throws if the account cannot be read from storage.
    func auditLogAccountIdentifier() throws -> String?

    /**
     Returns the saved review state for this account, or nil if it is missing or malformed.
     Throws if storage cannot be read.
     */
    func auditLogReviewState(for accountID: String) throws -> SyncAuditLogReviewState?

    /**
     Updates this account's review state without moving its reviewed-through date backwards.
     */
    func setAuditLogReviewState(_ reviewState: SyncAuditLogReviewState, for accountID: String) throws

    /**
     Publishes pending login activity for the current account on the main queue, including dismissal and review updates.
     */
    var pendingLoginEventsPublisher: AnyPublisher<[SyncLoginEvent], Never> { get }

    /**
     Returns pending login activity for the current account.
     */
    func pendingLoginEvents() throws -> [SyncLoginEvent]

    /**
     Dismisses the displayed events without marking activity as reviewed or dismissing newer arrivals.
     */
    func dismissPendingLoginEvents(withIDs ids: Set<String>) throws

    /**
     Updated the device name.
     */
    func updateDeviceName(_ name: String) async throws -> [RegisteredDevice]

    /**
     Deletes this account, but does not affect locally stored data.
     */
    func deleteAccount() async throws

    /**
     Batch encrypt given values with Sync master key.
     */
    func encryptAndBase64Encode(_ values: [String]) throws -> [String]

    /**
     Batch decrypt given values with Sync master key.
     */
    func base64DecodeAndDecrypt(_ values: [String]) throws -> [String]

    /**
     Batch encrypt given values with Sync master key.
     
     Input values are Base64URL (unpadded) encoded plaintext bytes.
     Output values are Base64URL (unpadded) encoded ciphertext bytes.
     
     Encryption is performed using `ddgSyncEncrypt` from the Sync Crypto (`DDGSyncCrypto`) library.
     */
    func encryptAndBase64URLEncode(_ values: [String]) throws -> [String]

    /**
     Batch decrypt given values with Sync master key.
     
     Input values are Base64URL (unpadded) encoded ciphertext bytes.
     Output values are Base64URL (unpadded) encoded plaintext bytes.
     
     Decryption is performed using `ddgSyncDecrypt` from the Sync Crypto (`DDGSyncCrypto`) library.
    */
    func base64URLDecodeAndDecrypt(_ values: [String]) throws -> [String]
}

public extension DDGSyncing {
    var syncOperationResultPublisher: AnyPublisher<Result<Void, Error>, Never> {
        Empty().eraseToAnyPublisher()
    }
}

public protocol DDGSyncingDebuggingSupport {
    var serverEnvironment: ServerEnvironment { get }
    func updateServerEnvironment(_ serverEnvironment: ServerEnvironment)
    /// Creates or fetches the account_info key and returns its wrapper count.
    func ensureAccountInfoKeyForDebug() async throws -> Int
    /// Refreshes the account_info key and returns metadata from a subsequent cache-first reload.
    func validateAccountInfoKeyForDebug() async throws -> (refreshedKeyID: String, reloadedKeyID: String, keySizeInBits: Int)
    /// Fetches devices through the production mapping path and includes the source used for each displayed device.
    func fetchDevicesForDebug() async throws -> [RegisteredDeviceDebugInfo]
    func auditLogDumpForDebug() async throws -> String
    func isDeviceInfoMigrationCompleteForDebug() throws -> Bool
    func resetDeviceInfoMigrationForDebug()
    func resetAuditLogReviewStateForDebug(to date: Date) throws
}

public extension DDGSyncingDebuggingSupport {
    func ensureAccountInfoKeyForDebug() async throws -> Int {
        throw SyncError.accountNotFound
    }

    func validateAccountInfoKeyForDebug() async throws -> (refreshedKeyID: String, reloadedKeyID: String, keySizeInBits: Int) {
        throw SyncError.accountNotFound
    }

    func fetchDevicesForDebug() async throws -> [RegisteredDeviceDebugInfo] {
        throw SyncError.accountNotFound
    }

    func auditLogDumpForDebug() async throws -> String {
        throw SyncError.accountNotFound
    }

    func isDeviceInfoMigrationCompleteForDebug() throws -> Bool {
        throw SyncError.accountNotFound
    }

    func resetAuditLogReviewStateForDebug(to date: Date) throws {
        throw SyncError.accountNotFound
    }

    func resetDeviceInfoMigrationForDebug() {}
}

public struct RegisteredDeviceDebugInfo: Sendable {

    public enum Source: String, Sendable {
        case deviceInfo = "device_info"
        case legacy
        case placeholder
    }

    public let device: RegisteredDevice
    public let source: Source
    public let deviceInfoIssue: String?
}

public enum ServerEnvironment: LosslessStringConvertible {
    case development
    case production

    var baseURL: URL {
        switch self {
        case .development:
            return URL(string: "https://sync-staging.duckduckgo.com")!
        case .production:
            return URL(string: "https://sync.duckduckgo.com")!
        }
    }

    public var description: String {
        switch self {
        case .development:
            return "Development"
        case .production:
            return "Production"
        }
    }

    public init?(_ description: String) {
        switch description {
        case "Development":
            self = .development
        case "Production":
            self = .production
        default:
            return nil
        }
    }
}

public protocol Crypting {

    /**
     * Retrieves secret key from Sync account data stored in keychain.
     *
     * The key can be cached locally and used as `secretKey` when passed to
     * `encryptAndBase64Encode` and `base64DecodeAndDecrypt` functions.
     *
     * This function throws an error if Sync account is not present
     * (or can't be retrieved from keychain).
     */
    func fetchSecretKey() throws -> Data

    /**
     * Encrypts `value` using provided `secretKey`.
     *
     * Throws an error if value cannot be encrypted.
     */
    func encrypt(_ value: String, using secretKey: Data) throws -> Data

    /**
     * Decrypts `value` using provided `secretKey`.
     *
     * Throws an error when decryption fails.
     */
    func decrypt(_ value: Data, using secretKey: Data) throws -> String

    /**
     * Encrypts `value` using provided `secretKey` and encodes it using Base64 encoding.
     *
     * Throws an error if value cannot be encrypted.
     */
    func encryptAndBase64Encode(_ value: String, using secretKey: Data) throws -> String

    /**
     * Decodes Base64-encoded `value` and decrypts it using provided `secretKey`.
     *
     * Throws an error if value is not a valid Base64-encoded string or when decryption fails.
     */
    func base64DecodeAndDecrypt(_ value: String, using secretKey: Data) throws -> String

    /**
     * Encrypts `value` and encodes it using Base64 encoding.
     *
     * This is a convenience function for calling `encryptAndBase64Encode(_:secretKey:)`
     * as it calls `fetchSecretKey` internally to retrieve encryption key.
     * Fetching key may be an expensive operation and should be avoided when the function
     * is called multiple times (e.g. to encrypt a collection of values). In this scenario,
     * fetching key upfront with `fetchSecretKey` and passing it to `encryptAndBase64Encode(_:secretKey:)`
     * is preferred.
     */
    func encryptAndBase64Encode(_ value: String) throws -> String

    /**
     * Decodes Base64-encoded `value` and decrypts it.
     *
     * This is a convenience function for calling `base64DecodeAndDecrypt(_:secretKey:)`
     * as it calls `fetchSecretKey` internally to retrieve decryption key.
     * Fetching key may be an expensive operation and should be avoided when the function
     * is called multiple times (e.g. to decrypt a collection of values). In this scenario,
     * fetching key upfront with `fetchSecretKey` and passing it to `base64DecodeAndDecrypt(_:secretKey:)`
     * is preferred.
     */
    func base64DecodeAndDecrypt(_ value: String) throws -> String
}

public protocol RemoteConnecting {

    var code: String { get }

    func pollForRecoveryKey() async throws -> SyncCode.RecoveryKey?

    func stopPolling()

}

protocol RemoteKeyExchanging {

    /// Step A from https://app.asana.com/0/72649045549333/1209571867429615/f
    var code: String { get }

    /// Step C from https://app.asana.com/0/72649045549333/1209571867429615/f
    func pollForPublicKey() async throws -> ExchangeMessage?

    func stopPolling()
}

protocol RemoteExchangeRecovering {

    /// Step E from https://app.asana.com/0/72649045549333/1209571867429615/f
    func pollForRecoveryKey() async throws -> SyncCode.RecoveryKey?

    func stopPolling()
}

/**
 * Describes Sync scheduler.
 *
 * Client apps can call scheduler API directly to notify about events
 * that should trigger sync.
 */
public protocol Scheduling {
    /// This should be called whenever any syncable object changes.
    func notifyDataChanged()
    /// This should be called on application launch and when the app becomes active.
    func notifyAppLifecycleEvent()
    /// This should be called from externally scheduled background jobs that trigger sync periodically.
    func requestSyncImmediately()
    /// This should be called when sync needs to be cancelled, e.g. in response to app going to background.
    func cancelSyncAndSuspendSyncQueue()
    /// This should be called when sync can be resumed, e.g. in response to app going to foreground.
    func resumeSyncQueue()
}
