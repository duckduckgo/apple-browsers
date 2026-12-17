//
//  DuckAIUsageWarningUITests.swift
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

final class DuckAIUsageWarningUITests: UITestCase {

    private enum Seed: String {
        case approachingWeekly
        case weeklyReached
        case freeDailyReached

        var displayName: String {
            switch self {
            case .approachingWeekly: "Approaching weekly limit (90%)"
            case .weeklyReached: "Weekly limit reached"
            case .freeDailyReached: "Daily limit reached"
            }
        }
    }

    override var launchesAppInSetUp: Bool { false }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "The Maestro source flows are tagged iphone.")
    }

    override var additionalLaunchProfile: [String: Any] {
        [
            "debug.disableAnimations": true,
            "duckAI.enabled": true,
            "duckAI.addressBar": true,
            "duckAI.searchInput": true,
            // All three Maestro flows explicitly launch as an internal user.
            "internalUser": true,
            "featureFlags.aiChatNativeStorage": true,
            "featureFlags.duckAINativeTermsOfService": false,
            "featureFlags.floatingUIiOS27": true,
            "featureFlags.duckAIAndInputLiquidGlass": true,
        ]
    }

    private var approachingCard: XCUIElement { element("Card.usageWarning") }
    private var limitReachedCard: XCUIElement { element("Card.outOfUsage") }
    private var modelChip: XCUIElement { app.buttons["AIChat.Toolbar.Button.ModelChip"] }

    // .maestro/unified_toggle_input/test_uti_duckai_warnings_disabled.yaml
    func testReachedLimitDoesNotShowCardWhenWarningsAreDisabled() {
        launch(warningsEnabled: false)
        seedUsage(.weeklyReached)
        openDuckAIInput()

        XCTAssertTrue(modelChip.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertFalse(limitReachedCard.exists)
    }

    // .maestro/unified_toggle_input/test_uti_duckai_warnings_approaching.yaml
    func testApproachingWarningIsHiddenInSearchAndDismissedForTheWindow() {
        launch(warningsEnabled: true)
        seedUsage(.approachingWeekly)
        openDuckAIInput()

        XCTAssertTrue(approachingCard.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertEqual(element("Label.Title").label, "90% of weekly limit")
        XCTAssertTrue(element("Label.Subtitle").exists)
        XCTAssertTrue(element("Icon.UsageRing").exists)
        XCTAssertFalse(element("Icon.Alert").exists)
        let dismissButton = element("Button.Dismiss")
        XCTAssertTrue(dismissButton.exists)

        app.buttons["AddressBar.Button.Search"].tapWhenHittable(in: app)
        XCTAssertTrue(approachingCard.waitForNonExistence(timeout: UITestTimeouts.elementExistence))

        app.buttons["AddressBar.Button.DuckAI"].tapWhenHittable(in: app)
        XCTAssertTrue(approachingCard.waitForExistence(timeout: UITestTimeouts.elementExistence))

        dismissButton.tapWhenHittable(in: app)
        XCTAssertTrue(approachingCard.waitForNonExistence(timeout: UITestTimeouts.elementExistence))

        app.dismissAddressBarEditing()
        openDuckAIInput()
        XCTAssertTrue(modelChip.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertFalse(approachingCard.exists)
    }

    // .maestro/unified_toggle_input/test_uti_duckai_warnings_limit_reached.yaml
    func testReachedLimitShowsWeeklyAlertAndDailySubscriptionAction() {
        launch(warningsEnabled: true)
        seedUsage(.weeklyReached)
        openDuckAIInput()

        XCTAssertTrue(limitReachedCard.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertEqual(element("Label.Title").label, "Weekly usage limit reached")
        XCTAssertTrue(element("Icon.Alert").exists)
        XCTAssertFalse(element("Icon.UsageRing").exists)
        XCTAssertFalse(element("Button.Dismiss").exists)
        XCTAssertFalse(element("Button.Primary").exists)

        app.dismissAddressBarEditing()
        seedUsage(.freeDailyReached)
        openDuckAIInput()

        XCTAssertTrue(limitReachedCard.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertEqual(element("Label.Title").label, "Daily limit reached")
        XCTAssertTrue(element("Icon.Alert").exists)
        XCTAssertFalse(element("Button.Dismiss").exists)
        XCTAssertTrue(element("Button.Primary").exists)
    }

    private func launch(warningsEnabled: Bool) {
        mergeLaunchProfile(["featureFlags.utiDuckAIWarnings": warningsEnabled])
        app.launch()
        app.dismissLaunchKeyboard()

        let chat = app.webViews
        let consent = chat.buttons["Agree and Continue"].firstMatch
        if consent.exists {
            consent.tapWhenHittable(in: app)
        }
        let close = chat.buttons["×"].firstMatch
        for _ in 0..<2 where close.exists {
            close.tapWhenHittable(in: app)
        }

        openSettings()
        scrollToAndTap(app.descendants(matching: .any)["Settings.ListItem.AIFeatures"])
        let picker = app.descendants(matching: .any)["Settings.AIFeatures.Picker.SearchAndDuckAI"]
        scrollToAndTap(picker)
        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        closeSettings()
    }

    private func seedUsage(_ seed: Seed) {
        openSettings()
        scrollToAndTap(app.descendants(matching: .any)["Settings.Debug.AllOptions"])
        XCTAssertTrue(app.descendants(matching: .any)["Settings.Debug.InternalUser.identifier"]
            .waitForExistence(timeout: UITestTimeouts.elementExistence))
        let debugList = app.collectionViews["Debug.List"]
        let aiChat = debugList.buttons["Debug.Screen.AIChat"]
        debugList.swipeUpToReveal(aiChat, timeout: UITestTimeouts.navigation)
        aiChat.tapWhenHittable(in: app)
        scrollToAndTap(app.buttons["Debug.AIChat.UsageWarnings"])

        let row = app.buttons["Debug.DuckAI.UsageWarnings.Seed.\(seed.rawValue)"]
        scrollToAndTap(row)
        // The completion appears in the Free section footer, above the weekly presets.
        let freeDailyRow = app.buttons["Debug.DuckAI.UsageWarnings.Seed.freeDailyReached"]
        for _ in 0..<4 where !freeDailyRow.isHittable {
            app.swipeDown()
        }
        let status = app.staticTexts["Debug.DuckAI.UsageWarnings.Status"]
        let seeded = NSPredicate(format: "label BEGINSWITH %@", "Seeded \(seed.displayName).")
        XCTAssertTrue(status.wait(for: seeded, timeout: UITestTimeouts.navigation), "The usage snapshot was not written.")

        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        XCTAssertTrue(app.buttons["Debug.AIChat.UsageWarnings"].waitForExistence(timeout: UITestTimeouts.navigation))
        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        XCTAssertTrue(aiChat.waitForExistence(timeout: UITestTimeouts.navigation))
        app.navigationBars.buttons["BackButton"].tapWhenHittable(in: app)
        closeSettings()
    }

    private func openSettings() {
        app.openBrowsingMenuItem("Browser.Menu.Settings")
        XCTAssertTrue(app.buttons["Settings.Button.Done"].waitForExistence(timeout: UITestTimeouts.elementExistence))
    }

    private func closeSettings() {
        let done = app.buttons["Settings.Button.Done"]
        done.tapWhenHittable(in: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: UITestTimeouts.elementExistence))
    }

    private func scrollToAndTap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        app.swipeUpToReveal(element, timeout: UITestTimeouts.navigation, file: file, line: line)
        element.tapWhenHittable(in: app, file: file, line: line)
    }

    private func openDuckAIInput() {
        app.searchEntry.tapWhenHittable(in: app)
        app.buttons["AddressBar.Button.DuckAI"].tapWhenHittable(in: app)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.browserWindow.descendants(matching: .any)["AIChat.Footer.\(identifier)"]
    }
}
