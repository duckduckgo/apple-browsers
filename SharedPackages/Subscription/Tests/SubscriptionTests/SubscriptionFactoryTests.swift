//
//  SubscriptionFactoryTests.swift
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
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking
@_spi(Testing) import WideEvent

final class SubscriptionFactoryTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var debugSettings: SubscriptionDebugSettings { SubscriptionDebugSettings(userDefaults: userDefaults) }
    private var isInternalUser = false

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: "SubscriptionFactoryTests.\(UUID().uuidString)")!
        isInternalUser = false
    }

    override func tearDown() {
        userDefaults = nil
        super.tearDown()
    }

    // MARK: - Roles

    func testKeychainErrorSource_followsTheRole() {
        XCTAssertEqual(SubscriptionConfiguration.Role.mainApp.keychainErrorSource, .browser)
        XCTAssertEqual(SubscriptionConfiguration.Role.vpnAppExtension.keychainErrorSource, .vpn)
        XCTAssertEqual(SubscriptionConfiguration.Role.vpnAgent.keychainErrorSource, .vpn)
        XCTAssertEqual(SubscriptionConfiguration.Role.pirAgent.keychainErrorSource, .pir)
        XCTAssertEqual(SubscriptionConfiguration.Role.vpnSystemExtension.keychainErrorSource, .vpn)
    }

    func testUnauthorizedResponses_areRetriedOnlyByTheAppAndTheAgents() {
        XCTAssertTrue(SubscriptionConfiguration.Role.mainApp.refreshesTokenOnUnauthorizedResponse)
        XCTAssertTrue(SubscriptionConfiguration.Role.vpnAgent.refreshesTokenOnUnauthorizedResponse)
        XCTAssertTrue(SubscriptionConfiguration.Role.pirAgent.refreshesTokenOnUnauthorizedResponse)
        XCTAssertFalse(SubscriptionConfiguration.Role.vpnAppExtension.refreshesTokenOnUnauthorizedResponse)
        XCTAssertFalse(SubscriptionConfiguration.Role.vpnSystemExtension.refreshesTokenOnUnauthorizedResponse)
    }

    func testSystemExtension_usesItsOwnTokenStorage_andSetsUpNoRecovery() async throws {
        let tokenStorage = MockTokenStorage()
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        try tokenStorage.saveTokenContainer(stored)

        let madeManager = SubscriptionFactory.makeVPNSystemExtension(environment: SubscriptionEnvironment(serviceEnvironment: .staging, purchasePlatform: .stripe),
                                                                      tokenStorage: tokenStorage,
                                                                      serviceEnvironment: { .staging },
                                                                      userDefaults: userDefaults,
                                                                      userAgent: "test",
                                                                      pixelHandler: MockPixelHandler(),
                                                                      wideEvent: WideEventMock(),
                                                                      shouldSuppressTokenRefreshFailure: { false },
                                                                      isVPNConnected: { nil })
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNil(subscriptionManager.tokenRecoveryCoordinator)
        let tokenContainer = try await subscriptionManager.getTokenContainer(policy: .local)
        XCTAssertEqual(tokenContainer, stored)
    }

    // MARK: - Unauthorized response

    func testUnauthorizedResponse_withNoStoredToken_throws() async {
        let authClient = MockOAuthClient()

        do {
            _ = try await SubscriptionFactory.accessTokenAfterUnauthorizedResponse(tokenStorage: MockTokenStorage(), authClient: authClient)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? OAuthClientError, .internalError("Missing refresh token"))
        }
        XCTAssertTrue(authClient.getTokensPolicies.isEmpty)
    }

    func testUnauthorizedResponse_withAnExpiredAccessToken_forcesARefreshTriggeredByTheBackend() async throws {
        let tokenStorage = MockTokenStorage(tokenContainer: OAuthTokensFactory.makeExpiredTokenContainer())
        let refreshed = OAuthTokensFactory.makeValidTokenContainer()
        let authClient = MockOAuthClient()
        authClient.getTokensResponse = .success(refreshed)

        let accessToken = try await SubscriptionFactory.accessTokenAfterUnauthorizedResponse(tokenStorage: tokenStorage, authClient: authClient)

        XCTAssertEqual(accessToken, refreshed.accessToken)
        XCTAssertEqual(authClient.getTokensPolicies, [.localForceRefresh])
        XCTAssertEqual(authClient.getTokensTriggers, [.backend])
    }

    func testUnauthorizedResponse_withAnUnexpiredAccessToken_retriesWithIt() async throws {
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        let authClient = MockOAuthClient()

        let accessToken = try await SubscriptionFactory.accessTokenAfterUnauthorizedResponse(tokenStorage: MockTokenStorage(tokenContainer: stored),
                                                                                             authClient: authClient)

        XCTAssertEqual(accessToken, stored.accessToken)
        XCTAssertTrue(authClient.getTokensPolicies.isEmpty)
    }

    // MARK: - Purchase overrides

    func testPurchaseOverrides_internalUserOnStaging_withNoOverride_areOff() {
        isInternalUser = true
        debugSettings.storefrontRegionOverride = nil

        XCTAssertEqual(enabledOverrides(on: .staging), [])
    }

    func testPurchaseOverrides_internalUserOnStaging_followTheStoredOverrides() {
        isInternalUser = true

        debugSettings.storefrontRegionOverride = .usa
        XCTAssertEqual(enabledOverrides(on: .staging), [.useSubscriptionUSARegionOverride])

        debugSettings.storefrontRegionOverride = .restOfWorld
        XCTAssertEqual(enabledOverrides(on: .staging), [.useSubscriptionROWRegionOverride])

        debugSettings.storefrontRegionOverride = nil
        debugSettings.noSubscriptionProductsOverride = true
        XCTAssertEqual(enabledOverrides(on: .staging), [.useSubscriptionNoProductsOverride])
    }

    func testPurchaseOverrides_forANonInternalUser_areOff() {
        debugSettings.storefrontRegionOverride = .usa
        debugSettings.noSubscriptionProductsOverride = true

        XCTAssertEqual(enabledOverrides(on: .staging), [])
    }

    func testPurchaseOverrides_onProduction_areOff() {
        isInternalUser = true
        debugSettings.storefrontRegionOverride = .restOfWorld
        debugSettings.noSubscriptionProductsOverride = true

        XCTAssertEqual(enabledOverrides(on: .production), [])
    }

    func testPurchaseOverrides_followTheInternalUserStateWhileRunning() {
        debugSettings.storefrontRegionOverride = .usa
        let flags = SubscriptionFactory.purchaseOverrideFlags(environment: SubscriptionEnvironment(serviceEnvironment: .staging, purchasePlatform: .appStore),
                                                              userDefaults: userDefaults,
                                                              isInternalUser: { [unowned self] in isInternalUser })

        XCTAssertFalse(flags.isFeatureOn(.useSubscriptionUSARegionOverride))
        isInternalUser = true
        XCTAssertTrue(flags.isFeatureOn(.useSubscriptionUSARegionOverride))
        isInternalUser = false
        XCTAssertFalse(flags.isFeatureOn(.useSubscriptionUSARegionOverride))
    }

    // MARK: - Helpers

    private func enabledOverrides(on serviceEnvironment: SubscriptionEnvironment.ServiceEnvironment) -> [SubscriptionFeatureFlags] {
        let flags = SubscriptionFactory.purchaseOverrideFlags(environment: SubscriptionEnvironment(serviceEnvironment: serviceEnvironment, purchasePlatform: .appStore),
                                                              userDefaults: userDefaults,
                                                              isInternalUser: { [unowned self] in isInternalUser })
        let all: [SubscriptionFeatureFlags] = [.useSubscriptionUSARegionOverride, .useSubscriptionROWRegionOverride, .useSubscriptionNoProductsOverride]
        return all.filter { flags.isFeatureOn($0) }
    }
}
