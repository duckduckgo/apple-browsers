//
//  DuckAIUITests.swift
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

final class DuckAIUITests: DuckAIUITestCase {

    private let websiteURL = "https://privacy-test-pages.site"
    private let websiteHeading = "Privacy Test Pages"

    override var launchesAppInSetUp: Bool { false }

    func testWhenAddressBarRecentChatsAreDisabledThenNewTabShortcutOpensDuckAIDirectly() {
        mergeLaunchProfile(["featureFlags.aiChatAddressBarRecentChats": false])
        app.launch()
        app.dismissAddressBarEditing()
        app.buttons["Browser.OmniBar.Button.AIChat"].tapWhenHittable(in: app)
        assertNewChatControls()
    }

    func testWhenOpeningDuckAIFromBrowserShortcutsThenTabSwitcherReturnsToPreviousTab() {
        app.launch()

        XCTContext.runActivity(named: "Open New Chat from the new-tab page Duck.ai menu") { _ in
            app.dismissAddressBarEditing()
            app.buttons["Browser.OmniBar.Button.AIChat"].tapWhenHittable(in: app)
            app.buttons["New Chat"].tapWhenHittable(in: app)
            assertNewChatControls()
        }

        app.buttons["AIChat.Header.TabSwitcher"].tapWhenHittable(in: app)
        app.buttons["TabSwitcher.Button.NewTab"].tapWhenHittable(in: app)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: UITestTimeouts.elementExistence))
        app.openURL(websiteURL, expecting: websiteHeading)

        app.openTabSwitcher()
        app.assertTabCount(2)
        let websiteTab = app.tabCell(at: 1)
        websiteTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
        app.assertPageContains(websiteHeading)

        XCTContext.runActivity(named: "Open Duck.ai from the browsing menu and return to the captured webpage tab") { _ in
            app.openBrowsingMenuItem("Browser.Menu.DuckAI")
            assertDuckAIHeader()
            returnToWebsiteTab(websiteTab)
        }

        XCTContext.runActivity(named: "Open New Chat from the tab-switcher menu and return to the captured webpage tab") { _ in
            app.openTabSwitcher()
            app.buttons["TabSwitcher.Button.DuckChat"].tapWhenHittable(in: app)
            app.buttons["New Chat"].tapWhenHittable(in: app)
            assertDuckAIHeader()
            returnToWebsiteTab(websiteTab)
        }

        XCTContext.runActivity(named: "Disable Duck.ai with chat tabs already open") { _ in
            disableDuckAI()
            assertAddressBarShortcutIsHidden()
        }

        XCTContext.runActivity(named: "Verify Duck.ai is absent from the browsing menu") { _ in
            app.openURL(websiteURL, expecting: websiteHeading)
            app.dismissAddressBarEditing()
            app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
            let menu = app.descendants(matching: .any)["Browser.Menu.List"]
            XCTAssertTrue(menu.waitForExistence(timeout: UITestTimeouts.elementExistence))
            // The visible header's Close control proves the unscrolled header is ready.
            let headerClose = app.browserWindow.buttons["Browser.Menu.Close"]
            XCTAssertTrue(headerClose.waitForExistence(timeout: UITestTimeouts.elementExistence))
            XCTAssertFalse(headerClose.frame.isEmpty, "The menu header had no visible geometry.")
            XCTAssertTrue(app.browserWindow.frame.intersects(headerClose.frame), "The menu header was outside the browser window.")
            XCTAssertFalse(app.descendants(matching: .any)["Browser.Menu.DuckAI"].exists)
            let settings = menu.buttons["Browser.Menu.Settings"]
            menu.swipeUpToReveal(settings, timeout: UITestTimeouts.navigation)
            settings.tapWhenHittable(in: app)
            XCTAssertTrue(
                app.descendants(matching: .any)["Settings.List.Main"].waitForExistence(timeout: UITestTimeouts.elementExistence))
            app.dismissSettings()
        }

        app.openTabSwitcher()
        XCTAssertFalse(
            app.buttons["TabSwitcher.Button.DuckChat"].exists,
            "Duck.ai remained in the tab switcher after disabling the feature.")
    }

    func testWhenDuckAIIsDisabledThenNewTabShortcutIsHidden() {
        app.launch()
        disableDuckAI()
        assertAddressBarShortcutIsHidden()
    }

    private func disableDuckAI() {
        app.openAIFeaturesSettings()
        app.setDuckAIEnabled(false)
        app.navigateBackInSettings(from: "Settings.List.AIFeatures", to: "Settings.List.Main")
        app.dismissSettings()
    }

    private func assertAddressBarShortcutIsHidden(file: StaticString = #filePath, line: UInt = #line) {
        app.dismissAddressBarEditing(file: file, line: line)
        XCTAssertTrue(
            app.buttons["Browser.OmniBar.Button.AIChat"].waitForNonExistence(timeout: UITestTimeouts.elementExistence),
            "Duck.ai remained in the address bar after disabling the feature.", file: file, line: line)
    }

    private func assertNewChatControls(file: StaticString = #filePath, line: UInt = #line) {
        // The live page can show consent and up to two dismissible prompts.
        let consent = app.webViews.buttons["Agree and Continue"].firstMatch
        if consent.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence) {
            consent.tap()
            XCTAssertTrue(
                consent.waitForNonExistence(timeout: UITestTimeouts.navigation),
                "Duck.ai consent remained after agreeing.", file: file, line: line)
        }
        let dismiss = app.webViews.buttons["×"].firstMatch
        for _ in 0..<2 {
            guard dismiss.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence) else { break }
            dismiss.tap()
        }

        assertDuckAIHeader(file: file, line: line)
        for identifier in ["AIChat.Header.RecentChats", "AIChat.Header.New", "AIChat.Toolbar.Button.ModelChip"] {
            XCTAssertTrue(
                app.buttons[identifier].waitForExistence(timeout: UITestTimeouts.navigation),
                "Duck.ai control did not appear: \(identifier).", file: file, line: line)
        }
    }

    private func assertDuckAIHeader(file: StaticString = #filePath, line: UInt = #line) {
        for identifier in ["AIChat.Header.FreePlan", "AIChat.Header.Upgrade"] {
            XCTAssertTrue(
                app.staticTexts[identifier].waitForExistence(timeout: UITestTimeouts.navigation),
                "Duck.ai header did not appear: \(identifier).", file: file, line: line)
        }
        XCTAssertFalse(
            app.browserWindow.buttons["AIChat.Header.Close"].exists,
            "The handoff-enabled Duck.ai tab unexpectedly exposed Close tab.", file: file, line: line)
    }

    private func returnToWebsiteTab(_ tab: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["AIChat.Header.TabSwitcher"].tapWhenHittable(in: app, file: file, line: line)
        tab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app, file: file, line: line)
        app.assertPageContains(websiteHeading, file: file, line: line)
    }
}
