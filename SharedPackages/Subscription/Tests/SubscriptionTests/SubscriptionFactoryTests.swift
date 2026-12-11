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

    /// A keychain access group no test process is entitled to, so a stack built on the real keychain can never reach a stored item.
    private static let unreachableKeychainType = KeychainType.dataProtection(.named("com.duckduckgo.subscription.SubscriptionFactoryTests"))
    private static let environment = SubscriptionEnvironment(serviceEnvironment: .staging, purchasePlatform: .stripe)
    private static let isUserAuthenticatedKey = "com.duckduckgo.subscription.isUserAuthenticated"
    private static let isUserAuthenticatedReconciledKey = "com.duckduckgo.subscription.isUserAuthenticatedReconciled"

    private var userDefaults: UserDefaults!
    private var debugSettings: SubscriptionDebugSettings { SubscriptionDebugSettings(userDefaults: userDefaults) }
    private var keychain: KeychainOperationsMock!
    private var pixelHandler: RecordingPixelHandler!
    private var isInternalUser = false
    private var isBackupTokenEnabled = false

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: "SubscriptionFactoryTests.\(UUID().uuidString)")!
        keychain = KeychainOperationsMock()
        pixelHandler = RecordingPixelHandler()
        isInternalUser = false
        isBackupTokenEnabled = false
    }

    override func tearDown() {
        userDefaults = nil
        keychain = nil
        pixelHandler = nil
        super.tearDown()
    }

    // MARK: - Roles built through the public builders

    func testMainApp_setsUpTokenRecovery_andRetriesUnauthorizedResponses() throws {
        let madeManager = SubscriptionFactory.makeMainApp(environment: Self.environment,
                                                          keychainType: Self.unreachableKeychainType,
                                                          userDefaults: userDefaults,
                                                          userAgent: "test",
                                                          pixelHandler: pixelHandler,
                                                          wideEvent: WideEventMock(),
                                                          features: SubscriptionFeatures(isBackupTokenEnabled: { true }))
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNotNil(subscriptionManager.tokenRecoveryCoordinator)
        XCTAssertTrue(retriesUnauthorizedResponses(subscriptionManager))
    }

    func testVPNAppExtension_setsUpNoRecoveryNorBackup_andDoesNotRetryUnauthorizedResponses() async throws {
        let madeManager = SubscriptionFactory.makeVPNAppExtension(environment: Self.environment,
                                                                  keychainType: Self.unreachableKeychainType,
                                                                  userDefaults: userDefaults,
                                                                  userAgent: "test",
                                                                  pixelHandler: pixelHandler,
                                                                  wideEvent: WideEventMock(),
                                                                  shouldSuppressTokenRefreshFailure: { false },
                                                                  isVPNConnected: { nil })
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNil(subscriptionManager.tokenRecoveryCoordinator)
        let restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .unavailable)
        XCTAssertFalse(retriesUnauthorizedResponses(subscriptionManager))
    }

    func testVPNAgent_setsUpNoRecoveryNorBackup_andRetriesUnauthorizedResponses() async throws {
        let madeManager = SubscriptionFactory.makeVPNAgent(environment: Self.environment,
                                                           keychainType: Self.unreachableKeychainType,
                                                           userDefaults: userDefaults,
                                                           userAgent: "test",
                                                           pixelHandler: pixelHandler,
                                                           wideEvent: WideEventMock())
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNil(subscriptionManager.tokenRecoveryCoordinator)
        let restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .unavailable)
        XCTAssertTrue(retriesUnauthorizedResponses(subscriptionManager))
    }

    func testPIRAgent_setsUpNoRecoveryNorBackup_andRetriesUnauthorizedResponses() async throws {
        let madeManager = SubscriptionFactory.makePIRAgent(environment: Self.environment,
                                                           keychainType: Self.unreachableKeychainType,
                                                           userDefaults: userDefaults,
                                                           userAgent: "test",
                                                           pixelHandler: pixelHandler,
                                                           wideEvent: WideEventMock())
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNil(subscriptionManager.tokenRecoveryCoordinator)
        let restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .unavailable)
        XCTAssertTrue(retriesUnauthorizedResponses(subscriptionManager))
    }

    func testVPNSystemExtension_setsUpNoRecoveryNorBackup_andDoesNotRetryUnauthorizedResponses() async throws {
        let madeManager = SubscriptionFactory.makeVPNSystemExtension(environment: Self.environment,
                                                                     tokenStorage: MockTokenStorage(),
                                                                     serviceEnvironment: { .staging },
                                                                     userDefaults: userDefaults,
                                                                     userAgent: "test",
                                                                     pixelHandler: pixelHandler,
                                                                     wideEvent: WideEventMock(),
                                                                     shouldSuppressTokenRefreshFailure: { false },
                                                                     isVPNConnected: { nil })
        let subscriptionManager = try XCTUnwrap(madeManager as? DefaultSubscriptionManager)

        XCTAssertNil(subscriptionManager.tokenRecoveryCoordinator)
        let restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .unavailable)
        XCTAssertFalse(retriesUnauthorizedResponses(subscriptionManager))
    }

    // MARK: - Process of each role

    func testEachRole_runsTheManagerInItsProcess() {
        let expectedProcesses: [(SubscriptionConfiguration.Role, SubscriptionProcess)] = [(.mainApp, .browser),
                                                                                         (.vpnAgent, .vpn),
                                                                                         (.vpnAppExtension, .vpnTunnel),
                                                                                         (.vpnSystemExtension, .vpnTunnel),
                                                                                         (.pirAgent, .pir)]
        for (role, expectedProcess) in expectedProcesses {
            XCTAssertEqual(role.subscriptionProcess, expectedProcess, "\(role)")
        }
    }

    func testBuilders_startTheTunnelsSignedIn_andTheOthersOnTheSharedFlag() {
        for isSignedIn in [false, true] {
            userDefaults.set(isSignedIn, forKey: Self.isUserAuthenticatedKey)
            userDefaults.set(true, forKey: Self.isUserAuthenticatedReconciledKey)

            let mainApp = SubscriptionFactory.makeMainApp(environment: Self.environment,
                                                          keychainType: Self.unreachableKeychainType,
                                                          userDefaults: userDefaults,
                                                          userAgent: "test",
                                                          pixelHandler: pixelHandler,
                                                          wideEvent: WideEventMock(),
                                                          features: SubscriptionFeatures())
            let vpnAgent = SubscriptionFactory.makeVPNAgent(environment: Self.environment,
                                                            keychainType: Self.unreachableKeychainType,
                                                            userDefaults: userDefaults,
                                                            userAgent: "test",
                                                            pixelHandler: pixelHandler,
                                                            wideEvent: WideEventMock())
            let pirAgent = SubscriptionFactory.makePIRAgent(environment: Self.environment,
                                                            keychainType: Self.unreachableKeychainType,
                                                            userDefaults: userDefaults,
                                                            userAgent: "test",
                                                            pixelHandler: pixelHandler,
                                                            wideEvent: WideEventMock())
            let vpnAppExtension = SubscriptionFactory.makeVPNAppExtension(environment: Self.environment,
                                                                          keychainType: Self.unreachableKeychainType,
                                                                          userDefaults: userDefaults,
                                                                          userAgent: "test",
                                                                          pixelHandler: pixelHandler,
                                                                          wideEvent: WideEventMock(),
                                                                          shouldSuppressTokenRefreshFailure: { false },
                                                                          isVPNConnected: { nil })
            let vpnSystemExtension = SubscriptionFactory.makeVPNSystemExtension(environment: Self.environment,
                                                                                tokenStorage: MockTokenStorage(),
                                                                                serviceEnvironment: { .staging },
                                                                                userDefaults: userDefaults,
                                                                                userAgent: "test",
                                                                                pixelHandler: pixelHandler,
                                                                                wideEvent: WideEventMock(),
                                                                                shouldSuppressTokenRefreshFailure: { false },
                                                                                isVPNConnected: { nil })

            XCTAssertEqual(mainApp.isUserAuthenticated, isSignedIn)
            XCTAssertEqual(vpnAgent.isUserAuthenticated, isSignedIn)
            XCTAssertEqual(pirAgent.isUserAuthenticated, isSignedIn)
            XCTAssertTrue(vpnAppExtension.isUserAuthenticated)
            XCTAssertTrue(vpnSystemExtension.isUserAuthenticated)
        }
    }

    // MARK: - Roles built on a test keychain

    func testBackupToken_isUsedOnlyByTheMainApp() async throws {
        isBackupTokenEnabled = true
        let backup = OAuthTokensFactory.makeDeadTokenContainer()

        for role in [SubscriptionConfiguration.Role.mainApp, .vpnAppExtension, .vpnAgent, .pirAgent] {
            keychain.reset()
            try backupStorage().saveTokenContainer(backup)
            let subscriptionManager = makeOnTestKeychain(role)

            let restoreError = await backupRestoreError(subscriptionManager)

            if role.isMainApp {
                XCTAssertEqual(restoreError, .expired, "\(role)")
                XCTAssertNil(try backupStorage().getTokenContainer(), "\(role)")
            } else {
                XCTAssertEqual(restoreError, .unavailable, "\(role)")
                XCTAssertEqual(try backupStorage().getTokenContainer(), backup, "\(role)")
            }
        }
    }

    func testBackupTokenFlag_isReadOnEveryUse_onOffOn() async throws {
        let backup = OAuthTokensFactory.makeDeadTokenContainer()
        let subscriptionManager = makeOnTestKeychain(.mainApp)

        isBackupTokenEnabled = true
        try backupStorage().saveTokenContainer(backup)
        var restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .expired)
        XCTAssertNil(try backupStorage().getTokenContainer())

        isBackupTokenEnabled = false
        try backupStorage().saveTokenContainer(backup)
        restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .unavailable)
        XCTAssertEqual(try backupStorage().getTokenContainer(), backup)

        isBackupTokenEnabled = true
        restoreError = await backupRestoreError(subscriptionManager)
        XCTAssertEqual(restoreError, .expired)
        XCTAssertNil(try backupStorage().getTokenContainer())
    }

    func testKeychainErrors_reportTheProcessOfTheRole() {
        let expectedSources: [(SubscriptionConfiguration.Role, KeychainErrorSource)] = [(.mainApp, .browser),
                                                                                        (.vpnAppExtension, .vpn),
                                                                                        (.vpnAgent, .vpn),
                                                                                        (.pirAgent, .pir)]
        for (role, expectedSource) in expectedSources {
            pixelHandler = RecordingPixelHandler()
            keychain.reset()
            keychain.shouldFailCopyMatching = true
            keychain.copyMatchingFailureStatus = errSecInteractionNotAllowed
            let subscriptionManager = makeOnTestKeychain(role)

            XCTAssertEqual(subscriptionManager.localTokenState(), .readError, "\(role)")

            let expectedError = SubscriptionPixelType.keychainAccessError(.getAuthToken, .keychainLookupFailure(errSecInteractionNotAllowed), expectedSource)
            let reportedErrors = pixelHandler.keychainAccessErrors
            XCTAssertFalse(reportedErrors.isEmpty, "\(role)")
            XCTAssertTrue(reportedErrors.allSatisfy { $0 == expectedError }, "\(role): \(reportedErrors)")
        }
    }

    func testStoredToken_marksTheUserSignedInOnlyInTheMainApp() throws {
        for role in [SubscriptionConfiguration.Role.mainApp, .vpnAgent, .pirAgent] {
            userDefaults = UserDefaults(suiteName: "SubscriptionFactoryTests.\(UUID().uuidString)")!
            keychain.reset()
            try tokenStorage().saveTokenContainer(OAuthTokensFactory.makeValidTokenContainer())

            let subscriptionManager = makeOnTestKeychain(role)

            XCTAssertEqual(subscriptionManager.isUserAuthenticated, role.isMainApp, "\(role)")
            XCTAssertEqual(userDefaults.bool(forKey: Self.isUserAuthenticatedKey), role.isMainApp, "\(role)")
        }
    }

    func testUnauthorizedResponse_isRetriedWithTheRolesStoredToken() async throws {
        let stored = OAuthTokensFactory.makeValidTokenContainer()
        let request = try XCTUnwrap(APIRequestV2(url: URL(string: "https://example.com")!))

        for role in [SubscriptionConfiguration.Role.mainApp, .vpnAgent, .pirAgent] {
            keychain.reset()
            try tokenStorage().saveTokenContainer(stored)
            let subscriptionManager = makeOnTestKeychain(role)
            let refresh = try XCTUnwrap(subscriptionAPIService(subscriptionManager).authorizationRefresherCallback, "\(role)")

            let accessToken = try await refresh(request)

            XCTAssertEqual(accessToken, stored.accessToken, "\(role)")
        }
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

    private func makeOnTestKeychain(_ role: SubscriptionConfiguration.Role) -> DefaultSubscriptionManager {
        let configuration = SubscriptionConfiguration(environment: Self.environment,
                                                      role: role,
                                                      keychainType: Self.unreachableKeychainType,
                                                      userDefaults: userDefaults,
                                                      userAgent: "test",
                                                      pixelHandler: pixelHandler,
                                                      wideEvent: WideEventMock(),
                                                      features: SubscriptionFeatures(isBackupTokenEnabled: { [unowned self] in isBackupTokenEnabled }))
        return SubscriptionFactory.make(configuration, keychainOperations: keychain)
    }

    private func tokenStorage() -> SubscriptionTokenKeychainStorage {
        keychainStorage(field: .tokenContainer)
    }

    private func backupStorage() -> SubscriptionTokenKeychainStorage {
        keychainStorage(field: .backupTokenContainer)
    }

    private func keychainStorage(field: SubscriptionTokenKeychainStorage.SubscriptionKeychainField) -> SubscriptionTokenKeychainStorage {
        let keychainManager = KeychainManager(keychainOperations: keychain,
                                              attributes: SubscriptionTokenKeychainStorage.defaultAttributes(keychainType: Self.unreachableKeychainType),
                                              pixelHandler: MockPixelHandler())
        return SubscriptionTokenKeychainStorage(keychainManager: keychainManager, userDefaults: userDefaults, field: field, errorEventsHandler: { _, _ in })
    }

    private func backupRestoreError(_ subscriptionManager: DefaultSubscriptionManager) async -> TokenBackupError? {
        do {
            _ = try await subscriptionManager.oAuthClient.restoreFromBackup(expectedExternalID: nil)
            XCTFail("Expected the backup restore to fail")
            return nil
        } catch {
            return error as? TokenBackupError
        }
    }

    private func subscriptionAPIService(_ subscriptionManager: DefaultSubscriptionManager) throws -> APIService {
        try XCTUnwrap(subscriptionManager.subscriptionEndpointService as? DefaultSubscriptionEndpointService).apiService
    }

    private func retriesUnauthorizedResponses(_ subscriptionManager: DefaultSubscriptionManager) -> Bool {
        (try? subscriptionAPIService(subscriptionManager).authorizationRefresherCallback) != nil
    }

    private func enabledOverrides(on serviceEnvironment: SubscriptionEnvironment.ServiceEnvironment) -> [SubscriptionFeatureFlags] {
        let flags = SubscriptionFactory.purchaseOverrideFlags(environment: SubscriptionEnvironment(serviceEnvironment: serviceEnvironment, purchasePlatform: .appStore),
                                                              userDefaults: userDefaults,
                                                              isInternalUser: { [unowned self] in isInternalUser })
        let all: [SubscriptionFeatureFlags] = [.useSubscriptionUSARegionOverride, .useSubscriptionROWRegionOverride, .useSubscriptionNoProductsOverride]
        return all.filter { flags.isFeatureOn($0) }
    }
}

private final class RecordingPixelHandler: SubscriptionPixelHandling {

    private let lock = NSLock()
    private var pixels: [SubscriptionPixelType] = []

    var keychainAccessErrors: [SubscriptionPixelType] {
        lock.withLock {
            pixels.filter {
                if case .keychainAccessError = $0 { return true }
                return false
            }
        }
    }

    func handle(pixel: SubscriptionPixelType) {
        lock.withLock { pixels.append(pixel) }
    }
}
