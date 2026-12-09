//
//  IdentityTheftRestorationPagesFeatureTests.swift
//  DuckDuckGo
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
import WebKit
@testable import DuckDuckGo
@testable import UserScript
@_spi(Testing) @testable import Subscription
import BrowserServicesKitTestsUtils

final class IdentityTheftRestorationPagesFeatureTests: XCTestCase {

    func testMessageFramePolicy_AcceptsMainFrameAndRejectsSubframes() {
        let sut = IdentityTheftRestorationPagesFeature(subscriptionManager: SubscriptionManagerMock())

        XCTAssertTrue(sut.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: true, securityOriginHost: "duckduckgo.com")))
        XCTAssertFalse(sut.messageFramePolicy.isAllowed(WKFrameInfo.mock(isMainFrame: false, securityOriginHost: "duckduckgo.com")))
    }
}
