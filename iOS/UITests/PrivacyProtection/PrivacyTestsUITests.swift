//
//  PrivacyTestsUITests.swift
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

final class PrivacyTestsUITests: UITestCase {

    private let timeout = UITestTimeouts.navigation
    private let privacyConfigURL = "https://privacy-test-pages.site/content-scope-scripts/infra/config/conditional-matching-experiments.json"

    override var launchesAppInSetUp: Bool { false }

    func testContentScopeExperimentsSetupPasses() {
        mergeLaunchProfile(["internalUser": false])
        app.launch()
        app.dismissLaunchKeyboard()
        setPrivacyConfigurationThroughDebugMenu()
        app.openURL(
            "https://privacy-test-pages.site/content-scope-scripts/infra/pages/conditional-matching-experiments.html",
            expecting: "Test suite status: pass")
        let applicationStatus = app.otherElements.matching(
            NSPredicate(format: "label == %@", "pass, application status")
        ).firstMatch
        XCTAssertTrue(applicationStatus.waitForExistence(timeout: timeout), "The experiment's application status did not pass.")
        let applicationStatusFrame = applicationStatus.frame
        let visibleWebView = app.webViews.firstMatch.frame.intersection(app.windows.firstMatch.frame)
        XCTAssertFalse(applicationStatusFrame.isEmpty, "The experiment's application status has no visible frame.")
        XCTAssertTrue(visibleWebView.contains(applicationStatusFrame), "The experiment's application status is outside the visible WebView.")
    }

    func testFingerprintingProtectionsPassBookmarkletAndCanBeDeleted() {
        mergeLaunchProfile(["featureFlags.slideToDelete": false])
        app.launch()
        app.dismissLaunchKeyboard()
        app.resetBookmarks()
        openConfigurationURLsFromDebugMenu()
        resetPrivacyConfigurationOverrideIfNeeded()
        app.navigationBars.buttons["Debug"].tapWhenHittable(in: app)
        app.navigationBars["Debug"].buttons["Settings"].tapWhenHittable(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
        app.navigationBars["Settings"].buttons["Settings.Button.Done"].tapWhenHittable(in: app)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout))
        let bookmarkTitle = "DuckDuckGo - Protection. Privacy. Peace of mind."
        let bookmarklet = "javascript:(function(){const values = {'screen.availTop': 0,'screen.availLeft': 0,'screen.availWidth': screen.width,'screen.availHeight': screen.height,'screen.colorDepth': 24,'screen.pixelDepth': 24,'window.screenY': 0,'window.screenLeft': 0,'navigator.doNotTrack': undefined};var passed = true;var reason = null;for (const test of results.results) {if (values[test.id] !== undefined) {if (values[test.id] !== test.value) {console.log(test.id, values[test.id]);reason = test.id;passed = false;break;}}}var elem = document.createElement('p');elem.innerHTML = (passed) ? 'TEST PASSED' : 'TEST FAILED: ' + reason;document.body.insertBefore(elem, document.body.childNodes[0]);}());"

        app.openURL("https://duckduckgo.com", expecting: "DuckDuckGo")
        app.openBrowsingMenuItem("Browser.Menu.AddBookmark")
        app.openBookmarks()

        let bookmark = app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Item")
            .containing(.staticText, identifier: bookmarkTitle).firstMatch
        XCTAssertTrue(bookmark.waitForExistence(timeout: timeout), "DuckDuckGo bookmark was not saved.")
        app.buttons["Bookmarks.Edit"].tapWhenHittable(in: app)
        bookmark.tapWhenHittable(in: app)
        let urlField = app.textFields["URL"]
        urlField.tapWhenHittable(in: app)
        urlField.buttons["Clear text"].tapWhenHittable(in: app)
        urlField.typeText(bookmarklet)
        app.buttons["Bookmarks.Editor.Save"].tapWhenHittable(in: app)
        app.closeBookmarksAfterEditing()

        clearWithFire(excluding: "https://duckduckgo.com")
        app.openURL(
            "https://privacy-test-pages.site/privacy-protections/fingerprinting/?run",
            expecting: "⚠️ Please note that:")
        app.openBookmarks()
        app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Item")
            .containing(.staticText, identifier: bookmarkTitle)
            .firstMatch.tapWhenHittable(in: app)
        XCTAssertTrue(app.webViews.staticTexts["TEST PASSED"].waitForExistence(timeout: timeout))

        app.openBookmarks()
        let bookmarkToDelete = app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Item")
            .containing(.staticText, identifier: bookmarkTitle).firstMatch
        app.buttons["Bookmarks.Edit"].tapWhenHittable(in: app)
        bookmarkToDelete.tapWhenHittable(in: app)
        let editor = app.tables["Bookmarks.Editor.List"]
        XCTAssertTrue(editor.waitForExistence(timeout: timeout), "Bookmark editor did not appear before deletion.")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let editorFrame = editor.frame
            let visibleHeight = keyboard.frame.minY - editorFrame.minY
            XCTAssertGreaterThan(visibleHeight, 0, "Bookmark editor has no visible area above the keyboard.")
            XCTAssertLessThan(visibleHeight, editorFrame.height, "Bookmark editor geometry does not intersect the keyboard.")
            let top = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let start = top.withOffset(CGVector(dx: 0, dy: visibleHeight * 0.85))
            let end = top.withOffset(CGVector(dx: 0, dy: visibleHeight * 0.3))
            start.press(forDuration: 0.1, thenDragTo: end)
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: timeout), "Bookmark editor keyboard did not close.")
            XCTAssertTrue(editor.waitForExistence(timeout: timeout), "Bookmark editor closed while dismissing the keyboard.")
        }
        let delete = editor.cells["Bookmarks.Editor.Delete"]
        editor.swipeUpToReveal(delete, timeout: timeout)
        delete.tapWhenHittable(in: app)
        app.buttons.matching(identifier: "Bookmarks.Editor.ConfirmDelete").firstMatch.tapWhenHittable(in: app)
        app.assertBookmarksEmpty()
        app.closeBookmarksAfterEditing()
        clearWithFire(excluding: "https://privacy-test-pages.site/privacy-protections/fingerprinting/?run")
    }

    private func setPrivacyConfigurationThroughDebugMenu() {
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        app.buttons["Settings"].tapWhenHittable(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))

        openDebugMenuFromSettings()
        let debug = app.descendants(matching: .any)["Debug.List"]
        XCTAssertTrue(debug.waitForExistence(timeout: timeout))
        let internalUser = debug.switches["Internal User"]
        let internalUserToggle = internalUser.switches.firstMatch
        XCTAssertTrue(internalUser.waitForExistence(timeout: timeout))
        XCTAssertEqual(internalUser.value as? String, "0", "Flow 11 must start with Internal User mode off.")
        XCTAssertEqual(internalUserToggle.value as? String, "0")
        internalUserToggle.tapWhenHittable(in: app)
        XCTAssertTrue(
            internalUser.wait(for: NSPredicate(format: "value == %@", "1"), timeout: timeout),
            "Internal User mode did not turn on.")

        let configURLs = debug.buttons["Configuration URLs"]
        for _ in 0..<8 where !configURLs.isHittable { debug.swipeUp() }
        configURLs.tapWhenHittable(in: app)
        resetPrivacyConfigurationOverrideIfNeeded()
        app.staticTexts["Privacy Config"].tapWhenHittable(in: app)
        let alert = app.alerts.firstMatch
        let urlField = alert.textFields.firstMatch
        XCTAssertTrue(urlField.waitForExistence(timeout: timeout))
        urlField.tap()
        urlField.typeText(privacyConfigURL)
        XCTAssertEqual(urlField.value as? String, privacyConfigURL)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: timeout), "Privacy Config URL keyboard did not appear.")
        let override = alert.buttons["Override"]
        XCTAssertTrue(override.isHittable, "Privacy Config Override action is not visible.")
        var overrideFrame = override.frame
        var stableFrameReads = 0
        for _ in 0..<20 where stableFrameReads < 2 {
            let currentFrame = override.frame
            stableFrameReads = currentFrame == overrideFrame ? stableFrameReads + 1 : 0
            overrideFrame = currentFrame
            if stableFrameReads < 2 { Thread.sleep(forTimeInterval: 0.1) }
        }
        XCTAssertEqual(stableFrameReads, 2, "Privacy Config Override button frame did not stabilize.")
        let appWindow = app.windows.firstMatch
        let appWindowFrame = appWindow.frame
        XCTAssertTrue(appWindowFrame.contains(overrideFrame), "Privacy Config Override button is outside the app window.")
        XCTContext.runActivity(named: "Privacy Config Override tap geometry") { activity in
            activity.add(XCTAttachment(string: "Window: \(appWindowFrame); alert: \(alert.frame); keyboard: \(keyboard.frame); override: \(overrideFrame)"))
        }
        let overrideCenter = appWindow.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: overrideFrame.midX - appWindowFrame.minX, dy: overrideFrame.midY - appWindowFrame.minY))
        overrideCenter.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: timeout), "Privacy Config override dialog did not close.")
        let privacyConfigRow = app.tables.firstMatch.cells.containing(
            .staticText,
            identifier: "Privacy Config")
        let configuredURL = privacyConfigRow.staticTexts.matching(
            NSPredicate(format: "label == %@", privacyConfigURL)
        ).firstMatch
        XCTAssertTrue(configuredURL.waitForExistence(timeout: timeout), "Privacy Config did not show the exact override URL.")

        app.navigationBars.buttons["Debug"].tapWhenHittable(in: app)
        app.navigationBars.buttons["Settings"].tapWhenHittable(in: app)
        app.navigationBars["Settings"].buttons["Settings.Button.Done"].tapWhenHittable(in: app)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout))
    }

    private func openConfigurationURLsFromDebugMenu() {
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        app.buttons["Settings"].tapWhenHittable(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))
        openDebugMenuFromSettings()
        let debug = app.descendants(matching: .any)["Debug.List"]
        let configURLs = debug.buttons["Configuration URLs"]
        for _ in 0..<8 where !configURLs.isHittable { debug.swipeUp() }
        configURLs.tapWhenHittable(in: app)
        XCTAssertTrue(app.navigationBars["Configuration URLs"].waitForExistence(timeout: timeout))
    }

    private func openDebugMenuFromSettings() {
        let allDebugOptions = app.buttons["All debug options"]
        for _ in 0..<8 where !allDebugOptions.isHittable { app.swipeUp() }
        allDebugOptions.tapWhenHittable(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Debug.List"].waitForExistence(timeout: timeout))
    }

    private func resetPrivacyConfigurationOverrideIfNeeded() {
        app.staticTexts["Privacy Config"].tapWhenHittable(in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: timeout))
        let reset = alert.buttons["Reset to default URL"]
        if reset.exists {
            reset.tapWhenHittable(in: app)
            XCTAssertTrue(alert.waitForNonExistence(timeout: timeout))
            let row = app.tables.firstMatch.cells.containing(.staticText, identifier: "Privacy Config").firstMatch
            // The first button is the row's refresh action; the second is its reset-to-default trash action.
            let refresh = row.buttons.element(boundBy: 0)
            refresh.tapWhenHittable(in: app)
        } else {
            alert.buttons["Cancel"].tapWhenHittable(in: app)
            XCTAssertTrue(alert.waitForNonExistence(timeout: timeout), "Privacy Config dialog did not close after Cancel.")
        }
    }

    private func clearWithFire(
        excluding url: String,
        file: StaticString = #filePath,
        line: UInt = #line) {
        app.dismissAddressBarEditing(file: file, line: line)
        app.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app, file: file, line: line)
        app.buttons["alert.forget-data.confirm"].tapWhenHittable(in: app, file: file, line: line)
        assertBlankAddressBar(excluding: url, file: file, line: line)
    }

    private func assertBlankAddressBar(
        excluding url: String,
        file: StaticString = #filePath,
        line: UInt = #line) {
        let prompt = "Search or enter address"
        let promptLabel = app.browserWindow.staticTexts[prompt]
        let blank = NSPredicate { object, _ in
            guard let field = object as? XCUIElement, field.exists else { return false }
            let value = field.value as? String ?? ""
            return (value.isEmpty || value == prompt) && (field.placeholderValue == prompt || promptLabel.exists)
        }
        XCTAssertTrue(
            app.searchEntry.wait(for: blank, timeout: timeout),
            "Fire did not clear the address bar.", file: file, line: line)
        let burnedPage = app.browserWindow.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", url, url)
        )
        XCTAssertFalse(
            burnedPage.allElementsBoundByIndex.contains(where: \.isHittable),
            "The cleared URL remained visible after Fire.", file: file, line: line)
    }
}
