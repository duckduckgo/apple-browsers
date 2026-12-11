//
//  StripePurchaseFlowTests.swift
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
@_spi(Testing) @testable import Subscription
@_spi(Testing) @testable import Networking

final class StripePurchaseFlowTests: XCTestCase {

    private var subscriptionManager: SubscriptionManagerMock!
    private var waits: [TimeInterval]!
    /// Called with the number of waits so far each time the flow waits before the next attempt.
    private var onWait: ((Int) -> Void)?
    private var sut: DefaultStripePurchaseFlow!

    override func setUp() {
        super.setUp()
        subscriptionManager = SubscriptionManagerMock()
        waits = []
        sut = DefaultStripePurchaseFlow(subscriptionManager: subscriptionManager) { [unowned self] delay in
            waits.append(delay)
            onWait?(waits.count)
        }
    }

    override func tearDown() {
        sut = nil
        onWait = nil
        waits = nil
        subscriptionManager = nil
        super.tearDown()
    }

    func testWhenTheSubscriptionIsActiveWithEntitlements_ItSucceedsWithoutWaiting() async throws {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let subscription = try await sut.completeSubscriptionPurchase().get()

        XCTAssertEqual(subscription, SubscriptionMockFactory.appleSubscription)
        XCTAssertEqual(waits, [])
        XCTAssertEqual(subscriptionManager.getTokenContainerPolicies, [.localForceRefresh])
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
        XCTAssertEqual(subscriptionManager.reportedPurchases, [nil])
    }

    func testWhenEntitlementsArriveOnALaterAttempt_ItSucceeds() async throws {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        onWait = { [unowned self] count in
            if count == 2 {
                subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
            }
        }

        let subscription = try await sut.completeSubscriptionPurchase().get()

        XCTAssertEqual(subscription, SubscriptionMockFactory.appleSubscription)
        XCTAssertEqual(waits, Array(DefaultStripePurchaseFlow.activationRetryDelays.prefix(2)))
        XCTAssertEqual(subscriptionManager.getTokenContainerPolicies, Array(repeating: .localForceRefresh, count: 3))
    }

    func testWhenTheSubscriptionBecomesActiveOnALaterAttempt_ItSucceeds() async throws {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)
        onWait = { [unowned self] _ in
            subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        }

        let subscription = try await sut.completeSubscriptionPurchase().get()

        XCTAssertEqual(subscription, SubscriptionMockFactory.appleSubscription)
        XCTAssertEqual(waits.count, 1)
    }

    func testWhenEntitlementsNeverArrive_ItFailsAfterAboutTenSecondsWithoutClearingTheCache() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(waits, DefaultStripePurchaseFlow.activationRetryDelays)
        XCTAssertEqual(waits.reduce(0, +), 10)
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
        XCTAssertTrue(subscriptionManager.reportedPurchases.isEmpty)
    }

    func testWhenThereIsNoSubscription_ItFails() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = nil

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
    }

    func testWhenFetchingTheSubscriptionFails_ItRetriesThenFailsWithoutClearingTheCache() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .failure(SubscriptionManagerError.noLocalSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(waits, DefaultStripePurchaseFlow.activationRetryDelays)
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
    }

    func testWhenRefreshingTheTokenFails_ItFails() async {
        subscriptionManager.resultTokenContainer = nil
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(waits, DefaultStripePurchaseFlow.activationRetryDelays)
    }
}

private extension Result {
    var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
