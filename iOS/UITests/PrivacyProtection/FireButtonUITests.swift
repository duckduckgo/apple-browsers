//
//  FireButtonUITests.swift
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

final class FireButtonUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "featureFlags.slideToDelete": false,
            "settings.keyboard.onNewTab": false,
        ]
    }

    private let fixtureURL = "https://privacy-test-pages.site/features/local-storage.html"
    private let fixtureTitle = "Local Storage & Cookies storing"
    private let exampleTitle = "Example Domain"
    private let examplePageText = "This domain is for use in documentation examples without needing permission."

    func testWhenFireIsConfirmedFromEachEntryPointThenBrowsingDataIsCleared() {
        XCTContext.runActivity(named: "Seed the storage counters and reopen a closed tab from history") { _ in
            app.openURL(fixtureURL, expecting: fixtureTitle)
            // Launch resets preferences but may leave website data from a previous run.
            app.webViews.buttons["Cleanup data"].tapWhenHittable(in: app)
            assertCountersAreEmpty()
            XCTAssertFalse(app.webViews.staticTexts["Cookie Counter: 1"].exists)
            XCTAssertFalse(app.webViews.staticTexts["Storage Counter: 1"].exists)
            app.webViews.buttons["Manual Increment"].tapWhenHittable(in: app)
            app.assertPageContains("Cookie Counter: 1")
            app.assertPageContains("Storage Counter: 1")

            app.openNewTab()
            app.enterSearchText("https://example.com\r")
            assertExamplePageLoaded()
            app.openTabSwitcher()
            let exampleTab = NSPredicate(
                format: "identifier == %@ AND label CONTAINS %@",
                "TabSwitcher.Tab.Open", exampleTitle
            )
            let exampleCell = app.collectionViews["TabSwitcher.Collection.Tabs"].cells.containing(exampleTab).element
            exampleCell.buttons["TabSwitcher.Tab.Close"].tapWhenHittable(in: app)
            app.browserWindow.buttons["TabSwitcher.Button.NewTab"].tapWhenHittable(in: app)

            app.enterSearchText("ex")
            let history = app.descendants(matching: .any)["Autocomplete.Suggestions.ListItem.History-example.com"]
            XCTAssertTrue(history.waitForExistence(timeout: UITestTimeouts.navigation))
            XCTAssertTrue(history.label.contains(exampleTitle))
            XCTAssertTrue(history.label.contains("example.com"))
            history.tapWhenHittable(in: app)
            assertExamplePageLoaded()
        }

        XCTContext.runActivity(named: "Clear from the browser toolbar and check tabs, history and storage") { _ in
            app.browserWindow.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app)
            confirmFire()
            assertBlankAddressBar(excluding: "https://example.com/")
            verifyOnlyOneBlankTab()
            reopenFixtureWithNoExampleHistory()
        }

        XCTContext.runActivity(named: "Clear from the tab switcher and check tabs, history and storage") { _ in
            app.openTabSwitcher()
            assertOnePrivateTab()
            let switcherFire = app.browserWindow.buttons.matching(NSPredicate(
                format: "identifier == %@ AND label == %@",
                "Browser.Toolbar.Button.Fire", "Close all tabs and clear data"
            )).element
            switcherFire.tapWhenHittable(in: app)
            confirmFire()
            assertBlankAddressBar(excluding: fixtureURL)
            verifyOnlyOneBlankTab()
            reopenFixtureWithNoExampleHistory()
        }

        XCTContext.runActivity(named: "Clear from Settings and verify the browser returns to a blank tab") { _ in
            app.dismissAddressBarEditing()
            app.browserWindow.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
            app.buttons["Settings"].tapWhenHittable(in: app)
            let dataClearing = app.staticTexts["Data Clearing"]
            app.swipeUpToReveal(dataClearing)
            dataClearing.tapWhenHittable(in: app)
            app.buttons["Settings.DataClearing.Button.ForgetAll"].tapWhenHittable(in: app)
            app.buttons["alert.forget-data.confirm"].tapWhenHittable(in: app)
            app.navigationBars["Data Clearing"].buttons["Settings"].tapWhenHittable(in: app)
            app.navigationBars["Settings"].buttons["Done"].tapWhenHittable(in: app)
            assertBlankAddressBar(excluding: fixtureURL)
        }
    }

    private func assertExamplePageLoaded(file: StaticString = #filePath, line: UInt = #line) {
        // The live page keeps Example Domain as its document title and no longer draws a title heading.
        let document = app.webViews.otherElements[exampleTitle]
        let pageText = document.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", examplePageText)).firstMatch
        XCTAssertTrue(
            pageText.waitForExistence(timeout: UITestTimeouts.navigation),
            "The example.com page did not load.", file: file, line: line)
    }

    private func confirmFire(file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["alert.forget-data.confirm"].tapWhenHittable(in: app, file: file, line: line)
    }

    private func assertBlankAddressBar(excluding url: String, file: StaticString = #filePath, line: UInt = #line) {
        let prompt = "Search or enter address"
        let promptLabel = app.browserWindow.staticTexts[prompt]
        let blank = NSPredicate { object, _ in
            guard let field = object as? XCUIElement, field.exists else { return false }
            let value = field.value as? String ?? ""
            // The unified input draws its prompt in a separate label.
            return (value.isEmpty || value == prompt) && (field.placeholderValue == prompt || promptLabel.exists)
        }
        XCTAssertTrue(
            app.searchEntry.wait(for: blank, timeout: UITestTimeouts.navigation),
            "Expected the blank address bar after Fire cleared \(url).", file: file, line: line)
        let burnedPage = app.browserWindow.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", url, url)
        )
        XCTAssertFalse(
            burnedPage.allElementsBoundByIndex.contains(where: \.isHittable),
            "The burned URL should be absent from the browser.", file: file, line: line)
    }

    private func assertOnePrivateTab(file: StaticString = #filePath, line: UInt = #line) {
        app.assertTabCount(1, file: file, line: line)
        let badge = app.browserWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "1 Private Tab"))
            .firstMatch
        XCTAssertTrue(
            badge.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "The tab switcher should show one private tab.", file: file, line: line)
    }

    private func verifyOnlyOneBlankTab(file: StaticString = #filePath, line: UInt = #line) {
        let tabSwitcher = app.browserWindow.buttons["Browser.Toolbar.Button.TabSwitcher"]
        XCTAssertTrue(
            tabSwitcher.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
            "The tab switcher should become available after Fire clears.", file: file, line: line)
        app.openTabSwitcher(file: file, line: line)
        assertOnePrivateTab(file: file, line: line)
        let tab = app.tabCell(at: 0).buttons["TabSwitcher.Tab.Open"]
        XCTAssertEqual(tab.label, "Open new tab", file: file, line: line)
        app.browserWindow.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app, file: file, line: line)
    }

    private func reopenFixtureWithNoExampleHistory(file: StaticString = #filePath, line: UInt = #line) {
        app.enterSearchText("ex", file: file, line: line)
        let history = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label CONTAINS %@ OR label CONTAINS %@",
            "Autocomplete.Suggestions.ListItem.History-example.com", "example.com", exampleTitle
        )).firstMatch
        XCTAssertFalse(
            history.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "The example.com history suggestion should not appear after Fire.", file: file, line: line)
        app.searchEntry.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + fixtureURL + "\r")
        app.assertPageContains(fixtureTitle, file: file, line: line)
        assertCountersAreEmpty(file: file, line: line)
    }

    private func assertCountersAreEmpty(file: StaticString = #filePath, line: UInt = #line) {
        app.assertPageContains("Storage Counter: undefined", file: file, line: line)
        app.assertPageContains("Cookie Counter:", file: file, line: line)
    }
}
