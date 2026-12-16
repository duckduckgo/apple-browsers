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

    override var launchesAppInSetUp: Bool { false }

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.autoClear.options": [String](),
            "settings.autoClear.timing": "termination",
        ]
    }

    func testAutoClearAfterBackgroundingClosesTabsAndDeletesSiteData() throws {
        app.launchArguments.append("autoclear-ui-test")
        app.launch()
        let dictationPrompt = app.alerts["Enable Dictation?"]
        if dictationPrompt.waitForExistence(timeout: 5) {
            dictationPrompt.buttons["Not Now"].tap()
        }
        app.dismissLaunchKeyboard()

        let site = try localWebsite()
        XCTContext.runActivity(named: "Enable Auto Clear after five minutes of inactivity") { _ in
            enableAutoClear()
        }

        let exampleURL = "https://example.com/"
        let originalTabs = XCTContext.runActivity(named: "Seed both counters and open a different site") { _ in
            site.open(.storage, in: app)
            assertEmptyStorageCounters()

            app.webViews.buttons["Manual Increment"].tapWhenHittable(in: app)
            app.assertPageContains("Cookie Counter: 1")
            app.assertPageContains("Storage Counter: 1")

            app.openNewTab()
            app.enterSearchText("\(exampleURL)\r")
            let examplePage = app.webViews.otherElements["Example Domain"].staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "This domain is for use in documentation examples")
            ).firstMatch
            XCTAssertTrue(examplePage.waitForExistence(timeout: UITestTimeouts.navigation))

            app.openTabSwitcher()
            app.assertTabCount(2)
            let tabs = [app.tabCell(at: 0), app.tabCell(at: 1)]
            app.browserWindow.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            return tabs
        }

        XCTContext.runActivity(named: "Resume the backgrounded app and verify both tabs were replaced") { _ in
            backgroundAndActivate()
            assertBlankBrowser(excluding: exampleURL)
            app.openTabSwitcher()
            app.assertTabCount(1)
            let privateTabCount = app.browserWindow.descendants(matching: .any)
                .matching(NSPredicate(
                    format: "identifier IN %@ AND label == %@",
                    ["TabSwitcher.Title", "TabSwitcher.PrivateTabCount"],
                    "1 Private Tab"
                ))
                .firstMatch
            XCTAssertTrue(privateTabCount.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
            for tab in originalTabs {
                XCTAssertFalse(tab.exists, "An original tab survived Auto Clear.")
            }
            app.browserWindow.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Reload the original site and verify both counters are empty") { _ in
            site.open(.storage, in: app)
            assertEmptyStorageCounters()
            let counters = app.screenshot()
            let attachment = XCTAttachment(screenshot: counters)
            attachment.name = "Empty cookie and local storage counters after Auto Clear"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func enableAutoClear() {
        app.openBrowsingMenuItem("Browser.Menu.Settings")
        let defaultBrowser = app.descendants(matching: .any)["Settings.ListItem.Field_DefaultBrowser"].firstMatch
        XCTAssertTrue(defaultBrowser.waitForExistence(timeout: UITestTimeouts.elementExistence))

        let dataClearing = app.buttons["Settings.Main.DataClearing"]
        app.swipeUpToReveal(dataClearing)
        dataClearing.tapWhenHittable(in: app)

        let autoClearRow = app.buttons["Settings.DataClearing.Button.AutomaticallyDelete"]
        app.swipeUpToReveal(autoClearRow)
        XCTAssertTrue(autoClearRow.label.hasSuffix("Off") || autoClearRow.staticTexts["Off"].exists)
        autoClearRow.tapWhenHittable(in: app)

        let toggle = app.switches.matching(identifier: "AutoclearEnabledToggle").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestTimeouts.elementExistence))
        // SwiftUI can expose multiple switch descendants for the same control.
        let autoClearSwitch = toggle.switches.allElementsBoundByIndex.last ?? toggle
        XCTAssertEqual(autoClearSwitch.value as? String, "0")
        XCTAssertTrue(autoClearSwitch.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
        autoClearSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(autoClearSwitch.wait(for: \.value, equals: "1", timeout: UITestTimeouts.elementExistence))

        let fiveMinutes = app.buttons["Settings.AutoClear.Timing.FiveMinutes"]
        app.swipeUpToReveal(fiveMinutes)
        XCTAssertFalse(fiveMinutes.isSelected)
        fiveMinutes.tapWhenHittable(in: app)
        XCTAssertTrue(fiveMinutes.wait(for: \.isSelected, equals: true, timeout: UITestTimeouts.elementExistence))

        // SwiftUI supplies these Back buttons and uses the previous screen's title as the label.
        app.navigationBars["Automatically Delete Data"].buttons["Data Clearing"].tapWhenHittable(in: app)
        XCTAssertTrue(autoClearRow.waitForExistence(timeout: UITestTimeouts.elementExistence))
        app.navigationBars["Data Clearing"].buttons["Settings"].tapWhenHittable(in: app)
        app.buttons["Settings.Navigation.Done"].tapWhenHittable(in: app)
    }

    private func assertEmptyStorageCounters(file: StaticString = #filePath, line: UInt = #line) {
        app.assertPageContains("Cookie Counter:", file: file, line: line)
        app.assertPageContains("Storage Counter: undefined", file: file, line: line)
    }

    private func backgroundAndActivate() {
        XCUIDevice.shared.press(.home)
        let backgrounded = NSPredicate { object, _ in
            guard let application = object as? XCUIApplication else { return false }
            return application.state == .runningBackground || application.state == .runningBackgroundSuspended
        }
        XCTAssertTrue(app.wait(for: backgrounded, timeout: UITestTimeouts.navigation))

        // The existing UI-test argument shortens the inactivity threshold to five seconds.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(backgrounded.evaluate(with: app), "The app stopped or left the background before activation.")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: UITestTimeouts.navigation))
    }

    private func assertBlankBrowser(excluding previousURL: String) {
        let tabSwitcher = app.browserWindow.buttons["Browser.Toolbar.Button.TabSwitcher"]
        XCTAssertTrue(tabSwitcher.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.fireAnimation))
        let prompt = "Search or enter address"
        let promptLabel = app.browserWindow.staticTexts[prompt]
        let blankAddress = NSPredicate { object, _ in
            guard let field = object as? XCUIElement, field.exists else { return false }
            let value = field.value as? String ?? ""
            return (value.isEmpty || value == prompt) && (field.placeholderValue == prompt || promptLabel.exists)
        }
        XCTAssertTrue(app.searchEntry.wait(for: blankAddress, timeout: UITestTimeouts.fireAnimation))
        let oldURL = app.browserWindow.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", previousURL, previousURL)
        )
        XCTAssertFalse(oldURL.allElementsBoundByIndex.contains(where: \.isHittable))
        XCTAssertFalse(app.browserWindow.webViews.firstMatch.exists, "The replacement tab should be blank.")
    }
}
