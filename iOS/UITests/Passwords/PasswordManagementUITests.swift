//
//  PasswordManagementUITests.swift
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

final class PasswordManagementUITests: UITestCase {

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissAddressBarEditing()
        app.resetPasswords()
    }

    func testPasswordCanBeCreatedViewedEditedSearchedAndDeleted() {
        let controlName = "Example"
        let controlUsername = "control@example.com"
        XCTContext.runActivity(named: "Create and persist a password") { _ in
            app.openPasswordManager()
            app.addPassword(
                named: "Netflix",
                username: "test2@example.com",
                password: "secure!password",
                address: "netflix.com",
                notes: "A subscription based streaming site.")
            app.closePasswordManager()

            app.openPasswordManager()
            app.authenticateForPasswordAccess(using: springboard)

            assertPasswordItem(named: "Netflix", username: "test2@example.com")
            app.addPassword(named: controlName, username: controlUsername)
        }

        XCTContext.runActivity(named: "View the saved password") { _ in
            app.passwordItem(named: "Netflix").tapWhenHittable(in: app)

            assertVisibleDetails(
                name: "Netflix",
                username: "test2@example.com",
                address: "netflix.com",
                notes: "A subscription based streaming site.")
            assertPasswordCanBeRevealed("secure!password")
        }

        XCTContext.runActivity(named: "Edit every password field") { _ in
            app.buttons["Autofill.Passwords.Details.Edit"].tapWhenHittable(in: app)
            let detailsList = app.descendants(matching: .any)["Autofill.Passwords.Details.List"]

            app.descendants(matching: .any)["Field_PasswordName"]
                .replaceText(with: "Netflix Streaming", pressReturn: true)
            app.descendants(matching: .any)["Field_Username"]
                .replaceText(with: "test3@example.com", pressReturn: true)
            app.descendants(matching: .any)["Field_Password"]
                .replaceText(with: "secure?password", pressReturn: true)
            app.descendants(matching: .any)["Field_Address"]
                .replaceText(with: "netflix.com/login", pressReturn: true)

            let notesField = app.descendants(matching: .any)["Field_Notes"]
            detailsList.swipeUpToReveal(notesField)
            notesField.replaceText(
                with: "A subscription site.",
                normalizedTapOffset: CGVector(dx: 0.95, dy: 0.95))
            XCTAssertEqual(
                notesField.value as? String,
                "A subscription site.",
                "Notes were not replaced before saving.")

            app.buttons["Autofill.Passwords.Editor.Save"].tapWhenHittable(in: app)
            XCTAssertTrue(
                app.buttons["Autofill.Passwords.Details.Edit"]
                    .waitForExistence(timeout: UITestTimeouts.navigation),
                "Edited password details did not reappear after saving.")
            app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app)

            assertPasswordItem(named: "Netflix Streaming", username: "test3@example.com")
            XCTAssertFalse(
                app.passwordItem(named: "Netflix").exists,
                "The old password title remained after editing.")
        }

        XCTContext.runActivity(named: "Search for the edited password") { _ in
            let searchField = app.searchFields["Autofill.Passwords.Search"]
            searchField.tapWhenHittable(in: app)
            searchField.typeText("ZZZ")

            XCTAssertTrue(
                app.descendants(matching: .any)["Autofill.Passwords.Search.NoResults"]
                    .waitForExistence(timeout: UITestTimeouts.elementExistence),
                "No-results state did not appear for an unmatched password search.")
            XCTAssertFalse(
                app.passwordItem(named: "Netflix Streaming").exists,
                "Password remained visible for an unmatched search.")

            searchField.replaceText(with: "Net")
            let matchingSection = app.passwordList.staticTexts
                .matching(NSPredicate(format: "label ==[c] %@", "N")).firstMatch
            XCTAssertTrue(
                matchingSection.waitForExistence(timeout: UITestTimeouts.elementExistence),
                "The matching password did not appear in the N section.")
            assertPasswordItem(named: "Netflix Streaming", username: "test3@example.com")
            XCTAssertFalse(app.passwordItem(named: controlName).exists, "Search showed an unrelated password.")

            let cancel = app.toolbars.containing(.searchField, identifier: "Autofill.Passwords.Search").buttons["close"]
            cancel.tapWhenHittable(in: app)
            XCTAssertTrue(
                app.buttons["Autofill.Passwords.Add"].wait(for: \.isHittable, equals: true, timeout: UITestTimeouts.elementExistence),
                "The password list did not return after cancelling search.")
            assertPasswordItem(named: controlName, username: controlUsername)
        }

        XCTContext.runActivity(named: "Verify edited details and delete the password") { _ in
            app.passwordItem(named: "Netflix Streaming").tapWhenHittable(in: app)

            // Autofill stores the host from the edited website URL.
            assertVisibleDetails(
                name: "Netflix Streaming",
                username: "test3@example.com",
                address: "netflix.com",
                notes: "A subscription site.")
            assertPasswordCanBeRevealed("secure?password")

            let detailsList = app.descendants(matching: .any)["Autofill.Passwords.Details.List"]
            let deleteButton = app.buttons["Autofill.Passwords.Details.Delete"]
            detailsList.swipeUpToReveal(deleteButton)
            deleteButton.tapWhenHittable(in: app)

            let confirmationSheet = app.sheets.firstMatch
            XCTAssertTrue(
                confirmationSheet.staticTexts["Are you sure you want to delete this password?"]
                    .waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Password deletion confirmation did not appear.")
            // SwiftUI exposes the same confirmation action as two nested buttons.
            confirmationSheet.buttons.matching(identifier: "Autofill.Passwords.Details.ConfirmDelete").firstMatch
                .tapWhenHittable(in: app)

            assertPasswordItem(named: controlName, username: controlUsername)
            XCTAssertTrue(
                app.passwordItem(named: "Netflix Streaming").waitForNonExistence(timeout: UITestTimeouts.elementExistence),
                "Deleted password remained in the password list.")
        }

        XCTContext.runActivity(named: "Verify deletion persists after relaunch") { _ in
            relaunchAppPreservingState()
            app.dismissAddressBarEditing()
            app.openPasswordManager()
            app.authenticateForPasswordAccess(using: springboard)

            assertPasswordItem(named: controlName, username: controlUsername)
            XCTAssertFalse(app.passwordItem(named: "Netflix Streaming").exists, "Deleted password reappeared after relaunch.")
        }
    }

    private func assertPasswordItem(named name: String, username: String) {
        let item = app.passwordItem(named: name)
        XCTAssertTrue(
            item.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Password '\(name)' did not appear in the password list.")
        XCTAssertTrue(
            item.staticTexts[username].exists,
            "Password '\(name)' did not show username '\(username)'.")
    }

    private func assertVisibleDetails(name: String, username: String, address: String, notes: String) {
        for value in [name, username, address] {
            XCTAssertTrue(
                app.staticTexts[value].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Password details did not show '\(value)'.")
        }

        let notesText = app.staticTexts[notes]
        app.descendants(matching: .any)["Autofill.Passwords.Details.List"].swipeUp()
        XCTAssertTrue(
            notesText.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Password details did not show '\(notes)'.")

        XCTAssertTrue(
            app.buttons["Autofill.Passwords.Details.Delete"].wait(for: \.isHittable, equals: true, timeout: UITestTimeouts.elementExistence),
            "Password details did not show the Delete Password action.")
    }

    private func assertPasswordCanBeRevealed(_ password: String) {
        let hiddenPassword = "•••••••••••••••"
        XCTAssertTrue(
            app.staticTexts[hiddenPassword].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Saved password was not masked.")

        let visibilityButton = app.buttons["Autofill.Passwords.Details.TogglePasswordVisibility"]
        visibilityButton.tapWhenHittable(in: app)
        XCTAssertTrue(
            app.staticTexts[password].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Saved password was not revealed.")

        visibilityButton.tapWhenHittable(in: app)
        XCTAssertTrue(
            app.staticTexts[hiddenPassword].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Saved password was not hidden again.")
    }
}
