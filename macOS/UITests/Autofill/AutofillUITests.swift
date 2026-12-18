//
//  AutofillUITests.swift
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

final class AutofillUITests: UITestCase {

    private var email: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.enforceSingleWindow()
        // Logins saved by earlier tests change which popover shows up, so each test starts from an empty vault
        app.resetAutofillData()
        email = "\(UITests.randomPageTitle(length: 8).lowercased())@duck.com"
    }

    func testSignUpWithGeneratedPasswordSavesIt() {
        app.openAutofillTestPage(.signUp)
        app.windows.firstMatch.webViews.firstMatch.tap()
        app.autofillEmailTextField.click()
        app.autofillEmailTextField.typeText(email)

        app.autofillPasswordTextField.click()
        app.clickAutofillDropdownButton(titleBeginningWith: "Generated password")
        XCTAssertTrue(app.autofillPasswordTextField.wait(for: NSPredicate(format: "value != ''"), timeout: UITests.Timeouts.elementExistence),
                      "The generated password wasn't filled in.")

        app.submitSignUpForm()

        // A generated password is saved as soon as the form is submitted, so a message confirms the save instead of a prompt
        let passwordSavedMessage = app.staticTexts.matching(NSPredicate { element, _ in
            ["label", "value"].contains { ((element as? NSObject)?.value(forKey: $0) as? String)?.hasPrefix("Password saved for") == true }
        }).firstMatch
        XCTAssertTrue(passwordSavedMessage.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The \"Password saved\" message didn't appear after signing up.")
    }

    func testAutofillFillsLoginAndOffersPasswordUpdate() throws {
        // On macOS 15 CI runners typed keys never reach a password field while the autofill dropdown is attached to it
        try XCTSkipIf(ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 15,
                      "Typing into an autofilled password field doesn't reach the page on macOS 15")

        app.openAutofillTestPage(.login)
        app.signIn(email: email, password: "pa$$word")
        app.saveCredentialsFromPopover()

        app.openAutofillTestPage(.login)
        app.fillLoginUsingAutofill(email: email)
        let filledPassword = app.autofillPasswordTextField.value as? String ?? ""
        XCTAssertNotEqual(filledPassword, "", "Autofill didn't fill the password field.")

        app.autofillPasswordTextField.click()
        // Focusing the field reopens the autofill dropdown, and closing it with Escape can also take the focus off the field
        app.typeKey(.escape, modifierFlags: [])
        app.autofillPasswordTextField.click()
        // Select All doesn't reach a secure web field on every macOS version, so the filled password is deleted key by key
        app.typeKey(.rightArrow, modifierFlags: .command)
        for _ in 0..<(filledPassword.count + 4) {
            app.typeKey(.delete, modifierFlags: [])
        }
        app.typeText("new-pa$$word")
        app.submitLoginForm()

        XCTAssertTrue(app.updatePasswordPopoverTitle.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The Update password popover didn't appear after signing in with a changed password.")
    }
}

// MARK: - Local autofill test pages and helpers

private enum AutofillTestPage {
    case login
    case signUp

    var url: URL {
        UITests.simpleServedPage(titled: title, body: body)
    }

    var title: String {
        switch self {
        case .login: "Autofill login"
        case .signUp: "Autofill sign up"
        }
    }

    // Submitting keeps the page loaded, so the save and update popovers have a form to come from
    private var body: String {
        switch self {
        case .login:
            """
            <form id="login" onsubmit="event.preventDefault(); document.title = 'Signed in';">
              <label for="email">Email</label>
              <input id="email" type="email" autocomplete="username">
              <label for="password">Password</label>
              <input id="password" type="password" autocomplete="current-password">
              <button type="submit">Sign in</button>
            </form>
            """
        case .signUp:
            """
            <form id="signup" onsubmit="event.preventDefault(); document.title = 'Signed up';">
              <label for="email">Email</label>
              <input id="email" type="email" autocomplete="email">
              <label for="password">Password</label>
              <input id="password" type="password" autocomplete="new-password" passwordrules="minlength: 5; maxlength: 10">
              <label for="password-2">Password Confirmation</label>
              <input id="password-2" type="password" autocomplete="new-password" passwordrules="minlength: 5; maxlength: 10">
              <button type="submit">Sign up</button>
            </form>
            """
        }
    }
}

private extension XCUIApplication {

    var savePasswordPopoverTitle: XCUIElement {
        popovers.staticTexts["Save password in DuckDuckGo?"]
    }

    var updatePasswordPopoverTitle: XCUIElement {
        popovers.staticTexts["Update password?"]
    }

    var autofillEmailTextField: XCUIElement {
        windows.firstMatch.webViews.firstMatch.textFields["Email"].firstMatch
    }

    var autofillPasswordTextField: XCUIElement {
        windows.firstMatch.webViews.firstMatch.secureTextFields["Password"].firstMatch
    }

    func resetAutofillData() {
        revealDebugMenuItem(AccessibilityIdentifiers.debugMenuResetSecureVaultData, in: AccessibilityIdentifiers.debugMenuResetData)
            .clickAfterExistenceTestSucceeds()
    }

    func openAutofillTestPage(_ page: AutofillTestPage) {
        activateAddressBar()
        openURL(page.url, waitForWebViewAccessibilityLabel: page.title)
    }

    func submitSignUpForm() {
        windows.firstMatch.webViews.firstMatch.buttons["Sign up"].firstMatch.click()
    }

    func submitLoginForm() {
        windows.firstMatch.webViews.firstMatch.buttons["Sign in"].firstMatch.click()
    }

    func signIn(email: String, password: String) {
        windows.firstMatch.webViews.firstMatch.tap()
        autofillEmailTextField.click()
        autofillEmailTextField.typeText(email)
        typeKey("\t", modifierFlags: [])
        typeText(password)
        submitLoginForm()
    }

    func saveCredentialsFromPopover() {
        XCTAssertTrue(
            savePasswordPopoverTitle.waitForExistence(timeout: UITests.Timeouts.elementExistence),
            "The Save password popover didn't appear after signing in."
        )
        popovers.buttons["Save"].click()
        XCTAssertTrue(
            savePasswordPopoverTitle.waitForNonExistence(timeout: UITests.Timeouts.elementExistence),
            "The Save password popover didn't close after saving."
        )
    }

    func fillLoginUsingAutofill(email: String) {
        windows.firstMatch.webViews.firstMatch.tap()
        autofillEmailTextField.click()
        clickAutofillDropdownButton(titleBeginningWith: email)
        XCTAssertTrue(
            autofillEmailTextField.wait(for: \.value, equals: email, timeout: UITests.Timeouts.elementExistence),
            "Autofill didn't fill the email field."
        )
    }

    // The dropdown is a child window with its own web view, so its buttons aren't inside the page's web view,
    // and XCUITest often reports them as not hittable, so they're clicked by coordinate.
    func clickAutofillDropdownButton(titleBeginningWith prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", prefix, prefix)).firstMatch
        guard button.waitForExistence(timeout: UITests.Timeouts.elementExistence) else {
            XCTFail("The autofill dropdown didn't offer \"\(prefix)…\".", file: file, line: line)
            return
        }
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }
}
