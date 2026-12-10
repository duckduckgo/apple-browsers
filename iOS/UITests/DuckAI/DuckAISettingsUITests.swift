//
//  DuckAISettingsUITests.swift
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

final class DuckAISettingsUITests: DuckAIUITestCase {

    override var launchesAppInSetUp: Bool { false }

    override var additionalLaunchProfile: [String: Any] {
        var profile = super.additionalLaunchProfile
        profile.removeValue(forKey: "duckAI.enabled")
        profile["debug.duckAI.useDefaultEnabled"] = true
        return profile
    }

    func testDuckAISettingsRowUsesSettingsRoute() throws {
        let site = try LocalUITestWebsite(serveDuckAISettings: true)
        app.launchEnvironment["DUCKAI_BASE_URL"] = "http://\(site.hostAndPort)"
        app.launch()

        withExtendedLifetime(site) {
            app.openAIFeaturesSettings()
            let row = app.aiFeaturesSettingsList.buttons["Settings.AIFeatures.DuckAISettings"]
            app.aiFeaturesSettingsList.swipeUpToReveal(row, timeout: UITestTimeouts.navigation)
            row.tapWhenHittable(in: app)

            app.assertPageContains(LocalUITestWebsite.duckAISettingsHeading)
            app.openTabSwitcher()
            app.assertTabCount(2)
        }
    }

    func testDuckAISettingsRowFollowsPrimaryToggleAndOpensDuckAIInNewTab() {
        app.launch()
        let duckAISettings = app.aiFeaturesSettingsList.buttons["Settings.AIFeatures.DuckAISettings"]

        XCTContext.runActivity(named: "Disable and restore the Duck.ai settings section") { _ in
            app.openAIFeaturesSettings()
            app.aiFeaturesSettingsList.swipeUpToReveal(duckAISettings, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(duckAISettings.exists, "Duck.ai Settings did not appear while Duck.ai was enabled.")
            XCTAssertEqual(duckAISettings.label, "Duck.ai Settings")

            app.revealDuckAIEnableToggle()
            app.setDuckAIEnabled(false)
            // The always-present row below Duck.ai establishes the collapsed section's viewport.
            let disableAllAI = app.aiFeaturesSettingsList.buttons["Settings.AIFeatures.DisableAllAIOptions"]
            app.aiFeaturesSettingsList.swipeUpToReveal(disableAllAI, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(
                disableAllAI.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "The end of AI Features settings did not become visible.")
            XCTAssertTrue(
                duckAISettings.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "Duck.ai Settings remained after Duck.ai was disabled.")
            XCTAssertFalse(app.aiFeaturesSettingsList.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Duck.ai Settings")).firstMatch.exists)

            app.revealDuckAIEnableToggle()
            app.setDuckAIEnabled(true)
            app.aiFeaturesSettingsList.swipeUpToReveal(duckAISettings, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(duckAISettings.exists, "Duck.ai Settings did not return after Duck.ai was enabled.")
        }

        XCTContext.runActivity(named: "Open Duck.ai Settings in a new tab") { _ in
            duckAISettings.tapWhenHittable(in: app)
            XCTAssertTrue(
                app.aiFeaturesSettingsList.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "AI Features settings remained visible after opening Duck.ai Settings.")
            // Duck.ai settings opens with native chat chrome, not the browser's URL field.
            let settingsHeading = app.webViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Duck.ai Settings"))
                .firstMatch
            XCTAssertTrue(
                settingsHeading.waitForExistence(timeout: UITestTimeouts.navigation),
                "The Duck.ai Settings destination did not load.")
            app.buttons["AIChat.Header.TabSwitcher"].tapWhenHittable(in: app)
            app.assertTabCount(2)
        }
    }
}

final class DuckAIIPhoneIPadFlagsUITests: DuckAIUITestCase {

    override var additionalLaunchProfile: [String: Any] {
        super.additionalLaunchProfile.merging([
            "featureFlags.aiChatChromeShortcutIPad": true,
            "featureFlags.aiChatChromeMenuButtonIPad": true,
        ]) { _, value in value }
    }

    func testIPadDuckAIFlagsDoNotChangeIPhoneControlsOrSettings() {
        XCTContext.runActivity(named: "Verify iPhone browser controls") { _ in
            assertIPhoneBrowserControls()
        }

        XCTContext.runActivity(named: "Verify iPhone AI Features and shortcut settings") { _ in
            app.openAIFeaturesSettings()
            app.revealDuckAIEnableToggle()
            XCTAssertTrue(app.aiFeaturesSettingsList.staticTexts["Duck.ai"].exists, "Duck.ai did not appear in AI Features.")

            let searchOnly = app.aiFeaturesSettingsList.descendants(matching: .any)["Settings.AIFeatures.Picker.SearchOnly"]
            let searchAndDuckAI = app.aiFeaturesSettingsList.descendants(matching: .any)["Settings.AIFeatures.Picker.SearchAndDuckAI"]
            app.aiFeaturesSettingsList.swipeUpToReveal(searchOnly, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(searchOnly.exists, "Search Only did not appear in AI Features settings.")
            XCTAssertTrue(searchAndDuckAI.exists, "Search & Duck.ai did not appear in AI Features settings.")

            app.openDuckAIShortcutsSettings()
            let shortcuts = app.descendants(matching: .any)["Settings.List.AIChatShortcuts"]
            let addressBarShortcut = shortcuts.switches.matching(identifier: "Settings.AIChat.AddressBarToggle").firstMatch
            shortcuts.swipeUpToReveal(addressBarShortcut, timeout: UITestTimeouts.navigation)
            XCTAssertTrue(
                addressBarShortcut.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                "The iPhone Address Bar shortcut setting did not appear.")
            XCTAssertFalse(
                shortcuts.switches.matching(identifier: "Settings.AIChat.TabBarToggle").firstMatch.exists,
                "The iPad Tab Bar shortcut setting appeared on iPhone.")
            app.navigateBackInSettings(from: "Settings.List.AIChatShortcuts", to: "Settings.List.AIFeatures")
        }

        XCTContext.runActivity(named: "Select Search and Duck.ai without exposing iPad controls") { _ in
            app.selectDuckAISearchInput(true)
            app.navigateBackInSettings(from: "Settings.List.AIFeatures", to: "Settings.List.Main")
            app.dismissSettings()
            assertIPhoneBrowserControls(searchAndDuckAIEnabled: true)
        }

        XCTContext.runActivity(named: "Select Search Only without exposing iPad controls") { _ in
            app.openAIFeaturesSettings()
            app.selectDuckAISearchInput(false)
            app.navigateBackInSettings(from: "Settings.List.AIFeatures", to: "Settings.List.Main")
            app.dismissSettings()
            assertIPhoneBrowserControls()
        }
    }

    private func assertIPhoneBrowserControls(
        searchAndDuckAIEnabled: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line) {
        app.dismissAddressBarEditing(file: file, line: line)
        XCTAssertTrue(
            app.searchEntry.waitForExistence(timeout: UITestTimeouts.navigation),
            "The iPhone address bar did not appear.",
            file: file,
            line: line)
        if !searchAndDuckAIEnabled {
            XCTAssertTrue(
                app.buttons["Browser.OmniBar.Button.AIChat"].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "The iPhone Duck.ai address-bar button did not appear.",
                file: file,
                line: line)
        }
        assertIPadModeControlsHidden(state: "at rest", file: file, line: line)
        app.searchEntry.tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "The iPhone address bar did not enter editing before checking its controls.", file: file, line: line)
        if searchAndDuckAIEnabled {
            XCTAssertTrue(
                app.buttons["AddressBar.Button.DuckAI"].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "The editing iPhone address bar did not show Duck.ai.", file: file, line: line)
        }
        assertIPadModeControlsHidden(state: "while editing", file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
    }

    private func assertIPadModeControlsHidden(state: String, file: StaticString, line: UInt) {
        for identifier in ["Browser.OmniBar.Button.ModeToggle.Search", "Browser.OmniBar.Button.ModeToggle.AIChat"] {
            XCTAssertFalse(
                app.browserWindow.buttons[identifier].exists,
                "An iPad mode control appeared on iPhone \(state): \(identifier).", file: file, line: line)
        }
    }
}
