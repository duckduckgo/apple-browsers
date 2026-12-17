//
//  FireproofingUITests.swift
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

final class FireproofingUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["featureFlags.slideToDelete": false]
    }

    private let fixtureURL = "https://privacy-test-pages.site/features/local-storage.html"
    private let fixtureTitle = "Local Storage & Cookies storing"

    func testWhenFireproofingIsRemovedThenFireClearsCookiesAndLocalStorage() {
        XCTContext.runActivity(named: "Seed both counters and fireproof the site") { _ in
            app.dismissLaunchKeyboard()
            app.openURL(fixtureURL, expecting: fixtureTitle)
            // Launch resets preferences but may leave website data from a previous run.
            app.webViews.buttons["Cleanup data"].tapWhenHittable(in: app)
            assertCountersAreEmpty()
            let increment = app.webViews.buttons["Manual Increment"]
            increment.tapWhenHittable(in: app)
            increment.tapWhenHittable(in: app)
            app.assertPageContains("Cookie Counter: 2")
            app.assertPageContains("Storage Counter: 2")
            selectFireproofingMenuItem("Browser.Menu.FireproofSite")
            app.sheets.buttons["Fireproof"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Verify Fire preserves both counters while the site is fireproofed") { _ in
            burnAndAssertPageClosed()
            app.openURL(fixtureURL, expecting: fixtureTitle)
            app.assertPageContains("Storage Counter: 2")
            app.assertPageContains("Cookie Counter: 2")
        }

        XCTContext.runActivity(named: "Remove fireproofing and verify Fire clears both counters") { _ in
            selectFireproofingMenuItem("Browser.Menu.RemoveFireproofing")
            burnAndAssertPageClosed()
            app.openURL(fixtureURL, expecting: fixtureTitle)
            assertCountersAreEmpty()
        }
    }

    private func selectFireproofingMenuItem(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        app.dismissAddressBarEditing(file: file, line: line)
        app.browserWindow.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app, file: file, line: line)
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let item = menu.buttons[identifier]
        menu.swipeUpToReveal(item, timeout: UITestTimeouts.navigation, file: file, line: line)
        item.tapWhenHittable(in: app, file: file, line: line)
    }

    private func assertCountersAreEmpty(file: StaticString = #filePath, line: UInt = #line) {
        app.assertPageContains("Storage Counter: undefined", file: file, line: line)
        app.assertPageContains("Cookie Counter:", file: file, line: line)
    }

    private func burnAndAssertPageClosed(file: StaticString = #filePath, line: UInt = #line) {
        app.browserWindow.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app, file: file, line: line)
        app.buttons["alert.forget-data.confirm"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(
            app.webViews.staticTexts[fixtureTitle].waitForNonExistence(timeout: UITestTimeouts.navigation),
            "The storage page should close after Fire.", file: file, line: line)
        XCTAssertTrue(
            app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
            "The address bar should become available after Fire clears.", file: file, line: line)
        let burnedPage = app.browserWindow.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", fixtureURL, fixtureURL)
        )
        XCTAssertFalse(
            burnedPage.allElementsBoundByIndex.contains(where: \.isHittable),
            "The burned URL should be absent from the browser before leaving address editing.", file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
        XCTAssertFalse(
            (app.searchEntry.value as? String)?.contains("privacy-test-pages.site") == true,
            "The burned page should disappear from the address bar.", file: file, line: line)
    }
}
