//
//  AdClickDetectionUITests.swift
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
import UITestingSupport

final class AdClickDetectionUITests: UITestCase {

    private enum ConversionDomainOutcome {
        case blocked
        case attributed
    }

    private struct Scenario {
        let id: Int
        let adType: String
        let detection: String
        let conversionDomainOutcome: ConversionDomainOutcome

        var adLabel: String {
            "[Ad \(id)] \(adType) (\(detection))"
        }
    }

    private let timeout = UITestTimeouts.navigation
    private var dashboardWebViews: [XCUIElement] { app.webViews.allElementsBoundByIndex }
    private let trackerExplanation = "The following third-party domains’ requests were blocked from loading because they were identified as tracking requests. If a company's requests are loaded, it can allow them to profile you."
    private let loadedExplanation = "The following third-party domains’ requests were loaded. If a company's requests are loaded, it can allow them to profile you, though our other web tracking protections still apply."
    private let attributionExplanation = "The following domain’s requests were loaded because a publisher-company.site ad on DuckDuckGo was recently clicked. These requests help evaluate ad effectiveness. All ads on DuckDuckGo are non-profiling."

    override var additionalLaunchProfile: [String: Any] {
        [
            "debug.disableAnimations": true,
            "featureFlags.slideToDelete": false,
        ]
    }

    func testAd01YJSHeuristicWithoutAdDomainButWithU3BlocksConversionRequests() {
        run(Scenario(id: 1, adType: "SERP Ad", detection: "heuristic", conversionDomainOutcome: .blocked))
    }

    func testAd02MJSHeuristicWithoutAdDomainButWithDSLBlocksConversionRequests() {
        run(Scenario(id: 2, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainOutcome: .blocked))
    }

    func testAd03YJSHeuristicWithoutU3BlocksConversionRequests() {
        run(Scenario(id: 3, adType: "SERP Ad", detection: "heuristic", conversionDomainOutcome: .blocked))
    }

    func testAd04MJSHeuristicWithoutDSLBlocksConversionRequests() {
        run(Scenario(id: 4, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainOutcome: .blocked))
    }

    func testAd05YJSHeuristicWithAdDomainAndEmptyU3AttributesConversionRequests() {
        run(Scenario(id: 5, adType: "SERP Ad", detection: "heuristic", conversionDomainOutcome: .attributed))
    }

    func testAd06MJSHeuristicWithAdDomainAndEmptyDSLAttributesConversionRequests() {
        run(Scenario(id: 6, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainOutcome: .attributed))
    }

    func testAd07YJSSerpProvidedAdDomainAttributesConversionRequests() {
        run(Scenario(id: 7, adType: "SERP Ad", detection: "SERP-provided", conversionDomainOutcome: .attributed))
    }

    func testAd08MJSSerpProvidedAdDomainAttributesConversionRequests() {
        run(Scenario(id: 8, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainOutcome: .attributed))
    }

    func testAd09YJSSerpProvidedIncorrectAdDomainBlocksConversionRequests() {
        run(Scenario(id: 9, adType: "SERP Ad", detection: "SERP-provided", conversionDomainOutcome: .blocked))
    }

    func testAd10MJSSerpProvidedIncorrectAdDomainBlocksConversionRequests() {
        run(Scenario(id: 10, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainOutcome: .blocked))
    }

    func testAd11YJSNonDomainAdDomainFallsBackToHeuristicAttribution() {
        run(Scenario(id: 11, adType: "SERP Ad", detection: "heuristic", conversionDomainOutcome: .attributed))
    }

    func testAd12MJSNonDomainAdDomainFallsBackToHeuristicAttribution() {
        run(Scenario(id: 12, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainOutcome: .attributed))
    }

    func testAd13YJSSerpProvidedAdvertiserSubdomainAttributesConversionRequests() {
        run(Scenario(id: 13, adType: "SERP Ad", detection: "SERP-provided", conversionDomainOutcome: .attributed))
    }

    func testAd14MJSSerpProvidedAdvertiserSubdomainAttributesConversionRequests() {
        run(Scenario(id: 14, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainOutcome: .attributed))
    }

    private func run(_ scenario: Scenario, file: StaticString = #filePath, line: UInt = #line) {
        app.dismissLaunchKeyboard(file: file, line: line)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout), "Search entry is not visible.", file: file, line: line)
        app.enterSearchText("https://www.search-company.site/#ad-id-\(scenario.id)\r", file: file, line: line)
        app.assertPageContains(scenario.adLabel, file: file, line: line)
        app.webViews.staticTexts[scenario.adLabel].tapWhenHittable(in: app, file: file, line: line)
        app.assertPageContains("Publisher site", file: file, line: line)

        tapPrivacyShield(file: file, line: line)
        tapDashboardText("View Tracker Companies", file: file, line: line)
        assertDashboardText(trackerExplanation, file: file, line: line)
        assertDashboardText("About our Web Tracking Protections", file: file, line: line)
        assertDashboardText(".*Ad Company", matchingRegex: true, file: file, line: line)
        switch scenario.conversionDomainOutcome {
        case .blocked:
            assertDashboardText("convert.ad-company.site", file: file, line: line)
            assertDashboardText("ad-company.site", file: file, line: line)
        case .attributed:
            assertDashboardText("ad-company.site", file: file, line: line)
        }

        tapDashboardText("Back", file: file, line: line)
        tapDashboardText("View Non-Tracker Companies", file: file, line: line)
        switch scenario.conversionDomainOutcome {
        case .blocked:
            assertDashboardText("We did not identify any requests from third-party domains.", file: file, line: line)
            assertDashboardText("About our Web Tracking Protections", file: file, line: line)
        case .attributed:
            assertDashboardText(loadedExplanation, file: file, line: line)
            assertDashboardText("About our Web Tracking Protections", file: file, line: line)
            assertDashboardText(attributionExplanation, file: file, line: line)
            assertDashboardText("How our search ads impact our protections", file: file, line: line)
            assertDashboardText(".*Ad Company", matchingRegex: true, file: file, line: line)
            assertDashboardText("convert.ad-company.site", file: file, line: line)
        }
    }

    private func assertDashboardText(
        _ text: String,
        matchingRegex: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let predicate = NSPredicate(format: matchingRegex ? "label MATCHES %@" : "label == %@", text)
        let allDashboardContent = app.webViews.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(allDashboardContent.waitForExistence(timeout: timeout), "Expected Privacy Dashboard content: \(text)", file: file, line: line)
        for webView in dashboardWebViews {
            let content = webView.descendants(matching: .any).matching(predicate).firstMatch
            guard content.exists else { continue }
            let visibleArea = content.frame.intersection(webView.frame)
            XCTAssertGreaterThan(visibleArea.width * visibleArea.height, 0,
                                 "Expected visible Privacy Dashboard content: \(text)", file: file, line: line)
            return
        }
        XCTFail("Expected visible Privacy Dashboard content: \(text)", file: file, line: line)
    }

    private func tapDashboardText(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label == %@", text)
        let allDashboardContent = app.webViews.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(allDashboardContent.waitForExistence(timeout: timeout), "Expected Privacy Dashboard control: \(text)", file: file, line: line)
        for webView in dashboardWebViews {
            let content = webView.descendants(matching: .any).matching(predicate).firstMatch
            guard content.exists else { continue }
            let visibleArea = content.frame.intersection(webView.frame)
            XCTAssertGreaterThan(visibleArea.width * visibleArea.height, 0,
                                 "Expected visible Privacy Dashboard control: \(text)", file: file, line: line)
            content.tapWhenHittable(in: app, file: file, line: line)
            return
        }
        XCTFail("Expected visible Privacy Dashboard control: \(text)", file: file, line: line)
    }

    private func tapPrivacyShield(file: StaticString = #filePath, line: UInt = #line) {
        let shield = app.browserWindow.buttons
            .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
            .firstMatch
        XCTAssertTrue(shield.waitForExistence(timeout: timeout), "Privacy shield button is not visible.", file: file, line: line)
        shield.tapWhenHittable(in: app, file: file, line: line)
    }
}
