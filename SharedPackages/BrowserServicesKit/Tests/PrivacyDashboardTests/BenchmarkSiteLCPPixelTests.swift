//
//  BenchmarkSiteLCPPixelTests.swift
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
@testable import PrivacyDashboard

final class BenchmarkSiteLCPPixelTests: XCTestCase {

    func testBenchmarkSiteHomepagesMatch() throws {
        for urlString in [
            "https://youtube.com",
            "https://www.youtube.com/",
            "https://m.youtube.com/",
            "https://www.youtube.com/?themeRefresh=1",
            "http://www.wikipedia.org/",
            "https://WWW.Amazon.COM/",
            "https://www.ny.gov/#main",
        ] {
            XCTAssertTrue(BenchmarkSiteLCPPixel.isBenchmarkHomepage(try XCTUnwrap(URL(string: urlString))), urlString)
        }
    }

    func testOtherPagesSubdomainsAndSitesDoNotMatch() throws {
        for urlString in [
            "https://www.youtube.com/watch?v=abc",
            "https://en.wikipedia.org/",
            "https://music.youtube.com/",
            "https://www.example.com/",
            "https://notyoutube.com/",
            "https://youtube.com.evil.com/",
            "ftp://www.youtube.com/",
        ] {
            XCTAssertFalse(BenchmarkSiteLCPPixel.isBenchmarkHomepage(try XCTUnwrap(URL(string: urlString))), urlString)
        }
    }

    func testEveryBenchmarkSiteHomepageMatches() throws {
        XCTAssertEqual(BenchmarkSiteLCPPixel.benchmarkSites.count, 22)
        for site in BenchmarkSiteLCPPixel.benchmarkSites {
            XCTAssertTrue(BenchmarkSiteLCPPixel.isBenchmarkHomepage(try XCTUnwrap(URL(string: "https://www.\(site)/"))), site)
        }
    }
}
