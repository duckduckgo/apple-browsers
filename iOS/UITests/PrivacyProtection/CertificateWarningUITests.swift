//
//  CertificateWarningUITests.swift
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

import Foundation
import XCTest
import UITestingSupport

final class CertificateWarningUITests: UITestCase {

    private let warningTitle = "Warning: This site may be insecure"
    private let safePageText = "[Ad 5] SERP Ad (heuristic)"

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissLaunchKeyboard()
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: UITestTimeouts.elementExistence))
    }

    func testExpiredCertificateCanBeLeftAndAcceptedThroughHistory() {
        app.openURL("https://www.search-company.site/#ad-id-5", expecting: safePageText)
        assertPageTextIsVisible(safePageText)
        openWarning("https://expired.badssl.com")
        assertGlobeIsVisible()

        app.webViews.buttons["Leave This Site"].tapWhenHittable(in: app)
        XCTAssertTrue(app.webViews.staticTexts[warningTitle].waitForNonExistence(timeout: UITestTimeouts.navigation))
        assertPageTextIsVisible(safePageText)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertWarning()
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        assertPageTextIsVisible(safePageText)
        XCTAssertFalse(app.webViews.staticTexts[warningTitle].exists)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertWarning()
        assertGlobeIsVisible()
        app.webViews.buttons["Advanced"].tapWhenHittable(in: app)
        scrollUntilVisible(textContaining: "is expired")
        scrollUntilVisible(textContaining: "Accept Risk and Visit Site")
        app.webViews.staticTexts["Accept Risk and Visit Site"].tapWhenHittable(in: app)

        assertExpiredSiteIsLoaded()
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        assertPageTextIsVisible(safePageText)
        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertExpiredSiteIsLoaded()
    }

    func testWrongHostCertificateShowsItsSpecificWarning() {
        assertCertificateWarning(
            url: "https://wrong.host.badssl.com",
            detail: "does not match"
        )
    }

    func testSelfSignedCertificateShowsItsSpecificWarning() {
        assertCertificateWarning(
            url: "https://self-signed.badssl.com",
            detail: "not trusted by your device"
        )
    }

    func testUntrustedRootCertificateShowsItsSpecificWarning() {
        assertCertificateWarning(
            url: "https://untrusted-root.badssl.com",
            detail: "not trusted by your device"
        )
    }

    private func openWarning(_ url: String) {
        app.enterSearchText("\(url)\r")
        assertWarning()
    }

    private func assertWarning() {
        assertPageTextIsVisible(warningTitle)
    }

    private func assertExpiredSiteIsLoaded() {
        XCTAssertTrue(app.webViews.staticTexts[warningTitle].waitForNonExistence(timeout: UITestTimeouts.navigation))
        let shield = app.buttons["privacy-icon-shield.button"]
        XCTAssertTrue(shield.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation))
        let content = app.webViews.staticTexts.matching(NSPredicate(
            format: "label MATCHES %@",
            #"^expired\.\s*(badssl\.com)?$"#
        )).firstMatch
        XCTAssertTrue(content.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "The loaded expired-site content is not visible.")
        let host = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR value == %@ OR value == %@",
            "expired.badssl.com",
            "https://expired.badssl.com",
            "https://expired.badssl.com/"
        )).firstMatch
        XCTAssertTrue(host.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "The accepted site's exact host is not visible.")
    }

    private func assertPageTextIsVisible(_ text: String) {
        let content = app.webViews.staticTexts[text]
        XCTAssertTrue(content.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "Page text '\(text)' is not visible.")
    }

    private func assertGlobeIsVisible() {
        let globe = app.descendants(matching: .any)["Globe-24"]
        XCTAssertTrue(globe.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
    }

    private func assertCertificateWarning(url: String, detail: String) {
        openWarning(url)
        XCTAssertTrue(app.descendants(matching: .any)["Globe-24"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        app.webViews.buttons["Advanced"].tapWhenHittable(in: app)
        scrollUntilVisible(textContaining: detail)
        XCTAssertTrue(app.webViews.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", detail)
        ).firstMatch.exists)
    }

    private func scrollUntilVisible(textContaining text: String) {
        let detail = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        app.webViews.firstMatch.swipeUpToReveal(detail, timeout: UITestTimeouts.navigation)
    }
}
