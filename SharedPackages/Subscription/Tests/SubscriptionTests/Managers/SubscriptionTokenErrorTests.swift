//
//  SubscriptionTokenErrorTests.swift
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

import XCTest
import Common
import JWTKit
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking
@_spi(Testing) import WideEvent

/// Checks which `SubscriptionTokenError` each way of failing to get a token throws, with a real `DefaultOAuthClient`
/// wired as in the apps and the backup token feature read live, so tests can turn it on and off while the manager runs.
final class SubscriptionTokenErrorTests: XCTestCase {

    private var isBackupEnabled = false
    private var oAuthService: MockOAuthService!
    private var primaryStorage: ReadFailingTokenStorage!
    private var backupStorage: MockTokenStorage!
    private var refresher: DefaultTokenRefresher!
    private var appStoreRestoreFlow: AppStoreRestoreFlowMock!
    private var oAuthClient: DefaultOAuthClient!
    private var subscriptionManager: DefaultSubscriptionManager!
    private var userDefaults: UserDefaults!

    private let storedBackup = OAuthTokensFactory.makeTokenContainer(accessToken: "backupA", refreshToken: "backupR")
    private let rejectedRefresh = OAuthTokensFactory.makeAuthAPIError(.invalidTokenRequest, tokenStatus: .reused)

    override func setUp() {
        super.setUp()
        oAuthService = MockOAuthService()
        oAuthService.getJWTSignersResponse = .success(JWTSigners())
        oAuthService.refreshAccessTokenResponse = .failure(URLError(.notConnectedToInternet))
        primaryStorage = ReadFailingTokenStorage()
        backupStorage = MockTokenStorage()
        appStoreRestoreFlow = AppStoreRestoreFlowMock()
        appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = NSError(domain: "AppStore", code: 1)
        refresher = DefaultTokenRefresher(authService: oAuthService, clientID: "c", refreshEventMapping: nil)

        userDefaults = UserDefaults(suiteName: "SubscriptionTokenErrorTests.\(UUID().uuidString)")!
        isBackupEnabled = false
        oAuthClient = DefaultOAuthClient(tokensStorage: primaryStorage,
                                         authService: oAuthService,
                                         refreshEventMapping: nil,
                                         tokenRefresher: refresher,
                                         backupStorage: backupStorage,
                                         isBackupEnabled: { [weak self] in self?.isBackupEnabled ?? false },
                                         backupUserDefaults: userDefaults,
                                         backupEventMapping: nil)
        let wideEvent = WideEventMock()
        let subscriptionEndpointService = SubscriptionEndpointServiceMock()
        subscriptionEndpointService.getSubscriptionResult = .failure(.noData)
        subscriptionManager = DefaultSubscriptionManager(
            storePurchaseManager: StorePurchaseManagerMock(),
            oAuthClient: oAuthClient,
            userDefaults: userDefaults,
            subscriptionEndpointService: subscriptionEndpointService,
            subscriptionCachingService: SubscriptionCachingServiceMock(),
            subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore),
            process: .browser,
            pixelHandler: MockPixelHandler(),
            wideEvent: wideEvent,
            isAuthV2WideEventEnabled: { true },
            authV2TokenRefreshInstrumentation: DefaultAuthV2TokenRefreshInstrumentation(wideEvent: wideEvent, isFeatureEnabled: { true })
        )
        let backupRecovery = BackupTokenRecovery(oAuthClient: oAuthClient, pixelHandler: MockPixelHandler())
        let appStoreRecovery = AppStoreTokenRecovery(purchasePlatform: .appStore, restoreFlow: appStoreRestoreFlow)
        subscriptionManager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [backupRecovery, appStoreRecovery],
                                                                                missingTokenStrategies: [backupRecovery])
    }

    override func tearDown() {
        oAuthService = nil
        primaryStorage = nil
        backupStorage = nil
        refresher = nil
        appStoreRestoreFlow = nil
        oAuthClient = nil
        subscriptionManager = nil
        userDefaults = nil
        super.tearDown()
    }

    // MARK: - Each failure

    func testTokenMissing_andNothingToRestore_throwsNoTokenAvailable() async {
        isBackupEnabled = true

        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
    }

    func testStoredTokenUnreadable_throwsTokenTemporarilyUnavailable_andKeepsTheSession() async throws {
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        try signIn(with: stored)
        _ = try await subscriptionManager.getTokenContainer(policy: .localValid)
        let keychainError = NSError(domain: NSOSStatusErrorDomain, code: -25308)
        primaryStorage.readError = keychainError

        let error = await tokenError()

        XCTAssertEqual(error, .tokenTemporarilyUnavailable(underlying: keychainError))
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        primaryStorage.readError = nil
        XCTAssertEqual(try primaryStorage.getTokenContainer(), stored)
    }

    func testUnknownAccount_signsOut_andThrowsNoTokenAvailable() async throws {
        isBackupEnabled = true
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.refreshAccessTokenResponse = .failure(OAuthTokensFactory.makeAuthAPIError(.unknownAccount, tokenStatus: nil))

        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
        XCTAssertNil(try primaryStorage.getTokenContainer())
        XCTAssertNil(try backupStorage.getTokenContainer())
    }

    func testRefreshRejected_andRecoveryFails_signsOut_andThrowsNoTokenAvailable() async throws {
        isBackupEnabled = true
        appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = AppStoreRestoreFlowError.missingAccountOrTransactions
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.refreshAccessTokenResponse = .failure(rejectedRefresh)

        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertTrue(appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenCalled)
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
        XCTAssertNil(try primaryStorage.getTokenContainer())
    }

    func testRefreshRejected_andRecoveryFailsTemporarily_keepsTheSession_andThrowsTokenTemporarilyUnavailable() async throws {
        isBackupEnabled = true
        let expired = OAuthTokensFactory.makeExpiredTokenContainer()
        try signIn(with: expired)
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.refreshAccessTokenResponse = .failure(rejectedRefresh)
        appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = URLError(.notConnectedToInternet)

        let error = await tokenError()

        guard case .tokenTemporarilyUnavailable = error else {
            return XCTFail("Expected tokenTemporarilyUnavailable, got \(String(describing: error))")
        }
        XCTAssertTrue(appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenCalled)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), expired)
    }

    func testRefreshFailsOnTheNetwork_keepsTheSession_andThrowsTokenTemporarilyUnavailable() async throws {
        let expired = OAuthTokensFactory.makeExpiredTokenContainer()
        try signIn(with: expired)
        let networkError = URLError(.notConnectedToInternet)
        oAuthService.refreshAccessTokenResponse = .failure(networkError)

        let error = await tokenError()

        guard case .tokenTemporarilyUnavailable = error else {
            return XCTFail("Expected tokenTemporarilyUnavailable, got \(String(describing: error))")
        }
        XCTAssertNotNil(error?.underlyingError)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), expired)
        XCTAssertFalse(appStoreRestoreFlow.restoreSubscriptionAfterExpiredRefreshTokenCalled)
    }

    func testAccessTokenUsesTheSameErrors() async throws {
        do {
            _ = try await subscriptionManager.accessToken()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }

        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        do {
            _ = try await subscriptionManager.accessToken()
            XCTFail("Expected an error")
        } catch {
            guard case .tokenTemporarilyUnavailable = error else {
                return XCTFail("Expected tokenTemporarilyUnavailable, got \(error)")
            }
        }
    }

    // MARK: - Session changed during the recovery

    func testSessionChangedDuringRecovery_toSignedOut_throwsNoTokenAvailable() async throws {
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        oAuthService.refreshAccessTokenResponse = .failure(rejectedRefresh)
        useRecovery { [primaryStorage, userDefaults] in
            // The browser signed out meanwhile: it removes the token and clears the shared flag
            try? primaryStorage?.saveTokenContainer(nil)
            userDefaults?.set(false, forKey: "com.duckduckgo.subscription.isUserAuthenticated")
            return .sessionChanged
        }

        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
    }

    func testSessionChangedDuringRecovery_withTheSessionStillStored_throwsTokenTemporarilyUnavailable() async throws {
        let expired = OAuthTokensFactory.makeExpiredTokenContainer()
        try signIn(with: expired)
        oAuthService.refreshAccessTokenResponse = .failure(rejectedRefresh)
        useRecovery { .sessionChanged }

        let error = await tokenError()

        XCTAssertEqual(error, .tokenTemporarilyUnavailable(underlying: TokenBackupError.sessionChanged))
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    // MARK: - Backup token flag

    func testFlagOnFromTheStart_tokenMissing_restoresTheBackup() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)
        let restoredPrimary = try await stubBackupRestore()

        let result = try await subscriptionManager.getTokenContainer(policy: .localValid)

        XCTAssertEqual(result, restoredPrimary)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    func testFlagTurnedOffWhileABackupIsStored_tokenMissing_throwsNoTokenAvailable_andKeepsTheBackup() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)

        isBackupEnabled = false
        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertEqual(try backupStorage.getTokenContainer(), storedBackup)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
    }

    func testFlagOnOffOn_tokenMissing_restoresOnlyWhileOn() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)
        let firstRestore = try await stubBackupRestore()
        let first = try await subscriptionManager.getTokenContainer(policy: .localValid)
        XCTAssertEqual(first, firstRestore)

        isBackupEnabled = false
        try primaryStorage.saveTokenContainer(nil)
        let whileOff = await tokenError()
        XCTAssertEqual(whileOff, .noTokenAvailable)

        isBackupEnabled = true
        let secondRestore = try await stubBackupRestore()
        let second = try await subscriptionManager.getTokenContainer(policy: .localValid)
        XCTAssertEqual(second, secondRestore)
    }

    func testFlagOffOnOff_refreshFailsOnTheNetwork_throwsTokenTemporarilyUnavailableEachTime() async throws {
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())

        for isEnabled in [false, true, false] {
            isBackupEnabled = isEnabled
            let error = await tokenError()
            guard case .tokenTemporarilyUnavailable = error else {
                return XCTFail("Expected tokenTemporarilyUnavailable with the flag \(isEnabled ? "on" : "off"), got \(String(describing: error))")
            }
            XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        }
    }

    func testSignOutWhileOff_thenOn_throwsNoTokenAvailable_withoutRestoring() async throws {
        try signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.logoutError = nil
        await subscriptionManager.signOut(notifyUI: false, userInitiated: true)

        isBackupEnabled = true
        let error = await tokenError()

        XCTAssertEqual(error, .noTokenAvailable)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
        XCTAssertNil(try backupStorage.getTokenContainer())
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
    }

    // MARK: - Account

    func testAccount_whenSignedOut_throwsNoTokenAvailable() async {
        do {
            _ = try await subscriptionManager.account()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }
    }

    func testAccount_readsTheStoredToken_withoutRefreshingIt() async throws {
        let stored = OAuthTokensFactory.makeExpiredTokenContainer()
        try signIn(with: stored)

        let account = try await subscriptionManager.account()

        XCTAssertEqual(account, SubscriptionAccount(email: stored.decodedAccessToken.email,
                                                    externalID: stored.decodedAccessToken.externalID,
                                                    entitlements: stored.decodedAccessToken.subscriptionEntitlements))
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
    }

    func testAccount_whenTheStoredTokenIsUnreadable_throwsTokenTemporarilyUnavailable() async throws {
        try signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        let keychainError = NSError(domain: NSOSStatusErrorDomain, code: -25308)
        primaryStorage.readError = keychainError

        do {
            _ = try await subscriptionManager.account()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .tokenTemporarilyUnavailable(underlying: keychainError))
        }
    }

    func testAccount_flagOnFromTheStart_restoresAMissingTokenFromTheBackup() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)
        let restored = try await stubBackupRestore()

        let account = try await subscriptionManager.account()

        XCTAssertEqual(account.externalID, restored.decodedAccessToken.externalID)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    func testAccount_flagTurnedOffWhileABackupIsStored_throwsNoTokenAvailable() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)

        isBackupEnabled = false
        do {
            _ = try await subscriptionManager.account()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }
        XCTAssertEqual(try backupStorage.getTokenContainer(), storedBackup)
    }

    func testAccount_signOutWhileOff_thenOn_throwsNoTokenAvailable() async throws {
        try signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.logoutError = nil
        await subscriptionManager.signOut(notifyUI: false, userInitiated: true)

        isBackupEnabled = true
        do {
            _ = try await subscriptionManager.account()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
    }

    // MARK: - Entitlements

    func testEntitlements_withAnExpiredToken_refreshesItAndReturnsTheNewEntitlements() async throws {
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        let refreshed = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        await refresher.setTestingDecodedTokenContainers([refreshed])

        let entitlements = try await subscriptionManager.entitlements()

        XCTAssertEqual(entitlements, refreshed.decodedAccessToken.subscriptionEntitlements)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
    }

    func testEntitlements_whenTheRefreshFailsOnTheNetwork_throwsTokenTemporarilyUnavailable() async throws {
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())

        do {
            _ = try await subscriptionManager.entitlements()
            XCTFail("Expected an error")
        } catch {
            guard case .tokenTemporarilyUnavailable = error else {
                return XCTFail("Expected tokenTemporarilyUnavailable, got \(error)")
            }
        }
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    // MARK: - Refresh entitlements

    func testRefreshEntitlements_refreshesAValidToken_andPostsTheChangedEntitlements() async throws {
        try signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        _ = try await subscriptionManager.account()
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        let refreshed = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        await refresher.setTestingDecodedTokenContainers([refreshed])
        let recorder = SubscriptionUpdateRecorder(subscriptionManager)

        await subscriptionManager.refreshEntitlements()

        await recorder.settle()
        XCTAssertGreaterThanOrEqual(recorder.entitlementChanges, 1)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), refreshed)
    }

    func testRefreshEntitlements_whenTheRefreshFailsOnTheNetwork_keepsTheSession() async throws {
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        try signIn(with: stored)

        await subscriptionManager.refreshEntitlements()

        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), stored)
    }

    // MARK: - Session handoff

    func testSessionHandoff_whenSignedOut_throwsNoTokenAvailable() async {
        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .exportFailed(.noTokenAvailable))
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
    }

    func testSessionHandoff_holdsTheStoredToken_inTheFormatOlderTunnelsRead_thenBranches() async throws {
        let stored = OAuthTokensFactory.makeTokenContainer(accessToken: "storedA", refreshToken: "storedR")
        try signIn(with: stored)
        let branched = OAuthTokensFactory.makeTokenContainer(accessToken: "branchedA", refreshToken: "branchedR")
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        await refresher.setTestingDecodedTokenContainers([branched])

        let handoff = try await subscriptionManager.makeSessionHandoff()

        XCTAssertEqual(try TokenContainer(with: handoff.data as NSData), stored)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), branched)
    }

    func testSessionHandoff_withAnExpiredToken_handsOffARefreshedToken_thenBranches() async throws {
        try signIn(with: OAuthTokensFactory.makeExpiredTokenContainer())
        let refreshed = OAuthTokensFactory.makeTokenContainer(accessToken: "refreshedA", refreshToken: "refreshedR")
        let branched = OAuthTokensFactory.makeTokenContainer(accessToken: "branchedA", refreshToken: "branchedR")
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        await refresher.setTestingDecodedTokenContainers([refreshed, branched])

        let handoff = try await subscriptionManager.makeSessionHandoff()

        XCTAssertEqual(try TokenContainer(with: handoff.data as NSData), refreshed)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 2)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), branched)
    }

    func testSessionHandoff_whenTheBranchFailsOnTheNetwork_throwsBranchFailed_andKeepsTheSession() async throws {
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        try signIn(with: stored)

        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            guard case .branchFailed(.tokenTemporarilyUnavailable) = error else {
                return XCTFail("Expected branchFailed(tokenTemporarilyUnavailable), got \(error)")
            }
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), stored)
    }

    func testSessionHandoff_whenTheBranchIsRejected_andTheSessionIsRecovered_handsOffTheRecoveredSession_thenBranches() async throws {
        let stored = OAuthTokensFactory.makeTokenContainer(accessToken: "storedA", refreshToken: "storedR")
        try primaryStorage.saveTokenContainer(stored)
        let recovered = OAuthTokensFactory.makeTokenContainer(accessToken: "recoveredA", refreshToken: "recoveredR")
        let branched = OAuthTokensFactory.makeTokenContainer(accessToken: "branchedA", refreshToken: "branchedR")
        oAuthService.refreshAccessTokenResponses = [.failure(rejectedRefresh), .success(OAuthTokensFactory.makeValidOAuthTokenResponse())]
        await refresher.setTestingDecodedTokenContainers([branched])
        useRecovery { [primaryStorage] in
            try? primaryStorage?.saveTokenContainer(recovered)
            return .recovered
        }

        let handoff = try await subscriptionManager.makeSessionHandoff()

        let handedOff = try TokenContainer(with: handoff.data as NSData)
        XCTAssertEqual(handedOff, recovered)
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 2)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), branched)
        XCTAssertNotEqual(try primaryStorage.getTokenContainer()?.refreshToken, handedOff.refreshToken)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    func testSessionHandoff_whenTheBranchIsRejectedAgainAfterTheRecovery_throwsBranchFailed() async throws {
        try primaryStorage.saveTokenContainer(OAuthTokensFactory.makeTokenContainer(accessToken: "storedA", refreshToken: "storedR"))
        let recovered = OAuthTokensFactory.makeTokenContainer(accessToken: "recoveredA", refreshToken: "recoveredR")
        oAuthService.refreshAccessTokenResponse = .failure(rejectedRefresh)
        useRecovery { [primaryStorage] in
            try? primaryStorage?.saveTokenContainer(recovered)
            return .recovered
        }

        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .branchFailed(.tokenTemporarilyUnavailable(underlying: OAuthClientError.invalidTokenRequest(nil))))
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 2)
    }

    func testSessionHandoff_whenAnExpiredTokenFailsToRefreshOnTheNetwork_throwsExportFailed_andKeepsTheSession() async throws {
        let stored = OAuthTokensFactory.makeExpiredTokenContainer()
        try signIn(with: stored)

        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            guard case .exportFailed(.tokenTemporarilyUnavailable) = error else {
                return XCTFail("Expected exportFailed(tokenTemporarilyUnavailable), got \(error)")
            }
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), stored)
    }

    func testSessionHandoff_flagOnFromTheStart_handsOffTheTokenRestoredFromTheBackup() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)
        let restored = try await stubBackupRestore()

        let handoff = try await subscriptionManager.makeSessionHandoff()

        XCTAssertEqual(try TokenContainer(with: handoff.data as NSData), restored)
    }

    func testSessionHandoff_flagTurnedOffWhileABackupIsStored_throwsNoTokenAvailable() async throws {
        isBackupEnabled = true
        try backupStorage.saveTokenContainer(storedBackup)

        isBackupEnabled = false
        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .exportFailed(.noTokenAvailable))
        }
        XCTAssertEqual(try backupStorage.getTokenContainer(), storedBackup)
    }

    func testSessionHandoff_signOutWhileOff_thenOn_throwsNoTokenAvailable() async throws {
        try signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        oAuthService.logoutError = nil
        await subscriptionManager.signOut(notifyUI: false, userInitiated: true)

        isBackupEnabled = true
        do {
            _ = try await subscriptionManager.makeSessionHandoff()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .exportFailed(.noTokenAvailable))
        }
        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 0)
    }

    func testSessionHandoffData_fromAnOlderApp_isAccepted() throws {
        let tokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let data = try XCTUnwrap(tokenContainer.data) as Data

        let handoff = try XCTUnwrap(SubscriptionSessionHandoff(data: data))

        XCTAssertEqual(handoff.data, data)
    }

    func testSessionHandoffData_thatIsNotASession_isRejected() {
        XCTAssertNil(SubscriptionSessionHandoff(data: Data("not a session".utf8)))
    }

    func testAdoptSession_storesTheHandedOffToken_thenBranches() async throws {
        let handedOff = OAuthTokensFactory.makeTokenContainer(accessToken: "handedOffA", refreshToken: "handedOffR")
        let handoff = try XCTUnwrap(SubscriptionSessionHandoff(data: try XCTUnwrap(handedOff.data) as Data))
        let branched = OAuthTokensFactory.makeTokenContainer(accessToken: "branchedA", refreshToken: "branchedR")
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        await refresher.setTestingDecodedTokenContainers([branched])

        try await subscriptionManager.adoptSession(handoff)

        XCTAssertEqual(oAuthService.refreshAccessTokenCallCount, 1)
        XCTAssertEqual(try primaryStorage.getTokenContainer(), branched)
        XCTAssertTrue(subscriptionManager.isUserAuthenticated)
    }

    func testAdoptSession_whenTheBranchFailsOnTheNetwork_throws_andKeepsTheHandedOffToken() async throws {
        let handedOff = OAuthTokensFactory.makeValidTokenContainer()
        let handoff = try XCTUnwrap(SubscriptionSessionHandoff(data: try XCTUnwrap(handedOff.data) as Data))

        do {
            try await subscriptionManager.adoptSession(handoff)
            XCTFail("Expected an error")
        } catch {}

        XCTAssertEqual(try primaryStorage.getTokenContainer(), handedOff)
    }

    func testRemoveSession_removesTheStoredToken_keepsTheBackup_andLaterReadsThrowNoTokenAvailable() async throws {
        try primaryStorage.saveTokenContainer(OAuthTokensFactory.makeValidTokenContainer())
        try backupStorage.saveTokenContainer(storedBackup)
        _ = try await subscriptionManager.accessToken()

        try await subscriptionManager.removeSession()

        XCTAssertNil(try primaryStorage.getTokenContainer())
        XCTAssertEqual(try backupStorage.getTokenContainer(), storedBackup)
        do {
            _ = try await subscriptionManager.accessToken()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }
        XCTAssertFalse(subscriptionManager.isUserAuthenticated)
    }

    // MARK: - Helpers

    /// Calls `getTokenContainer(policy: .localValid)` and returns the error it throws, or nil when it returns a token.
    private func tokenError() async -> SubscriptionTokenError? {
        do {
            _ = try await subscriptionManager.getTokenContainer(policy: .localValid)
            return nil
        } catch {
            return error
        }
    }

    /// Makes the next backup restore succeed.
    /// - Returns: The token container the restore stores as the current one.
    private func stubBackupRestore() async throws -> TokenContainer {
        oAuthService.refreshAccessTokenResponse = .success(OAuthTokensFactory.makeValidOAuthTokenResponse())
        let restoredBackup = OAuthTokensFactory.makeTokenContainer(accessToken: "restoredBackupA-\(UUID().uuidString)",
                                                                   refreshToken: "restoredBackupR-\(UUID().uuidString)")
        let restoredPrimary = OAuthTokensFactory.makeTokenContainer(accessToken: "restoredA-\(UUID().uuidString)",
                                                                    refreshToken: "restoredR-\(UUID().uuidString)")
        await refresher.setTestingDecodedTokenContainers([restoredBackup, restoredPrimary])
        return restoredPrimary
    }

    /// Replaces the recovery with a single strategy that runs `recover` for both triggers.
    private func useRecovery(_ recover: @escaping () async -> TokenRecoveryResult) {
        let strategy = StubRecoveryStrategy(recover: recover)
        subscriptionManager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [strategy],
                                                                                missingTokenStrategies: [strategy])
    }

    /// Stores `tokenContainer` as the current token of a signed-in user.
    /// - Parameter tokenContainer: The token container to store.
    private func signIn(with tokenContainer: TokenContainer) throws {
        try primaryStorage.saveTokenContainer(tokenContainer)
        userDefaults.set(true, forKey: "com.duckduckgo.subscription.isUserAuthenticated")
    }
}

/// Token storage whose reads fail with `readError` while it's set.
private final class ReadFailingTokenStorage: AuthTokenStoring {
    var readError: Error?
    private var tokenContainer: TokenContainer?

    func getTokenContainer() throws -> TokenContainer? {
        if let readError { throw readError }
        return tokenContainer
    }

    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        self.tokenContainer = tokenContainer
    }
}

private struct StubRecoveryStrategy: TokenRecoveryStrategy {
    let recover: () async -> TokenRecoveryResult

    var method: TokenRecoveryMethod { .backup }

    func recover(_ context: TokenRecoveryContext) async -> TokenRecoveryResult {
        await recover()
    }
}
