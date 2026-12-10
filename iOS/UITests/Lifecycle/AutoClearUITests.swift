//
//  AutoClearUITests.swift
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

final class AutoClearUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.autoClear.options": [String](),
            "debug.autoClearFiveMinuteDelay": true,
        ]
    }

    func testWhenAutoClearIsEnabledThenTabsCookiesAndLocalStorageAreClearedAfterBackgrounding() throws {
        let site = try localWebsite()
        let secondTabURL = "https://example.com/"
        XCTContext.runActivity(named: "Enable Auto Clear after inactivity") { _ in
            app.openSettings()
            let settingsList = app.descendants(matching: .any)["Settings.List.Main"]
            let defaultBrowser = settingsList.descendants(matching: .any)["Settings.ListItem.Field_DefaultBrowser"].firstMatch
            XCTAssertTrue(
                defaultBrowser.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "The Default Browser row was not available.")
            app.openDataClearingSettings()

            let dataClearingList = app.descendants(matching: .any)["Settings.List.DataClearing"]
            let automaticallyDelete = dataClearingList.buttons["Settings.DataClearing.AutomaticallyDelete"]
            dataClearingList.swipeUpToReveal(automaticallyDelete, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(
                automaticallyDelete.label.hasSuffix("Off") || automaticallyDelete.staticTexts["Off"].exists,
                "The Automatically Delete Data row should show Off.")
            automaticallyDelete.tapWhenHittable(in: app)

            let autoClearList = app.descendants(matching: .any)["Settings.List.AutoClear"]
            XCTAssertTrue(
                autoClearList.waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Auto Clear settings did not appear.")
            let autoClearToggle = app.settingsToggle(withIdentifier: "AutoclearEnabledToggle")
            XCTAssertEqual(autoClearToggle.value as? String, "0", "Auto Clear should be off at launch.")
            autoClearToggle.tapWhenHittable(in: app)
            XCTAssertTrue(
                autoClearToggle.wait(for: \XCUIElement.value, equals: "1", timeout: UITestTimeouts.elementExistence),
                "Auto Clear did not become enabled.")

            let fiveMinutes = app.descendants(matching: .any)["Settings.AutoClear.Timing.FiveMinutes"]
            autoClearList.swipeUpToReveal(fiveMinutes, timeout: UITestTimeouts.navigation)
            fiveMinutes.tapWhenHittable(in: app)
            XCTAssertTrue(
                fiveMinutes.wait(for: \XCUIElement.isSelected, equals: true, timeout: UITestTimeouts.elementExistence),
                "Auto Clear's five-minute timing option was not selected.")

            app.navigateBackInSettings(from: "Settings.List.AutoClear", to: "Settings.List.DataClearing")
            app.navigateBackInSettings(from: "Settings.List.DataClearing", to: "Settings.List.Main")
            app.dismissSettings()
        }

        var clearedTabs: [XCUIElement] = []
        XCTContext.runActivity(named: "Create tabs and website data") { _ in
            site.open(.storage, in: app)
            app.assertStorageCountersEmpty()
            app.incrementStorageCounters()

            app.openNewTab()
            // Leave a different origin active so clearing only that origin cannot pass.
            app.enterSearchText("\(secondTabURL)\r")
            // The live page may use "Example Domain" only as its HTML title.
            let examplePage = app.webViews.staticTexts.matching(NSPredicate(
                format: "label == %@ OR label BEGINSWITH %@",
                "Example Domain", "This domain is for use in documentation examples"
            )).firstMatch
            XCTAssertTrue(examplePage.waitForExistence(timeout: UITestTimeouts.navigation),
                          "The second origin did not load.")
            app.openTabSwitcher()
            app.assertTabCount(2)
            clearedTabs = [app.tabCell(at: 0), app.tabCell(at: 1)]
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Clear tabs and website data after backgrounding") { _ in
            // The launch profile shortens the selected five-minute interval to five seconds.
            app.backgroundAndActivate(minimumBackgroundDuration: 6)

            XCTAssertEqual(
                app.windows.matching(identifier: "Browser.Window.Main").count, 1,
                "Auto Clear did not restore one main browser window.")

            XCTAssertTrue(
                app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.fireAnimation),
                "Browser did not become available after Auto Clear.")
            let prompt = "Search or enter address"
            let promptLabel = app.browserWindow.staticTexts[prompt]
            let blankAddress = NSPredicate { object, _ in
                guard let field = object as? XCUIElement, field.exists else { return false }
                let value = field.value as? String ?? ""
                return (value.isEmpty || value == prompt) && (field.placeholderValue == prompt || promptLabel.exists)
            }
            XCTAssertTrue(
                app.searchEntry.wait(for: blankAddress, timeout: UITestTimeouts.fireAnimation),
                "Expected the blank address prompt after Auto Clear.")
            let oldURL = app.browserWindow.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", secondTabURL, secondTabURL)
            )
            XCTAssertFalse(oldURL.allElementsBoundByIndex.contains(where: \.isHittable),
                           "The previous URL should be absent from the browser.")
            XCTAssertTrue(
                app.browserWindow.buttons["Browser.Toolbar.Button.Bookmarks"].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Auto Clear did not show the New Tab toolbar.")
            XCTAssertFalse(app.browserWindow.webViews.firstMatch.exists, "The replacement tab still shows a web page.")

            app.openTabSwitcher()
            app.assertTabCount(1)
            let tabCount = app.browserWindow.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "1 Private Tab")).firstMatch
            XCTAssertTrue(
                tabCount.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "The tab switcher should show one private tab.")
            for tab in clearedTabs {
                XCTAssertFalse(tab.exists, "A captured pre-clear tab remained in the tab switcher.")
            }
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)

            site.open(.storage, in: app)
            app.assertStorageCountersEmpty()
        }
    }
}
