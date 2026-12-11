//
//  AsyncHeadlessWebViewSettingsTests.swift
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
@testable import DuckDuckGo
@_spi(Testing) @testable import Subscription

final class AsyncHeadlessWebViewSettingsTests: XCTestCase {

    func testAllowedDomainsOnlyContainsBaseURLHostWhenInternalUserModeDisabled() async throws {
        // Given
        let baseURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/subscriptions"))
        let isInternalUser = false

        // When
        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL, isInternalUser: isInternalUser, additionalDomains: [])

        // Then
        XCTAssertTrue(result.contains(baseURL.host!))
        XCTAssertTrue(result.contains("checkout.stripe.com"))
        XCTAssertTrue(result.contains("billing.stripe.com"))
        XCTAssertTrue(result.contains("js.stripe.com"))
        XCTAssertEqual(4, result.count)
    }

    func testAllowedDomainsContainsCustomBaseURLHostWhenInternalUserModeDisabled() async throws {
        // Given
        let baseURL = try XCTUnwrap(URL(string: "https://use-devtesting2.duckduckgo.comc/subscriptions"))
        let isInternalUser = false

        // When
        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL, isInternalUser: isInternalUser, additionalDomains: [])

        // Then
        XCTAssertTrue(result.contains(baseURL.host!))
        XCTAssertTrue(result.contains("checkout.stripe.com"))
        XCTAssertTrue(result.contains("billing.stripe.com"))
        XCTAssertTrue(result.contains("js.stripe.com"))
        XCTAssertEqual(4, result.count)
    }

    func testAllowedDomainsContainsBaseURLHostAndDUORequiredHostsWhenInternalUserModeEnabled() async throws {
        // Given
        let baseURL = try XCTUnwrap(URL(string: "https://duck.co/subscriptions"))
        let isInternalUser = true
        let domainsRequiredForDUOAuthentication = ["duckduckgo.com", "duosecurity.com", "login.microsoftonline.com"]

        // When
        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL, isInternalUser: isInternalUser, additionalDomains: [])

        // Then
        XCTAssertTrue(result.contains(baseURL.host!))
        XCTAssertTrue(result.contains("checkout.stripe.com"))
        XCTAssertTrue(result.contains("billing.stripe.com"))
        XCTAssertTrue(result.contains("js.stripe.com"))

        domainsRequiredForDUOAuthentication.forEach { duoDomain in
            XCTAssertTrue(result.contains(duoDomain))
        }
    }

    func testAdditionalDomainsAreAddedToTheDefaults() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/subscriptions"))
        let longestLabelHost = String(repeating: "a", count: 63) + ".example.com"

        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL,
                                                                     isInternalUser: false,
                                                                     additionalDomains: ["pay.example.com", "checkout.example.org",
                                                                                         "pay-now.example.com", longestLabelHost])

        XCTAssertEqual(Set(result), ["duckduckgo.com", "checkout.stripe.com", "billing.stripe.com", "js.stripe.com",
                                     "pay.example.com", "checkout.example.org", "pay-now.example.com", longestLabelHost])
    }

    func testAdditionalDomainsAreTrimmedAndLowercased() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/subscriptions"))

        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL,
                                                                     isInternalUser: false,
                                                                     additionalDomains: ["  Pay.Example.COM \n"])

        XCTAssertTrue(result.contains("pay.example.com"))
        XCTAssertEqual(5, result.count)
    }

    func testInvalidAdditionalDomainsAreDropped() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/subscriptions"))
        let invalid = [
            "",
            "   ",
            "com",
            "localhost",
            "*.example.com",
            "https://pay.example.com",
            "pay.example.com/checkout",
            "pay.example.com:443",
            "user@pay.example.com",
            "pay.example.com?x=1",
            "pay example.com",
            "pay..example.com",
            ".example.com",
            "example.com.",
            "-pay.example.com",
            "pay-.example.com",
            "pay_example.com",
            "192.168.0.1",
            "::1",
            "bücher.example",
            String(repeating: "a", count: 64) + ".example.com",
            "pa\u{0332}y.example.com",
            "pa\u{200D}y.example.com",
            "pa\u{FE0F}y.example.com",
            String(repeating: "a\u{0332}", count: 63) + ".example.com",
            "co.uk",
            "com.au",
            "github.io",
            "pages.dev"
        ]

        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL,
                                                                     isInternalUser: false,
                                                                     additionalDomains: invalid + ["pay.example.com"])

        XCTAssertEqual(Set(result), ["duckduckgo.com", "checkout.stripe.com", "billing.stripe.com", "js.stripe.com",
                                     "pay.example.com"])
    }

    func testAdditionalDomainsCannotRemoveDefaults() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://duck.co/subscriptions"))
        let defaults = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL, isInternalUser: true, additionalDomains: [])

        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL,
                                                                     isInternalUser: true,
                                                                     additionalDomains: ["-checkout.stripe.com", "duck.co", "pay.example.com"])

        XCTAssertTrue(Set(defaults).isSubset(of: Set(result)))
        XCTAssertEqual(result.count, defaults.count + 1)
    }

    func testOnlyTheFirstTwentyValidAdditionalDomainsAreAdded() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://duckduckgo.com/subscriptions"))
        let additional = ["not a host", "pay0.example.com"] + (0..<25).map { "pay\($0).example.com" }

        let result = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: baseURL,
                                                                     isInternalUser: false,
                                                                     additionalDomains: additional)

        let added = Set(result).subtracting(["duckduckgo.com", "checkout.stripe.com", "billing.stripe.com", "js.stripe.com"])
        XCTAssertEqual(added, Set((0..<20).map { "pay\($0).example.com" }))
    }
}
