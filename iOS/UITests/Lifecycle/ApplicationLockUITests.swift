//
//  ApplicationLockUITests.swift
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

final class ApplicationLockUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["featureFlags.slideToDelete": false]
    }

    func testWhenApplicationLockIsEnabledThenRelaunchRequiresAuthenticationUntilLockIsDisabled() throws {
        let site = try localWebsite()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let authenticationReason = springboard.staticTexts["Unlock DuckDuckGo."]
        let passcodeField = springboard.secureTextFields.firstMatch

        dismissNewTabKeyboard()
        setApplicationLock(enabled: true)
        relaunchAppPreservingState()

        XCTAssertTrue(authenticationReason.waitForExistence(timeout: UITestTimeouts.navigation),
                      "Application Lock did not request authentication automatically after relaunch.")
        XCTAssertTrue(passcodeField.waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "The system passcode field did not appear.")
        XCTAssertFalse(app.searchEntry.isHittableInAppWindow(in: app),
                       "The browser must remain inaccessible while Application Lock is active.")

        // This is the simulator passcode used by the release test.
        passcodeField.typeText("password\n")
        XCTAssertTrue(passcodeField.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
                      "The system passcode field did not close after authentication.")
        XCTAssertTrue(authenticationReason.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
                      "The Application Lock prompt did not close after authentication.")
        dismissNewTabKeyboard()
        // Opening the fixture through searchEntry proves that the unlocked browser accepts input.
        site.open(.first, in: app)

        setApplicationLock(enabled: false)
        relaunchAppPreservingState()

        app.assertPageContains(LocalUITestWebsite.Page.first.title)
        XCTAssertTrue(app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation),
                      "The restored browser did not become interactive.")
        XCTAssertFalse(authenticationReason.exists, "Application Lock appeared after it was disabled.")
        XCTAssertFalse(passcodeField.exists, "The system passcode field appeared after Application Lock was disabled.")
    }

    private func dismissNewTabKeyboard() {
        let dictation = app.alerts["Enable Dictation?"]
        let editingOrDictation = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ OR label == %@",
            ["Browser.OmniBar.Button.Dismiss", "UnifiedToggleInput.Button.Dismiss"],
            "Enable Dictation?"))
        _ = editingOrDictation.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence)
        if dictation.exists {
            dictation.buttons["Not Now"].tap()
        }
        app.dismissLaunchKeyboard()
    }

    private func setApplicationLock(enabled: Bool, file: StaticString = #filePath, line: UInt = #line) {
        app.openBrowsingMenuItem("Browser.Menu.Settings", file: file, line: line)
        XCTAssertTrue(app.buttons["Settings.Button.Done"].waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "Settings did not appear.", file: file, line: line)

        let general = app.buttons["Settings.Main.General"]
        app.swipeUpToReveal(general, timeout: UITestTimeouts.navigation, file: file, line: line)
        general.tapWhenHittable(in: app, file: file, line: line)

        let identifiedSwitch = app.switches.matching(identifier: "Settings.General.ApplicationLock").firstMatch
        XCTAssertTrue(identifiedSwitch.waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "The Application Lock switch did not appear.", file: file, line: line)
        // SwiftUI can expose both a row-sized switch and the accessory itself.
        let accessorySwitch = identifiedSwitch.switches.firstMatch
        let applicationLock = accessorySwitch.exists ? accessorySwitch : identifiedSwitch
        XCTAssertEqual(applicationLock.value as? String, enabled ? "0" : "1",
                       "Unexpected Application Lock state before the tap.", file: file, line: line)
        XCTAssertTrue(applicationLock.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
                      "The Application Lock switch did not become tappable.", file: file, line: line)
        // The switch's center tap can leave it on. Tap the thumb at its current position.
        let thumb = CGVector(dx: enabled ? 0.25 : 0.75, dy: 0.5)
        applicationLock.coordinate(withNormalizedOffset: thumb).tap()
        XCTAssertTrue(applicationLock.wait(for: \XCUIElement.value, equals: enabled ? "1" : "0", timeout: UITestTimeouts.elementExistence),
                      "Application Lock did not change state.", file: file, line: line)
    }
}
