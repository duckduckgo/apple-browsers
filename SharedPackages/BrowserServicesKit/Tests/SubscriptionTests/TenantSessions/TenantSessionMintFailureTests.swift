//
//  TenantSessionMintFailureTests.swift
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
@_spi(Testing) @testable import Networking
@testable import Subscription

final class TenantSessionMintFailureTests: XCTestCase {

    func testMissingTokenContainer_isNoSession() {
        XCTAssertEqual(TenantSessionMintFailure(OAuthClientError.missingTokenContainer), .noSession)
    }

    func testNoTokenAvailable_isNoSession() {
        XCTAssertEqual(TenantSessionMintFailure(SubscriptionManagerError.noTokenAvailable), .noSession)
    }

    func testInvalidTokenRequest_isDeadSession() {
        XCTAssertEqual(TenantSessionMintFailure(OAuthClientError.invalidTokenRequest(nil)), .deadSession)
    }

    func testUnknownAccount_isDeadSession() {
        XCTAssertEqual(TenantSessionMintFailure(OAuthClientError.unknownAccount), .deadSession)
    }

    func testIncompleteFork_isOther() {
        let error = TokenForkError.incomplete(minted: [OAuthTokensFactory.makeValidTokenContainer()],
                                              underlying: OAuthClientError.invalidTokenRequest(nil))
        XCTAssertEqual(TenantSessionMintFailure(error), .other)
    }

    func testSessionChanged_isOther() {
        XCTAssertEqual(TenantSessionMintFailure(TokenBackupError.sessionChanged), .other)
    }

    func testNetworkError_isOther() {
        XCTAssertEqual(TenantSessionMintFailure(URLError(.notConnectedToInternet)), .other)
    }
}
