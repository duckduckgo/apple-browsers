//
//  DuckAIChromeShortcutUITests.swift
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

final class DuckAIChromeShortcutUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            // The Maestro shortcut setup does not pass isInternalUser in either job mode.
            "internalUser": false,
            "featureFlags.aiChatChromeShortcutIPad": true,
            "featureFlags.aiChatChromeMenuButtonIPad": true,
            "featureFlags.contextualDuckAIMode": true,
            "featureFlags.aiChatAddressBarRecentChats": true,
        ]
    }

    private var shortcut: XCUIElement {
        app.browserWindow.buttons["Browser.TabsBar.AIChatMenuButton"]
    }

    private var askAboutPage: XCUIElement {
        app.descendants(matching: .any)["Ask About Page"].firstMatch
    }

    private var newChat: XCUIElement {
        app.descendants(matching: .any)["New Chat"].firstMatch
    }

    private var chats: XCUIElement {
        app.descendants(matching: .any)["Chats"].firstMatch
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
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

        let dax = app.descendants(matching: .any)["DaxIcon"].firstMatch
        if dax.exists {
            app.buttons["Hide"].tapWhenHittable(in: app)
            app.buttons["Hide Tips Forever"].tapWhenHittable(in: app)
        }
    }

    func testNewChatFromShortcutOpensDuckAI() {
        assertShortcutVisible()
        shortcut.tapWhenHittable(in: app)
        newChat.tapWhenHittable(in: app)

        assertDuckAIComposerVisible()
    }

    func testClosingContextualSheetRestoresShortcutMenu() {
        openExampleDomain()
        assertShortcutVisible()
        shortcut.tapWhenHittable(in: app)
        askAboutPage.tapWhenHittable(in: app)

        let sheet = app.descendants(matching: .any)["AIChat.ContextualSheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: UITestTimeouts.elementExistence))
        app.buttons["AIChat.ContextualSheet.CloseButton"].tapWhenHittable(in: app)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: UITestTimeouts.elementExistence))

        assertShortcutVisible()
        shortcut.tapWhenHittable(in: app)
        XCTAssertTrue(askAboutPage.waitForExistence(timeout: UITestTimeouts.elementExistence))
    }

    func testShortcutStaysVisibleOnDuckAIPage() {
        assertShortcutVisible()
        app.enterSearchText("https://duck.ai\r")
        assertDuckAIComposerVisible()
        assertShortcutVisible()
    }

    func testMenuAddsAskAboutPageOnWebPage() {
        shortcut.tapWhenHittable(in: app)
        XCTAssertTrue(newChat.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(chats.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertFalse(askAboutPage.exists)

        app.browserWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(newChat.waitForNonExistence(timeout: UITestTimeouts.elementExistence))

        openExampleDomain()
        shortcut.tapWhenHittable(in: app)
        XCTAssertTrue(newChat.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(askAboutPage.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(chats.waitForExistence(timeout: UITestTimeouts.elementExistence))
    }

    func testTabBarSettingHidesAndRestoresShortcut() throws {
        assertShortcutVisible()
        try toggleTabBarSetting()
        XCTAssertTrue(shortcut.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
        try toggleTabBarSetting()
        assertShortcutVisible()
    }

    func testGlobalDuckAISettingHidesAndRestoresShortcut() throws {
        assertShortcutVisible()
        try toggleGlobalDuckAISetting()
        XCTAssertTrue(shortcut.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
        try toggleGlobalDuckAISetting()
        assertShortcutVisible()
    }

    private func assertDuckAIComposerVisible(file: StaticString = #filePath, line: UInt = #line) {
        let promptText = "Ask anything privately"
        let prompt = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR placeholderValue == %@", promptText, promptText))
            .firstMatch
        XCTAssertTrue(prompt.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "The Duck.ai composer did not appear.", file: file, line: line)
    }

    private func openExampleDomain(file: StaticString = #filePath, line: UInt = #line) {
        app.enterSearchText("https://example.com\r", file: file, line: line)
        let page = app.browserWindow.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Example Domain did not present a web page.", file: file, line: line)
        // The live page exposes its document title on the tab, without an in-page heading.
        let tab = app.browserWindow.buttons["Open \"Example Domain\" at example.com"]
        XCTAssertTrue(tab.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "The Example Domain tab title was not visible.", file: file, line: line)
    }

    private func assertShortcutVisible(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(shortcut.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                      "The Duck.ai shortcut is not visible.", file: file, line: line)
    }

    private func openAIFeaturesSettings() throws {
        app.dismissAddressBarEditing()
        app.browserWindow.buttons["Browser.OmniBar.Button.BrowsingMenu"].tapWhenHittable(in: app)
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let settings = menu.buttons["Settings"]
        menu.swipeUpToReveal(settings)
        settings.tap()
        try tapSettingsRow("AI Features", under: "Settings")
        XCTAssertTrue(app.navigationBars["AI Features"].waitForExistence(timeout: UITestTimeouts.elementExistence))
    }

    private func tapSettingsRow(_ label: String, under title: String) throws {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: UITestTimeouts.elementExistence))
        let frame = app.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        // The tab strip is still exposed as a collection behind the iPad Settings sheet.
        let list = try XCTUnwrap(app.collectionViews.allElementsBoundByIndex.first { $0.frame.contains(center) })
        let row = list.descendants(matching: .any)[label].firstMatch
        list.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
        row.tap()
    }

    private func toggleTabBarSetting() throws {
        try openAIFeaturesSettings()
        try tapSettingsRow("Manage Duck.ai Shortcuts", under: "AI Features")
        tapSettingsSwitch("Settings.AIChat.TabBarToggle")
        app.navigationBars["Duck.ai Shortcuts"].buttons["AI Features"].tapWhenHittable(in: app)
        closeAIFeaturesSettings()
    }

    private func toggleGlobalDuckAISetting() throws {
        try openAIFeaturesSettings()
        tapSettingsSwitch("Settings.AIFeatures.EnableToggle")
        closeAIFeaturesSettings()
    }

    private func tapSettingsSwitch(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let setting = app.switches[identifier].firstMatch
        XCTAssertTrue(setting.waitForExistence(timeout: UITestTimeouts.elementExistence), file: file, line: line)
        // SwiftUI can expose the row and its nested switch with the same identifier.
        let accessory = setting.switches[identifier].firstMatch
        let control = accessory.exists ? accessory : setting
        control.tapWhenHittable(in: app, file: file, line: line)
    }

    private func closeAIFeaturesSettings() {
        app.navigationBars["AI Features"].buttons["Settings"].tapWhenHittable(in: app)
        let settings = app.navigationBars["Settings"]
        settings.buttons["Done"].tapWhenHittable(in: app)
        XCTAssertTrue(settings.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
    }
}
