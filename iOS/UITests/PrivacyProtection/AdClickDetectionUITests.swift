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

    private struct Scenario {
        let id: Int
        let adType: String
        let detection: String
        let conversionDomainIsBlocked: Bool
        let conversionDomainIsAttributed: Bool

        var adLabel: String {
            "[Ad \(id)] \(adType) (\(detection))"
        }
    }

    private let timeout = UITestTimeouts.navigation
    private let trackerExplanation = "The following third-party domains’ requests were blocked from loading because they were identified as tracking requests. If a company's requests are loaded, it can allow them to profile you."
    private let loadedExplanation = "The following third-party domains’ requests were loaded. If a company's requests are loaded, it can allow them to profile you, though our other web tracking protections still apply."
    private let attributionExplanation = "The following domain’s requests were loaded because a publisher-company.site ad on DuckDuckGo was recently clicked. These requests help evaluate ad effectiveness. All ads on DuckDuckGo are non-profiling."

    func testAd01YJSHeuristicWithoutAdDomainButWithU3BlocksConversionRequests() {
        run(Scenario(id: 1, adType: "SERP Ad", detection: "heuristic", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd02MJSHeuristicWithoutAdDomainButWithDSLBlocksConversionRequests() {
        run(Scenario(id: 2, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd03YJSHeuristicWithoutU3BlocksConversionRequests() {
        run(Scenario(id: 3, adType: "SERP Ad", detection: "heuristic", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd04MJSHeuristicWithoutDSLBlocksConversionRequests() {
        run(Scenario(id: 4, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd05YJSHeuristicWithEmptyAdDomainAttributesConversionRequests() {
        run(Scenario(id: 5, adType: "SERP Ad", detection: "heuristic", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd06MJSHeuristicWithEmptyAdDomainAttributesConversionRequests() {
        run(Scenario(id: 6, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd07YJSSerpProvidedAdDomainAttributesConversionRequests() {
        run(Scenario(id: 7, adType: "SERP Ad", detection: "SERP-provided", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd08MJSSerpProvidedAdDomainAttributesConversionRequests() {
        run(Scenario(id: 8, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd09YJSSerpProvidedIncorrectAdDomainBlocksConversionRequests() {
        run(Scenario(id: 9, adType: "SERP Ad", detection: "SERP-provided", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd10MJSSerpProvidedIncorrectAdDomainBlocksConversionRequests() {
        run(Scenario(id: 10, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainIsBlocked: true, conversionDomainIsAttributed: false))
    }

    func testAd11YJSNonDomainAdDomainFallsBackToHeuristicAttribution() {
        run(Scenario(id: 11, adType: "SERP Ad", detection: "heuristic", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd12MJSNonDomainAdDomainFallsBackToHeuristicAttribution() {
        run(Scenario(id: 12, adType: "Shopping Tab Ad", detection: "heuristic", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd13YJSSerpProvidedAdvertiserSubdomainAttributesConversionRequests() {
        run(Scenario(id: 13, adType: "SERP Ad", detection: "SERP-provided", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    func testAd14MJSSerpProvidedAdvertiserSubdomainAttributesConversionRequests() {
        run(Scenario(id: 14, adType: "Shopping Tab Ad", detection: "SERP-provided", conversionDomainIsBlocked: false, conversionDomainIsAttributed: true))
    }

    private func run(_ scenario: Scenario, file: StaticString = #filePath, line: UInt = #line) {
        app.dismissLaunchKeyboard(file: file, line: line)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout), "Search entry is not visible.", file: file, line: line)
        app.enterSearchText("https://www.search-company.site/#ad-id-\(scenario.id)\r", file: file, line: line)
        app.assertPageContains(scenario.adLabel, file: file, line: line)
        app.webViews.staticTexts[scenario.adLabel].tapWhenHittable(in: app, file: file, line: line)
        app.assertPageContains("Publisher site", file: file, line: line)

        tapVisible("privacy-icon-shield.button", file: file, line: line)
        tapVisible("View Tracker Companies", file: file, line: line)
        assertVisible(trackerExplanation, file: file, line: line)
        assertVisible("About our Web Tracking Protections", file: file, line: line)
        assertVisibleAdCompany(file: file, line: line)
        assertVisible("ad-company.site", file: file, line: line)
        if scenario.conversionDomainIsBlocked {
            assertVisible("convert.ad-company.site", file: file, line: line)
        }

        tapVisible("Back", file: file, line: line)
        tapVisible("View Non-Tracker Companies", file: file, line: line)
        if scenario.conversionDomainIsAttributed {
            assertVisible(loadedExplanation, file: file, line: line)
            assertVisible("About our Web Tracking Protections", file: file, line: line)
            assertVisible(attributionExplanation, file: file, line: line)
            assertVisible("How our search ads impact our protections", file: file, line: line)
            assertVisibleAdCompany(file: file, line: line)
            assertVisible("convert.ad-company.site", file: file, line: line)
        } else {
            assertVisible("We did not identify any requests from third-party domains.", file: file, line: line)
            assertVisible("About our Web Tracking Protections", file: file, line: line)
        }
    }

    private func assertVisible(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected visible text '\(label)'.", file: file, line: line)
    }

    private func assertVisibleAdCompany(file: StaticString = #filePath, line: UInt = #line) {
        let company = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label MATCHES %@", ".*Ad Company"))
            .firstMatch
        XCTAssertTrue(company.waitForExistence(timeout: timeout), "Expected visible text matching '.*Ad Company'.", file: file, line: line)
    }

    private func tapVisible(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected visible control '\(label)'.", file: file, line: line)
        element.tapWhenHittable(in: app, file: file, line: line)
    }
}
