//
//  ContentBlockingUITests.swift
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

final class ContentBlockingUITests: UITestCase {

    private let fixtureDomain = "privacy-test-pages.site"
    private let fixtureHeading = "1 major tracker loaded via script src"

    override var additionalLaunchProfile: [String: Any] {
        [
            "debug.disableAnimations": true,
            "debug.trackingProtection.protectedDomains": [fixtureDomain],
            "privacyConfig.features": ["toggleReports": "enabled", "contentBlocking": "enabled"]
        ]
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        // The launch profile removes the fixture's persisted exception after the final dashboard assertion.
        relaunchAppPreservingState()
        app.terminate()
    }

    private var dashboard: XCUIElement {
        app.webViews["PrivacyDashboard.WebView"]
    }

    func testPrivacyDashboardAndBrowsingMenuToggleSiteProtection() {
        XCTContext.runActivity(named: "Inspect the blocked tracker and disable protections in the dashboard") { _ in
            dismissLaunchPromptAndKeyboard()
            app.openURL("https://\(fixtureDomain)/tracker-reporting/1major-via-script.html", expecting: fixtureHeading)
            openDashboard()
            assertDashboard(isProtected: true)

            dashboard.descendants(matching: .any)["View Tracker Companies"].firstMatch.tapWhenHittable(in: app)
            assertVisibleInDashboard(dashboard.staticTexts["doubleclick.net"])
            dashboard.descendants(matching: .any)["Back"].firstMatch.tapWhenHittable(in: app)
            dashboard.switches["Disable Protections"].tapWhenHittable(in: app)

            assertVisibleInDashboard(dashboard.staticTexts["Site not working? Let us know."])
            dashboard.buttons["Don't Send"].tapWhenHittable(in: app)
            XCTAssertTrue(dashboard.waitForNonExistence(timeout: UITestTimeouts.navigation))
            app.assertPageContains(fixtureHeading)

            openDashboard()
            assertDashboard(isProtected: false)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Enable protections from the browsing menu and let Undo expire") { _ in
            toggleFromBrowsingMenu(enabling: true)
            openDashboard()
            assertDashboard(isProtected: true)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Disable protections from the browsing menu and let Undo expire") { _ in
            toggleFromBrowsingMenu(enabling: false)
            openDashboard()
            assertDashboard(isProtected: false)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Undo enabling protections from the browsing menu") { _ in
            toggleFromBrowsingMenu(enabling: true, undo: true)
            openDashboard()
            assertDashboard(isProtected: false)
        }
    }

    private func dismissLaunchPromptAndKeyboard() {
        let editingOrDictation = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ OR label == %@",
            ["Browser.OmniBar.Button.Dismiss", "UnifiedToggleInput.Button.Dismiss"],
            "Enable Dictation?"))
        _ = editingOrDictation.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence)
        let dictation = app.alerts["Enable Dictation?"]
        if dictation.exists {
            dictation.buttons["Not Now"].tap()
            app.dismissLaunchKeyboard()
        } else {
            app.dismissAddressBarEditing()
        }
    }

    private func openDashboard(file: StaticString = #filePath, line: UInt = #line) {
        app.browserWindow.buttons
            .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
            .firstMatch.tapWhenHittable(in: app, file: file, line: line)
    }

    private func closeDashboard(file: StaticString = #filePath, line: UInt = #line) {
        dashboard.descendants(matching: .any)["Done"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(dashboard.waitForNonExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
    }

    private func assertDashboard(isProtected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectedStatus = isProtected ? "Protections are ON for this site" : "Protections are OFF for this site"
        let status = dashboard.textFields.matching(NSPredicate(format: "value == %@", expectedStatus)).firstMatch
        assertVisibleInDashboard(status, file: file, line: line)

        let trackerMessage = dashboard.staticTexts["We blocked Google Ads (Google) from loading tracking requests on this page."]
        if isProtected {
            assertVisibleInDashboard(trackerMessage, file: file, line: line)
        } else {
            XCTAssertTrue(trackerMessage.waitForNonExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        }
    }

    private func assertVisibleInDashboard(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: UITestTimeouts.navigation), "Expected \(element).",
                      file: file, line: line)
        let visibleArea = element.frame.intersection(dashboard.frame)
        XCTAssertGreaterThan(visibleArea.width * visibleArea.height, 0, "Expected \(element) to be visible.",
                             file: file, line: line)
    }

    private func toggleFromBrowsingMenu(enabling: Bool, undo: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let menuItemLabel = enabling ? "Enable Privacy Protection" : "Disable Privacy Protection"
        let item = menu.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "Browser.Menu.PrivacyProtection.Toggle", menuItemLabel))
            .firstMatch

        app.dismissAddressBarEditing(file: file, line: line)
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app, file: file, line: line)
        menu.swipeUpToReveal(item, file: file, line: line)
        item.tap()

        let status = enabling ? "enabled" : "disabled"
        let message = app.descendants(matching: .any).matching(identifier: "Browser.ActionMessage")
            .containing(.staticText, identifier: "Privacy Protection \(status) for \(fixtureDomain)").firstMatch
        let undoButton = message.buttons["Undo"]
        // Observing Undo on this banner also verifies that the expected confirmation appeared.
        XCTAssertTrue(undoButton.waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "Expected Undo on the \(status) protection confirmation.", file: file, line: line)
        if undo {
            undoButton.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["Browser.ActionMessage"].waitForNonExistence(timeout: 8),
                      "Undo confirmation did not disappear.", file: file, line: line)
    }
}
