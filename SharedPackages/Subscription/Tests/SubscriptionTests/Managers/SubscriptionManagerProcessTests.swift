//
//  SubscriptionManagerProcessTests.swift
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
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking

final class SubscriptionManagerProcessTests: XCTestCase {

    private static let isUserAuthenticatedKey = "com.duckduckgo.subscription.isUserAuthenticated"

    private var oAuthClient: MockOAuthClient!
    private var pixelHandler: RecordingPixelHandler!
    /// The browser's suite. The macOS VPN and PIR agents share it through the app group.
    private var userDefaults: UserDefaults!
    /// The iOS packet tunnel's own suite, which the browser never writes.
    private var tunnelDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        oAuthClient = MockOAuthClient()
        oAuthClient.internalCurrentTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        pixelHandler = RecordingPixelHandler()
        userDefaults = UserDefaults(suiteName: "com.duckduckgo.subscriptionProcessTests.\(UUID().uuidString)")!
        userDefaults.set(true, forKey: Self.isUserAuthenticatedKey)
        tunnelDefaults = UserDefaults(suiteName: "com.duckduckgo.subscriptionProcessTests.tunnel.\(UUID().uuidString)")!
    }

    override func tearDown() {
        oAuthClient = nil
        pixelHandler = nil
        userDefaults = nil
        tunnelDefaults = nil
        super.tearDown()
    }

    // MARK: - VPN and PIR processes keep the token

    func testWhenVPNProcessRefreshIsRejectedThenTokenIsKeptAndUserIsNotSignedOut() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))

        await assertTokenKeptAndNotSignedOut(makeManager(process: .vpn))
    }

    func testWhenVPNProcessAccountIsUnknownThenTokenIsKeptAndUserIsNotSignedOut() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)

        await assertTokenKeptAndNotSignedOut(makeManager(process: .vpn))
    }

    func testWhenPIRProcessRefreshIsRejectedThenTokenIsKeptAndUserIsNotSignedOut() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))

        await assertTokenKeptAndNotSignedOut(makeManager(process: .pir))
    }

    func testWhenPIRProcessAccountIsUnknownThenTokenIsKeptAndUserIsNotSignedOut() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)

        await assertTokenKeptAndNotSignedOut(makeManager(process: .pir))
    }

    func testWhenVPNProcessRefreshIsRejectedAfterTheBrowserSignedOutThenNoTokenIsAvailable() async {
        await signOutInTheBrowser()
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        let manager = makeManager(process: .vpn)

        do {
            _ = try await manager.getTokenContainer(policy: .localValid)
            XCTFail("Error expected")
        } catch {
            XCTAssertEqual(error, .noTokenAvailable)
        }
        XCTAssertNotNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0)
    }

    // MARK: - VPN agent session handoff

    func testWhenVPNProcessBranchIsRejectedAfterTheBrowserReplacedTheTokenThenTheReplacementIsHandedOff() async throws {
        let stored = OAuthTokensFactory.makeTokenContainer(accessToken: "storedA", refreshToken: "storedR")
        let replacement = OAuthTokensFactory.makeTokenContainer(accessToken: "replacementA", refreshToken: "replacementR")
        let branched = OAuthTokensFactory.makeTokenContainer(accessToken: "branchedA", refreshToken: "branchedR")
        oAuthClient.internalCurrentTokenContainer = stored
        oAuthClient.getTokensResponse = .success(stored)
        var calls = 0
        oAuthClient.onGetTokens = { [oAuthClient] in
            calls += 1
            switch calls {
            case 2:
                oAuthClient?.internalCurrentTokenContainer = replacement
                oAuthClient?.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
            case 3:
                oAuthClient?.getTokensResponse = .success(branched)
            default:
                break
            }
        }
        let manager = makeManager(process: .vpn)

        let handoff = try await manager.makeSessionHandoff()

        XCTAssertEqual(try TokenContainer(with: handoff.data as NSData), replacement)
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0)
        XCTAssertTrue(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
        XCTAssertNil(automaticSignOutPixel())
    }

    func testWhenVPNProcessBranchIsRejectedThenNoSessionIsHandedOffAndTheTokenIsKept() async throws {
        let stored = try XCTUnwrap(oAuthClient.internalCurrentTokenContainer)
        oAuthClient.getTokensResponse = .success(stored)
        oAuthClient.onGetTokens = { [oAuthClient] in
            if oAuthClient?.getTokensPolicies.last == .localForceRefresh {
                oAuthClient?.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
            }
        }
        let manager = makeManager(process: .vpn)

        do {
            _ = try await manager.makeSessionHandoff()
            XCTFail("Error expected")
        } catch {
            guard case .branchFailed(.tokenTemporarilyUnavailable) = error else {
                return XCTFail("Expected branchFailed(tokenTemporarilyUnavailable), got \(error)")
            }
        }
        XCTAssertEqual(oAuthClient.internalCurrentTokenContainer, stored)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0)
        XCTAssertTrue(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
        XCTAssertNil(automaticSignOutPixel())
    }

    // MARK: - Signing out

    func testWhenBrowserProcessAccountIsUnknownThenUserIsSignedOut() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)
        let manager = makeManager(process: .browser)

        _ = try? await manager.getTokenContainer(policy: .localValid)

        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertFalse(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
        XCTAssertNotNil(automaticSignOutPixel())
    }

    func testWhenVPNProcessSignsOutExplicitlyThenTokenIsRemovedAndTheSharedFlagIsUntouched() async {
        let manager = makeManager(process: .vpn)

        await manager.signOut(notifyUI: true, userInitiated: false)

        XCTAssertEqual(oAuthClient.logoutCallCount, 1)
        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertTrue(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
    }

    func testWhenVPNProcessGetsATokenThenTheSharedFlagIsUntouched() async throws {
        await signOutInTheBrowser()
        let token = try XCTUnwrap(oAuthClient.internalCurrentTokenContainer)
        oAuthClient.getTokensResponse = .success(token)
        let manager = makeManager(process: .vpn)

        _ = try await manager.getTokenContainer(policy: .localValid)

        XCTAssertFalse(userDefaults.bool(forKey: Self.isUserAuthenticatedKey))
    }

    // MARK: - VPN tunnel

    func testWhenTunnelStartsThenItIsSignedInWhateverItsUserDefaultsSay() {
        XCTAssertTrue(makeManager(process: .vpnTunnel).isUserAuthenticated)

        tunnelDefaults.set(false, forKey: Self.isUserAuthenticatedKey)
        XCTAssertTrue(makeManager(process: .vpnTunnel).isUserAuthenticated)
    }

    func testWhenTunnelRemovesItsSessionThenOnlyItsTokenIsRemovedAndItStaysSignedInUntilTheNextRead() async throws {
        let manager = makeManager(process: .vpnTunnel)

        try await manager.removeSession()

        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertEqual(oAuthClient.removeLocalAccountIncludingBackup, [false])
        XCTAssertEqual(oAuthClient.logoutCallCount, 0)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertNil(tunnelDefaults.object(forKey: Self.isUserAuthenticatedKey))
    }

    func testWhenTunnelRefreshIsRejectedThenNoTokenIsAvailableAndTheTokenIsKept() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))

        await assertTunnelTokenIsGone(makeManager(process: .vpnTunnel))
    }

    func testWhenTunnelAccountIsUnknownThenNoTokenIsAvailableAndTheTokenIsKept() async {
        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)

        await assertTunnelTokenIsGone(makeManager(process: .vpnTunnel))
    }

    func testWhenTunnelHasNoTokenThenNoTokenIsAvailable() async {
        oAuthClient.internalCurrentTokenContainer = nil
        oAuthClient.getTokensResponse = .failure(OAuthClientError.missingTokenContainer)
        let manager = makeManager(process: .vpnTunnel)

        await assertError(.noTokenAvailable, from: manager)
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertNil(tunnelDefaults.object(forKey: Self.isUserAuthenticatedKey))
    }

    func testWhenTunnelCantReadTheKeychainThenTheTokenIsTemporarilyUnavailable() async {
        oAuthClient.currentTokenContainerError = NSError(domain: "keychain", code: -25308)
        oAuthClient.getTokensResponse = .failure(OAuthClientError.missingTokenContainer)
        let manager = makeManager(process: .vpnTunnel)

        await assertTemporarilyUnavailable(from: manager)
        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenTunnelRequestFailsOnTheNetworkThenTheTokenIsTemporarilyUnavailable() async {
        oAuthClient.getTokensResponse = .failure(URLError(.notConnectedToInternet))
        let manager = makeManager(process: .vpnTunnel)

        await assertTemporarilyUnavailable(from: manager)
        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenTunnelGetsATokenAfterLosingItThenItIsSignedInAgain() async throws {
        let token = try XCTUnwrap(oAuthClient.internalCurrentTokenContainer)
        oAuthClient.getTokensResponse = .failure(OAuthClientError.invalidTokenRequest(.reused))
        let manager = makeManager(process: .vpnTunnel)
        await assertError(.noTokenAvailable, from: manager)

        oAuthClient.getTokensResponse = .success(token)
        _ = try await manager.getTokenContainer(policy: .localValid)

        XCTAssertTrue(manager.isUserAuthenticated)
    }

    func testWhenTunnelGetsOrLosesATokenThenItNeverWritesTheFlagInItsUserDefaults() async throws {
        let token = try XCTUnwrap(oAuthClient.internalCurrentTokenContainer)
        let manager = makeManager(process: .vpnTunnel)

        oAuthClient.getTokensResponse = .success(token)
        _ = try await manager.getTokenContainer(policy: .localValid)
        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)
        _ = try? await manager.getTokenContainer(policy: .localValid)

        XCTAssertNil(tunnelDefaults.object(forKey: Self.isUserAuthenticatedKey))
    }

    func testWhenTunnelLosesItsTokenThenTheUpdateStreamReportsItSignedOut() async {
        let manager = makeManager(process: .vpnTunnel)
        var startIterator = manager.subscriptionUpdates().makeAsyncIterator()
        let atStart = await startIterator.next()
        XCTAssertEqual(atStart?.isAuthenticated, true)

        oAuthClient.getTokensResponse = .failure(OAuthClientError.unknownAccount)
        _ = try? await manager.getTokenContainer(policy: .localValid)

        var laterIterator = manager.subscriptionUpdates().makeAsyncIterator()
        let afterLoss = await laterIterator.next()
        XCTAssertEqual(afterLoss?.isAuthenticated, false)
    }

    // MARK: - Helpers

    private func assertTunnelTokenIsGone(_ manager: DefaultSubscriptionManager, file: StaticString = #filePath, line: UInt = #line) async {
        let recorder = SubscriptionUpdateRecorder(manager)
        await assertError(.noTokenAvailable, from: manager, file: file, line: line)
        XCTAssertFalse(manager.isUserAuthenticated, file: file, line: line)
        XCTAssertNotNil(oAuthClient.internalCurrentTokenContainer, file: file, line: line)
        XCTAssertEqual(oAuthClient.removeLocalAccountCallCount, 0, file: file, line: line)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0, file: file, line: line)
        XCTAssertNil(tunnelDefaults.object(forKey: Self.isUserAuthenticatedKey), file: file, line: line)
        XCTAssertNil(automaticSignOutPixel(), file: file, line: line)
        await recorder.settle()
        XCTAssertEqual(recorder.signOuts, 0, file: file, line: line)
    }

    private func assertError(_ expected: SubscriptionTokenError, from manager: DefaultSubscriptionManager, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await manager.getTokenContainer(policy: .localValid)
            XCTFail("Error expected", file: file, line: line)
        } catch {
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }

    private func assertTemporarilyUnavailable(from manager: DefaultSubscriptionManager, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await manager.getTokenContainer(policy: .localValid)
            XCTFail("Error expected", file: file, line: line)
        } catch {
            guard case .tokenTemporarilyUnavailable = error else {
                return XCTFail("Expected tokenTemporarilyUnavailable, got \(error)", file: file, line: line)
            }
        }
    }

    /// Signs the user out in a browser manager on the shared suite, with its own token so the agent's token stays in place.
    private func signOutInTheBrowser(file: StaticString = #filePath, line: UInt = #line) async {
        let browserOAuthClient = MockOAuthClient()
        browserOAuthClient.internalCurrentTokenContainer = oAuthClient.internalCurrentTokenContainer
        await makeManager(process: .browser, oAuthClient: browserOAuthClient).signOut(notifyUI: true, userInitiated: true)
        XCTAssertFalse(userDefaults.bool(forKey: Self.isUserAuthenticatedKey), file: file, line: line)
    }

    private func makeManager(process: SubscriptionProcess, oAuthClient: MockOAuthClient? = nil) -> DefaultSubscriptionManager {
        DefaultSubscriptionManager(oAuthClient: oAuthClient ?? self.oAuthClient,
                                   userDefaults: process == .vpnTunnel ? tunnelDefaults : userDefaults,
                                   subscriptionEndpointService: SubscriptionEndpointServiceMock(),
                                   subscriptionCachingService: SubscriptionCachingServiceMock(),
                                   subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore),
                                   process: process,
                                   pixelHandler: pixelHandler,
                                   initForPurchase: false)
    }

    private func assertTokenKeptAndNotSignedOut(_ manager: DefaultSubscriptionManager, file: StaticString = #filePath, line: UInt = #line) async {
        let recorder = SubscriptionUpdateRecorder(manager)
        do {
            _ = try await manager.getTokenContainer(policy: .localValid)
            XCTFail("Error expected", file: file, line: line)
        } catch {
            guard case .tokenTemporarilyUnavailable = error else {
                return XCTFail("Expected tokenTemporarilyUnavailable, got \(error)", file: file, line: line)
            }
        }
        XCTAssertNotNil(oAuthClient.internalCurrentTokenContainer, file: file, line: line)
        XCTAssertEqual(oAuthClient.removeLocalAccountCallCount, 0, file: file, line: line)
        XCTAssertEqual(oAuthClient.logoutCallCount, 0, file: file, line: line)
        XCTAssertTrue(userDefaults.bool(forKey: Self.isUserAuthenticatedKey), file: file, line: line)
        XCTAssertNil(automaticSignOutPixel(), file: file, line: line)
        await recorder.settle()
        XCTAssertEqual(recorder.signOuts, 0, file: file, line: line)
    }

    private func automaticSignOutPixel() -> SubscriptionPixelType? {
        pixelHandler.handledPixels.first {
            if case .automaticSignOut = $0 { return true }
            return false
        }
    }
}

private final class RecordingPixelHandler: SubscriptionPixelHandling {
    private(set) var handledPixels: [SubscriptionPixelType] = []

    func handle(pixel: SubscriptionPixelType) {
        handledPixels.append(pixel)
    }
}
