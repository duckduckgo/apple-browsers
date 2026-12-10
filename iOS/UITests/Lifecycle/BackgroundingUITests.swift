//
//  BackgroundingUITests.swift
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

final class BackgroundingUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        // Avoid XCTest's repeated animation-idle waits after backgrounding.
        [
            "debug.disableAnimations": true,
            "debug.trackingProtection.protectedDomains": ["privacy-test-pages.site"],
        ]
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.resetBookmarks()
    }

    func testWhenAppIsBackgroundedFromPageAndNewTabThenBrowserStateAndControlsRemainAvailable() {
        XCTContext.runActivity(named: "Restore a loaded page after backgrounding") { _ in
            app.openURL("https://privacy-test-pages.site", expecting: "Privacy Test Pages")
            app.backgroundAndActivate()

            XCTAssertTrue(
                app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                "Browser did not become available after restoring the loaded page.")
            app.assertPageContains("Privacy Test Pages")
            app.openBrowsingMenuItem("Browser.Menu.AddBookmark")

            app.descendants(matching: .any)["privacy-icon-shield.button"].firstMatch.tapWhenHittable(in: app)
            let disableProtectionsSwitch = app.switches["Disable Protections"]
            XCTAssertTrue(
                disableProtectionsSwitch.waitForExistence(timeout: UITestTimeouts.navigation),
                "Privacy dashboard content did not appear after backgrounding.")
            XCTAssertTrue(
                disableProtectionsSwitch.wait(
                    for: NSPredicate(format: "value == %@", "1"),
                    timeout: UITestTimeouts.elementExistence),
                "Privacy protections were not enabled after backgrounding.")
            app.buttons["Done"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Use browser surfaces after backgrounding a new tab") { _ in
            app.openNewTab()
            app.backgroundAndActivate()

            XCTAssertTrue(
                app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "New tab did not become interactive after backgrounding.")
            app.dismissAddressBarEditing()

            app.openSettings()
            let settingsList = app.descendants(matching: .any)["Settings.List.Main"]
            let defaultBrowser = settingsList.descendants(matching: .any)["Settings.ListItem.Field_DefaultBrowser"].firstMatch
            XCTAssertTrue(
                defaultBrowser.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "The Default Browser row was not available after backgrounding.")
            app.dismissSettings()

            app.browserWindow.buttons["Browser.Toolbar.Button.Bookmarks"].tapWhenHittable(in: app)
            app.assertBookmarkTitles(["Privacy Test Pages - Home"])
            app.buttons["Bookmarks.Done"].tapWhenHittable(in: app)

            app.openTabSwitcher()
            app.assertTabCount(2)
        }
    }
}
