//
//  DataClearingUITests.swift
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

final class DataClearingUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["featureFlags.slideToDelete": false]
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissLaunchKeyboard()
    }

    func testFireproofedSiteKeepsCookieUntilFireproofingIsRemoved() {
        let url = "https://setcookie.net"
        let pageTitle = "Cookie Test"
        app.openURL(url, expecting: pageTitle)
        if app.webViews.staticTexts["TestName = TestValue"].exists {
            // A previous interrupted run can leave the cookie in WebKit after app reset.
            clearWithFire()
            app.openURL(url, expecting: pageTitle)
        }
        app.assertPageContains("Received no cookies.")

        let web = app.webViews
        web.textFields["Cookie name"].tapWhenHittable(in: app)
        web.textFields["Cookie name"].typeText("TestName")
        web.textFields["Cookie value"].tapWhenHittable(in: app)
        web.textFields["Cookie value"].typeText("TestValue")
        app.buttons["Done"].tapWhenHittable(in: app)
        let submit = web.buttons["Submit"]
        web.firstMatch.swipeUpToReveal(submit)
        submit.tapWhenHittable(in: app)
        app.assertPageContains("TestName = TestValue")

        fireproofSite(domain: "setcookie.net")
        clearWithFire()
        app.dismissAddressBarEditing()
        clearWithFire()

        app.openURL(url, expecting: pageTitle)
        app.assertPageContains("TestName = TestValue")
        app.openBrowsingMenuItem("Remove Fireproofing")
        clearWithFire()

        app.openURL(url, expecting: pageTitle)
        app.assertPageContains("Received no cookies.")
    }

    func testFireproofingKeepsParentDomainAndHostOnlyCookiesInTheirOriginalScopes() {
        let firstPartyURL = "https://www.first-party.site/fireproofing/"
        let otherSubdomainURL = "https://hsts.first-party.site/fireproofing/"
        let pageTitle = "Fireproofing Cookie Test"
        let parentCookie = cookieText(containing: "ddg_fireproof_test=fireproofed")
        let hostOnlyCookie = cookieText(containing: "ddg_fireproof_host_test=fireproofed")

        app.openURL(firstPartyURL, expecting: pageTitle)
        if parentCookie.exists || hostOnlyCookie.exists {
            clearWithFire()
            app.openURL(firstPartyURL, expecting: pageTitle)
        }
        app.assertPageContains("No cookies found.")
        app.webViews.buttons["Set Parent Cookie"].tapWhenHittable(in: app)
        XCTAssertTrue(parentCookie.waitForExistence(timeout: UITestTimeouts.navigation))
        app.webViews.buttons["Set Host-Only Cookie"].tapWhenHittable(in: app)
        XCTAssertTrue(hostOnlyCookie.waitForExistence(timeout: UITestTimeouts.navigation))

        fireproofSite(domain: "first-party.site")
        clearWithFire()

        app.openURL(firstPartyURL, expecting: pageTitle)
        XCTAssertTrue(parentCookie.waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertTrue(hostOnlyCookie.waitForExistence(timeout: UITestTimeouts.navigation))

        // Both hosts display the same title. Wait for the current page to be replaced before reading its cookies.
        app.enterSearchText("\(otherSubdomainURL)\r")
        XCTAssertTrue(hostOnlyCookie.waitForNonExistence(timeout: UITestTimeouts.navigation))
        app.assertPageContains(pageTitle)
        XCTAssertTrue(parentCookie.waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertFalse(hostOnlyCookie.exists)

        app.openBrowsingMenuItem("Remove Fireproofing")
        clearWithFire()

        app.openURL(firstPartyURL, expecting: pageTitle)
        app.assertPageContains("No cookies found.")
        // The two documents have identical titles and empty states. Start on a blank tab
        // so the www result cannot satisfy the hsts assertion during navigation.
        app.openNewTab()
        app.openURL(otherSubdomainURL, expecting: pageTitle)
        app.assertPageContains("No cookies found.")
    }

    func testSearchResultsKeepSafeSearchOffAfterFire() {
        app.enterSearchText("privacy blogs\r")

        let web = app.webViews
        let safeSearch = web.descendants(matching: .any)["Safe search"]
        let safeSearchOff = web.descendants(matching: .any)["Safe search: off"]
        XCTAssertTrue(safeSearch.waitForExistence(timeout: UITestTimeouts.navigation) || safeSearchOff.exists)
        if safeSearchOff.exists {
            // Fire preserves DuckDuckGo settings cookies across app launches.
            safeSearchOff.tapWhenHittable(in: app)
            web.descendants(matching: .any)["Moderate"].tapWhenHittable(in: app)
        }
        safeSearch.tapWhenHittable(in: app)
        XCTAssertFalse(safeSearchOff.exists)
        web.descendants(matching: .any)["Off"].tapWhenHittable(in: app)
        app.assertPageContains("Safe search: off")

        clearWithFire()
        app.dismissAddressBarEditing()
        clearWithFire()

        app.enterSearchText("creepy trackers\r")
        app.assertPageContains("Safe search: off")
    }

    private func fireproofSite(domain: String, file: StaticString = #filePath, line: UInt = #line) {
        app.openBrowsingMenuItem("Fireproof This Site", file: file, line: line)
        app.sheets.buttons["Fireproof"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(
            app.staticTexts["\(domain) is now Fireproof"].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Expected the Fireproof confirmation for \(domain).", file: file, line: line)
    }

    private func clearWithFire(file: StaticString = #filePath, line: UInt = #line) {
        app.browserWindow.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app, file: file, line: line)
        app.buttons["alert.forget-data.confirm"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(
            app.webViews.firstMatch.waitForNonExistence(timeout: UITestTimeouts.navigation),
            "Expected Fire to close the page.", file: file, line: line)
        XCTAssertTrue(
            app.searchEntry.waitForExistence(timeout: UITestTimeouts.navigation),
            "Expected the new tab after Fire.", file: file, line: line)
    }

    private func cookieText(containing cookie: String) -> XCUIElement {
        app.webViews.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "(?:.*; )?\(cookie)(?:; .*)?")).firstMatch
    }
}
