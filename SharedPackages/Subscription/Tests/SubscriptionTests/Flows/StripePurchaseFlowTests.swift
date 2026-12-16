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
    private var sut: DefaultStripePurchaseFlow!

    override func setUp() {
        super.setUp()
        subscriptionManager = SubscriptionManagerMock()
        sut = DefaultStripePurchaseFlow(subscriptionManager: subscriptionManager)
    }

    override func tearDown() {
        sut = nil
        subscriptionManager = nil
        super.tearDown()
    }

    func testWhenTheSubscriptionIsActiveWithEntitlements_ItSucceeds() async throws {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let subscription = try await sut.completeSubscriptionPurchase().get()

        XCTAssertEqual(subscription, SubscriptionMockFactory.appleSubscription)
        XCTAssertEqual(subscriptionManager.getTokenContainerPolicies, [.localForceRefresh])
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
        XCTAssertEqual(subscriptionManager.reportedPurchases, [nil])
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 0)
    }

    func testWhenEntitlementsAreMissing_ItFailsAfterOneAttemptAndMarksActivationPending() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(subscriptionManager.getTokenContainerPolicies, [.localForceRefresh])
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
        XCTAssertTrue(subscriptionManager.reportedPurchases.isEmpty)
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 1)
    }

    func testWhenTheSubscriptionIsNotActive_ItFailsAfterOneAttemptAndMarksActivationPending() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(subscriptionManager.getTokenContainerPolicies, [.localForceRefresh])
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 1)
    }

    func testWhenThereIsNoSubscription_ItFails() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = nil

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 1)
    }

    func testWhenFetchingTheSubscriptionFails_ItFailsWithoutClearingTheCache() async {
        subscriptionManager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManager.resultSubscription = .failure(SubscriptionManagerError.noLocalSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(subscriptionManager.clearSubscriptionCacheCallCount, 0)
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 1)
    }

    func testWhenRefreshingTheTokenFails_ItFails() async {
        subscriptionManager.resultTokenContainer = nil
        subscriptionManager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.completeSubscriptionPurchase()

        XCTAssertEqual(result.failure, .missingEntitlements)
        XCTAssertEqual(subscriptionManager.markActivationPendingCallCount, 1)
    }
}

private extension Result {
    var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
