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

import XCTest
import UITestingSupport

final class CertificateWarningUITests: UITestCase {

    private let warningTitle = "Warning: This site may be insecure"
    private let safePageText = "[Ad 5] SERP Ad (heuristic)"

    func testExpiredCertificateCanBeLeftAndAcceptedThroughHistory() {
        app.openURL("https://www.search-company.site/#ad-id-5", expecting: safePageText)
        openWarning("https://expired.badssl.com")
        XCTAssertTrue(app.descendants(matching: .any)["Globe-24"].waitForExistence(timeout: UITestTimeouts.elementExistence))

        app.webViews.buttons["Leave This Site"].tapWhenHittable(in: app)
        XCTAssertTrue(app.webViews.staticTexts[warningTitle].waitForNonExistence(timeout: UITestTimeouts.navigation))
        app.assertPageContains(safePageText)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertWarning()
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        app.assertPageContains(safePageText)
        XCTAssertFalse(app.webViews.staticTexts[warningTitle].exists)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertWarning()
        app.webViews.buttons["Advanced"].tapWhenHittable(in: app)
        scrollUntilVisible(textContaining: "is expired")
        app.webViews.staticTexts["Accept Risk and Visit Site"].tapWhenHittable(in: app)

        XCTAssertTrue(app.buttons["privacy-icon-shield.button"].waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "expired.badssl.com")
        ).firstMatch.waitForExistence(timeout: UITestTimeouts.navigation))
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        app.assertPageContains(safePageText)
        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        XCTAssertTrue(app.buttons["privacy-icon-shield.button"].waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "expired.badssl.com")
        ).firstMatch.waitForExistence(timeout: UITestTimeouts.navigation))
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
        XCTAssertTrue(app.webViews.staticTexts[warningTitle].waitForExistence(timeout: UITestTimeouts.navigation))
    }

    private func assertCertificateWarning(url: String, detail: String) {
        openWarning(url)
        XCTAssertTrue(app.descendants(matching: .any)["Globe-24"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        app.webViews.buttons["Advanced"].tapWhenHittable(in: app)
        scrollUntilVisible(textContaining: detail)
        XCTAssertTrue(app.webViews.staticTexts.containing(
            NSPredicate(format: "label CONTAINS[c] %@", detail)
        ).firstMatch.exists)
    }

    private func scrollUntilVisible(textContaining text: String) {
        let detail = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(UITestTimeouts.navigation)
        while !detail.isHittable && Date() < deadline {
            app.webViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(detail.isHittable, "Certificate detail '(text)' did not become visible.")
    }
}
