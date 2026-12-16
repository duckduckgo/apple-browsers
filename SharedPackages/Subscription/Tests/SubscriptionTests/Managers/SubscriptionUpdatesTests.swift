//
//  SubscriptionUpdatesTests.swift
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

import Combine
import XCTest
@_spi(Testing) @_spi(SubscriptionDebug) @testable import Subscription
@_spi(Testing) @testable import Networking

final class SubscriptionUpdatesTests: XCTestCase {

    private var oAuthClient: MockOAuthClient!
    private var endpointService: SubscriptionEndpointServiceMock!
    private var userDefaults: UserDefaults!
    private var manager: DefaultSubscriptionManager!

    override func setUp() {
        super.setUp()
        executionTimeAllowance = 60
        oAuthClient = MockOAuthClient()
        endpointService = SubscriptionEndpointServiceMock()
        userDefaults = UserDefaults(suiteName: "com.duckduckgo.subscriptionUpdatesTests.\(UUID().uuidString)")!
        manager = DefaultSubscriptionManager(oAuthClient: oAuthClient,
                                             userDefaults: userDefaults,
                                             subscriptionEndpointService: endpointService,
                                             subscriptionCachingService: SubscriptionCachingServiceMock(),
                                             subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore),
                                             process: .browser,
                                             pixelHandler: MockPixelHandler(),
                                             initForPurchase: false)
    }

    override func tearDown() {
        oAuthClient = nil
        endpointService = nil
        userDefaults = nil
        manager = nil
        super.tearDown()
    }

    func testWhenAStreamStartsThenTheFirstUpdateIsTheCurrentState() async throws {
        try await signIn()
        let entitlements = manager.cachedUserEntitlements

        let updates = await collect(1, from: manager.subscriptionUpdates())

        XCTAssertEqual(updates, [SubscriptionUpdate(event: .current, isAuthenticated: true, entitlements: entitlements)])
    }

    func testWhenTheUserSignsInThenTheUpdatesCarryTheNewState() async throws {
        let stream = manager.subscriptionUpdates()

        try await signIn()

        let updates = await collect(3, from: stream)
        let entitlements = manager.cachedUserEntitlements
        XCTAssertFalse(entitlements.isEmpty)
        XCTAssertEqual(updates, [
            SubscriptionUpdate(event: .current, isAuthenticated: false, entitlements: []),
            SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: entitlements),
            SubscriptionUpdate(event: .entitlementsChanged(userInitiated: false), isAuthenticated: true, entitlements: entitlements)
        ])
    }

    func testWhenTheUserSignsOutThenTheUpdatesCarryTheSignedOutState() async throws {
        try await signIn()
        let stream = manager.subscriptionUpdates()

        await manager.signOut(notifyUI: true, userInitiated: true)

        let updates = await collect(3, from: stream)
        XCTAssertEqual(Array(updates.dropFirst()), [
            SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: false, entitlements: []),
            SubscriptionUpdate(event: .entitlementsChanged(userInitiated: true), isAuthenticated: false, entitlements: [])
        ])
        XCTAssertFalse(manager.isUserAuthenticated)
    }

    func testWhenTheUserSignsOutWithoutNotifyingTheUIThenNoUpdateIsDeliveredAndTheNextUpdateHasTheNewState() async throws {
        try await signIn()
        let stream = manager.subscriptionUpdates()

        await manager.signOut(notifyUI: false, userInitiated: false)
        try await signIn()

        let updates = await collect(3, from: stream)
        XCTAssertEqual(updates.map(\.event), [.current, .authenticationChanged, .entitlementsChanged(userInitiated: false)])
        XCTAssertTrue(updates[2].isAuthenticated)
    }

    func testWhenTheStateDoesNotChangeThenNoUpdateIsDelivered() async throws {
        try await signIn()
        let stream = manager.subscriptionUpdates()

        // Getting the same token again changes nothing
        _ = try await manager.getTokenContainer(policy: .localValid)
        await manager.signOut(notifyUI: true, userInitiated: false)

        let updates = await collect(2, from: stream)
        XCTAssertEqual(updates.map(\.event), [.current, .authenticationChanged])
    }

    func testWhenTheSubscriptionIsIngestedThenTheUpdateCarriesIt() async throws {
        let stream = manager.subscriptionUpdates()
        let subscription = SubscriptionMockFactory.appleSubscription
        endpointService.getSubscriptionTierFeaturesResult = .success(GetSubscriptionTierFeaturesResponse(features: [:]))

        _ = try await manager.ingestSubscription(subscription)

        let updates = await collect(2, from: stream)
        guard case .subscriptionChanged(let delivered) = updates.last?.event else {
            return XCTFail("Expected subscriptionChanged, got \(String(describing: updates.last))")
        }
        XCTAssertEqual(delivered?.productId, subscription.productId)
    }

    func testWhenAPurchaseIsReportedThenThePurchasedUpdateCarriesTheTrialAndTheCurrentState() async throws {
        try await signIn()
        let entitlements = manager.cachedUserEntitlements
        let stream = manager.subscriptionUpdates()

        manager.reportPurchase(isFreeTrial: true)
        manager.reportPurchase(isFreeTrial: nil)

        let updates = await collect(3, from: stream)
        XCTAssertEqual(Array(updates.dropFirst()), [
            SubscriptionUpdate(event: .purchased(isFreeTrial: true), isAuthenticated: true, entitlements: entitlements),
            SubscriptionUpdate(event: .purchased(isFreeTrial: nil), isAuthenticated: true, entitlements: entitlements)
        ])
    }

    func testWhenTheStateChangesConcurrentlyThenEachUpdateCarriesTheStateItsChangeLeft() async {
        // Each change flips the flag, so updates delivered in the order the state changed alternate between true and false
        let state = LockedFlag()
        let broadcaster = SubscriptionUpdateBroadcaster { (state.value, [], false) }
        let stream = broadcaster.updates()
        let changes = 200

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<changes {
                group.addTask {
                    broadcaster.update {
                        state.toggle()
                        return [.authenticationChanged]
                    }
                }
            }
        }

        let updates = await collect(changes + 1, from: stream)
        XCTAssertEqual(updates.first?.event, .current)
        XCTAssertFalse(updates[0].isAuthenticated)
        for (index, update) in updates.enumerated().dropFirst() {
            XCTAssertEqual(update.isAuthenticated, !index.isMultiple(of: 2), "Update \(index) is out of order")
        }
        XCTAssertEqual(updates.last?.isAuthenticated, state.value)
    }

    func testWhenTheSubscriptionIsCachedConcurrentlyThenTheUpdatesArriveInTheOrderTheCacheChanged() async throws {
        let cache = RecordingSubscriptionCache()
        let manager = DefaultSubscriptionManager(oAuthClient: oAuthClient,
                                                 userDefaults: userDefaults,
                                                 subscriptionEndpointService: endpointService,
                                                 subscriptionCachingService: cache,
                                                 subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .production, purchasePlatform: .appStore),
                                                 process: .browser,
                                                 pixelHandler: MockPixelHandler(),
                                                 initForPurchase: false)
        endpointService.getSubscriptionTierFeaturesResult = .success(GetSubscriptionTierFeaturesResponse(features: [:]))
        let stream = manager.subscriptionUpdates()
        let changes = 100

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<changes {
                group.addTask {
                    _ = try? await manager.ingestSubscription(SubscriptionMockFactory.subscription(status: .autoRenewable))
                }
            }
        }

        let delivered = await collect(changes + 1, from: stream).dropFirst().map { update -> String? in
            guard case .subscriptionChanged(let subscription) = update.event else { return nil }
            return subscription?.productId
        }
        XCTAssertEqual(delivered, cache.writtenProductIds)
        XCTAssertEqual(delivered.last, cache.get()?.productId)
    }

    func testWhenASignedOutUserRestoresAPurchaseThenTheyAreSignedInWithItsEntitlementsBeforeTheSubscriptionUpdate() async throws {
        let token = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let entitlements = token.decodedAccessToken.subscriptionEntitlements
        XCTAssertFalse(entitlements.isEmpty)
        oAuthClient.activateWithPlatformSignatureResponse = .success(token)
        // The OAuth client stores the token it activates
        oAuthClient.internalCurrentTokenContainer = token
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.appleSubscription)
        endpointService.getSubscriptionTierFeaturesResult = .success(GetSubscriptionTierFeaturesResponse(features: [:]))
        let recorder = SubscriptionUpdateRecorder(manager)

        _ = try await manager.getSubscriptionFrom(lastTransactionJWSRepresentation: "jws")

        await recorder.settle()
        XCTAssertTrue(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, entitlements)
        let updates = recorder.updates
        XCTAssertEqual(updates.count, 3)
        XCTAssertEqual(Array(updates.prefix(2)), [
            SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: entitlements),
            SubscriptionUpdate(event: .entitlementsChanged(userInitiated: false), isAuthenticated: true, entitlements: entitlements)
        ])
        guard let last = updates.last, case .subscriptionChanged(let delivered) = last.event else {
            return XCTFail("Expected subscriptionChanged last, got \(String(describing: updates.last))")
        }
        XCTAssertEqual(delivered?.productId, SubscriptionMockFactory.appleSubscription.productId)
        XCTAssertTrue(last.isAuthenticated)
        XCTAssertEqual(last.entitlements, entitlements)
    }

    func testWhenRestoringAPurchaseFailsToActivateThenTheSignedOutStateIsUnchanged() async throws {
        oAuthClient.activateWithPlatformSignatureResponse = .failure(OAuthClientError.missingTokenContainer)
        let recorder = SubscriptionUpdateRecorder(manager)

        do {
            _ = try await manager.getSubscriptionFrom(lastTransactionJWSRepresentation: "jws")
            XCTFail("Expected the activation error")
        } catch {}

        await recorder.settle()
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, [])
        XCTAssertEqual(recorder.updates, [])
    }

    @available(iOS 15.0, macOS 12.0, *)
    func testWhenASignedOutUserRestoresAnExpiredPurchaseThenTheyStaySignedOutAndNoUpdateIsDelivered() async throws {
        let restoreFlow = makeRestoreFlowForExpiredPurchase()
        let recorder = SubscriptionUpdateRecorder(manager)

        let result = await restoreFlow.restoreAccountFromPastPurchase()

        await recorder.settle()
        XCTAssertEqual(result, .failure(.subscriptionExpired))
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, [])
        XCTAssertNil(oAuthClient.internalCurrentTokenContainer)
        XCTAssertEqual(recorder.updates, [])
    }

    @available(iOS 15.0, macOS 12.0, *)
    func testWhenASignedInUserRestoresAnExpiredPurchaseThenTheUpdatesEndSignedOut() async throws {
        let signedIn = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.internalCurrentTokenContainer = signedIn
        oAuthClient.getTokensResponse = .success(signedIn)
        _ = try await manager.getTokenContainer(policy: .localValid)
        XCTAssertTrue(manager.isUserAuthenticated)
        let restoreFlow = makeRestoreFlowForExpiredPurchase()
        let recorder = SubscriptionUpdateRecorder(manager)

        let result = await restoreFlow.restoreAccountFromPastPurchase()

        await recorder.settle()
        XCTAssertEqual(result, .failure(.subscriptionExpired))
        XCTAssertFalse(manager.isUserAuthenticated)
        XCTAssertEqual(manager.cachedUserEntitlements, [])
        XCTAssertEqual(recorder.updates.filter { $0.event == .authenticationChanged }.map(\.isAuthenticated), [false])
        XCTAssertEqual(recorder.updates.last?.isAuthenticated, false)
        XCTAssertEqual(recorder.updates.last?.entitlements, [])
    }

    /// Makes a restore flow whose App Store transaction activates an account with an expired subscription.
    @available(iOS 15.0, macOS 12.0, *)
    private func makeRestoreFlowForExpiredPurchase() -> DefaultAppStoreRestoreFlow {
        let token = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.activateWithPlatformSignatureResponse = .success(token)
        // The OAuth client stores the token it activates
        oAuthClient.onActivate = { [oAuthClient] in oAuthClient?.internalCurrentTokenContainer = token }
        endpointService.getSubscriptionResult = .success(SubscriptionMockFactory.expiredSubscription)
        endpointService.getSubscriptionTierFeaturesResult = .success(GetSubscriptionTierFeaturesResponse(features: [:]))
        let storePurchaseManager = StorePurchaseManagerMock()
        storePurchaseManager.mostRecentTransactionResult = "jws"
        return DefaultAppStoreRestoreFlow(subscriptionManager: manager,
                                          storePurchaseManager: storePurchaseManager,
                                          pendingTransactionHandler: nil)
    }

    func testWhenAStreamEndsThenLaterChangesStillReachTheOtherStreams() async throws {
        let ended = manager.subscriptionUpdates()
        let open = manager.subscriptionUpdates()
        let endedTask = Task { await collect(1, from: ended) }
        _ = await endedTask.value

        try await signIn()

        let updates = await collect(3, from: open)
        XCTAssertEqual(updates.map(\.event), [.current, .authenticationChanged, .entitlementsChanged(userInitiated: false)])
    }

    @MainActor
    func testWhenObservingThenTheHandlerReceivesTheChangesButNotTheCurrentState() async throws {
        try await signIn()
        var received: [SubscriptionUpdate] = []
        let delivered = expectation(description: "Sign-out delivered")
        delivered.expectedFulfillmentCount = 2
        let observation = manager.observeSubscriptionUpdates { update in
            MainActor.assertIsolated()
            received.append(update)
            delivered.fulfill()
        }

        await manager.signOut(notifyUI: true, userInitiated: true)

        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(received.map(\.event), [.authenticationChanged, .entitlementsChanged(userInitiated: true)])
        observation.cancel()
    }

    @MainActor
    func testWhenObservingIncludingTheCurrentStateThenTheHandlerReceivesItFirst() async {
        let delivered = expectation(description: "Current state delivered")
        var received: [SubscriptionUpdate] = []
        let observation = manager.observeSubscriptionUpdates(includingCurrent: true) { update in
            received.append(update)
            delivered.fulfill()
        }

        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(received, [SubscriptionUpdate(event: .current, isAuthenticated: false, entitlements: [])])
        observation.cancel()
    }

    @MainActor
    func testWhenTheObservationIsCancelledThenLaterChangesAreNotDelivered() async throws {
        let notDelivered = expectation(description: "No update after cancel")
        notDelivered.isInverted = true
        let observation = manager.observeSubscriptionUpdates { _ in
            notDelivered.fulfill()
        }
        observation.cancel()

        try await signIn()

        await fulfillment(of: [notDelivered], timeout: 0.5)
    }

    @MainActor
    func testWhenSubscribedToThePublisherThenItPublishesTheChangesInOrder() async throws {
        try await signIn()
        var received: [SubscriptionUpdate] = []
        let delivered = expectation(description: "Sign-out published")
        delivered.expectedFulfillmentCount = 2
        let cancellable = manager.subscriptionUpdatesPublisher().sink { update in
            received.append(update)
            delivered.fulfill()
        }

        await manager.signOut(notifyUI: true, userInitiated: true)

        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertEqual(received.map(\.event), [.authenticationChanged, .entitlementsChanged(userInitiated: true)])
        cancellable.cancel()
    }

    // MARK: - Helpers

    /// Signs the user in by getting a valid token with entitlements.
    private func signIn() async throws {
        let token = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        oAuthClient.internalCurrentTokenContainer = token
        oAuthClient.getTokensResponse = .success(token)
        _ = try await manager.getTokenContainer(policy: .localValid)
    }

    /// Reads the first `count` updates of `stream`.
    private func collect(_ count: Int, from stream: AsyncStream<SubscriptionUpdate>) async -> [SubscriptionUpdate] {
        var updates: [SubscriptionUpdate] = []
        for await update in stream {
            updates.append(update)
            if updates.count == count { break }
        }
        return updates
    }
}

/// A flag that can be read and toggled from any thread.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func toggle() {
        lock.lock()
        defer { lock.unlock() }
        storedValue.toggle()
    }
}

/// A subscription cache that can be used from any thread and records the order of its writes.
private final class RecordingSubscriptionCache: SubscriptionCachingService, @unchecked Sendable {
    private let lock = NSLock()
    private var cached: DuckDuckGoSubscription?
    private var writes: [String] = []

    /// The product IDs of the stored subscriptions, in the order they were stored.
    var writtenProductIds: [String] {
        lock.lock()
        defer { lock.unlock() }
        return writes
    }

    var isPresent: Bool { self.get() != nil }

    var cachedSubscriptionStatus: DuckDuckGoSubscription.Status? { self.get()?.status }

    func get() -> DuckDuckGoSubscription? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    func set(_ subscription: DuckDuckGoSubscription) {
        lock.lock()
        defer { lock.unlock() }
        cached = subscription
        writes.append(subscription.productId)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
    }
}
