//
//  XCUIApplication+Passwords.swift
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

extension XCUIApplication {

    var passwordList: XCUIElement {
        tables["Autofill.Passwords.List"]
    }

    func resetPasswords(file: StaticString = #filePath, line: UInt = #line) {
        XCTContext.runActivity(named: "Reset saved passwords") { _ in
            let menuButton = buttons["Browser.Toolbar.Button.Menu"]
            XCTAssertTrue(
                menuButton.wait(
                    for: NSPredicate(format: "isHittable == true AND isEnabled == true"),
                    timeout: UITestTimeouts.elementExistence),
                "Toolbar menu button did not become available.", file: file, line: line)
            menuButton.press(forDuration: 1)

            let debugList = descendants(matching: .any)["Debug.List"]
            guard debugList.waitForExistence(timeout: UITestTimeouts.navigation) else {
                XCTFail(
                    "Debug screen did not appear. Password reset requires a Debug build or an internal-user build.",
                    file: file,
                    line: line)
                return
            }

            let autofillDebug = debugList.descendants(matching: .any)["Debug.Screen.Autofill"]
            debugList.swipeUpToReveal(autofillDebug, timeout: UITestTimeouts.navigation, file: file, line: line)
            autofillDebug.tapWhenHittable(in: self, file: file, line: line)
            descendants(matching: .any)["Debug.Autofill.DeleteAllCredentials"]
                .tapWhenHittable(in: self, file: file, line: line)
            XCTAssertTrue(
                staticTexts["Debug.Autofill.CredentialsDeleted"].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "The Debug menu did not confirm password deletion.", file: file, line: line)

            navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
            XCTAssertTrue(
                debugList.waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Debug screen did not reappear after resetting passwords.", file: file, line: line)

            buttons["Debug.Close"].tapWhenHittable(in: self, file: file, line: line)

            XCTAssertTrue(
                debugList.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "Debug screen did not close after resetting passwords.", file: file, line: line)
            XCTAssertTrue(
                searchEntry.wait(for: NSPredicate(format: "isHittable == true"), timeout: UITestTimeouts.elementExistence),
                "Browser did not become available after resetting passwords.", file: file, line: line)
        }
    }

    func openPasswordManager(file: StaticString = #filePath, line: UInt = #line) {
        openBrowsingMenuItem("Browser.Menu.Settings", file: file, line: line)

        let settingsList = descendants(matching: .any)["Settings.List.Main"]
        let passwordsAndAutofill = descendants(matching: .any)["Settings.Main.Passwords"]
        settingsList.swipeUpToReveal(
            passwordsAndAutofill,
            timeout: UITestTimeouts.navigation,
            file: file,
            line: line)
        passwordsAndAutofill.tapWhenHittable(in: self, file: file, line: line)

        XCTAssertTrue(
            descendants(matching: .any)["Autofill.Settings.List"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Passwords & Autofill settings did not appear.", file: file, line: line)
        descendants(matching: .any)["Autofill.Settings.Passwords"]
            .tapWhenHittable(in: self, file: file, line: line)
    }

    func closePasswordManager(file: StaticString = #filePath, line: UInt = #line) {
        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            descendants(matching: .any)["Autofill.Settings.List"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Passwords & Autofill settings did not reappear.", file: file, line: line)

        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            descendants(matching: .any)["Settings.List.Main"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Settings did not reappear after closing Passwords & Autofill.", file: file, line: line)
        buttons["Settings.Button.Done"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            searchEntry.waitForHittableInAppWindow(in: self, timeout: UITestTimeouts.elementExistence),
            "Browser did not reappear after dismissing Settings.", file: file, line: line)
    }

    func openPasswordManagerFromBrowsingMenu(file: StaticString = #filePath, line: UInt = #line) {
        dismissAddressBarEditing(file: file, line: line)
        buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: self, file: file, line: line)
        let item = descendants(matching: .any)["Browser.Menu.Passwords"]
        let menu = descendants(matching: .any)["Browser.Menu.List"]
        guard revealFullyVisiblePasswordsItem(item, in: menu, file: file, line: line) else { return }
        item.tap()
        XCTAssertTrue(
            menu.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
            "Browsing menu stayed open after opening Passwords.", file: file, line: line)
    }

    /// Scrolls the browsing menu until the Passwords row is hittable and fully inside the menu frame.
    /// Handles rows clipped above or below the menu, shares one reveal budget, and scrolls only after
    /// the menu has presented. Returns false without tapping when the row cannot be revealed.
    private func revealFullyVisiblePasswordsItem(
        _ item: XCUIElement,
        in menu: XCUIElement,
        file: StaticString,
        line: UInt
    ) -> Bool {
        let deadline = Date().addingTimeInterval(UITestTimeouts.elementExistence)
        guard menu.waitForExistence(timeout: UITestTimeouts.elementExistence) else {
            XCTFail("Browsing menu did not appear.", file: file, line: line)
            return false
        }
        while true {
            // Observe readiness first so a swipe that lands near the deadline is still judged.
            if item.exists, menu.frame.contains(item.frame), item.isHittable { return true }
            guard Date() < deadline else { break }
            var swiped = false
            if item.exists, !menu.frame.contains(item.frame) {
                // Clipped above the menu frame: scroll down. Clipped below: scroll up.
                swiped = true
                if item.frame.minY < menu.frame.minY {
                    menu.swipeDown()
                } else {
                    menu.swipeUp()
                }
            } else if !item.exists, menu.isHittable {
                swiped = true
                menu.swipeUp()
            }
            // Pause only when nothing moved, so the next observation follows a real settle.
            if !swiped {
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0 {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: min(0.1, remaining)))
                }
            }
        }
        let state = item.exists
            ? "menu: \(menu.frame), item: \(item.frame)"
            : "item not found"
        XCTFail("Passwords row was not fully visible in the browsing menu (\(state)).", file: file, line: line)
        return false
    }

    func closePasswordManagerToBrowser(file: StaticString = #filePath, line: UInt = #line) {
        buttons["Autofill.Passwords.Close"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            searchEntry.wait(
                for: NSPredicate(format: "isHittable == true AND isEnabled == true"),
                timeout: UITestTimeouts.navigation),
            "Browser did not reappear after closing Passwords.", file: file, line: line)
    }

    func addPassword(
        named name: String,
        username: String = "",
        password: String = "",
        address: String = "",
        notes: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        buttons["Autofill.Passwords.Add"].tapWhenHittable(in: self, file: file, line: line)

        let detailsList = descendants(matching: .any)["Autofill.Passwords.Details.List"]
        XCTAssertTrue(
            detailsList.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "New password editor did not appear.", file: file, line: line)

        descendants(matching: .any)["Field_PasswordName"]
            .enterText(name, pressReturn: true, file: file, line: line)
        if !username.isEmpty {
            descendants(matching: .any)["Field_Username"]
                .enterText(username, pressReturn: true, file: file, line: line)
        }
        if !password.isEmpty {
            descendants(matching: .any)["Field_Password"]
                .enterText(password, pressReturn: true, file: file, line: line)
        }
        if !address.isEmpty {
            descendants(matching: .any)["Field_Address"]
                .enterText(address, pressReturn: true, file: file, line: line)
        }
        if !notes.isEmpty {
            let notesField = descendants(matching: .any)["Field_Notes"]
            detailsList.swipeUpToReveal(notesField, file: file, line: line)
            notesField.enterText(notes, file: file, line: line)
        }

        buttons["Autofill.Passwords.Editor.Save"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            buttons["Autofill.Passwords.Details.Edit"].waitForExistence(timeout: UITestTimeouts.navigation),
            "Saved password details did not appear.", file: file, line: line)

        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            passwordItem(named: name).waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Saved password '\(name)' did not appear in the password list.", file: file, line: line)
    }

    func authenticateForPasswordAccess(
        using springboard: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let authenticationReason = springboard.staticTexts["Unlock device to access passwords"]
        XCTAssertTrue(
            authenticationReason.waitForExistence(timeout: UITestTimeouts.navigation),
            "Password access did not request device authentication.", file: file, line: line)
        let passcodeField = springboard.secureTextFields.firstMatch
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(
            reason: authenticationReason, passcodeField: passcodeField, file: file, line: line)

        XCTAssertTrue(
            passwordList.wait(
                for: NSPredicate(format: "exists == true AND isHittable == true"),
                timeout: UITestTimeouts.navigation),
            "Password list did not unlock after entering the device passcode.", file: file, line: line)
    }

    func authenticateForSavedPasswordFill(
        using springboard: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let authenticationReason = springboard.staticTexts["Unlock device to use saved password"]
        XCTAssertTrue(
            authenticationReason.waitForExistence(timeout: UITestTimeouts.navigation),
            "Saved-password fill did not request device authentication.", file: file, line: line)
        let passcodeField = springboard.secureTextFields.firstMatch
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(
            reason: authenticationReason, passcodeField: passcodeField, file: file, line: line)
    }

    func passwordItem(named name: String) -> XCUIElement {
        passwordList.cells
            .matching(identifier: "Autofill.Passwords.Item")
            .containing(.staticText, identifier: name)
            .firstMatch
    }
}
