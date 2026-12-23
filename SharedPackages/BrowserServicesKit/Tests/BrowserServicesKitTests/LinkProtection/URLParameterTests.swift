//
//  URLParameterTests.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import os.log
import PrivacyConfig
import PrivacyConfigTestsUtils
@testable import TrackerRadarKit
@testable import BrowserServicesKit

struct URLParamRefTests: Decodable {
    struct URLParamTests: Decodable {
        let name: String
        let desc: String
        let tests: [URLParamTest]
    }

    struct URLParamTest: Decodable {
        let name: String
        let testURL: String
        let expectURL: String
        let initiatorURL: String?
        let exceptPlatforms: [String]?
    }

    let trackingParameters: URLParamTests
}

final class URLParameterTests: XCTestCase {

    private enum Resource {
        static let config = "Res/privacy-reference-tests/url-parameters/config_reference.json"
        static let tests = "Res/privacy-reference-tests/url-parameters/tests.json"
    }

    private static let data = JsonTestDataLoader()
    private static let config = data.fromJsonFile(Resource.config)

    private var privacyManager: PrivacyConfigurationManager {
        let embeddedDataProvider = MockEmbeddedDataProvider(data: Self.config,
                                                            etag: "embedded")
        let localProtection = MockDomainsProtectionStore()
        localProtection.unprotectedDomains = []

        return PrivacyConfigurationManager(fetchedETag: nil,
                                           fetchedData: nil,
                                           embeddedDataProvider: embeddedDataProvider,
                                           localProtection: localProtection,
                                           internalUserDecider: MockInternalUserDecider())
    }

    private lazy var urlParamTestSuite: URLParamRefTests = {
        let tests = Self.data.fromJsonFile(Resource.tests)
        return try! JSONDecoder().decode(URLParamRefTests.self, from: tests)
    }()

    func testURLParamStripping() throws {
        let tests = urlParamTestSuite.trackingParameters.tests

        let linkCleaner = LinkCleaner(privacyManager: privacyManager)

        for test in tests {
            let skip = test.exceptPlatforms?.contains("ios-browser")
            if skip == true {
                os_log("!!SKIPPING TEST: %s", test.name)
                continue
            }

            os_log("TEST: %s", test.name)

            let testUrl = URL(string: test.testURL)
            let initiator = test.initiatorURL != nil ? URL(string: test.initiatorURL!) : nil
            var resultUrl = linkCleaner.cleanTrackingParameters(initiator: initiator, url: testUrl)

            if resultUrl == nil {
                // Tests expect unchanged URLs to match testURL
                resultUrl = testUrl
            }

            XCTAssertEqual(resultUrl?.absoluteString, test.expectURL,
                           "\(resultUrl?.absoluteString ?? "(nil)") not equal to expected: \(test.expectURL)")
        }
    }

    func testTrackingParametersAreRemovedAndTheRestOfTheURLIsKept() throws {
        let cases = [
            ("https://www.example.com/?utm_source=1", "https://www.example.com/"),
            ("https://www.example.com/?utm_source", "https://www.example.com/"),
            ("https://www.example.com/?utm_source=1&utm_medium=b=c", "https://www.example.com/"),
            ("https://www.example.com/?utm_source=1&a=1", "https://www.example.com/?a=1"),
            ("https://www.example.com/?a=1&utm_source=1", "https://www.example.com/?a=1"),
            ("https://www.example.com/?a=1&utm_source=1&b=%7C", "https://www.example.com/?a=1&b=%7C"),
            // Empty items and items without a name are kept.
            ("https://www.example.com/?&utm_source=1&", "https://www.example.com/?&"),
            ("https://www.example.com/?a=1&&utm_source=1", "https://www.example.com/?a=1&"),
            ("https://www.example.com/?=x&utm_source=1", "https://www.example.com/?=x"),
            // The fragment is never cleaned.
            ("https://www.example.com/?utm_source=1#", "https://www.example.com/#"),
            ("https://www.example.com/?utm_source=1#f?utm_source=1&a", "https://www.example.com/#f?utm_source=1&a"),
            ("https://www.example.com/?utm_source=1&a=1#f%23g", "https://www.example.com/?a=1#f%23g"),
            // The part before the query is kept as written.
            ("https://www.example.com:8080/a/b;c?utm_source=1&a=1", "https://www.example.com:8080/a/b;c?a=1"),
            ("https://www.example.com:443/x?utm_source=1", "https://www.example.com:443/x"),
            ("https://user:pass@www.example.com/?utm_source=1", "https://user:pass@www.example.com/"),
            ("https://[::1]/p?utm_source=1", "https://[::1]/p"),
            ("https://bücher.example/ü?utm_source=x&ü=1", "https://b%C3%BCcher.example/%C3%BC?%C3%BC=1")
        ]

        for (string, expected) in cases {
            try assertCleaning(XCTUnwrap(Self.webKitStyleURL(string)), returns: expected, removesParameters: true)
        }
    }

    func testURLsWithoutTrackingParametersAreUnchanged() throws {
        let strings = ["https://www.example.com/", "https://www.example.com/?", "https://www.example.com/?a=1&b=2#f",
                       // Names match exactly: case, length and percent-encoding all count.
                       "https://www.example.com/?UTM_SOURCE=1", "https://www.example.com/?utm_sourcex=1", "https://www.example.com/?utm%5Fsource=1",
                       "https://www.example.com/?a=utm_source", "https://www.example.com/#?utm_source=1",
                       // CFURL accepts a non-numeric port, but `URL(string:)` can't create the cleaned URL.
                       "https://www.example.com:foo/?utm_source=x"]

        for string in strings {
            try assertCleaning(XCTUnwrap(Self.webKitStyleURL(string)), returns: string, removesParameters: false)
        }
    }

    func testRelativeURLsKeepTheirRelativeString() throws {
        let base = try XCTUnwrap(URL(string: "https://base.example/a/b"))
        let cases = [("?utm_source=x&a=1", "?a=1"), ("?utm_source=x", ""), ("/p?utm_source=x#f", "/p#f"),
                     ("p?a=1&utm_medium=y", "p?a=1"), ("//www.example.com/p?a=1&utm_source=x", "//www.example.com/p?a=1")]

        for (string, expected) in cases {
            try assertCleaning(XCTUnwrap(URL(string: string, relativeTo: base)), returns: expected, removesParameters: true)
        }
    }

    func testPortsAreKeptAsWritten() throws {
        let base = try XCTUnwrap(URL(string: "https://base.example/a/b"))
        let cases = [(URL(string: "https://www.example.com:00080/?utm_source=x&a=1"), "https://www.example.com:00080/?a=1"),
                     (Self.webKitStyleURL("https://www.example.com:00080/?utm_source=x&a=1"), "https://www.example.com:00080/?a=1"),
                     (URL(string: "https://www.example.com:/?utm_source=x"), "https://www.example.com:/"),
                     (URL(string: "//www.example.com:/?utm_source=x", relativeTo: base), "//www.example.com:/")]

        for (url, expected) in cases {
            try assertCleaning(XCTUnwrap(url), returns: expected, removesParameters: true)
        }
    }

    func testTrackingParametersAreRemovedFromLargeURLs() throws {
        let query = String(repeating: "p=" + String(repeating: "a", count: 30) + "&", count: 30_000)
        let trackingQuery = String(repeating: "utm_source=" + String(repeating: "a", count: 30) + "&", count: 30_000)
        let prefix = "https://www.example.com/"

        try assertCleaning(XCTUnwrap(Self.webKitStyleURL(prefix + "?" + query + "q=1#f")),
                           returns: prefix + "?" + query + "q=1#f", removesParameters: false)
        try assertCleaning(XCTUnwrap(Self.webKitStyleURL(prefix + "?utm_source=x&" + query + "q=1&utm_medium=y#f")),
                           returns: prefix + "?" + query + "q=1#f", removesParameters: true)
        try assertCleaning(XCTUnwrap(Self.webKitStyleURL(prefix + "?" + trackingQuery + "q=1#f")),
                           returns: prefix + "?q=1#f", removesParameters: true)
        try assertCleaning(XCTUnwrap(Self.webKitStyleURL(prefix + "?" + trackingQuery + "utm_medium=y#f")),
                           returns: prefix + "#f", removesParameters: true)
    }

    private func assertCleaning(_ url: URL, returns expected: String, removesParameters: Bool,
                                file: StaticString = #filePath, line: UInt = #line) {
        let linkCleaner = LinkCleaner(privacyManager: privacyManager)
        // Not `XCTAssertEqual`: a failure would print the multi-megabyte URLs in full.
        let cleaned = linkCleaner.cleanTrackingParameters(initiator: nil, url: url)?.absoluteString
        XCTAssertTrue(cleaned == expected,
                      "\(url.absoluteString.prefix(200)): \(cleaned?.prefix(200) ?? "nil") != \(expected.prefix(200))", file: file, line: line)
        XCTAssertEqual(linkCleaner.urlParametersRemoved, removesParameters, "\(url.absoluteString.prefix(200))", file: file, line: line)
    }

    /// WebKit creates request URLs this way, and their strings are read without copying.
    private static func webKitStyleURL(_ string: String) -> URL? {
        let bytes = Array(string.utf8)
        return CFURLCreateAbsoluteURLWithBytes(nil, bytes, bytes.count, CFStringBuiltInEncodings.UTF8.rawValue, nil, true) as URL?
    }

}
