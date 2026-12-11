//
//  SiteLoadingPerformanceSubfeatureTests.swift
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
import PixelKit
import WebKit
import BrowserServicesKitTestsUtils

final class SiteLoadingPerformanceSubfeatureTests: XCTestCase {

    private struct FiredPixel {
        let event: PixelKit.Event
        let frequency: PixelKit.Frequency
    }

    func testFeatureNameMatchesContentScopeScriptsFeature() {
        let subfeature = SiteLoadingPerformanceSubfeature()
        XCTAssertEqual(subfeature.featureName, "performanceMetrics")
    }

    func testWhenExpandedMetricsPayloadIsValidThenSiteLoadingPerformancePixelIsFiredWithSampleFrequency() async throws {
        var fired: [FiredPixel] = []
        let subfeature = SiteLoadingPerformanceSubfeature(
            samplePercentage: 20,
            pixelFire: { event, frequency in
                fired.append(FiredPixel(event: event, frequency: frequency))
            }
        )

        let payload = [
            "metrics": [
                "firstContentfulPaint": 556.0,
                "timeToFirstByte": 235.0,
                "loadComplete": 1097.0,
                "transferSize": 12345.0,
                "decodedBodySize": 23456.0,
                "encodedBodySize": 8000.0,
                "totalResourcesSize": 50000.0,
                "resourceCount": 25,
                "redirectCount": 0,
                "domInteractive": 940.0,
                "domComplete": 1090.0,
                "domContentLoaded": 961.0
            ]
        ]
        let message = await WKScriptMessage.mock(name: "expandedPerformanceMetricsResult", body: payload)

        _ = try await subfeature.expandedPerformanceMetricsResult(params: payload, original: message)

        XCTAssertEqual(fired.count, 1)
        let firedPixel = try XCTUnwrap(fired.first)
        XCTAssertEqual(firedPixel.event.name, "site_loading_performance")
        if case .sample(let percentage) = firedPixel.frequency {
            XCTAssertEqual(percentage, 20)
        } else {
            XCTFail("Expected .sample frequency, got \(firedPixel.frequency)")
        }

        let params = try XCTUnwrap(firedPixel.event.parameters)
        XCTAssertEqual(params["first_contentful_paint_ms"], "556")
        XCTAssertEqual(params["time_to_first_byte_ms"], "235")
        XCTAssertEqual(params["load_complete_ms"], "1097")
        XCTAssertEqual(params["dom_interactive_ms"], "940")
        XCTAssertEqual(params["dom_complete_ms"], "1090")
        XCTAssertEqual(params["dom_content_loaded_ms"], "961")
    }

    func testWhenPayloadIsNotADictionaryThenNoPixelIsFired() async throws {
        var fired = 0
        let subfeature = SiteLoadingPerformanceSubfeature(
            samplePercentage: 20,
            pixelFire: { _, _ in fired += 1 }
        )
        let bogus = "not a dictionary"
        let message = await WKScriptMessage.mock(name: "expandedPerformanceMetricsResult", body: bogus)

        _ = try await subfeature.expandedPerformanceMetricsResult(params: bogus, original: message)

        XCTAssertEqual(fired, 0)
    }

    func testWhenPayloadHasNoMetricsKeyThenNoPixelIsFired() async throws {
        var fired = 0
        let subfeature = SiteLoadingPerformanceSubfeature(
            samplePercentage: 20,
            pixelFire: { _, _ in fired += 1 }
        )
        let payload = ["other": "value"]
        let message = await WKScriptMessage.mock(name: "expandedPerformanceMetricsResult", body: payload)

        _ = try await subfeature.expandedPerformanceMetricsResult(params: payload, original: message)

        XCTAssertEqual(fired, 0)
    }

    // MARK: - Benchmark site LCP

    private final class URLWebView: WKWebView {
        var stubbedURL: URL?
        override var url: URL? { stubbedURL }
    }

    @MainActor
    private func firePixels(reportsBenchmarkSiteLCP: Bool,
                            pageURL: String,
                            metrics: [String: Any] = ["largestContentfulPaint": 1234.0]) async throws -> [FiredPixel] {
        var fired: [FiredPixel] = []
        let subfeature = SiteLoadingPerformanceSubfeature(
            samplePercentage: 20,
            reportsBenchmarkSiteLCP: reportsBenchmarkSiteLCP,
            pixelFire: { event, frequency in
                fired.append(FiredPixel(event: event, frequency: frequency))
            }
        )
        let webView = URLWebView()
        webView.stubbedURL = URL(string: pageURL)
        let payload = ["metrics": metrics]
        let message = WKScriptMessage.mock(name: "expandedPerformanceMetricsResult", body: payload, webView: webView)

        _ = try await subfeature.expandedPerformanceMetricsResult(params: payload, original: message)
        return fired
    }

    @MainActor
    func testWhenBenchmarkHomepageLoadsThenBenchmarkLCPPixelIsFiredUnsampledWithoutTheSite() async throws {
        let fired = try await firePixels(reportsBenchmarkSiteLCP: true, pageURL: "https://www.reddit.com/")

        XCTAssertEqual(fired.map(\.event.name), ["site_loading_performance", "site_loading_benchmark_lcp"])
        let benchmarkPixel = try XCTUnwrap(fired.last)
        XCTAssertEqual(benchmarkPixel.frequency, .standard)
        XCTAssertEqual(benchmarkPixel.event.parameters, ["largest_contentful_paint_ms": "1234"])
    }

    @MainActor
    func testWhenBenchmarkSiteLCPIsNotReportedThenOnlyThePerformancePixelIsFired() async throws {
        let fired = try await firePixels(reportsBenchmarkSiteLCP: false, pageURL: "https://www.reddit.com/")

        XCTAssertEqual(fired.map(\.event.name), ["site_loading_performance"])
    }

    @MainActor
    func testWhenPageIsNotABenchmarkHomepageThenOnlyThePerformancePixelIsFired() async throws {
        let fired = try await firePixels(reportsBenchmarkSiteLCP: true, pageURL: "https://www.reddit.com/r/swift")

        XCTAssertEqual(fired.map(\.event.name), ["site_loading_performance"])
    }

    @MainActor
    func testWhenMetricsHaveNoLCPThenOnlyThePerformancePixelIsFired() async throws {
        let fired = try await firePixels(reportsBenchmarkSiteLCP: true,
                                         pageURL: "https://www.reddit.com/",
                                         metrics: ["firstContentfulPaint": 500.0])

        XCTAssertEqual(fired.map(\.event.name), ["site_loading_performance"])
    }

    func testHandlerForMethodNameReturnsHandlerForExpandedPerformanceMetricsResultOnly() {
        let subfeature = SiteLoadingPerformanceSubfeature()
        XCTAssertNotNil(subfeature.handler(forMethodNamed: "expandedPerformanceMetricsResult"))
        XCTAssertNil(subfeature.handler(forMethodNamed: "vitalsResult"))
        XCTAssertNil(subfeature.handler(forMethodNamed: "breakageReportResult"))
        XCTAssertNil(subfeature.handler(forMethodNamed: "anythingElse"))
    }
}
