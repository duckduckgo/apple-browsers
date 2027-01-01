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

final class DuckAIUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.keyboard.onNewTab": false,
            "debug.duckAI.useDefaultBrowserPreferences": true,
            "featureFlags.aiChatAddressBarRecentChats": true,
            "featureFlags.aiChatNativeChatHistory": true,
            "featureFlags.aiChatTabHandoffImprovements": true,
        ]
    }

    override var launchesAppInSetUp: Bool { false }

    func testOpeningDuckAIFromBrowserShortcutsAndDisablingAccess() throws {
        mergeLaunchProfile(["debug.disableAnimations": true])
        app.launch()
        app.dismissAddressBarEditing()
        let buttons = app.browserWindow.buttons
        let shortcut = buttons["Browser.OmniBar.Button.AIChat"]

        XCTContext.runActivity(named: "Open Duck.ai from the new-tab page") { _ in
            shortcut.tapWhenHittable(in: app)
            app.buttons["AIChat.AddressBar.Menu.NewChat"].tapWhenHittable(in: app)
            dismissWebPrompts()
            assertChatHeader()
            XCTAssertTrue(buttons["AIChat.Header.Button.RecentChats"].exists)
            XCTAssertTrue(buttons["AIChat.Header.Button.New"].exists)
            XCTAssertTrue(buttons["AIChat.Toolbar.Button.ModelChip"].waitForExistence(timeout: UITestTimeouts.navigation))
        }

        openChatTabSwitcher()
        buttons["TabSwitcher.Button.NewTab"].tapWhenHittable(in: app)
        XCTAssertTrue(app.searchEntry.waitForExistence(timeout: UITestTimeouts.navigation))
        let site = try localWebsite()
        site.open(.first, in: app)
        app.openTabSwitcher()
        app.assertTabCount(2)
        let websiteTab = app.tabCell(at: 1)
        websiteTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)

        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let menuChat = menu.buttons["Browser.Menu.DuckAI"]
        XCTContext.runActivity(named: "Open Duck.ai from the browsing menu and return to the website") { _ in
            buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
            XCTAssertTrue(menuChat.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
            XCTAssertEqual(menuChat.label, "Duck.ai")
            menuChat.tapWhenHittable(in: app)
            assertChatHeader()
            openChatTabSwitcher()
            websiteTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.first.title)
        }

        XCTContext.runActivity(named: "Open Duck.ai from the tab switcher and return to the website") { _ in
            app.openTabSwitcher()
            buttons["TabSwitcher.Button.DuckChat"].tapWhenHittable(in: app)
            app.buttons["TabSwitcher.DuckAI.Menu.NewChat"].tapWhenHittable(in: app)
            assertChatHeader()
            openChatTabSwitcher()
            websiteTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.first.title)
        }

        try app.openDuckAIFeatures()
        try app.setDuckAIEnabled(false)
        app.closeDuckAIFeatures()
        app.dismissAddressBarEditing()
        XCTAssertTrue(shortcut.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
        site.open(.second, in: app)

        buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        XCTAssertTrue(menu.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(menu.buttons["Browser.Menu.NewTab"].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
        XCTAssertFalse(menuChat.exists, "The browsing menu still offers Duck.ai after disabling it.")
        XCTAssertFalse(menu.buttons["Browser.Menu.NewChat"].exists, "The browsing menu still offers a new chat after disabling Duck.ai.")
        app.openSettingsFromDuckAIMenu()
        app.closeDuckAISettings()
        app.openTabSwitcher()
        XCTAssertFalse(buttons["TabSwitcher.Button.DuckChat"].exists)

        buttons["TabSwitcher.Button.NewTab"].tapWhenHittable(in: app)
        app.dismissAddressBarEditing()
        XCTAssertFalse(shortcut.exists, "The new-tab page still offers Duck.ai after disabling it.")
    }

    func testNewTabShortcutOpensDuckAIDirectlyWithoutTheRecentChatsMenu() {
        mergeLaunchProfile(["featureFlags.aiChatAddressBarRecentChats": false])
        app.launch()
        app.dismissAddressBarEditing()
        app.browserWindow.buttons["Browser.OmniBar.Button.AIChat"].tapWhenHittable(in: app)
        dismissWebPrompts()
        assertChatHeader()
    }

    func testDuckAISettingsRowFollowsTheDuckAISwitchAndOpensInANewTab() throws {
        app.launch()
        let list = try app.openDuckAIFeatures()
        let row = list.buttons["Settings.AIFeatures.DuckAISettings"]
        list.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
        XCTAssertEqual(row.label, "Duck.ai Settings")

        try app.setDuckAIEnabled(false)
        let endOfFeatures = list.buttons["Settings.AIFeatures.DisableAllAIOptions"]
        list.swipeUpToReveal(endOfFeatures, timeout: UITestTimeouts.navigation)
        XCTAssertTrue(endOfFeatures.exists)
        XCTAssertFalse(row.exists)
        XCTAssertFalse(list.staticTexts["Duck.ai Settings"].exists)

        try app.setDuckAIEnabled(true)
        list.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
        row.tapWhenHittable(in: app)

        XCTAssertTrue(list.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
        app.assertPageContains("Duck.ai Settings")
        openChatTabSwitcher()
        app.assertTabCount(2)
    }

    func testIPhoneKeepsItsOwnDuckAIControlsWithTheIPadMenuEnabled() throws {
        mergeLaunchProfile(["featureFlags.aiChatChromeMenuButtonIPad": true, "featureFlags.aiChatOmnibarDefaultPosition": true])
        app.launch()
        app.dismissAddressBarEditing()
        let buttons = app.browserWindow.buttons
        let shortcut = buttons["Browser.OmniBar.Button.AIChat"]
        XCTAssertTrue(app.searchEntry.exists)
        XCTAssertTrue(shortcut.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
        app.assertIPadModeControlsHidden()

        let list = try app.openDuckAIFeatures()
        app.assertDuckAIModeChoices(in: list)
        try app.assertDuckAIShortcutSetting(in: list, onIPad: false)
        app.selectDuckAISearchMode(in: list, enabled: true, scrollingBack: true)
        app.closeDuckAIFeatures()
        app.searchEntry.tapWhenHittable(in: app)
        XCTAssertTrue(buttons["AddressBar.Button.DuckAI"].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation))
        app.assertIPadModeControlsHidden()

        let features = try app.openDuckAIFeatures()
        app.selectDuckAISearchMode(in: features, enabled: false)
        app.closeDuckAIFeatures()
        app.dismissAddressBarEditing()
        XCTAssertTrue(shortcut.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
        app.assertIPadModeControlsHidden()
    }

    private func dismissWebPrompts() {
        let consent = app.webViews.buttons["Agree and Continue"].firstMatch
        if consent.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence) {
            consent.tap()
            XCTAssertTrue(consent.waitForNonExistence(timeout: UITestTimeouts.navigation))
        }

        let dismiss = app.webViews.buttons["×"].firstMatch
        for _ in 0..<2 {
            guard dismiss.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence) else { break }
            dismiss.tap()
        }
    }

    private func assertChatHeader(file: StaticString = #filePath, line: UInt = #line) {
        let window = app.browserWindow
        XCTAssertTrue(window.staticTexts["Free Plan"].waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertTrue(window.staticTexts["Upgrade"].exists, file: file, line: line)
        XCTAssertFalse(window.buttons["AIChat.Header.Button.CloseTab"].exists, file: file, line: line)
    }

    private func openChatTabSwitcher(file: StaticString = #filePath, line: UInt = #line) {
        let buttons = app.browserWindow.buttons
        buttons["AIChat.Header.Button.TabSwitcher"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(buttons["TabSwitcher.Button.Done"].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      file: file, line: line)
    }
}

final class IPadDuckAIReleaseUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "settings.keyboard.onNewTab": false,
            "debug.duckAI.useDefaultBrowserPreferences": true,
            "featureFlags.aiChatOmnibarDefaultPosition": true,
        ]
    }

    func testIPadModeControlsFollowAISettings() throws {
        let list = try app.openDuckAIFeatures()
        app.assertDuckAIModeChoices(in: list)
        try app.assertDuckAIShortcutSetting(in: list, onIPad: true)
        app.selectDuckAISearchMode(in: list, enabled: true, scrollingBack: true)
        app.closeDuckAIFeatures()

        app.searchEntry.tapWhenHittable(in: app)
        let buttons = app.browserWindow.buttons
        for id in ["Browser.OmniBar.Button.ModeToggle.Search", "Browser.OmniBar.Button.ModeToggle.AIChat"] {
            XCTAssertTrue(buttons[id].waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation), id)
        }

        // On iPad the browsing menu dismisses address editing directly.
        buttons["Browser.OmniBar.Button.BrowsingMenu"].tapWhenHittable(in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
        let features = try app.openDuckAIFeaturesFromMenu()
        app.selectDuckAISearchMode(in: features, enabled: false)
        app.closeDuckAIFeatures()
        app.dismissAddressBarEditing()
        app.assertIPadModeControlsHidden()
        app.searchEntry.tapWhenHittable(in: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: UITestTimeouts.navigation))
        app.assertIPadModeControlsHidden()
    }
}

private extension XCUIApplication {

    @discardableResult
    func openDuckAIFeatures(file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        dismissAddressBarEditing(file: file, line: line)
        let menuID = UIDevice.current.userInterfaceIdiom == .pad ? "Browser.OmniBar.Button.BrowsingMenu" : "Browser.Toolbar.Button.Menu"
        browserWindow.buttons[menuID].tapWhenHittable(in: self, file: file, line: line)
        return try openDuckAIFeaturesFromMenu(file: file, line: line)
    }

    func openDuckAIFeaturesFromMenu(file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        openSettingsFromDuckAIMenu(file: file, line: line)
        let list = try duckAISettingsList("Settings.List.Main", file: file, line: line)
        let features = list.buttons["Settings.ListItem.AIFeatures"]
        list.swipeUpToReveal(features, timeout: UITestTimeouts.navigation, file: file, line: line)
        features.tapWhenHittable(in: self, file: file, line: line)
        return try duckAISettingsList("Settings.AIFeatures.List", file: file, line: line)
    }

    func openSettingsFromDuckAIMenu(file: StaticString = #filePath, line: UInt = #line) {
        let menu = descendants(matching: .any)["Browser.Menu.List"]
        let settings = menu.buttons["Browser.Menu.Settings"]
        menu.swipeUpToReveal(settings, timeout: UITestTimeouts.navigation, file: file, line: line)
        settings.tapWhenHittable(in: self, file: file, line: line)
    }

    func closeDuckAIFeatures(file: StaticString = #filePath, line: UInt = #line) {
        navigationBars.buttons["BackButton"].tapWhenHittable(in: self, file: file, line: line)
        closeDuckAISettings(file: file, line: line)
    }

    func closeDuckAISettings(file: StaticString = #filePath, line: UInt = #line) {
        navigationBars.buttons["Settings.Button.Done"].tapWhenHittable(in: self, file: file, line: line)
        let settings = collectionViews["Settings.List.Main"]
        XCTAssertTrue(settings.waitForNonExistence(timeout: UITestTimeouts.elementExistence), file: file, line: line)
    }

    func setDuckAIEnabled(_ enabled: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let list = try duckAISettingsList("Settings.AIFeatures.List", file: file, line: line)
        let id = "Settings.AIFeatures.EnableToggle"
        let row = list.switches[id].firstMatch
        let deadline = Date().addingTimeInterval(UITestTimeouts.navigation)
        while !row.isHittable && Date() < deadline {
            list.swipeDown()
        }
        // SwiftUI wraps the native switch in the identified toggle. The innermost switch is the tap target.
        let toggle = row.switches.allElementsBoundByIndex.last ?? row
        XCTAssertEqual(toggle.value as? String, enabled ? "0" : "1", file: file, line: line)
        toggle.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(toggle.wait(for: \XCUIElement.value, equals: enabled ? "1" : "0",
                                  timeout: UITestTimeouts.elementExistence), file: file, line: line)
    }

    func assertDuckAIModeChoices(in list: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let duckAI = list.staticTexts["Duck.ai"].firstMatch
        list.swipeUpToReveal(duckAI, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(duckAI.exists, file: file, line: line)
        let searchOnly = list.buttons["Settings.AIFeatures.Picker.SearchOnly"]
        list.swipeUpToReveal(searchOnly, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(searchOnly.exists, file: file, line: line)
        XCTAssertTrue(list.buttons["Settings.AIFeatures.Picker.SearchAndDuckAI"].exists, file: file, line: line)
    }

    func selectDuckAISearchMode(in list: XCUIElement, enabled: Bool, scrollingBack: Bool = false,
                                file: StaticString = #filePath, line: UInt = #line) {
        let option = list.buttons[enabled ? "Settings.AIFeatures.Picker.SearchAndDuckAI" : "Settings.AIFeatures.Picker.SearchOnly"]
        if scrollingBack {
            let deadline = Date().addingTimeInterval(UITestTimeouts.navigation)
            while !option.isHittable && Date() < deadline {
                list.swipeDown()
            }
        } else {
            list.swipeUpToReveal(option, timeout: UITestTimeouts.navigation, file: file, line: line)
        }
        scrollFullyIntoView(option, in: list, file: file, line: line)

        // The app shows this row only while Search & Duck.ai is selected.
        let togglePosition = list.descendants(matching: .any)
            .matching(identifier: "Settings.AIFeatures.TogglePosition").firstMatch
        // A fresh launch selects Search Only, so each change starts from the other mode.
        XCTAssertEqual(togglePosition.exists, !enabled, "The other address bar mode was not selected before the tap.",
                       file: file, line: line)
        option.tapWhenHittable(in: self, file: file, line: line)
        let selectionChanged = enabled
            ? togglePosition.waitForExistence(timeout: UITestTimeouts.elementExistence)
            : togglePosition.waitForNonExistence(timeout: UITestTimeouts.elementExistence)
        XCTAssertTrue(selectionChanged, "The address bar mode did not change after the tap.", file: file, line: line)
    }

    /// `isHittable` is true for an option that is mostly under the navigation bar. A tap there can land on blank space.
    func scrollFullyIntoView(_ option: XCUIElement, in list: XCUIElement,
                             file: StaticString = #filePath, line: UInt = #line) {
        let top = navigationBars.firstMatch.frame.maxY
        let visible = CGRect(x: list.frame.minX, y: top, width: list.frame.width, height: list.frame.maxY - top)
        if !visible.contains(option.frame) {
            let center = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let target = center.withOffset(CGVector(dx: 0, dy: visible.midY - option.frame.midY))
            center.press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(visible.contains(option.frame), "The option is not fully visible.", file: file, line: line)
    }

    func assertDuckAIShortcutSetting(in list: XCUIElement, onIPad: Bool,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let manage = list.buttons["Settings.AIFeatures.ManageShortcuts"]
        list.swipeUpToReveal(manage, timeout: UITestTimeouts.navigation, file: file, line: line)
        manage.tapWhenHittable(in: self, file: file, line: line)

        let shortcuts = try duckAISettingsList("Settings.AIChat.Shortcuts.List", file: file, line: line)
        let tabBar = shortcuts.switches["Settings.AIChat.TabBarToggle"].firstMatch
        let addressBar = shortcuts.switches["Settings.AIChat.AddressBarToggle"].firstMatch
        let visible = onIPad ? tabBar : addressBar
        shortcuts.swipeUpToReveal(visible, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(visible.exists, file: file, line: line)
        XCTAssertFalse((onIPad ? addressBar : tabBar).exists, file: file, line: line)
        if !onIPad {
            XCTAssertTrue(shortcuts.staticTexts["Address Bar"].exists, file: file, line: line)
        }
        navigationBars.buttons["BackButton"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(list.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
    }

    func assertIPadModeControlsHidden(file: StaticString = #filePath, line: UInt = #line) {
        let buttons = browserWindow.buttons
        XCTAssertFalse(buttons["Browser.OmniBar.Button.ModeToggle.Search"].exists, file: file, line: line)
        XCTAssertFalse(buttons["Browser.OmniBar.Button.ModeToggle.AIChat"].exists, file: file, line: line)
    }

    func duckAISettingsList(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
        let list = collectionViews[identifier]
        return try XCTUnwrap(list.waitForExistence(timeout: UITestTimeouts.navigation) ? list : nil,
                             "Settings list missing: \(identifier)", file: file, line: line)
    }
}
