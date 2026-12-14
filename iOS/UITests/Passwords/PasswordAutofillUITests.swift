//
//  PasswordAutofillUITests.swift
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

final class PasswordAutofillUITests: UITestCase {

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let username = "test@example.com"
    // UserSession's default foreground authentication timeout.
    private let authenticationSessionTimeout: TimeInterval = 15

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissAddressBarEditing()
        app.resetPasswords()
    }

    func testGeneratedPasswordCanBeSavedAndAutofilledIntoStandardAndMultistepForms() throws {
        let fixture = PasswordAutofillFixture()
        try fixture.start()
        defer { fixture.stop() }

        var signupCredentials: PasswordAutofillFixture.Credentials?
        XCTContext.runActivity(named: "Generate and save credentials during signup") { _ in
            app.openURL(fixture.signupURL, expecting: "Password generation during signup")
            app.enterWebFormText(username, inFieldNamed: "Email")
            app.focusSecureWebFormField(named: "Password")

            XCTAssertTrue(
                app.descendants(matching: .any)["Autofill.PasswordGeneration.Prompt"]
                    .waitForExistence(timeout: UITestTimeouts.navigation),
                "Password-generation prompt did not appear.")
            assertWebInputDismissed()
            app.buttons["Autofill.PasswordGeneration.UseGeneratedPassword"].tapWhenHittable(in: app)
            app.submitWebForm(buttonNamed: "Sign up")
            app.assertPageContains("Signup captured")
            signupCredentials = fixture.submittedSignupCredentials
        }

        guard let signupCredentials else {
            XCTFail("Signup fixture did not capture the generated credentials.")
            return
        }
        XCTAssertTrue(signupCredentials.username == username, "Signup fixture captured a different username.")
        assertFixtureRejectsIncorrectPassword(at: fixture.standardLoginURL, username: username)

        let vaultClosedAt = XCTContext.runActivity(named: "Verify generated credentials were saved") { _ in
            app.openPasswordManagerFromBrowsingMenu()
            app.authenticateForPasswordAccess(using: springboard)

            let item = app.passwordItem(named: fixture.credentialDomain)
            XCTAssertTrue(
                item.waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Generated credential was not saved for the fixture origin.")
            XCTAssertTrue(
                item.staticTexts[username].exists,
                "Generated credential did not retain the signup email.")
            item.tapWhenHittable(in: app)
            app.buttons["Autofill.Passwords.Details.TogglePasswordVisibility"].tapWhenHittable(in: app)
            XCTAssertTrue(
                app.staticTexts[signupCredentials.password].waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Saved password did not match the password submitted by the generated-password signup.")
            app.buttons["Autofill.Passwords.Details.TogglePasswordVisibility"].tapWhenHittable(in: app)
            app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app)
            XCTAssertTrue(
                app.passwordItem(named: fixture.credentialDomain).waitForExistence(timeout: UITestTimeouts.elementExistence),
                "Passwords list did not reappear after verifying the saved credential.")
            app.closePasswordManagerToBrowser()
            // Leaving the authenticated password list refreshes the session.
            return ProcessInfo.processInfo.systemUptime
        }

        let standardAuthenticationAt = XCTContext.runActivity(named: "Autofill and submit the standard login form") { _ in
            app.openURL(fixture.standardLoginURL, expecting: "Sign in form")
            waitForForegroundAuthenticationToExpire(since: vaultClosedAt)
            app.selectSavedPassword(username: username)
            app.authenticateForSavedPasswordFill(using: springboard)
            let authenticatedAt = ProcessInfo.processInfo.systemUptime
            app.assertPageContains("Standard credentials match")
            return authenticatedAt
        }

        XCTContext.runActivity(named: "Autofill and submit the multistep login form") { _ in
            app.openURL(fixture.multistepLoginURL, expecting: "Log in")
            waitForForegroundAuthenticationToExpire(since: standardAuthenticationAt)
            app.selectSavedPassword(username: username)
            app.authenticateForSavedPasswordFill(using: springboard)

            // Autofill must invoke the fixture's Continue handler; a manual tap would hide a regression.
            XCTAssertTrue(
                app.webViews.secureTextFields["Password"].waitForExistence(timeout: UITestTimeouts.navigation),
                "Autofill did not advance the multistep form to the Password step.")
            app.focusSecureWebFormField(named: "Password")
            app.selectSavedPassword(username: username)
            app.assertPageContains("Multistep credentials match")
        }
    }

    private func waitForForegroundAuthenticationToExpire(
        since authenticatedAt: TimeInterval,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(app.state, .runningForeground, "App left the foreground before session expiry.", file: file, line: line)
        let remaining = authenticatedAt + authenticationSessionTimeout - ProcessInfo.processInfo.systemUptime
        if remaining > 0 {
            Thread.sleep(forTimeInterval: remaining)
        }
        XCTAssertEqual(app.state, .runningForeground, "App left the foreground while waiting for session expiry.", file: file, line: line)
    }

    private func assertFixtureRejectsIncorrectPassword(at url: String, username: String) {
        guard let url = URL(string: url) else {
            XCTFail("Password fixture URL was invalid.")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: "known-incorrect-password")
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        let responseReceived = expectation(description: "Incorrect password response")
        var responseBody: String?
        var responseError: Error?
        URLSession.shared.dataTask(with: request) { data, _, error in
            responseBody = data.flatMap { String(data: $0, encoding: .utf8) }
            responseError = error
            responseReceived.fulfill()
        }.resume()
        wait(for: [responseReceived], timeout: UITestTimeouts.navigation)

        guard let responseBody else {
            XCTFail("Password fixture did not return a mismatch response: \(responseError?.localizedDescription ?? "empty response").")
            return
        }
        XCTAssertTrue(responseBody.contains("Standard credentials mismatch"), "Password fixture did not reject an incorrect password.")
        XCTAssertFalse(responseBody.contains("Standard credentials match"), "Password fixture mismatch response also contained the success marker.")
    }

    private func assertWebInputDismissed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: UITestTimeouts.elementExistence),
            "Web form keyboard remained above the native prompt.", file: file, line: line)
        XCTAssertTrue(
            app.toolbars["Toolbar"].waitForNonExistence(timeout: UITestTimeouts.elementExistence),
            "Web form input accessory remained above the native prompt.", file: file, line: line)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Password-generation prompt with web input dismissed"
        screenshot.lifetime = .deleteOnSuccess
        add(screenshot)
    }

}
