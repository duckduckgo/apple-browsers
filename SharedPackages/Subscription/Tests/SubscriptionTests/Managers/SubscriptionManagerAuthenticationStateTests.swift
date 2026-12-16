//
//  SubscriptionManagerAuthenticationStateTests.swift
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
import FoundationExtensions
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking

final class SubscriptionManagerAuthenticationStateTests: XCTestCase {

    private static let isUserAuthenticatedKey = "com.duckduckgo.subscription.isUserAuthenticated"
    private static let reconciledKey = "com.duckduckgo.subscription.isUserAuthenticatedReconciled"

    private var oAuthClient: MockOAuthClient!
    private var userDefaults: UserDefaults!
    private var cachingService: SubscriptionCachingServiceMock!
    private var restoreFlow: AppStoreRestoreFlowMock!
    private var pixelHandler: RecordingPixelHandler!
    /// The current date of every manager and recovery strategy these tests create.
    private var clock: Clock!
    private var start: Date!

    override func setUp() {
        super.setUp()
        clock = Clock()
        start = clock.now
        oAuthClient = MockOAuthClient()
        userDefaults = UserDefaults(suiteName: "com.duckduckgo.subscriptionAuthenticationStateTests.\(UUID().uuidString)")!
        cachingService = SubscriptionCachingServiceMock()
        restoreFlow = AppStoreRestoreFlowMock()
        pixelHandler = RecordingPixelHandler()
    }

    override func tearDown() {
        oAuthClient = nil
        userDefaults = nil
        cachingService = nil
        restoreFlow = nil
        clock = nil
        start = nil
        super.tearDown()
    }

    // MARK: - Stored flag

    func testWhenTokenIsDeletedFromKeychainThenUserStaysSignedIn() {
        oAuthClient.internalCurrentTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let manager = makeManager()

        oAuthClient.internalCurrentTokenContainer = nil

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenRemoveLocalAccountThenUserStaysSignedInAndNoSignOutIsDelivered() async throws {
        oAuthClient.internalCurrentTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let manager = makeManager()
        let recorder = SubscriptionUpdateRecorder(manager)

        try manager.removeLocalAccount()

        await recorder.settle()
        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 0)
    }

    // MARK: - Upgrade reconcile

    func testWhenUpgradingWithFlagFalseAndTokenPresentThenUserIsSignedIn() {
        userDefaults.set(false, forKey: Self.isUserAuthenticatedKey)
        oAuthClient.internalCurrentTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        let manager = makeManager()

        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertTrue(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
    }

    func testWhenUpgradingWithFlagTrueAndNoTokenThenUserStaysSignedIn() {
        userDefaults.set(true, forKey: Self.isUserAuthenticatedKey)

        let manager = makeManager()

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenUpgradingWithFlagFalseAndNoTokenThenUserStaysSignedOut() {
        userDefaults.set(false, forKey: Self.isUserAuthenticatedKey)

        let manager = makeManager()

        XCTAssertFalse(manager.isUserAuthenticated)
    }

    func testWhenUpgradingWithTokenReadErrorThenFlagIsKept() {
        userDefaults.set(false, forKey: Self.isUserAuthenticatedKey)
        oAuthClient.currentTokenContainerError = NSError(domain: "keychain", code: 1)

        let manager = makeManager()

        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertFalse(userDefaults.bool(forKey: Self.reconciledKey))
    }

    func testWhenAlreadyReconciledThenInitKeepsTheFlag() {
        userDefaults.set(false, forKey: Self.isUserAuthenticatedKey)
        userDefaults.set(true, forKey: Self.reconciledKey)
        oAuthClient.internalCurrentTokenContainer = OAuthTokensFactory.makeValidTokenContainer()

        let manager = makeManager()

        XCTAssertFalse(manager.isUserAuthenticated)
    }

    // MARK: - Rejected refresh

    func testWhenRefreshIsRejectedAndRecoveryFailsTemporarilyThenUserStaysSignedInWithTheDeadToken() async {
        let manager = await makeSignedInManager()
        let deadToken = oAuthClient.internalCurrentTokenContainer
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        installCoordinator(on: manager, backup: .failure(URLError(.timedOut)), appStoreError: URLError(.timedOut))
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        await recorder.settle()
        XCTAssertEqual(oAuthClient.internalCurrentTokenContainer, deadToken)
        XCTAssertEqual(oAuthClient.removeLocalAccountCallCount, 0)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 0)
    }

    func testWhenRefreshIsRejectedAndRecoveryIsUnrecoverableThenUserIsSignedOut() async {
        let manager = await makeSignedInManager()
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        installCoordinator(on: manager, backup: nil, appStoreError: AppStoreRestoreFlowError.missingAccountOrTransactions)

        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertFalse(manager.isUserAuthenticated)
    }

    func testWhenRecoveryFailsWithUnknownErrorThenUserStaysSignedIn() async {
        let manager = await makeSignedInManager()
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        installCoordinator(on: manager, backup: nil, appStoreError: NSError(domain: "AppStore", code: 1))

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(oAuthClient.removeLocalAccountCallCount, 0)
    }

    // MARK: - Missing token

    func testWhenTokenIsMissingAndNoBackupThenUserIsSignedOutAndNotified() async {
        let manager = await makeSignedInManager()
        loseToken()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localValid) }

        await recorder.settle()
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 1)
    }

    func testWhenMissingTokenRestoreIsDeferredThenUserStaysSignedInAndEntitlementsAreKept() async {
        let manager = await makeSignedInManager()
        let entitlements = manager.cachedUserEntitlements
        loseToken()
        installCoordinator(on: manager, backup: .failure(URLError(.timedOut)), appStoreError: nil)
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        await recorder.settle()
        XCTAssertEqual(oAuthClient.restoreFromBackupCalls.count, 1)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertFalse(entitlements.isEmpty)
        XCTAssertEqual(manager.cachedUserEntitlements, entitlements)
        XCTAssertEqual(recorder.entitlementChanges, 0)
        XCTAssertEqual(recorder.signOuts, 0)
    }

    func testWhenMissingTokenRestoreFailsTemporarilyThenSubscriptionCacheIsKept() async throws {
        let manager = await makeSignedInManager()
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable)
        cachingService.cachedSubscription = subscription
        loseToken()
        installCoordinator(on: manager, backup: .failure(URLError(.timedOut)), appStoreError: nil)

        let result = try await manager.getSubscription(forceRefresh: true)

        XCTAssertEqual(result, subscription)
        XCTAssertFalse(cachingService.resetCalled)
    }

    func testWhenNoCoordinatorAndTokenIsMissingThenEntitlementsAreKept() async {
        // The browser process signed the user in; the VPN process only reads the shared flag
        userDefaults.set(true, forKey: Self.isUserAuthenticatedKey)
        let manager = await makeSignedInManager(process: .vpn)
        let entitlements = manager.cachedUserEntitlements
        loseToken()

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertFalse(entitlements.isEmpty)
        XCTAssertEqual(manager.cachedUserEntitlements, entitlements)
        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenUserSignsOutDuringRecoveryThenUserStaysSignedOut() async {
        let manager = await makeSignedInManager()
        loseToken()
        let strategy = SigningOutStrategy()
        strategy.manager = manager
        manager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [strategy], missingTokenStrategies: [strategy])
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localValid) }

        await recorder.settle()
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signIns, 0)
    }

    func testWhenUserSignsInDuringAnUnrecoverableRestoreThenTheNewSessionIsKept() async {
        let manager = await makeSignedInManager()
        loseToken()
        let newToken = OAuthTokensFactory.makeValidTokenContainer()
        manager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [], missingTokenStrategies: [ClosureStrategy { [oAuthClient] _ in
            oAuthClient?.internalCurrentTokenContainer = newToken
            return .failed(TokenBackupError.expired)
        }])
        let recorder = SubscriptionUpdateRecorder(manager)

        let result = try? await manager.getTokenContainer(policy: .localValid)

        await recorder.settle()
        XCTAssertEqual(result, newToken)
        XCTAssertEqual(oAuthClient.internalCurrentTokenContainer, newToken)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 0)
    }

    func testWhenTokenCantBeReadRightAfterARestoreThenUserStaysSignedIn() async {
        let manager = await makeSignedInManager()
        loseToken()
        manager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [], missingTokenStrategies: [ClosureStrategy { [oAuthClient] _ in
            oAuthClient?.currentTokenContainerError = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInteractionNotAllowed))
            return .recovered
        }])
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        await recorder.settle()
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 0)
        XCTAssertEqual(oAuthClient.removeLocalAccountCallCount, 0)
    }

    func testWhenATokenIsStoredWhileTheMissingOneIsReadThenTheStoredTokenIsReturned() async throws {
        let manager = await makeSignedInManager()
        loseToken()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        let storedMeanwhile = OAuthTokensFactory.makeValidTokenContainer()
        oAuthClient.onGetTokens = { [oAuthClient] in
            oAuthClient?.internalCurrentTokenContainer = storedMeanwhile
        }

        let result = try await manager.getTokenContainer(policy: .localValid)

        XCTAssertEqual(result, storedMeanwhile)
        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenRejectedRefreshRecoveryIsPendingThenTheInvalidTokenPixelFiresOncePerEpisode() async {
        let manager = await makeSignedInManager()
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        installCoordinator(on: manager, backup: .failure(URLError(.timedOut)), appStoreError: URLError(.timedOut))

        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertEqual(pixelHandler.handledPixels.filter { $0 == .invalidRefreshToken }.count, 1)
        XCTAssertEqual(oAuthClient.restoreFromBackupCalls.count, 1)
    }

    // MARK: - Foreground restore

    func testWhenForegroundRestoreIsUnrecoverableThenUserIsSignedOut() async {
        let manager = await makeSignedInManager()
        oAuthClient.internalCurrentTokenContainer = nil
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.restoreMissingTokenIfPossible()

        await recorder.settle()
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 1)
    }

    func testWhenForegroundRestoreIsPendingThenUserStaysSignedIn() async {
        let manager = await makeSignedInManager()
        oAuthClient.internalCurrentTokenContainer = nil
        installCoordinator(on: manager, backup: .failure(URLError(.timedOut)), appStoreError: nil)
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.restoreMissingTokenIfPossible()

        await recorder.settle()
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 0)
    }

    // MARK: - Recovery across retry windows

    func testWhenRestoreFailsTemporarilyThenSucceedsAfterTheRetryWindowThenUserStaysSignedInWithTheRestoredEntitlements() async throws {
        try await assertRecoveryAfterTemporaryFailureSucceedsLater(.missingToken)
    }

    func testWhenRejectedRefreshRecoveryFailsTemporarilyThenSucceedsAfterTheRetryWindowThenUserStaysSignedInWithTheRestoredEntitlements() async throws {
        try await assertRecoveryAfterTemporaryFailureSucceedsLater(.rejectedRefresh)
    }

    func testWhenRestoreFailsTemporarilyThenPermanentlyAfterTheRetryWindowThenUserIsSignedOutOnceAndTheBackupIsKept() async {
        await assertRecoveryAfterTemporaryFailureFailsPermanentlyLater(.missingToken)
    }

    func testWhenRejectedRefreshRecoveryFailsTemporarilyThenPermanentlyAfterTheRetryWindowThenUserIsSignedOutAndTheBackupIsKept() async {
        await assertRecoveryAfterTemporaryFailureFailsPermanentlyLater(.rejectedRefresh)
    }

    // MARK: - Limit on unclassified recovery failures

    func testWhenRestoreKeepsFailingWithUnclassifiedErrorsThenUserIsSignedOutAfterTwoDays() async {
        await assertUnclassifiedFailuresSignOutAfterTwoDays(.missingToken)
    }

    func testWhenRejectedRefreshRecoveryKeepsFailingWithUnclassifiedErrorsThenUserIsSignedOutAfterTwoDays() async {
        await assertUnclassifiedFailuresSignOutAfterTwoDays(.rejectedRefresh)
    }

    func testWhenARestoreSucceedsBetweenUnclassifiedFailuresThenTheTwoDaysStartAgain() async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(.missingToken)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        clock.now = start + .hours(2)
        oAuthClient.restoreFromBackupResponse = .success(Self.makeRestoredToken())
        _ = try? await manager.getTokenContainer(policy: .localValid)
        XCTAssertTrue(manager.isUserAuthenticated)

        clock.now = start + .hours(2) + .hours(47)
        breakToken(.missingToken)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenARefreshSucceedsBetweenUnclassifiedFailuresThenTheTwoDaysStartAgain() async {
        let manager = await makeSignedInManager()
        let token = oAuthClient.internalCurrentTokenContainer
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(.rejectedRefresh)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        clock.now = start + .hours(2)
        oAuthClient.getTokensResponse = token.map { .success($0) }
        _ = try? await manager.getTokenContainer(policy: .localValid)
        XCTAssertTrue(manager.isUserAuthenticated)

        clock.now = start + .hours(2) + .hours(47)
        breakToken(.rejectedRefresh)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenTheStoredTokenIsReadBetweenUnclassifiedFailuresThenTheUserIsStillSignedOutAfterTwoDays() async {
        let manager = await makeSignedInManager()
        let deadToken = oAuthClient.internalCurrentTokenContainer!
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(.rejectedRefresh)
        failRecoveries(with: Self.unclassifiedError)

        for elapsed in [0, .hours(24), .hours(47) + .minutes(59)] {
            clock.now = start + elapsed
            await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }
            // Reading the account returns the stored token without refreshing it, as on app resume
            oAuthClient.getTokensResponse = .success(deadToken)
            _ = try? await manager.account(forceRefresh: false)
            breakToken(.rejectedRefresh)
        }

        clock.now = start + .days(2) + .minutes(5)
        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertFalse(manager.isUserAuthenticated)
    }

    func testWhenRestoreKeepsFailingTemporarilyThenUserStaysSignedInForever() async {
        await assertTemporaryFailuresNeverSignOut(.missingToken)
    }

    func testWhenRejectedRefreshRecoveryKeepsFailingTemporarilyThenUserStaysSignedInForever() async {
        await assertTemporaryFailuresNeverSignOut(.rejectedRefresh)
    }

    func testWhenTheAppRelaunchesAfterUnclassifiedFailuresThenTheTwoDaysStillCount() async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(.missingToken)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        clock.now = start + .days(2)
        let relaunched = makeManager()
        installCoordinator(on: relaunched, backup: .failure(Self.unclassifiedError), appStoreError: Self.unclassifiedError)
        await assertThrowsNoTokenAvailable { try await relaunched.getTokenContainer(policy: .localValid) }

        XCTAssertFalse(relaunched.isUserAuthenticated)
    }

    func testWhenTheUserSignsOutAfterUnclassifiedFailuresThenTheTwoDaysStartAgainAtTheNextSignIn() async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(.missingToken)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        clock.now = start + .hours(1)
        await manager.signOut(notifyUI: true, userInitiated: true)
        XCTAssertFalse(manager.isUserAuthenticated)
        let token = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.internalCurrentTokenContainer = token
        oAuthClient.getTokensResponse = .success(token)
        _ = try? await manager.getTokenContainer(policy: .localValid)
        XCTAssertTrue(manager.isUserAuthenticated)

        clock.now = start + .hours(1) + .hours(47)
        breakToken(.missingToken)
        failRecoveries(with: Self.unclassifiedError)
        await assertThrowsRetrievalFailure { try await manager.getTokenContainer(policy: .localValid) }

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    // MARK: - Sign-out during a token request

    func testWhenTheUserSignsOutWhileARefreshRunsThenTheUserStaysSignedOut() async throws {
        let client = SuspendingOAuthClient(oAuthClient)
        let manager = await makeSignedInManager(client: client)
        let refreshed = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.getTokensResponse = .success(refreshed)
        // The refresh stores its token, then the user signs out before it returns
        oAuthClient.onGetTokens = { [oAuthClient] in oAuthClient?.internalCurrentTokenContainer = refreshed }
        client.beforeGetTokensReturns = { await manager.signOut(notifyUI: true, userInitiated: true) }
        let recorder = SubscriptionUpdateRecorder(manager)

        _ = try? await manager.getTokenContainer(policy: .localForceRefresh)

        let updates = await recordedUpdates(recorder, of: manager)
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, [])
        XCTAssertEqual(recorder.signOuts, 1)
        let afterSignOut = updates.drop { !($0.event == .authenticationChanged && !$0.isAuthenticated) }.dropFirst()
        XCTAssertFalse(afterSignOut.contains { $0.isAuthenticated || !$0.entitlements.isEmpty }, "\(Array(afterSignOut))")
    }

    func testWhenTheUserSignsOutDuringARejectedRefreshRecoveryThatFailsTemporarilyThenNoTokenIsAvailable() async throws {
        let manager = await makeSignedInManager()
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        manager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [ClosureStrategy { [weak manager] _ in
            await manager?.signOut(notifyUI: true, userInitiated: true)
            return .failed(URLError(.timedOut))
        }], missingTokenStrategies: [])
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localValid) }

        _ = await recordedUpdates(recorder, of: manager)
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, [])
        XCTAssertEqual(recorder.signOuts, 1)
        XCTAssertEqual(recorder.signIns, 0)
    }

    func testWhenTheUserSignsOutWhileARefreshThatIsRejectedRunsThenNoRecoverySignsThemBackIn() async throws {
        let client = SuspendingOAuthClient(oAuthClient)
        let manager = await makeSignedInManager(client: client)
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        // The App Store restore stores a new token of the purchase's account, as `activate` does
        restoreFlow.restoreSubscriptionAfterExpiredRefreshTokenHandler = { [oAuthClient] in
            oAuthClient?.internalCurrentTokenContainer = Self.makeRestoredToken()
        }
        client.beforeGetTokensReturns = { await manager.signOut(notifyUI: true, userInitiated: true) }
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsNoTokenAvailable { try await manager.getTokenContainer(policy: .localForceRefresh) }

        _ = await recordedUpdates(recorder, of: manager)
        XCTAssertFalse(restoreFlow.restoreSubscriptionAfterExpiredRefreshTokenCalled)
        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.signOuts, 1)
        XCTAssertEqual(recorder.signIns, 0)
        XCTAssertFalse(pixelHandler.handledPixels.contains(.invalidRefreshToken))
    }

    // MARK: - Helpers

    /// What makes a token request start a recovery.
    private enum Trigger {
        /// No token is stored.
        case missingToken
        /// The server rejects the refresh of the stored token.
        case rejectedRefresh
    }

    private static let unclassifiedError = NSError(domain: "unclassified", code: 1)

    /// Makes the next token requests start a recovery for `trigger`.
    private func breakToken(_ trigger: Trigger) {
        switch trigger {
        case .missingToken:
            loseToken()
        case .rejectedRefresh:
            oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        }
    }

    /// Makes the backup restore and the App Store restore fail with `error`.
    private func failRecoveries(with error: Error) {
        oAuthClient.restoreFromBackupResponse = .failure(error)
        restoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = error
    }

    /// A valid token of the signed-in account with other entitlements than the one it signed in with.
    private static func makeRestoredToken() -> TokenContainer {
        let signedIn = JWTAccessToken.mock
        let accessToken = JWTAccessToken(exp: signedIn.exp, iat: signedIn.iat, sub: signedIn.sub, aud: signedIn.aud, iss: signedIn.iss,
                                         jti: signedIn.jti, scope: signedIn.scope, api: signedIn.api, email: nil,
                                         entitlements: [EntitlementPayload(product: .networkProtection, name: "subscriber")])
        return TokenContainer(accessToken: "restoredAccessToken", refreshToken: "restoredRefreshToken",
                              decodedAccessToken: accessToken, decodedRefreshToken: JWTRefreshToken.mock)
    }

    private func assertRecoveryAfterTemporaryFailureSucceedsLater(_ trigger: Trigger, file: StaticString = #filePath, line: UInt = #line) async throws {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(trigger)
        failRecoveries(with: URLError(.timedOut))
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsRetrievalFailure({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)
        XCTAssertTrue(manager.isUserAuthenticated, file: file, line: line)

        clock.now = start + .minutes(6)
        let restored = Self.makeRestoredToken()
        oAuthClient.restoreFromBackupResponse = .success(restored)
        let result = try await manager.getTokenContainer(policy: .localValid)

        let restoredEntitlements = restored.decodedAccessToken.subscriptionEntitlements
        await recorder.wait { $0.contains { $0.entitlements == restoredEntitlements } }
        let updates = await recordedUpdates(recorder, of: manager)
        XCTAssertEqual(result, restored, file: file, line: line)
        XCTAssertTrue(manager.isUserAuthenticated, file: file, line: line)
        XCTAssertEqual(manager.cachedUserEntitlements, restoredEntitlements, file: file, line: line)
        XCTAssertEqual(updates, [SubscriptionUpdate(event: .entitlementsChanged(userInitiated: false), isAuthenticated: true, entitlements: restoredEntitlements)],
                       file: file, line: line)
    }

    private func assertRecoveryAfterTemporaryFailureFailsPermanentlyLater(_ trigger: Trigger, file: StaticString = #filePath, line: UInt = #line) async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(trigger)
        failRecoveries(with: URLError(.timedOut))
        let recorder = SubscriptionUpdateRecorder(manager)

        await assertThrowsRetrievalFailure({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)
        XCTAssertTrue(manager.isUserAuthenticated, file: file, line: line)

        clock.now = start + .minutes(6)
        oAuthClient.restoreFromBackupResponse = .failure(TokenBackupError.expired)
        restoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = AppStoreRestoreFlowError.missingAccountOrTransactions
        await assertThrowsNoTokenAvailable({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)

        let updates = await recordedUpdates(recorder, of: manager)
        XCTAssertFalse(manager.isUserAuthenticated, file: file, line: line)
        XCTAssertEqual(manager.cachedUserEntitlements, [], file: file, line: line)
        assertSignOutUpdates(updates, for: trigger, file: file, line: line)
        assertBackupKept(file: file, line: line)
    }

    private func assertUnclassifiedFailuresSignOutAfterTwoDays(_ trigger: Trigger, file: StaticString = #filePath, line: UInt = #line) async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(trigger)
        failRecoveries(with: Self.unclassifiedError)
        let recorder = SubscriptionUpdateRecorder(manager)

        for elapsed in [0, .hours(24), .hours(47) + .minutes(59)] {
            clock.now = start + elapsed
            await assertThrowsRetrievalFailure({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)
            XCTAssertTrue(manager.isUserAuthenticated, "after \(elapsed)s", file: file, line: line)
        }

        // Past the retry window of the last attempt
        clock.now = start + .days(2) + .minutes(5)
        await assertThrowsNoTokenAvailable({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)

        let updates = await recordedUpdates(recorder, of: manager)
        XCTAssertFalse(manager.isUserAuthenticated, file: file, line: line)
        XCTAssertEqual(manager.cachedUserEntitlements, [], file: file, line: line)
        assertSignOutUpdates(updates, for: trigger, file: file, line: line)
        assertBackupKept(file: file, line: line)
        if trigger == .rejectedRefresh {
            XCTAssertEqual(pixelHandler.handledPixels.filter { $0 == .invalidRefreshTokenSignedOut }.count, 1, file: file, line: line)
        }
    }

    private func assertTemporaryFailuresNeverSignOut(_ trigger: Trigger, file: StaticString = #filePath, line: UInt = #line) async {
        let manager = await makeSignedInManager()
        installCoordinator(on: manager, backup: nil, appStoreError: nil)
        breakToken(trigger)
        failRecoveries(with: URLError(.notConnectedToInternet))
        let recorder = SubscriptionUpdateRecorder(manager)

        for elapsed in stride(from: 0, through: TimeInterval.days(3), by: .hours(12)) {
            clock.now = start + elapsed
            await assertThrowsRetrievalFailure({ try await manager.getTokenContainer(policy: .localValid) }, file: file, line: line)
        }

        let updates = await recordedUpdates(recorder, of: manager)
        XCTAssertTrue(manager.isUserAuthenticated, file: file, line: line)
        XCTAssertFalse(manager.cachedUserEntitlements.isEmpty, file: file, line: line)
        XCTAssertEqual(updates, [], file: file, line: line)
    }

    /// A missing token signs out with an update; a rejected refresh signs out without one.
    private func assertSignOutUpdates(_ updates: [SubscriptionUpdate], for trigger: Trigger, file: StaticString, line: UInt) {
        switch trigger {
        case .missingToken:
            XCTAssertEqual(updates.filter { $0.event == .authenticationChanged }, [SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: false, entitlements: [])],
                           file: file, line: line)
        case .rejectedRefresh:
            XCTAssertEqual(updates, [], file: file, line: line)
        }
    }

    /// The automatic sign-out removed the current token and kept the backup.
    private func assertBackupKept(file: StaticString, line: UInt) {
        XCTAssertNil(oAuthClient.internalCurrentTokenContainer, file: file, line: line)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0, file: file, line: line)
        XCTAssertEqual(oAuthClient.removeLocalAccountIncludingBackup, [false], file: file, line: line)
    }

    /// Signs in through a successful token request with a token that carries entitlements.
    private func makeSignedInManager(process: SubscriptionProcess = .browser, client: (any OAuthClient)? = nil) async -> DefaultSubscriptionManager {
        let token = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.internalCurrentTokenContainer = token
        oAuthClient.getTokensResponse = .success(token)
        let manager = makeManager(process: process, client: client)
        _ = try? await manager.getTokenContainer(policy: .localValid)
        return manager
    }

    /// Removes the stored token the way a keychain loss does, without a sign-out.
    private func loseToken() {
        oAuthClient.internalCurrentTokenContainer = nil
        oAuthClient.getTokensResponse = .failure(OAuthClientError.missingTokenContainer)
    }

    private func installCoordinator(on manager: DefaultSubscriptionManager, backup: Result<TokenContainer, Error>?, appStoreError: Error?) {
        oAuthClient.restoreFromBackupResponse = backup
        restoreFlow.restoreSubscriptionAfterExpiredRefreshTokenError = appStoreError
        let now = { [clock] in clock!.now }
        let backupRecovery = BackupTokenRecovery(oAuthClient: oAuthClient, pixelHandler: RecordingPixelHandler(), now: now)
        let appStoreRecovery = AppStoreTokenRecovery(purchasePlatform: .appStore, restoreFlow: restoreFlow)
        manager.tokenRecoveryCoordinator = TokenRecoveryCoordinator(invalidTokenStrategies: [backupRecovery, appStoreRecovery],
                                                                    missingTokenStrategies: [backupRecovery],
                                                                    now: now)
    }

    private func assertThrowsNoTokenAvailable(_ body: () async throws -> TokenContainer, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("Error expected", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? SubscriptionTokenError, .noTokenAvailable, file: file, line: line)
        }
    }

    private func assertThrowsRetrievalFailure(_ body: () async throws -> TokenContainer, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("Error expected", file: file, line: line)
        } catch {
            guard case .tokenTemporarilyUnavailable = error as? SubscriptionTokenError else {
                return XCTFail("Expected tokenTemporarilyUnavailable, got \(error)", file: file, line: line)
            }
        }
    }

    /// Sends an update and waits until `recorder` reads it, so every update delivered before it has been recorded.
    /// - Returns: The updates recorded before it.
    private func recordedUpdates(_ recorder: SubscriptionUpdateRecorder, of manager: DefaultSubscriptionManager) async -> [SubscriptionUpdate] {
        manager.reportPurchase(isFreeTrial: nil)
        await recorder.wait { $0.last?.event == .purchased(isFreeTrial: nil) }
        return Array(recorder.updates.dropLast())
    }

    private func makeManager(process: SubscriptionProcess = .browser, client: (any OAuthClient)? = nil) -> DefaultSubscriptionManager {
        DefaultSubscriptionManager(oAuthClient: client ?? oAuthClient,
                                   userDefaults: userDefaults,
                                   subscriptionEndpointService: SubscriptionEndpointServiceMock(),
                                   subscriptionCachingService: cachingService,
                                   subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore),
                                   process: process,
                                   pixelHandler: pixelHandler,
                                   initForPurchase: false,
                                   now: { [clock] in clock!.now })
    }
}

/// A date that tests move forward.
private final class Clock {
    var now = Date()
}

private final class RecordingPixelHandler: SubscriptionPixelHandling {
    private(set) var handledPixels: [SubscriptionPixelType] = []

    func handle(pixel: SubscriptionPixelType) {
        handledPixels.append(pixel)
    }
}

/// Signs the user out while it runs, then reports that the session changed.
private final class SigningOutStrategy: TokenRecoveryStrategy {
    let method: TokenRecoveryMethod = .backup
    weak var manager: DefaultSubscriptionManager?

    func recover(_ context: TokenRecoveryContext) async -> TokenRecoveryResult {
        await manager?.signOut(notifyUI: true, userInitiated: true)
        return .sessionChanged
    }
}

/// Runs a closure as its recovery.
private struct ClosureStrategy: TokenRecoveryStrategy {
    let method: TokenRecoveryMethod = .backup
    let block: (TokenRecoveryContext) async -> TokenRecoveryResult

    init(_ block: @escaping (TokenRecoveryContext) async -> TokenRecoveryResult) {
        self.block = block
    }

    func recover(_ context: TokenRecoveryContext) async -> TokenRecoveryResult {
        await block(context)
    }
}

/// Forwards to a `MockOAuthClient`, and runs `beforeGetTokensReturns` once a `getTokens` call has its result.
private final class SuspendingOAuthClient: OAuthClient {
    private let base: MockOAuthClient
    /// Runs before the next `getTokens` call returns, then is cleared.
    var beforeGetTokensReturns: (() async -> Void)?

    init(_ base: MockOAuthClient) {
        self.base = base
    }

    var isUserAuthenticated: Bool { base.isUserAuthenticated }
    func currentTokenContainer() throws -> TokenContainer? { try base.currentTokenContainer() }
    func setCurrentTokenContainer(_ tokenContainer: TokenContainer?) throws { try base.setCurrentTokenContainer(tokenContainer) }

    func getTokens(policy: AuthTokensCachePolicy, trigger: TokenRefreshTrigger) async throws -> TokenContainer {
        let result = await Result { try await base.getTokens(policy: policy, trigger: trigger) }
        if let hook = beforeGetTokensReturns {
            beforeGetTokensReturns = nil
            await hook()
        }
        return try result.get()
    }

    func adopt(tokenContainer: TokenContainer) throws { base.adopt(tokenContainer: tokenContainer) }
    func decode(accessToken: String, refreshToken: String, refreshID: String?) async throws -> TokenContainer {
        try await base.decode(accessToken: accessToken, refreshToken: refreshToken, refreshID: refreshID)
    }
    func activate(withPlatformSignature signature: String) async throws -> TokenContainer {
        try await base.activate(withPlatformSignature: signature)
    }
    func logout() async throws { try await base.logout() }
    func removeLocalAccount(includingBackup: Bool) throws { try base.removeLocalAccount(includingBackup: includingBackup) }
    func restoreFromBackup(expectedExternalID: String?) async throws -> TokenContainer {
        try await base.restoreFromBackup(expectedExternalID: expectedExternalID)
    }
    func waitForBackupRenewal() async { await base.waitForBackupRenewal() }
}
