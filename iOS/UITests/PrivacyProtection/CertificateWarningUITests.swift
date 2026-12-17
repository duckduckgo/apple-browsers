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

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.keyboard.onNewTab": false,
            "debug.disableAnimations": true,
        ]
    }

    private let warningTitle = "Warning: This site may be insecure"
    private let safePageText = "[Ad 5] SERP Ad (heuristic)"

    func testExpiredCertificateCanBeLeftAndAcceptedThroughHistory() {
        app.openURL("https://www.search-company.site/#ad-id-5", expecting: safePageText)
        assertPageTextIsVisible(safePageText)
        openWarning("https://expired.badssl.com")
        assertGlobeIsVisible()

        app.webViews.buttons["Leave This Site"].tapWhenHittable(in: app)
        XCTAssertTrue(app.webViews.staticTexts[warningTitle].waitForNonExistence(timeout: UITestTimeouts.navigation))
        assertPageTextIsVisible(safePageText)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertPageTextIsVisible(warningTitle)
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        assertPageTextIsVisible(safePageText)
        XCTAssertFalse(app.webViews.staticTexts[warningTitle].exists)

        app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
        assertPageTextIsVisible(warningTitle)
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
        let warning = app.webViews.staticTexts[warningTitle]
        // A generic certificate error can briefly appear before the interstitial replaces it.
        // Allow the live connection to finish its observed 75-second TCP setup window.
        guard warning.waitForHittableInAppWindow(in: app, timeout: 90) else {
            let loading = app.buttons["Browser.OmniBar.Button.StopLoading"].exists
            let loadError = app.staticTexts["DuckDuckGo can’t load this page."].exists
            XCTFail("Missing certificate warning for \(url). Still loading: \(loading). Page load error: \(loadError).")
            return
        }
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
