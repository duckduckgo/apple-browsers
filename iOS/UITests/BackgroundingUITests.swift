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

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let timeout = UITestTimeouts.navigation
    private let pageTitle = "Privacy Test Pages"
    private let bookmarkTitle = "Privacy Test Pages - Home"
    private let protectionsEnabledStatus = "Protections are ON for this site"
    private let protectionsDisabledStatus = "Protections are OFF for this site"

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.resetBookmarks()
    }

    func testBackgroundingPreservesPageAndBrowserState() {
        XCTContext.runActivity(named: "Load Privacy Test Pages and background the app") { _ in
            app.openURL("https://privacy-test-pages.site", expecting: pageTitle)
            let privacyShield = app.browserWindow.buttons
                .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
                .firstMatch
            privacyShield.tapWhenHittable(in: app)
            let privacyDashboard = app.otherElements
                .matching(NSPredicate(format: "label == %@", "DuckDuckGo"))
                .firstMatch
            let initialProtectionsStatus = privacyDashboard.textFields
                .matching(NSPredicate(format: "value == %@ OR value == %@", protectionsEnabledStatus, protectionsDisabledStatus))
                .firstMatch
            XCTAssertTrue(
                initialProtectionsStatus.waitForExistence(timeout: timeout),
                "Privacy protection status was not shown for the page.")
            if (initialProtectionsStatus.value as? String) == protectionsDisabledStatus {
                privacyDashboard.switches["Enable Protections"].tapWhenHittable(in: app)
                privacyShield.tapWhenHittable(in: app)
            }
            let enabledPrivacyDashboard = app.otherElements
                .matching(NSPredicate(format: "label == %@", "DuckDuckGo"))
                .firstMatch
            let enabledProtectionsStatus = enabledPrivacyDashboard.textFields
                .matching(NSPredicate(format: "value == %@", protectionsEnabledStatus))
                .firstMatch
            XCTAssertTrue(
                enabledProtectionsStatus.waitForExistence(timeout: timeout),
                "Privacy protections could not be enabled for the page.")
            app.buttons["Done"].tapWhenHittable(in: app)
            backgroundAndResumeApp()
            app.assertPageContains(pageTitle)
        }

        XCTContext.runActivity(named: "Bookmark the page and verify its protections") { _ in
            app.openBrowsingMenuItem("Browser.Menu.AddBookmark")
            let privacyShield = app.browserWindow.buttons
                .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
                .firstMatch
            privacyShield.tapWhenHittable(in: app)
            let privacyDashboard = app.otherElements
                .matching(NSPredicate(format: "label == %@", "DuckDuckGo"))
                .firstMatch
            let protectionsStatus = privacyDashboard.textFields
                .matching(NSPredicate(format: "value == %@", protectionsEnabledStatus))
                .firstMatch
            XCTAssertTrue(
                protectionsStatus.waitForExistence(timeout: timeout),
                "Privacy protections were not shown as enabled for the page.")
            app.buttons["Done"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Background from a new tab and check Settings") { _ in
            app.openNewTab()
            backgroundAndResumeApp()
            app.dismissAddressBarEditing()
            app.browserWindow.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
            app.buttons["Settings"].tapWhenHittable(in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
            XCTAssertTrue(
                app.descendants(matching: .any)["Settings.ListItem.Field_DefaultBrowser"]
                    .waitForExistence(timeout: timeout),
                "The Default Browser setting was not shown.")
            app.navigationBars["Settings"].buttons["Done"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Verify the saved bookmark and both tabs") { _ in
            app.browserWindow.buttons["Browser.Toolbar.Button.Bookmarks"].tapWhenHittable(in: app)
            app.assertBookmarkTitles([bookmarkTitle])
            app.buttons["Bookmarks.Done"].tapWhenHittable(in: app)
            app.openTabSwitcher()
            app.assertTabCount(2)
        }
    }

    private func backgroundAndResumeApp(file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: timeout),
                      "The Home screen did not appear.", file: file, line: line)
        let backgroundStateReached = NSPredicate { _, _ in
            self.app.state == .runningBackground || self.app.state == .runningBackgroundSuspended
        }
        let backgroundStateExpectation = XCTNSPredicateExpectation(predicate: backgroundStateReached, object: app)
        XCTAssertEqual(
            XCTWaiter.wait(for: [backgroundStateExpectation], timeout: UITestTimeouts.elementExistence),
            .completed,
            "The browser did not enter the background.",
            file: file,
            line: line)
        springboard.swipeLeft()
        springboard.swipeRight()
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout),
                      "The browser did not return to the foreground.", file: file, line: line)
    }
}
