//
//  AppStorePurchaseFlowTests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
@_spi(Testing) import WideEvent
import JWTKit

@available(iOS 15.0, *)
final class AppStorePurchaseFlowTests: XCTestCase {

    private var sut: DefaultAppStorePurchaseFlow!
    private var subscriptionManagerMock: SubscriptionManagerMock!
    private var storePurchaseManagerMock: StorePurchaseManagerMock!
    private var appStoreRestoreFlowMock: AppStoreRestoreFlowMock!
    private var wideEventMock: WideEventMock!
    private var pendingTransactionHandlerMock: MockPendingTransactionHandler!

    override func setUp() {
        super.setUp()
        subscriptionManagerMock = SubscriptionManagerMock()
        storePurchaseManagerMock = StorePurchaseManagerMock()
        appStoreRestoreFlowMock = AppStoreRestoreFlowMock()
        wideEventMock = WideEventMock()
        pendingTransactionHandlerMock = MockPendingTransactionHandler()
        sut = DefaultAppStorePurchaseFlow(
            subscriptionManager: subscriptionManagerMock,
            storePurchaseManager: storePurchaseManagerMock,
            appStoreRestoreFlow: appStoreRestoreFlowMock,
            wideEvent: wideEventMock,
            pendingTransactionHandler: pendingTransactionHandlerMock
        )
    }

    override func tearDown() {
        sut = nil
        subscriptionManagerMock = nil
        storePurchaseManagerMock = nil
        appStoreRestoreFlowMock = nil
        wideEventMock = nil
        pendingTransactionHandlerMock = nil
        super.tearDown()
    }

    // MARK: - purchaseSubscription Tests

    func test_purchaseSubscription_withActiveSubscriptionAlreadyPresent_returnsError() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .success("someTransactionJWS")

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        XCTAssertTrue(appStoreRestoreFlowMock.restoreAccountFromPastPurchaseCalled)
        switch result {
        case .failure(let error):
            XCTAssertEqual(error, .activeSubscriptionAlreadyPresent)
        case .success:
            XCTFail("Unexpected success")
        }
    }

    func test_purchaseSubscription_withNoProductsFound_returnsError() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .failure(AppStoreRestoreFlowError.missingAccountOrTransactions)

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        XCTAssertTrue(appStoreRestoreFlowMock.restoreAccountFromPastPurchaseCalled)
        switch result {
        case .success:
            XCTFail("Unexpected success")
        case .failure:
            break
        }
    }

    func test_purchaseSubscription_successfulPurchase_returnsTransactionJWS() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .failure(AppStoreRestoreFlowError.missingAccountOrTransactions)
        subscriptionManagerMock.resultCreateAccountTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        XCTAssertTrue(storePurchaseManagerMock.purchaseSubscriptionCalled)
        switch result {
        case .success(let payload):
            XCTAssertEqual(payload.transactionJWS, "transactionJWS")
            XCTAssertFalse(payload.isFreeTrial)
        case .failure(let error):
            XCTFail("Unexpected failure: \(error)")
        }
    }

    func test_purchaseSubscription_freeTrialPurchase_returnsIsFreeTrialTrue() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .failure(AppStoreRestoreFlowError.missingAccountOrTransactions)
        subscriptionManagerMock.resultCreateAccountTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: true))

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        XCTAssertEqual(try? result.get().isFreeTrial, true)
    }

    func test_purchaseSubscription_purchaseCancelledByUser_returnsCancelledError() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .failure(AppStoreRestoreFlowError.missingAccountOrTransactions)
        storePurchaseManagerMock.purchaseSubscriptionResult = .failure(StorePurchaseManagerError.purchaseCancelledByUser)
        subscriptionManagerMock.resultCreateAccountTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManagerMock.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        switch result {
        case .failure(let error):
            XCTAssertEqual(error, .cancelledByUser)
        case .success:
            XCTFail("Unexpected success")
        }
    }

    func test_purchaseSubscription_purchaseFailed_returnsPurchaseFailedError() async {
        appStoreRestoreFlowMock.restoreAccountFromPastPurchaseResult = .failure(AppStoreRestoreFlowError.missingAccountOrTransactions)
        let underlyingError = NSError(domain: "test", code: 1)
        storePurchaseManagerMock.purchaseSubscriptionResult = .failure(StorePurchaseManagerError.purchaseFailed(underlyingError))
        subscriptionManagerMock.resultCreateAccountTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManagerMock.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)

        let result = await sut.purchaseSubscription(with: "testSubscriptionID")

        switch result {
        case .failure(let error):
            XCTAssertEqual(error, .purchaseFailed(underlyingError))
        case .success:
            XCTFail("Unexpected success")
        }
    }

    // MARK: - completeSubscriptionPurchase Tests

    func test_completeSubscriptionPurchase_withActiveSubscription_returnsSuccess() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        XCTAssertEqual(result, .success(.completed))
    }

    func test_completeSubscriptionPurchase_withMissingEntitlements_returnsMissingEntitlementsError() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        XCTAssertEqual(result, .failure(.missingEntitlements))
    }

    func test_completeSubscriptionPurchase_withExpiredSubscription_returnsPurchaseFailedError() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let expiredSubscription = SubscriptionMockFactory.expiredSubscription
        subscriptionManagerMock.resultSubscription = .success(expiredSubscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(expiredSubscription)

        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        XCTAssertEqual(result, .failure(.purchaseFailed(AppStoreRestoreFlowError.subscriptionExpired)))
    }

    func test_completeSubscriptionPurchase_withConfirmPurchaseError_returnsPurchaseFailedError() async {
        subscriptionManagerMock.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        subscriptionManagerMock.confirmPurchaseResponse = .failure(OAuthServiceError.invalidResponseCode(HTTPStatusCode.badRequest))

        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)
        switch result {
        case .success:
            XCTFail("Unexpected success")
        case .failure(let error):
            switch error {
            case .purchaseFailed:
                break
            default:
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    // MARK: - userDidPurchaseSubscription Notification Tests

    func test_completeSubscriptionPurchase_withSuccess_postsUserDidPurchaseSubscription() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let notificationPosted = expectation(forNotification: .userDidPurchaseSubscription, object: nil, notificationCenter: .default)

        _ = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        await fulfillment(of: [notificationPosted], timeout: 1.0)
    }

    func test_completeSubscriptionPurchase_withMissingEntitlements_doesNotPostUserDidPurchaseSubscription() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let notificationPosted = expectation(forNotification: .userDidPurchaseSubscription, object: nil, notificationCenter: .default)
        notificationPosted.isInverted = true

        _ = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        await fulfillment(of: [notificationPosted], timeout: 1.0)
    }

    func test_completeSubscriptionPurchase_withFreeTrial_postsIsFreeTrialTrue() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let notificationPosted = expectation(forNotification: .userDidPurchaseSubscription, object: nil, notificationCenter: .default) { notification in
            notification.userInfo?[UserDidPurchaseSubscriptionUserInfoKey.isFreeTrial] as? Bool == true
        }

        _ = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: true, experimentAttribution: nil)

        await fulfillment(of: [notificationPosted], timeout: 1.0)
    }

    func test_completeSubscriptionPurchase_withUnknownFreeTrial_postsNoIsFreeTrial() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        let notificationPosted = expectation(forNotification: .userDidPurchaseSubscription, object: nil, notificationCenter: .default) { notification in
            notification.userInfo?[UserDidPurchaseSubscriptionUserInfoKey.isFreeTrial] == nil
        }

        _ = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        await fulfillment(of: [notificationPosted], timeout: 1.0)
    }

    // MARK: - changeTier Tests

    func test_changeTier_withSuccess_postsUserDidPurchaseSubscription() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let notificationPosted = expectation(forNotification: .userDidPurchaseSubscription, object: nil, notificationCenter: .default)

        let result = await sut.changeTier(to: "testSubscriptionID")

        XCTAssertEqual(result, .success("transactionJWS"))
        await fulfillment(of: [notificationPosted], timeout: 1.0)
    }

    // MARK: - keepSubscription Tests

    func test_keepSubscription_whenProductNotOwned_returnsNoProductsFoundWithoutPurchasing() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        storePurchaseManagerMock.areProductsAvailable = true
        storePurchaseManagerMock.purchasedProductIDs = ["otherSubscriptionID"]
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.noProductsFound))
        XCTAssertFalse(storePurchaseManagerMock.purchaseSubscriptionCalled)
    }

    func test_keepSubscription_whenAppleIDChangedSinceLastUpdate_checksOwnershipForCurrentAppleID() async {
        givenProductOwnedBySignedInAccount()
        storePurchaseManagerMock.purchasedProductIDsAfterUpdate = []
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.noProductsFound))
        XCTAssertFalse(storePurchaseManagerMock.purchaseSubscriptionCalled)
    }

    func test_keepSubscription_whenProductOwnedForDifferentAccount_returnsNoProductsFoundWithoutPurchasing() async {
        givenProductOwnedBySignedInAccount()
        storePurchaseManagerMock.purchasedProductAppAccountTokens = ["testSubscriptionID": UUID()]
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.noProductsFound))
        XCTAssertFalse(storePurchaseManagerMock.purchaseSubscriptionCalled)
    }

    func test_keepSubscription_whenProductListEmpty_returnsNoProductsFoundWithoutPurchasing() async {
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        storePurchaseManagerMock.areProductsAvailable = false
        storePurchaseManagerMock.purchasedProductIDs = ["testSubscriptionID"]
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.noProductsFound))
        XCTAssertFalse(storePurchaseManagerMock.purchaseSubscriptionCalled)
    }

    func test_keepSubscription_whenProductNotInProductList_returnsNoProductsFound() async {
        givenProductOwnedBySignedInAccount()
        storePurchaseManagerMock.purchaseSubscriptionResult = .failure(.productNotFound)

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.noProductsFound))
    }

    func test_keepSubscription_whenProductOwned_returnsTransactionJWSWithoutPurchaseSideEffects() async {
        givenProductOwnedBySignedInAccount()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        var notificationPosted = false
        let observer = NotificationCenter.default.addObserver(forName: .userDidPurchaseSubscription, object: nil, queue: nil) { _ in
            notificationPosted = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .success("transactionJWS"))
        XCTAssertTrue(storePurchaseManagerMock.purchaseSubscriptionCalled)
        XCTAssertFalse(notificationPosted)
        XCTAssertFalse(pendingTransactionHandlerMock.handleSubscriptionActivatedCalled)
    }

    func test_keepSubscription_whenConfirmationFails_returnsConfirmationFailed() async {
        givenProductOwnedBySignedInAccount()
        subscriptionManagerMock.confirmPurchaseResponse = .failure(OAuthServiceError.invalidResponseCode(HTTPStatusCode.badRequest))
        storePurchaseManagerMock.purchaseSubscriptionResult = .success((transactionJWS: "transactionJWS", isFreeTrial: false))

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        guard case .failure(.confirmationFailed(.purchaseFailed)) = result else {
            return XCTFail("Expected confirmationFailed wrapping purchaseFailed, got \(result)")
        }
    }

    func test_keepSubscription_purchaseCancelledByUser_returnsCancelledError() async {
        givenProductOwnedBySignedInAccount()
        storePurchaseManagerMock.purchaseSubscriptionResult = .failure(.purchaseCancelledByUser)

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.cancelledByUser))
    }

    func test_keepSubscription_transactionPendingAuthentication_doesNotMarkPurchasePending() async {
        givenProductOwnedBySignedInAccount()
        storePurchaseManagerMock.purchaseSubscriptionResult = .failure(.transactionPendingAuthentication)

        let result = await sut.keepSubscription(productID: "testSubscriptionID")

        XCTAssertEqual(result, .failure(.transactionPendingAuthentication))
        XCTAssertFalse(pendingTransactionHandlerMock.markPurchasePendingCalled)
    }

    private func givenProductOwnedBySignedInAccount() {
        let accountToken = UUID()
        let mock = JWTAccessToken.mock
        let accessToken = JWTAccessToken(exp: mock.exp,
                                         iat: mock.iat,
                                         sub: SubjectClaim(value: accountToken.uuidString),
                                         aud: mock.aud,
                                         iss: mock.iss,
                                         jti: mock.jti,
                                         scope: mock.scope,
                                         api: mock.api,
                                         email: nil,
                                         entitlements: mock.entitlements)
        subscriptionManagerMock.resultTokenContainer = TokenContainer(accessToken: "accessToken",
                                                                      refreshToken: "refreshToken",
                                                                      decodedAccessToken: accessToken,
                                                                      decodedRefreshToken: JWTRefreshToken.mock)
        storePurchaseManagerMock.areProductsAvailable = true
        storePurchaseManagerMock.purchasedProductIDs = ["testSubscriptionID"]
        storePurchaseManagerMock.purchasedProductAppAccountTokens = ["testSubscriptionID": accountToken]
    }

    // MARK: - PendingTransactionHandler Tests

    func test_completeSubscriptionPurchase_withSuccess_callsHandleSubscriptionActivated() async {
        // Given
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        // When
        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        // Then
        XCTAssertEqual(result, .success(.completed))
        XCTAssertTrue(pendingTransactionHandlerMock.handleSubscriptionActivatedCalled)
    }

    func test_completeSubscriptionPurchase_withFailure_doesNotCallHandleSubscriptionActivated() async {
        // Given
        subscriptionManagerMock.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        let subscription = SubscriptionMockFactory.appleSubscription
        subscriptionManagerMock.resultSubscription = .success(subscription)
        subscriptionManagerMock.confirmPurchaseResponse = .success(subscription)

        // When
        let result = await sut.completeSubscriptionPurchase(with: "transactionJWS", isFreeTrial: nil, experimentAttribution: nil)

        // Then
        XCTAssertEqual(result, .failure(.missingEntitlements))
        XCTAssertFalse(pendingTransactionHandlerMock.handleSubscriptionActivatedCalled)
    }
}

// MARK: - Mock

@available(iOS 15.0, *)
private final class MockPendingTransactionHandler: PendingTransactionHandling {
    var markPurchasePendingCalled = false
    var handleSubscriptionActivatedCalled = false
    var handlePendingTransactionApprovedCalled = false

    func markPurchasePending() {
        markPurchasePendingCalled = true
    }

    func handleSubscriptionActivated() {
        handleSubscriptionActivatedCalled = true
    }

    func handlePendingTransactionApproved() {
        handlePendingTransactionApprovedCalled = true
    }
}
