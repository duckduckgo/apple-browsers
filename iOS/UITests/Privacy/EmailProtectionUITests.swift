//
//  EmailProtectionUITests.swift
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

final class EmailProtectionUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()

        resetEmailProtectionSignInState()

        app.openSettings()

        let settingsList = app.descendants(matching: .any)["Settings.List.Main"]
        let emailProtection = settingsList.buttons["Settings.Privacy.EmailProtection"]
        settingsList.swipeUpToReveal(emailProtection, timeout: UITestTimeouts.navigation)
        emailProtection.tapWhenHittable(in: app)

        XCTAssertTrue(
            app.descendants(matching: .any)["Settings.List.EmailProtection"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Email Protection settings did not appear.")

        XCTAssertTrue(
            app.buttons["Settings.EmailProtection.Enable"].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Email Protection did not reach the signed-out state after clearing sign-in state.")
    }

    func testEnablingEmailProtectionFromSettingsOpensSignupPage() {
        let enableEmailProtection = app.buttons["Settings.EmailProtection.Enable"]
        enableEmailProtection.tapWhenHittable(in: app)
        app.assertPageContains("Email protection, simplified.")

        let addressBar = app.searchEntry
        addressBar.tapWhenHittable(in: app)
        let isSignupURL = NSPredicate { _, _ in
            guard let address = addressBar.value as? String, let url = URLComponents(string: address) else {
                return false
            }
            return url.scheme == "https" && url.host == "duckduckgo.com" && url.percentEncodedPath == "/email/"
        }
        XCTAssertTrue(
            addressBar.wait(for: isSignupURL, timeout: UITestTimeouts.elementExistence),
            "Expected the Email Protection signup URL https://duckduckgo.com/email/ in the address bar.")
    }

    private func resetEmailProtectionSignInState() {
        app.dismissAddressBarEditing()
        let menuButton = app.buttons["Browser.Toolbar.Button.Menu"]
        XCTAssertTrue(
            menuButton.wait(for: NSPredicate(format: "isHittable == true AND isEnabled == true"), timeout: UITestTimeouts.navigation),
            "Toolbar menu button did not become available.")
        menuButton.press(forDuration: 1)

        let debugList = app.descendants(matching: .any)["Debug.List"]
        XCTAssertTrue(debugList.waitForExistence(timeout: UITestTimeouts.navigation), "Debug screen did not appear.")
        let filter = app.toolbars.searchFields.matching(NSPredicate(format: "placeholderValue == %@", "Filter")).firstMatch
        filter.tapWhenHittable(in: app)
        filter.typeText("Autofill")
        app.descendants(matching: .any)["Debug.Screen.Autofill"].tapWhenHittable(in: app)

        let clearSignInState = app.cells["Debug.Autofill.ClearEmailProtectionSignInState"]
        app.tables.firstMatch.swipeUpToReveal(clearSignInState, timeout: UITestTimeouts.navigation)
        clearSignInState.tapWhenHittable(in: app)
        app.assertActionMessage(contains: "Email Protection sign-in state cleared", waitForDismissal: false)

        app.navigationBars["Autofill"].buttons["BackButton"].tapWhenHittable(in: app)
        XCTAssertTrue(debugList.waitForExistence(timeout: UITestTimeouts.elementExistence), "Debug screen did not reappear.")
        if app.keyboards.firstMatch.exists {
            app.toolbars.buttons.matching(NSPredicate(format: "label == %@", "close")).firstMatch.tapWhenHittable(in: app)
            XCTAssertTrue(
                app.keyboards.firstMatch.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
                "Keyboard did not dismiss after closing the Debug search.")
        }
        app.navigationBars["Debug"].buttons["Debug.Close"].tapWhenHittable(in: app)
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
            "Keyboard did not dismiss after closing Debug following the Email Protection reset.")
        XCTAssertTrue(debugList.waitForNonExistence(timeout: UITestTimeouts.elementExistence), "Debug screen did not close.")

    }

}
