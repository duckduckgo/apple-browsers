//
//  SubscriptionManagerPendingActivationTests.swift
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

import JWTKit
import XCTest
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking

final class SubscriptionManagerPendingActivationTests: XCTestCase {

    private var oAuthClient: MockOAuthClient!
    private var endpointService: SubscriptionEndpointServiceMock!
    private var userDefaults: UserDefaults!
    private var manager: DefaultSubscriptionManager!
    private var getSubscriptionRequests = 0

    override func setUp() {
        super.setUp()
        executionTimeAllowance = 60
        oAuthClient = MockOAuthClient()
        endpointService = SubscriptionEndpointServiceMock()
        endpointService.getSubscriptionTierFeaturesResult = .success(GetSubscriptionTierFeaturesResponse(features: [:]))
        getSubscriptionRequests = 0
        endpointService.onGetSubscription = { [unowned self] _ in getSubscriptionRequests += 1 }
        userDefaults = UserDefaults(suiteName: "com.duckduckgo.subscriptionPendingActivationTests.\(UUID().uuidString)")!
        manager = makeManager(process: .browser)
    }

    override func tearDown() {
        oAuthClient = nil
        endpointService = nil
        userDefaults = nil
        manager = nil
        super.tearDown()
    }

    // MARK: - Marking

    func testWhenAStripePurchaseDoesNotActivateThenTheActivationIsPending() async throws {
        let recorder = SubscriptionUpdateRecorder(manager)

        try await completeStripePurchaseWithoutEntitlements()

        await recorder.settle()
        XCTAssertTrue(manager.isActivationPending)
        XCTAssertEqual(recorder.updates.last { $0.event == .activationPendingChanged }?.isActivationPending, true)
    }

    @available(macOS 12.0, iOS 15.0, *)
    func testWhenAnAppStorePurchaseIsMissingEntitlementsThenTheActivationIsPending() async throws {
        try await signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        endpointService.confirmPurchaseResult = .success(ConfirmPurchaseResponse(email: nil, subscription: SubscriptionMockFactory.appleSubscription))
        let flow = DefaultAppStorePurchaseFlow(subscriptionManager: manager,
                                               storePurchaseManager: StorePurchaseManagerMock(),
                                               appStoreRestoreFlow: AppStoreRestoreFlowMock(),
                                               wideEvent: nil)

        let result = await flow.completeSubscriptionPurchase(with: "jws", isFreeTrial: false, experimentAttribution: nil)

        XCTAssertEqual(result, .failure(.missingEntitlements))
        XCTAssertTrue(manager.isActivationPending)
    }

    func testWhenAStripePurchaseActivatesThenNoActivationIsPending() async throws {
        try await signIn(with: OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)

        _ = await DefaultStripePurchaseFlow(subscriptionManager: manager).completeSubscriptionPurchase()

        XCTAssertFalse(manager.isActivationPending)
    }

    // MARK: - Clearing

    func testWhenTheUserSignsOutThenNoActivationIsPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.signOut(notifyUI: true, userInitiated: true)

        await recorder.settle()
        XCTAssertFalse(manager.isActivationPending)
        XCTAssertEqual(recorder.updates.last { $0.event == .activationPendingChanged }?.isActivationPending, false)
    }

    func testWhenTheSessionIsClearedWithoutNotifyingThenNoActivationIsPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()

        await manager.signOut(notifyUI: false)

        XCTAssertFalse(manager.isActivationPending)
    }

    func testWhenTheUserStartsAnotherStripePurchaseThenTheEndOfThePendingActivationIsDelivered() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        let newAccount = makeTokenContainer(externalID: "new-account")
        oAuthClient.getTokensResponse = .success(newAccount)
        oAuthClient.onGetTokens = { [oAuthClient] in oAuthClient?.internalCurrentTokenContainer = newAccount }
        let recorder = SubscriptionUpdateRecorder(manager)

        _ = await DefaultStripePurchaseFlow(subscriptionManager: manager).prepareSubscriptionPurchase(emailAccessToken: nil)

        await recorder.settle()
        XCTAssertFalse(manager.isActivationPending)
        XCTAssertEqual(recorder.updates.last { $0.event == .activationPendingChanged }?.isActivationPending, false)
    }

    func testWhenAnotherAccountSignsInThenNoActivationIsPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()

        let otherAccount = makeTokenContainer(externalID: "other-account")
        oAuthClient.internalCurrentTokenContainer = otherAccount
        oAuthClient.getTokensResponse = .success(otherAccount)
        _ = try await manager.getTokenContainer(policy: .localValid)

        XCTAssertFalse(manager.isActivationPending)
    }

    func testWhenTheSameAccountGetsANewTokenThenTheActivationIsStillPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()

        _ = try await manager.getTokenContainer(policy: .localForceRefresh)

        XCTAssertTrue(manager.isActivationPending)
    }

    // MARK: - Activation check

    func testWhenNoActivationIsPendingThenTheCheckMakesNoRequest() async throws {
        try await signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        let tokenRequests = oAuthClient.getTokensPolicies.count

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        XCTAssertEqual(oAuthClient.getTokensPolicies.count, tokenRequests)
        XCTAssertEqual(getSubscriptionRequests, 0)
    }

    func testWhenTheBackendHasActivatedThePurchaseThenTheCheckEndsThePendingActivationAndDeliversTheUpdates() async throws {
        try await completeStripePurchaseWithoutEntitlements(backendSubscription: SubscriptionMockFactory.expiredStripeSubscription)
        let activated = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.getTokensResponse = .success(activated)
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: false)

        await recorder.settle()
        XCTAssertFalse(manager.isActivationPending)
        let events = recorder.updates.map(\.event)
        XCTAssertTrue(events.contains(.entitlementsChanged(userInitiated: false)))
        XCTAssertTrue(events.contains { event in
            guard case .subscriptionChanged(let subscription) = event else { return false }
            return subscription?.isActive == true
        })
        XCTAssertEqual(recorder.updates.suffix(2).map(\.event), [.activationPendingChanged, .purchased(isFreeTrial: nil)])
        let activationUpdate = try XCTUnwrap(recorder.updates.dropLast().last)
        XCTAssertEqual(activationUpdate.isActivationPending, false)
        XCTAssertEqual(activationUpdate.entitlements, activated.decodedAccessToken.subscriptionEntitlements)
    }

    @available(macOS 12.0, iOS 15.0, *)
    func testWhenAFreeTrialAppStorePurchaseActivatesLaterThenTheCheckReportsItAsAFreeTrialPurchase() async throws {
        try await signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        endpointService.confirmPurchaseResult = .success(ConfirmPurchaseResponse(email: nil, subscription: SubscriptionMockFactory.appleSubscription))
        let flow = DefaultAppStorePurchaseFlow(subscriptionManager: manager,
                                               storePurchaseManager: StorePurchaseManagerMock(),
                                               appStoreRestoreFlow: AppStoreRestoreFlowMock(),
                                               wideEvent: nil)
        let result = await flow.completeSubscriptionPurchase(with: "jws", isFreeTrial: true, experimentAttribution: nil)
        XCTAssertEqual(result, .failure(.missingEntitlements))
        oAuthClient.getTokensResponse = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: false)

        await recorder.settle()
        XCTAssertFalse(manager.isActivationPending)
        XCTAssertEqual(recorder.updates.map(\.event).filter { if case .purchased = $0 { return true } else { return false } },
                       [.purchased(isFreeTrial: true)])
    }

    func testWhenTheUserSignsOutWhileTheCheckWaitsForTheSubscriptionThenNoPurchaseIsReported() async throws {
        try await completeStripePurchaseWithoutEntitlements(backendSubscription: SubscriptionMockFactory.expiredStripeSubscription)
        oAuthClient.getTokensResponse = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        let manager = self.manager!
        endpointService.onGetSubscription = { _ in
            await manager.signOut(notifyUI: true, userInitiated: true)
        }
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        await recorder.settle()
        XCTAssertFalse(manager.isActivationPending)
        XCTAssertEqual(recorder.purchases, [])
    }

    func testWhenAPurchaseIsReportedWhileItsActivationIsPendingThenTheCheckDoesNotReportItAgain() async throws {
        try await completeStripePurchaseWithoutEntitlements(backendSubscription: SubscriptionMockFactory.expiredStripeSubscription)
        oAuthClient.getTokensResponse = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        let recorder = SubscriptionUpdateRecorder(manager)

        let result = await DefaultStripePurchaseFlow(subscriptionManager: manager).completeSubscriptionPurchase()
        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        await recorder.settle()
        guard case .success = result else { return XCTFail("Expected the purchase to activate, got \(result)") }
        XCTAssertFalse(manager.isActivationPending)
        XCTAssertEqual(recorder.purchases, [.purchased(isFreeTrial: nil)])
        XCTAssertEqual(recorder.updates.last { $0.event == .activationPendingChanged }?.isActivationPending, false)
    }

    func testWhenTheSubscriptionIsActiveButTheTokenHasNoEntitlementsThenTheActivationIsStillPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        XCTAssertTrue(manager.isActivationPending)
    }

    func testWhenTheTokenRefreshFailsWithANetworkErrorThenTheActivationIsStillPending() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        oAuthClient.getTokensResponse = .failure(URLError(.notConnectedToInternet))
        let recorder = SubscriptionUpdateRecorder(manager)

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        await recorder.settle()
        XCTAssertTrue(manager.isActivationPending)
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(recorder.updates, [])
    }

    func testWhenTheSubscriptionRequestFailsWithAServerErrorThenTheActivationIsStillPending() async throws {
        try await completeStripePurchaseWithoutEntitlements(backendSubscription: SubscriptionMockFactory.expiredStripeSubscription)
        oAuthClient.getTokensResponse = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .failure(.invalidResponseCode(.internalServerError))

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)

        XCTAssertTrue(manager.isActivationPending)
        XCTAssertTrue(manager.isSubscriptionPresent())
    }

    func testWhenChecksRunConcurrentlyThenTheyShareOneRequest() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        let requestsBefore = getSubscriptionRequests
        let tokenRefreshesBefore = forceRefreshCount
        let firstRequestStarted = expectation(description: "First request started")
        let release = DispatchSemaphore(value: 0)
        endpointService.onGetSubscription = { [unowned self] _ in
            getSubscriptionRequests += 1
            firstRequestStarted.fulfill()
            release.wait()
        }

        let manager = self.manager!
        let first = Task { await manager.activatePendingSubscriptionIfNeeded(userInitiated: true) }
        await fulfillment(of: [firstRequestStarted], timeout: 5)
        let others = (0..<3).map { _ in Task { await manager.activatePendingSubscriptionIfNeeded(userInitiated: true) } }
        try await Task.sleep(nanoseconds: 300_000_000)
        release.signal()
        await first.value
        for other in others { await other.value }

        XCTAssertEqual(forceRefreshCount - tokenRefreshesBefore, 1)
        XCTAssertEqual(getSubscriptionRequests - requestsBefore, 1)
    }

    func testWhenTheAppChecksAgainWithinAMinuteThenNoRequestIsMadeButAUserCheckStillRuns() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        let requestsBefore = getSubscriptionRequests

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: false)
        await manager.activatePendingSubscriptionIfNeeded(userInitiated: false)
        XCTAssertEqual(getSubscriptionRequests - requestsBefore, 1)

        await manager.activatePendingSubscriptionIfNeeded(userInitiated: true)
        XCTAssertEqual(getSubscriptionRequests - requestsBefore, 2)
    }

    func testWhenTheAppLaunchesWithAPendingActivationThenLoadingTheInitialDataActivatesIt() async throws {
        try await completeStripePurchaseWithoutEntitlements(backendSubscription: SubscriptionMockFactory.expiredStripeSubscription)
        oAuthClient.getTokensResponse = .success(OAuthTokensFactory.makeValidTokenContainerWithEntitlements())
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        let relaunched = makeManager(process: .browser)

        await relaunched.loadInitialData()

        XCTAssertFalse(relaunched.isActivationPending)
    }

    // MARK: - Processes

    func testWhenAStripePurchaseDoesNotActivateInAnotherProcessThenNoActivationIsPending() async throws {
        for process in [SubscriptionProcess.vpn, .pir, .vpnTunnel] {
            let agent = makeManager(process: process)
            let token = OAuthTokensFactory.makeValidTokenContainer()
            oAuthClient.internalCurrentTokenContainer = token
            oAuthClient.getTokensResponse = .success(token)
            endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)

            _ = await DefaultStripePurchaseFlow(subscriptionManager: agent).completeSubscriptionPurchase()

            XCTAssertFalse(agent.isActivationPending, "\(process)")
            XCTAssertFalse(manager.isActivationPending, "\(process)")
        }
    }

    func testWhenAnotherProcessSignsOutOrSeesAnotherAccountThenTheBrowsersPendingActivationIsKept() async throws {
        try await completeStripePurchaseWithoutEntitlements()
        for process in [SubscriptionProcess.vpn, .pir, .vpnTunnel] {
            let agent = makeManager(process: process)
            XCTAssertTrue(agent.isActivationPending, "\(process)")

            oAuthClient.getTokensResponse = .success(makeTokenContainer(externalID: "other-account"))
            _ = try? await agent.getTokenContainer(policy: .localValid)
            await agent.signOut(notifyUI: true, userInitiated: true)
            await agent.activatePendingSubscriptionIfNeeded(userInitiated: true)

            XCTAssertTrue(manager.isActivationPending, "\(process)")
        }
    }

    // MARK: - Helpers

    private var forceRefreshCount: Int {
        oAuthClient.getTokensPolicies.filter { $0 == .localForceRefresh }.count
    }

    private func makeManager(process: SubscriptionProcess) -> DefaultSubscriptionManager {
        DefaultSubscriptionManager(oAuthClient: oAuthClient,
                                   userDefaults: userDefaults,
                                   subscriptionEndpointService: endpointService,
                                   subscriptionCachingService: SubscriptionCachingServiceMock(),
                                   subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .stripe),
                                   process: process,
                                   pixelHandler: MockPixelHandler(),
                                   initForPurchase: false)
    }

    /// Signs the user in with `token`, which every later token request returns.
    private func signIn(with token: TokenContainer) async throws {
        oAuthClient.internalCurrentTokenContainer = token
        oAuthClient.getTokensResponse = .success(token)
        _ = try await manager.getTokenContainer(policy: .localValid)
    }

    /// Signs in and completes a Stripe purchase whose token never gets entitlements.
    /// - Parameter backendSubscription: The subscription the backend returns during the purchase.
    private func completeStripePurchaseWithoutEntitlements(backendSubscription: DuckDuckGoSubscription = SubscriptionMockFactory.appleSubscription) async throws {
        try await signIn(with: OAuthTokensFactory.makeValidTokenContainer())
        endpointService.getSubscriptionResult = .success(backendSubscription)
        let result = await DefaultStripePurchaseFlow(subscriptionManager: manager).completeSubscriptionPurchase()
        guard case .failure(.missingEntitlements) = result else {
            return XCTFail("Expected the purchase not to activate, got \(result)")
        }
    }

    private func makeTokenContainer(externalID: String) -> TokenContainer {
        let valid = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let access = valid.decodedAccessToken
        let decodedAccessToken = JWTAccessToken(exp: access.exp,
                                                iat: access.iat,
                                                sub: SubjectClaim(value: externalID),
                                                aud: access.aud,
                                                iss: access.iss,
                                                jti: access.jti,
                                                scope: access.scope,
                                                api: access.api,
                                                email: access.email,
                                                entitlements: access.entitlements)
        return TokenContainer(accessToken: "other-access-token",
                              refreshToken: "other-refresh-token",
                              decodedAccessToken: decodedAccessToken,
                              decodedRefreshToken: valid.decodedRefreshToken)
    }
}

private extension SubscriptionUpdateRecorder {
    /// The `.purchased` events recorded so far.
    var purchases: [SubscriptionEvent] {
        updates.map(\.event).filter { if case .purchased = $0 { return true } else { return false } }
    }
}
