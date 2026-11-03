//
//  OAuthClient.swift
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
import DDGError
import os.log
import Common
import FoundationExtensions

public enum OAuthClientError: DDGError {
    case internalError(String)
    case missingTokenContainer
    case unauthenticated
    case invalidTokenRequest(OAuthRequest.TokenStatus?)
    case unknownAccount

    public var description: String {
        switch self {
        case .internalError(let errorDescription):
            return "Internal error: \(errorDescription)"
        case .missingTokenContainer:
            return "No tokens available"
        case .unauthenticated:
            return "The account is not authenticated, please re-authenticate"
        case .invalidTokenRequest(let tokenStatus):
            return "Invalid token request: \(tokenStatus?.description ?? "Unknown")"
        case .unknownAccount:
            return "Unknown account"
        }
    }

    public static var errorDomain: String { "com.duckduckgo.networking.OAuthClientError" }

    public var errorCode: Int {
        switch self {
        case .internalError:
            return 11000
        case .missingTokenContainer:
            return 11001
        case .unauthenticated:
            return 11002
        case .invalidTokenRequest:
            return 11003
        case .unknownAccount:
            return 11005
        }
    }

    public var underlyingError: (any Error)? {
        switch self {
        case .invalidTokenRequest(let tokenStatus):
            return tokenStatus
        default:
            return nil
        }
    }
}

/// Provides the locally stored tokens container
public protocol AuthTokenStoring {
    func getTokenContainer() throws -> TokenContainer?
    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws
}

/// A token storage that can change which stored session it serves.
///
/// `DefaultOAuthClient` calls `reconcile()` before reading the session for a token request or adopting a container, and never while a
/// refresh or backup restore is in flight.
public protocol TokenStorageReconciling: AuthTokenStoring {
    /// Updates which stored session `getTokenContainer()` serves and `saveTokenContainer(_:)` writes.
    /// - Throws: The storage error when reading the session fails.
    func reconcile() throws
}

public enum AuthTokensCachePolicy: CustomStringConvertible, Equatable {
    /// The token container from the local storage
    case local
    /// The token container from the local storage, refreshed if needed
    case localValid
    /// A refreshed token
    case localForceRefresh
    /// Like `.localValid`,  if doesn't exist create a new one
    case createIfNeeded

    public var description: String {
        switch self {
        case .local:
            return "Local"
        case .localValid:
            return "Local valid"
        case .localForceRefresh:
            return "Local force refresh"
        case .createIfNeeded:
            return "Create if needed"
        }
    }
}

public protocol OAuthClient {

    var isUserAuthenticated: Bool { get }

    func currentTokenContainer() throws -> TokenContainer?

    func setCurrentTokenContainer(_ tokenContainer: TokenContainer?) throws

    /// Returns a tokens container based on the policy
    /// - `.local`: Returns what's in the storage, as it is, throws an error if no token is available
    /// - `.localValid`: Returns what's in the storage, refreshes it if needed. throws an error if no token is available
    /// - `.localForceRefresh`: Returns what's in the storage but forces a refresh first. throws an error if no refresh token is available.
    /// - `.createIfNeeded`: Returns what's in the storage, if the stored token is expired refreshes it, if not token is available creates a new account/token
    /// All options store new or refreshed tokens via the tokensStorage
    /// - Parameter trigger: What initiated this token request, surfaced on the refresh wide event.
    func getTokens(policy: AuthTokensCachePolicy, trigger: TokenRefreshTrigger) async throws -> TokenContainer

    /// Use the TokenContainer provided. A backup token container of another account is deleted.
    func adopt(tokenContainer: TokenContainer) async throws

    // Creates a TokenContainer with the provided access token and refresh token, decodes them and returns the container
    func decode(accessToken: String, refreshToken: String, refreshID: String?) async throws -> TokenContainer

    /// Activate the account with a platform signature. A backup token container of another account is deleted.
    /// - Parameter signature: The platform signature
    /// - Returns: A container of tokens
    func activate(withPlatformSignature signature: String) async throws -> TokenContainer

    // MARK: Logout

    /// Records the sign-out cut-off and deletes the backup token container, if any, then removes the current one and asks the server
    /// to invalidate the current access token. A backup issued at or before the cut-off is never restored.
    func logout() async throws

    /// Removes the current token container. A backup token container, if any, is kept.
    func removeLocalAccount() throws

    // MARK: Backup

    /// Restores the current token container from the backup: spends the backup's refresh token to mint a new current pair and a new backup,
    /// and stores both. Concurrent calls share one restore.
    /// The backup must have been issued after the cut-off recorded at the last `logout()`.
    /// - Parameter expectedExternalID: The account the backup must belong to. When nil, a backup for any account is accepted.
    /// - Returns: The new current token container, already stored.
    /// - Throws: `TokenBackupError` when there is no usable backup, `.readFailed` when it can't be read; `TokenBackupError.sessionChanged`,
    ///   storing nothing, when while the restore was in progress this client signed out, adopted or activated a token
    ///   container, or another current token container was stored, or the current one can't be read; the storage error when reading the
    ///   current token container before the restore fails (nothing is refreshed then); otherwise the error of the first refresh call or of
    ///   storing the new current pair.
    ///   A current token container deleted by another process doesn't stop the restore.
    ///   After `OAuthClientError.invalidTokenRequest` or `.unknownAccount` the backup is deleted; after any other refresh error it is kept.
    func restoreFromBackup(expectedExternalID: String?) async throws -> TokenContainer

    // MARK: Session minting

    /// Spends the current refresh token `count + 1` times and stores the last new pair as the current token container. Every new pair has
    /// a refresh token that was never used. A refresh or backup restore in flight is awaited first; a forced refresh requested while the
    /// mint runs joins it and returns the new current pair.
    /// - Parameter count: How many pairs to return, at least 1.
    /// - Returns: `count` new token pairs, none of them stored.
    /// - Throws: `OAuthClientError.missingTokenContainer` when there is no current token container; `OAuthClientError.internalError` when
    ///   `count` is below 1, or when the server returned another number of pairs, after storing the last one as the current one;
    ///   `TokenBackupError.sessionChanged`, storing nothing, when while minting this client signed out, adopted or
    ///   activated a token container, or the stored current token container no longer has the spent refresh token; the error of the first
    ///   refresh call when it fails, storing nothing; `TokenForkError.incomplete` when a later refresh call fails, after storing the last
    ///   pair minted as the current one; otherwise the storage error.
    func mintSessions(count: Int) async throws -> [TokenContainer]
}

public extension OAuthClient {
    /// Convenience overload defaulting the refresh trigger to `.client` (most refreshes are
    /// client-initiated); callers with a more specific origin pass `trigger` explicitly.
    func getTokens(policy: AuthTokensCachePolicy) async throws -> TokenContainer {
        try await getTokens(policy: policy, trigger: .client)
    }
}

/// What initiated a token refresh. Recorded on the AuthV2 refresh wide event as `refresh_trigger`
/// so the refresh SLO can be segmented by origin. Raw values match the schema enum.
public enum TokenRefreshTrigger: String, Codable {
    /// A refresh driven by a backend interaction, such as an API 401/retry path. The token may also be locally expired.
    case backend
    /// A client-initiated refresh: proactive, lazy expiry refresh, or an explicit force refresh.
    case client
    /// The refresh probe performed before `.createIfNeeded` falls back to creating a new account.
    case createIfNeeded = "create_if_needed"
    /// The forced refresh performed as part of adopting an externally-provided token container.
    case tokenAdoption = "token_adoption"
}

public enum OAuthClientRefreshEvent {
    case tokenRefreshStarted(refreshID: String, trigger: TokenRefreshTrigger)
    case tokenRefreshRefreshingAccessToken(refreshID: String)
    case tokenRefreshRefreshedAccessToken(refreshID: String)
    case tokenRefreshFetchingJWKS(refreshID: String)
    case tokenRefreshFetchedJWKS(refreshID: String)
    case tokenRefreshVerifyingAccessToken(refreshID: String)
    case tokenRefreshVerifyingRefreshToken(refreshID: String)
    case tokenRefreshSavingTokens(refreshID: String)
    case tokenRefreshSucceeded(refreshID: String)
    case tokenRefreshFailed(refreshID: String, error: Error)
}

/// The backup token renewal events `DefaultOAuthClient` reports.
public enum OAuthClientBackupEvent {
    /// A new backup token container was stored after a refresh.
    case backupRenewed
    /// Minting or storing a new backup token container failed with the associated error.
    case backupRenewalFailed(Error)
}

/// The session minting events `DefaultOAuthClient` reports.
public enum OAuthClientMintEvent {
    /// `mintSessions(count:)` returned `count` new pairs after `duration` seconds.
    case minted(count: Int, duration: TimeInterval)
    /// `mintSessions(count:)` failed with `error`.
    /// - Parameters:
    ///   - mintedBeforeFailure: How many pairs the server returned before the failure, the new current pair included.
    ///   - requested: The `count` passed to `mintSessions(count:)`.
    case failed(mintedBeforeFailure: Int, requested: Int, error: Error)
}

final public actor DefaultOAuthClient: @preconcurrency OAuthClient {

    private struct Constants {
        /// https://app.asana.com/0/1205784033024509/1207979495854201/f
        static let clientID = "f4311287-0121-40e6-8bbd-85c36daf1837"
        static let redirectURI = "com.duckduckgo:/authcb"
        static let availableScopes = [ "privacypro" ]

        /// The seconds before the expiry date when we consider a token effectively expired
        static let tokenExpiryBufferInterval: TimeInterval = .seconds(45)
    }

    private let authService: any OAuthService
    private var tokenStorage: any AuthTokenStoring
    private var migrationOngoingTask: Task<Void, Error>?
    private var refreshOngoingTask: Task<TokenContainer, Error>?
    private var backupRestoreOngoingTask: Task<TokenContainer, Error>?
    private var backupRenewalTask: Task<Void, Never>?
    private let sessionGeneration = SessionGeneration()
    private let refreshEventMapping: EventMapping<OAuthClientRefreshEvent>?
    private let backupEventMapping: EventMapping<OAuthClientBackupEvent>?
    private let mintEventMapping: EventMapping<OAuthClientMintEvent>?
    private let sessionDidChange: (@Sendable (TokenContainer?) -> Void)?
    private let tokenRefresher: any TokenRefreshing
    private let backupStore: TokenBackupStore?

    /// Creates a client that refreshes and decodes tokens through a `DefaultTokenRefresher` backed by `authService`.
    /// - Parameters:
    ///   - tokensStorage: Where the current token container is read from and saved to.
    ///   - authService: The auth API client.
    ///   - refreshEventMapping: Receives the token refresh step events.
    ///   - backupStorage: Where the backup token container, an independent pair forked from the current one, is kept.
    ///     When non-nil, a refresh also mints a new backup when there is none, or the stored one is expired, belongs to another account
    ///     or was issued more than 14 days ago; `logout()` deletes it and `removeLocalAccount()` keeps it. When nil, no backup is created.
    ///   - backupUserDefaults: Where the cut-off recorded at the last `logout()` is kept. Only used with `backupStorage`.
    ///   - backupEventMapping: Receives the backup renewal events. Only used with `backupStorage`.
    ///   - mintEventMapping: Receives the `mintSessions(count:)` events.
    ///   - sessionDidChange: Called with the new current token container after this client stores one in a new session, by adopting,
    ///     activating, creating an account or storing it directly, and with nil after it removes it by storing nil or by `logout()`.
    ///     Not called for refreshes, backup renewals or backup restores.
    public init(tokensStorage: any AuthTokenStoring,
                authService: OAuthService,
                refreshEventMapping: EventMapping<OAuthClientRefreshEvent>?,
                backupStorage: (any AuthTokenStoring)? = nil,
                backupUserDefaults: UserDefaults = .standard,
                backupEventMapping: EventMapping<OAuthClientBackupEvent>? = nil,
                mintEventMapping: EventMapping<OAuthClientMintEvent>? = nil,
                sessionDidChange: (@Sendable (TokenContainer?) -> Void)? = nil) {
        self.init(tokensStorage: tokensStorage,
                  authService: authService,
                  refreshEventMapping: refreshEventMapping,
                  tokenRefresher: DefaultTokenRefresher(authService: authService,
                                                        clientID: Constants.clientID,
                                                        refreshEventMapping: refreshEventMapping),
                  backupStorage: backupStorage,
                  backupUserDefaults: backupUserDefaults,
                  backupEventMapping: backupEventMapping,
                  mintEventMapping: mintEventMapping,
                  sessionDidChange: sessionDidChange)
    }

    /// Creates a client that refreshes and decodes tokens through `tokenRefresher`.
    /// - Parameters:
    ///   - tokensStorage: Where the current token container is read from and saved to.
    ///   - authService: The auth API client, used for every request other than refreshing and decoding.
    ///   - refreshEventMapping: Receives the refresh events the client reports itself: started, saving, succeeded and failed.
    ///   - tokenRefresher: Performs refreshes and decoding, and reports their steps.
    ///   - backupStorage: Where the backup token container, an independent pair forked from the current one, is kept.
    ///     When non-nil, a refresh also mints a new backup when there is none, or the stored one is expired, belongs to another account
    ///     or was issued more than 14 days ago; `logout()` deletes it and `removeLocalAccount()` keeps it. When nil, no backup is created.
    ///   - backupUserDefaults: Where the cut-off recorded at the last `logout()` is kept. Only used with `backupStorage`.
    ///   - backupEventMapping: Receives the backup renewal events. Only used with `backupStorage`.
    ///   - mintEventMapping: Receives the `mintSessions(count:)` events.
    ///   - sessionDidChange: Called with the new current token container after this client stores one in a new session, by adopting,
    ///     activating, creating an account or storing it directly, and with nil after it removes it by storing nil or by `logout()`.
    ///     Not called for refreshes, backup renewals or backup restores.
    init(tokensStorage: any AuthTokenStoring,
         authService: OAuthService,
         refreshEventMapping: EventMapping<OAuthClientRefreshEvent>?,
         tokenRefresher: any TokenRefreshing,
         backupStorage: (any AuthTokenStoring)? = nil,
         backupUserDefaults: UserDefaults = .standard,
         backupEventMapping: EventMapping<OAuthClientBackupEvent>? = nil,
         mintEventMapping: EventMapping<OAuthClientMintEvent>? = nil,
         sessionDidChange: (@Sendable (TokenContainer?) -> Void)? = nil) {
        self.tokenStorage = tokensStorage
        self.authService = authService
        self.refreshEventMapping = refreshEventMapping
        self.backupEventMapping = backupEventMapping
        self.mintEventMapping = mintEventMapping
        self.sessionDidChange = sessionDidChange
        self.tokenRefresher = tokenRefresher
        self.backupStore = backupStorage.map { TokenBackupStore(storage: $0, userDefaults: backupUserDefaults) }
    }

    // MARK: - Internal

    @discardableResult
    func getTokens(authCode: String, codeVerifier: String) async throws -> TokenContainer {
        Logger.OAuthClient.log("Exchanging the authorization code for tokens")
        let getTokensResponse = try await authService.getAccessToken(clientID: Constants.clientID,
                                                             codeVerifier: codeVerifier,
                                                             code: authCode,
                                                             redirectURI: Constants.redirectURI)
        return try await decode(accessToken: getTokensResponse.accessToken, refreshToken: getTokensResponse.refreshToken)
    }

    func getVerificationCodes() async throws -> (codeVerifier: String, codeChallenge: String) {
        Logger.OAuthClient.log("Generating verification codes")
        let codeVerifier = try OAuthCodesGenerator.generateCodeVerifier()
        guard let codeChallenge = OAuthCodesGenerator.codeChallenge(codeVerifier: codeVerifier) else {
            Logger.OAuthClient.error("Failed to generate the code challenge")
            throw OAuthClientError.internalError("Failed to generate code challenge")
        }
        return (codeVerifier, codeChallenge)
    }

    public func decode(accessToken: String, refreshToken: String, refreshID: String? = nil) async throws -> TokenContainer {
        try await tokenRefresher.decode(accessToken: accessToken, refreshToken: refreshToken, refreshID: refreshID)
    }

    // MARK: - Public

    public var isUserAuthenticated: Bool {
        let tokenContainer = try? tokenStorage.getTokenContainer()
        return tokenContainer != nil
    }

    public func currentTokenContainer() throws -> TokenContainer? {
        try tokenStorage.getTokenContainer()
    }

    public func setCurrentTokenContainer(_ tokenContainer: TokenContainer?) throws {
        try replaceSession(with: tokenContainer)
    }

    public func getTokens(policy: AuthTokensCachePolicy, trigger: TokenRefreshTrigger) async throws -> TokenContainer {
        switch policy {
        case .local:
            try await reconcileTokenStorage()
            let localTokenContainer = try tokenStorage.getTokenContainer()
            guard let localTokenContainer else {
                Logger.OAuthClient.log("Current token not found")
                throw OAuthClientError.missingTokenContainer
            }
            Logger.OAuthClient.log("Current token found, access token expiry: \(localTokenContainer.decodedAccessToken.exp.value, privacy: .public)")
            return localTokenContainer

        case .localValid:
            try await reconcileTokenStorage()
            let localTokenContainer = try tokenStorage.getTokenContainer()
            guard let localTokenContainer else {
                Logger.OAuthClient.log("Current token not found")
                throw OAuthClientError.missingTokenContainer
            }
            let tokenExpiryDate = localTokenContainer.decodedAccessToken.exp.value
            Logger.OAuthClient.log("Current token found, access token expiry: \(tokenExpiryDate, privacy: .public)")

            // If the token expires in less than `Constants.tokenExpiryBufferInterval` minutes we treat it as already expired
            let expirationInterval = tokenExpiryDate.timeIntervalSinceNow
            let expiresSoon = expirationInterval < Constants.tokenExpiryBufferInterval
            if localTokenContainer.decodedAccessToken.isExpired() || expiresSoon {
                Logger.OAuthClient.log("Access token expired or about to expire, refreshing it")
                return try await getTokens(policy: .localForceRefresh, trigger: trigger)
            } else {
                return localTokenContainer
            }

        case .localForceRefresh:
            if let task = refreshOngoingTask {
                Logger.OAuthClient.log("Awaiting result from existing token refresh operation")
                return try await task.value
            }

            try await reconcileTokenStorage()
            if let task = refreshOngoingTask {
                Logger.OAuthClient.log("Awaiting result from existing token refresh operation")
                return try await task.value
            }

            let refreshID = UUID().uuidString
            refreshEventMapping?.fire(.tokenRefreshStarted(refreshID: refreshID, trigger: trigger))

            let localTokenContainer: TokenContainer?
            do {
                localTokenContainer = try tokenStorage.getTokenContainer()
            } catch {
                Logger.OAuthClient.error("Failed to read the current token before refreshing it: \(String(describing: error), privacy: .public)")
                refreshEventMapping?.fire(.tokenRefreshFailed(refreshID: refreshID, error: error))
                throw error
            }

            guard let localTokenContainer else {
                Logger.OAuthClient.log("Current token not found")
                let error = OAuthClientError.missingTokenContainer
                refreshEventMapping?.fire(.tokenRefreshFailed(refreshID: refreshID, error: error))
                throw error
            }

            let task = Task {
                defer {
                    self.refreshOngoingTask = nil
                }

                Logger.OAuthClient.log("Starting token refresh, trigger: \(trigger.rawValue, privacy: .public)")

                do {
                    let refreshedTokens = try await tokenRefresher.refresh(localTokenContainer, refreshID: refreshID)

                    refreshEventMapping?.fire(.tokenRefreshSavingTokens(refreshID: refreshID))
                    try saveRefreshedTokens(refreshedTokens)

                    refreshEventMapping?.fire(.tokenRefreshSucceeded(refreshID: refreshID))

                    renewBackupIfNeeded(spending: localTokenContainer)
                    return refreshedTokens
                } catch {
                    refreshEventMapping?.fire(.tokenRefreshFailed(refreshID: refreshID, error: error))
                    throw error
                }
            }

            refreshOngoingTask = task
            return try await task.value

        case .createIfNeeded:
            // A keychain read failure must surface as an error, not as a missing token that triggers account creation.
            // Trigger the read here to ensure that the keychain is accessible before proceeding with the creation.
            try await reconcileTokenStorage()
            _ = try tokenStorage.getTokenContainer()

            do {
                return try await getTokens(policy: .localValid, trigger: .createIfNeeded)
            } catch {
                Logger.OAuthClient.log("No valid current token, creating a new account: \(String(describing: error), privacy: .public)")
                do {
                    let tokenContainer = try await createAccount()
                    try replaceSession(with: tokenContainer)
                    return tokenContainer
                } catch {
                    Logger.OAuthClient.error("Failed to create account: \(String(describing: error), privacy: .public)")
                    throw error
                }
            }
        }
    }

    public func adopt(tokenContainer: TokenContainer) async throws {
        Logger.OAuthClient.log("Adopting token container")
        try await reconcileTokenStorage()
        try replaceSession(with: tokenContainer)
    }

    /// Calls `reconcile()` on a `TokenStorageReconciling` token storage once no refresh or backup restore is in flight.
    /// - Throws: The storage error `reconcile()` throws.
    private func reconcileTokenStorage() async throws {
        guard let reconcilingStorage = tokenStorage as? any TokenStorageReconciling else {
            return
        }
        await waitForRefreshAndRestore()
        try reconcilingStorage.reconcile()
    }

    /// Returns once no refresh or backup restore is in flight, ignoring their results.
    private func waitForRefreshAndRestore() async {
        while true {
            if let task = refreshOngoingTask {
                _ = try? await task.value
            } else if let task = backupRestoreOngoingTask {
                _ = try? await task.value
            } else {
                break
            }
        }
    }

    // MARK: Session minting

    public func mintSessions(count: Int) async throws -> [TokenContainer] {
        let progress = MintProgress()
        do {
            guard count > 0 else {
                throw OAuthClientError.internalError("Cannot mint \(count) sessions")
            }
            repeat {
                await waitForRefreshAndRestore()
                try await reconcileTokenStorage()
            } while refreshOngoingTask != nil || backupRestoreOngoingTask != nil

            guard let current = try tokenStorage.getTokenContainer() else {
                Logger.OAuthClient.log("Current token not found, cannot mint sessions")
                throw OAuthClientError.missingTokenContainer
            }
            let generationBeforeMint = sessionGeneration.current
            let start = Date()
            Logger.OAuthClient.log("Minting \(count, privacy: .public) sessions")

            let task = Task {
                defer {
                    self.refreshOngoingTask = nil
                }
                return try await performMint(spending: current, count: count, generationBeforeMint: generationBeforeMint, progress: progress)
            }
            refreshOngoingTask = task
            do {
                _ = try await task.value
            } catch {
                throw progress.callerError ?? error
            }
            if let callerError = progress.callerError {
                throw callerError
            }

            mintEventMapping?.fire(.minted(count: count, duration: Date().timeIntervalSince(start)))
            return progress.sessions
        } catch {
            Logger.OAuthClient.error("Failed to mint sessions: \(String(describing: error), privacy: .public)")
            mintEventMapping?.fire(.failed(mintedBeforeFailure: progress.mintedCount, requested: count, error: error))
            throw error
        }
    }

    /// Forks `current` into `count + 1` pairs, stores the last one as the current token container and puts the others in `progress`.
    /// The returned container and errors are those a refresh would give: the error `mintSessions(count:)` throws instead, when it differs,
    /// is put in `progress`.
    /// - Parameters:
    ///   - current: The current token container the mint spends.
    ///   - count: How many pairs to put in `progress`.
    ///   - generationBeforeMint: The session generation when `current` was read.
    ///   - progress: Receives the number of pairs the server returned, the pairs to return and the error for the `mintSessions(count:)` caller.
    /// - Returns: The new current token container. When the session changed during the fork, the stored current token container.
    /// - Throws: The error of the first refresh call when no pair was minted; `OAuthClientError.missingTokenContainer` when the session
    ///   changed during the fork and no current token container is stored; otherwise the storage error.
    private func performMint(spending current: TokenContainer,
                             count: Int,
                             generationBeforeMint: Int,
                             progress: MintProgress) async throws -> TokenContainer {
        let minted: [TokenContainer]
        let forkError: TokenForkError?
        do {
            minted = try await tokenRefresher.fork(current, count: count + 1, refreshID: nil)
            forkError = nil
        } catch {
            guard case .incomplete(let mintedBeforeFailure, let underlying) = error else {
                throw error
            }
            guard !mintedBeforeFailure.isEmpty else {
                throw underlying
            }
            Logger.OAuthClient.error("Session mint incomplete, keeping the last minted pair as current: \(String(describing: underlying), privacy: .public)")
            minted = mintedBeforeFailure
            forkError = error
        }
        progress.mintedCount = minted.count
        guard let newCurrent = minted.last else {
            throw OAuthClientError.internalError("Fork returned no token pairs")
        }
        guard isMintSessionUnchanged(spent: current, generationBeforeMint: generationBeforeMint) else {
            Logger.OAuthClient.log("The session changed while minting sessions, discarding the minted tokens")
            progress.callerError = TokenBackupError.sessionChanged
            guard let stored = try tokenStorage.getTokenContainer() else {
                throw OAuthClientError.missingTokenContainer
            }
            return stored
        }
        try saveRefreshedTokens(newCurrent)
        if let forkError {
            progress.callerError = forkError
        } else if minted.count != count + 1 {
            progress.callerError = OAuthClientError.internalError("Fork returned \(minted.count) token pairs instead of \(count + 1)")
        } else {
            progress.sessions = Array(minted.dropLast())
            renewBackupIfNeeded(spending: current)
        }
        return newCurrent
    }

    /// Whether the session generation is still `generationBeforeMint` and the stored current token container can be read and has `spent`'s
    /// refresh token.
    private func isMintSessionUnchanged(spent: TokenContainer, generationBeforeMint: Int) -> Bool {
        sessionGeneration.current == generationBeforeMint && (try? tokenStorage.getTokenContainer())?.refreshToken == spent.refreshToken
    }

    // MARK: Backup

    /// Stores `tokenContainer` as the current token container in a new session: the session generation moves on, so a backup restore or
    /// renewal in progress is discarded, a backup of another account than `tokenContainer` is deleted, and `sessionDidChange` is called.
    /// - Parameter tokenContainer: The new current token container, or nil to remove it.
    /// - Throws: The storage error when saving fails. The session generation moves on even then.
    private func replaceSession(with tokenContainer: TokenContainer?) throws {
        sessionGeneration.increment()
        try tokenStorage.saveTokenContainer(tokenContainer)
        if let tokenContainer {
            backupStore?.removeIfForAnotherAccount(than: tokenContainer)
        }
        sessionDidChange?(tokenContainer)
    }

    /// Stores the refreshed token container as the current one.
    /// - Parameter refreshedTokens: The new current token container.
    /// - Throws: The storage error when saving fails.
    private func saveRefreshedTokens(_ refreshedTokens: TokenContainer) throws {
        do {
            try tokenStorage.saveTokenContainer(refreshedTokens)
        } catch {
            Logger.OAuthClient.error("Failed to save the refreshed tokens: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Starts minting a new backup in the background when the backup needs renewal and no renewal is running.
    /// The renewal spends `source`'s refresh token a second time, without reporting its steps on the refresh event mapping.
    /// The new backup is stored only if, when the call returns, the session generation is unchanged and the stored current token
    /// container belongs to the backup's account. The outcome is reported on the backup event mapping, except for a renewal
    /// discarded because the session changed. A failure is logged, and a later refresh tries again.
    /// - Parameter source: The token container the current refresh spent.
    private func renewBackupIfNeeded(spending source: TokenContainer) {
        guard let backupStore, backupRenewalTask == nil, backupStore.needsRenewal(for: source) else { return }
        let generationBeforeRenewal = sessionGeneration.current
        Logger.OAuthClient.log("Renewing the backup token")
        backupRenewalTask = Task {
            defer { self.backupRenewalTask = nil }
            do {
                let backup = try await tokenRefresher.refresh(source, refreshID: nil)
                let current = try? tokenStorage.getTokenContainer()
                guard sessionGeneration.current == generationBeforeRenewal,
                      current?.decodedAccessToken.externalID == backup.decodedAccessToken.externalID else {
                    Logger.OAuthClient.log("The session changed while renewing the backup token, discarding it")
                    return
                }
                try backupStore.save(backup)
                backupEventMapping?.fire(.backupRenewed)
            } catch {
                Logger.OAuthClient.error("Failed to renew the backup token: \(String(describing: error), privacy: .public)")
                backupEventMapping?.fire(.backupRenewalFailed(error))
            }
        }
    }

    /// Waits for the background backup renewal, if one is running.
    func waitForBackupRenewal() async {
        await backupRenewalTask?.value
    }

    public func restoreFromBackup(expectedExternalID: String?) async throws -> TokenContainer {
        if let task = backupRestoreOngoingTask {
            Logger.OAuthClient.log("Awaiting result from existing backup restore operation")
            return try await task.value
        }
        let task = Task {
            defer {
                self.backupRestoreOngoingTask = nil
            }
            return try await performRestoreFromBackup(expectedExternalID: expectedExternalID)
        }
        backupRestoreOngoingTask = task
        return try await task.value
    }

    /// Validates the backup, forks it into a new current pair and a new backup, and stores both, current pair first.
    /// - Parameter expectedExternalID: The account the backup must belong to, or nil for any account.
    /// - Returns: The new current token container. If the second fork call fails, the pair from the first call is stored as the
    ///   current one and the spent backup is deleted.
    /// - Throws: As `restoreFromBackup(expectedExternalID:)`.
    private func performRestoreFromBackup(expectedExternalID: String?) async throws -> TokenContainer {
        guard let backupStore else { throw TokenBackupError.unavailable }
        let backup = try backupStore.usableBackup(expectedExternalID: expectedExternalID)
        let generationBeforeRestore = sessionGeneration.current
        let currentBeforeRestore = try tokenStorage.getTokenContainer()
        Logger.OAuthClient.log("Restoring tokens from the backup")

        do {
            let minted = try await tokenRefresher.fork(backup, count: 2, refreshID: nil)
            guard minted.count == 2, let newBackup = minted.first, let primary = minted.last else {
                throw OAuthClientError.internalError("Fork returned \(minted.count) token pairs instead of 2")
            }
            try ensureSessionUnchanged(backup: backup,
                                       generationBeforeRestore: generationBeforeRestore,
                                       currentBeforeRestore: currentBeforeRestore,
                                       backupStore: backupStore)
            try tokenStorage.saveTokenContainer(primary)
            try? backupStore.save(newBackup)
            return primary
        } catch TokenForkError.incomplete(let minted, let underlying) {
            if let primary = minted.last {
                Logger.OAuthClient.error("Backup restore fork incomplete, keeping the minted pair as current: \(String(describing: underlying), privacy: .public)")
                try ensureSessionUnchanged(backup: backup,
                                           generationBeforeRestore: generationBeforeRestore,
                                           currentBeforeRestore: currentBeforeRestore,
                                           backupStore: backupStore)
                try tokenStorage.saveTokenContainer(primary)
                backupStore.remove()
                return primary
            }
            switch underlying {
            case OAuthClientError.invalidTokenRequest, OAuthClientError.unknownAccount:
                Logger.OAuthClient.error("Backup token rejected by the server, deleting it: \(String(describing: underlying), privacy: .public)")
                backupStore.remove()
            default:
                break
            }
            throw underlying
        }
    }

    /// Checks that the session is still the one a backup restore started from. When it isn't, the restore is discarded, and `backup`,
    /// whose refresh token the fork already spent, is deleted if it is still the stored backup.
    /// - Parameters:
    ///   - backup: The backup the restore forked.
    ///   - generationBeforeRestore: The session generation when the restore started.
    ///   - currentBeforeRestore: The current token container when the restore started, or nil if none was stored.
    ///   - backupStore: The store holding the backup.
    /// - Throws: `TokenBackupError.sessionChanged` when the session generation changed, the backup is no longer stored, the current token
    ///   container can't be read, or a current token container other than `currentBeforeRestore` is stored. A current token container that was
    ///   deleted without changing the session generation, by another process, passes.
    private func ensureSessionUnchanged(backup: TokenContainer,
                                        generationBeforeRestore: Int,
                                        currentBeforeRestore: TokenContainer?,
                                        backupStore: TokenBackupStore) throws {
        do {
            try checkSessionUnchanged(backup: backup,
                                      generationBeforeRestore: generationBeforeRestore,
                                      currentBeforeRestore: currentBeforeRestore,
                                      backupStore: backupStore)
        } catch {
            if backupStore.isStored(backup) {
                Logger.OAuthClient.log("Deleting the backup token spent by the discarded restore")
                backupStore.remove()
            }
            throw error
        }
    }

    /// Throws `TokenBackupError.sessionChanged` in the cases listed on `ensureSessionUnchanged`.
    private func checkSessionUnchanged(backup: TokenContainer,
                                       generationBeforeRestore: Int,
                                       currentBeforeRestore: TokenContainer?,
                                       backupStore: TokenBackupStore) throws {
        guard sessionGeneration.current == generationBeforeRestore, backupStore.isStored(backup) else {
            Logger.OAuthClient.log("The session was ended or replaced during the backup restore, discarding the restored tokens")
            throw TokenBackupError.sessionChanged
        }
        let current: TokenContainer?
        do {
            current = try tokenStorage.getTokenContainer()
        } catch {
            Logger.OAuthClient.error("Failed to read the current token after the backup restore, discarding the restored tokens: \(String(describing: error), privacy: .public)")
            throw TokenBackupError.sessionChanged
        }
        if let current, current.refreshToken != currentBeforeRestore?.refreshToken {
            Logger.OAuthClient.log("Another current token was stored during the backup restore, discarding the restored tokens")
            throw TokenBackupError.sessionChanged
        }
    }

    // MARK: Create

    /// Create an accounts, stores all tokens and returns them
    func createAccount() async throws -> TokenContainer {
        Logger.OAuthClient.log("Creating new account")
        let (codeVerifier, codeChallenge) = try await getVerificationCodes()
        let authSessionID = try await authService.authorize(codeChallenge: codeChallenge)
        let authCode = try await authService.createAccount(authSessionID: authSessionID)
        let tokenContainer = try await getTokens(authCode: authCode, codeVerifier: codeVerifier)
        Logger.OAuthClient.log("New account created successfully")
        return tokenContainer
    }

    public func activate(withPlatformSignature signature: String) async throws -> TokenContainer {
        Logger.OAuthClient.log("Activating with platform signature")
        let (codeVerifier, codeChallenge) = try await getVerificationCodes()
        let authSessionID = try await authService.authorize(codeChallenge: codeChallenge)
        let authCode = try await authService.login(withSignature: signature, authSessionID: authSessionID)
        let tokenContainer = try await getTokens(authCode: authCode, codeVerifier: codeVerifier)
        try replaceSession(with: tokenContainer)
        Logger.OAuthClient.log("Activation completed")
        return tokenContainer
    }

    // MARK: Logout

    /// Records the sign-out cut-off and deletes the backup token container, if any, then removes the current one and asks the server
    /// to invalidate the current access token. The server request is not awaited and its result is ignored. Once the current token
    /// container is removed, `sessionDidChange` is called with nil.
    /// - Throws: The storage error when the current token container can't be read or removed. The cut-off is recorded and the backup
    ///   deleted even then.
    public func logout() async throws {
        Logger.OAuthClient.log("Logging out")
        sessionGeneration.increment()
        let current: TokenContainer?
        var currentReadError: Error?
        do {
            current = try tokenStorage.getTokenContainer()
        } catch {
            current = nil
            currentReadError = error
        }
        backupStore?.recordSignOut(current: current, currentReadFailed: currentReadError != nil)
        backupStore?.remove()
        if let currentReadError {
            throw currentReadError
        }
        try removeLocalAccount()
        sessionDidChange?(nil)

        if let existingToken = current?.accessToken {
            Task { // Not waiting for an answer
                Logger.OAuthClient.log("Invalidating the V2 token")
                do {
                    try await authService.logout(accessToken: existingToken)
                } catch {
                    Logger.OAuthClient.error("Failed to invalidate the V2 token: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    /// Removes the current token container. A backup token container, if any, is kept.
    public func removeLocalAccount() throws {
        Logger.OAuthClient.log("Removing the current token")
        try tokenStorage.saveTokenContainer(nil)
    }
}

/// What a session mint produced so far. Only used on the `DefaultOAuthClient` actor.
private final class MintProgress: @unchecked Sendable {
    /// How many pairs the server returned.
    var mintedCount = 0
    /// The pairs `mintSessions(count:)` returns.
    var sessions: [TokenContainer] = []
    /// The error `mintSessions(count:)` throws instead of the mint task's result or error.
    var callerError: Error?
}

/// A counter of the changes that end or replace a session: sign-out, adoption, activation, account creation and storing a token directly.
/// It can be read and incremented from any thread.
private final class SessionGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    /// The current generation.
    var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    /// Moves to the next generation.
    func increment() {
        lock.lock()
        defer { lock.unlock() }
        value += 1
    }
}
