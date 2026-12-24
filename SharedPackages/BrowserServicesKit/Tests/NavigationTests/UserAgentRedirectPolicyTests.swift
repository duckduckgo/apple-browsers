//
//  UserAgentRedirectPolicyTests.swift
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

import DDGNavigation
import Foundation
import XCTest

final class UserAgentRedirectPolicyTests: XCTestCase {

    private let url = URL(string: "https://example.com/stream/")!

    private func requestToReissue(_ request: URLRequest, from current: String? = "default", to new: String = "custom", previousReissues: Int = 0) -> URLRequest? {
        UserAgentRedirectPolicy.requestToReissue(for: request, currentUserAgent: current, newUserAgent: new, previousReissues: previousReissues)
    }

    func testWhenUserAgentChangesThenRequestIsReissuedWithoutTheOldUserAgent() throws {
        var request = URLRequest(url: url)
        request.setValue("default", forHTTPHeaderField: "User-Agent")
        request.setValue("1", forHTTPHeaderField: "Sec-GPC")

        let reissued = try XCTUnwrap(requestToReissue(request))

        XCTAssertEqual(reissued.url, url)
        XCTAssertNil(reissued.value(forHTTPHeaderField: "User-Agent"))
        XCTAssertEqual(reissued.value(forHTTPHeaderField: "Sec-GPC"), "1")
    }

    func testWhenUserAgentIsTheSameThenRequestIsNotReissued() {
        XCTAssertNil(requestToReissue(URLRequest(url: url), from: "custom", to: "custom"))
    }

    func testWhenNoUserAgentIsSetThenItIsComparedAsEmpty() {
        XCTAssertNil(requestToReissue(URLRequest(url: url), from: nil, to: ""))
        XCTAssertNotNil(requestToReissue(URLRequest(url: url), from: nil, to: "custom"))
    }

    func testWhenRequestIsNotGetThenItIsNotReissued() {
        for method in ["POST", "PUT", "HEAD"] {
            var request = URLRequest(url: url)
            request.httpMethod = method
            XCTAssertNil(requestToReissue(request), method)
        }
    }

    func testWhenReissueLimitIsReachedThenRequestIsNotReissued() {
        let limit = UserAgentRedirectPolicy.maxReissues
        XCTAssertNotNil(requestToReissue(URLRequest(url: url), previousReissues: limit - 1))
        XCTAssertNil(requestToReissue(URLRequest(url: url), previousReissues: limit))
    }
}
