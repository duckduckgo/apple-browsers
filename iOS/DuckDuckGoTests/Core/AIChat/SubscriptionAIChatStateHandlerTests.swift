//
//  SubscriptionAIChatStateHandlerTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
@_spi(Testing) import Subscription
@testable import DuckDuckGo

final class SubscriptionAIChatStateHandlerTests: XCTestCase {

    var subscriptionManager: SubscriptionManagerMock!
    var sut: SubscriptionAIChatStateHandler!

    override func setUp() {
        super.setUp()
        subscriptionManager = SubscriptionManagerMock()
        sut = SubscriptionAIChatStateHandler(subscriptionStatusProvider: subscriptionManager)
    }

    override func tearDown() {
        sut = nil
        subscriptionManager = nil
        super.tearDown()
    }

    // MARK: - Initial State

    func testInitialState_onSubscriptionStateChangedIsNil() {
        XCTAssertNil(sut.onSubscriptionStateChanged)
    }

    // MARK: - Subscription Did Change

    func testWhenSubscriptionChanges_onSubscriptionStateChangedIsCalled() {
        let expectation = expectation(description: "onSubscriptionStateChanged called")
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(.subscriptionChanged(nil))

        waitForExpectations(timeout: 1.0)
    }

    // MARK: - Account Did Sign In

    func testWhenUserSignsIn_onSubscriptionStateChangedIsCalled() {
        let expectation = expectation(description: "onSubscriptionStateChanged called")
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: []))

        waitForExpectations(timeout: 1.0)
    }

    // MARK: - Account Did Sign Out

    func testWhenUserSignsOut_onSubscriptionStateChangedIsCalled() {
        let expectation = expectation(description: "onSubscriptionStateChanged called")
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: false, entitlements: []))

        waitForExpectations(timeout: 1.0)
    }

    // MARK: - Entitlements

    func testWhenEntitlementsChange_onSubscriptionStateChangedIsCalled() {
        let expectation = expectation(description: "onSubscriptionStateChanged called")
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(.entitlementsChanged(userInitiated: false))

        waitForExpectations(timeout: 1.0)
    }

    func testWhenSignInChangesEntitlementsAndAuthenticationTogether_onSubscriptionStateChangedIsCalledOnce() {
        let expectation = expectation(description: "onSubscriptionStateChanged called once")
        expectation.assertForOverFulfill = true
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(SubscriptionUpdate(event: .entitlementsChanged(userInitiated: false), isAuthenticated: false, entitlements: []))
        subscriptionManager.sendUpdate(SubscriptionUpdate(event: .authenticationChanged, isAuthenticated: true, entitlements: []))

        waitForExpectations(timeout: 1.0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    func testWhenAPurchaseIsReported_onSubscriptionStateChangedIsNotCalled() {
        let expectation = expectation(description: "onSubscriptionStateChanged not called")
        expectation.isInverted = true
        sut.onSubscriptionStateChanged = {
            expectation.fulfill()
        }

        subscriptionManager.sendUpdate(.purchased(isFreeTrial: false))

        waitForExpectations(timeout: 0.5)
    }
}
