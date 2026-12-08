//
//  SubscriptionPurchasingTests.swift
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

final class SubscriptionPurchasingTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var storePurchaseManager: StorePurchaseManagerMock!
    private var pixelHandler: RecordingPixelHandler!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: "SubscriptionPurchasingTests.\(UUID().uuidString)")!
        storePurchaseManager = StorePurchaseManagerMock()
        pixelHandler = RecordingPixelHandler()
    }

    override func tearDown() {
        userDefaults = nil
        storePurchaseManager = nil
        pixelHandler = nil
        super.tearDown()
    }

    // MARK: - Pending transactions

    func testPendingTransactionHandler_recordsInTheSubscriptionUserDefaults_andReportsTheActivation() {
        let purchasing: any SubscriptionPurchasing = makeManager()

        purchasing.pendingTransactionHandler.markPurchasePending()
        XCTAssertTrue(userDefaults.hasPurchasePendingTransaction)

        purchasing.pendingTransactionHandler.handleSubscriptionActivated()
        XCTAssertFalse(userDefaults.hasPurchasePendingTransaction)
        XCTAssertEqual(pixelHandler.pixels, [.purchaseSuccessAfterPendingTransaction])
    }

    func testPendingTransactionHandler_isTheSameForEveryFlow() {
        let purchasing: any SubscriptionPurchasing = makeManager()

        XCTAssertTrue(purchasing.pendingTransactionHandler as AnyObject === purchasing.pendingTransactionHandler as AnyObject)
    }

    // MARK: - App Store

    @MainActor
    func testAppStoreMembers_forwardToTheStoreManager() async throws {
        storePurchaseManager.purchasedProductIDs = ["monthly"]
        storePurchaseManager.hasActiveSubscriptionResult = true
        let purchasing: any SubscriptionPurchasing = makeManager()

        try await purchasing.syncAppleIDAccount()
        await purchasing.updateAvailableProducts()
        let hasActiveSubscription = await purchasing.hasActiveAppStoreSubscription()

        XCTAssertEqual(purchasing.purchasedProductIDs, ["monthly"])
        XCTAssertTrue(storePurchaseManager.syncAppleIDAccountCalled)
        XCTAssertTrue(storePurchaseManager.updateAvailableProductsCalled)
        XCTAssertTrue(hasActiveSubscription)
    }

    func testPurchasedProductIDs_withoutStoreKit_isEmpty() {
        let purchasing: any SubscriptionPurchasing = makeManager(withStoreKit: false)

        XCTAssertEqual(purchasing.purchasedProductIDs, [])
    }

    // MARK: - Saved environment

    func testSavedEnvironment_whenNoneIsStored_isNil() {
        XCTAssertNil(SubscriptionEnvironment.saved(in: userDefaults))
    }

    func testSavedEnvironment_returnsTheSavedOne() {
        let environment = SubscriptionEnvironment(serviceEnvironment: .staging,
                                                  purchasePlatform: .stripe,
                                                  customBaseSubscriptionURL: URL(string: "https://example.com"))

        environment.save(in: userDefaults)

        XCTAssertEqual(SubscriptionEnvironment.saved(in: userDefaults)?.description, environment.description)
    }

    func testSavedEnvironment_readsTheValueEarlierVersionsStored() throws {
        let environment = SubscriptionEnvironment(serviceEnvironment: .staging, purchasePlatform: .appStore)
        userDefaults.set(try JSONEncoder().encode(environment), forKey: "com.duckduckgo.subscription.environment")

        XCTAssertEqual(SubscriptionEnvironment.saved(in: userDefaults)?.description, environment.description)
    }

    // MARK: - Helpers

    private func makeManager(withStoreKit: Bool = true) -> DefaultSubscriptionManager {
        DefaultSubscriptionManager(storePurchaseManager: withStoreKit ? storePurchaseManager : nil,
                                          oAuthClient: MockOAuthClient(),
                                          userDefaults: userDefaults,
                                          subscriptionEndpointService: SubscriptionEndpointServiceMock(),
                                          subscriptionEnvironment: SubscriptionEnvironment(serviceEnvironment: .staging,
                                                                                           purchasePlatform: .appStore),
                                          process: .browser,
                                          pixelHandler: pixelHandler,
                                          initForPurchase: withStoreKit)
    }
}

private final class RecordingPixelHandler: SubscriptionPixelHandling {
    private(set) var pixels: [SubscriptionPixelType] = []

    func handle(pixel: SubscriptionPixelType) {
        pixels.append(pixel)
    }

    func handle(pixel: KeychainManager.Pixel) {}
}
