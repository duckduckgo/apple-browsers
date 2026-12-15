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

    private let timeout = UITestTimeouts.navigation
    private let signupURL = "https://duckduckgo.com/email/"

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissLaunchKeyboard()
    }

    func testEnablingEmailProtectionFromSettingsOpensSignupPage() {
        XCTContext.runActivity(named: "Open Email Protection from Settings") { _ in
            app.browserWindow.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
            app.buttons["Settings"].tapWhenHittable(in: app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: timeout))

            let emailProtection = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Email Protection"))
                .firstMatch
            if emailProtection.isHittable {
                emailProtection.tapWhenHittable(in: app)
                let enableEmailProtection = app.buttons["Enable Email Protection"]
                XCTAssertTrue(
                    enableEmailProtection.waitForExistence(timeout: timeout),
                    "Email Protection did not show the signed-out enable action.")
                enableEmailProtection.tapWhenHittable(in: app)
            } else {
                app.swipeUp()
                app.swipeUp()
                XCTAssertTrue(
                    emailProtection.waitForHittableInAppWindow(in: app, timeout: timeout),
                    "Email Protection setting was not visible after scrolling.")
                emailProtection.tapWhenHittable(in: app)
            }
        }

        XCTContext.runActivity(named: "Verify Email Protection signup page and address") { _ in
            app.assertPageContains("Email protection, simplified.")
            XCTAssertTrue(app.searchEntry.waitForExistence(timeout: timeout))
            app.searchEntry.tapWhenHittable(in: app)

            let signupURLIsVisible = NSPredicate { object, _ in
                guard let addressBar = object as? XCUIElement,
                      let address = addressBar.value as? String else { return false }
                return address == self.signupURL
            }
            XCTAssertTrue(
                app.searchEntry.wait(for: signupURLIsVisible, timeout: timeout),
                "Expected the Email Protection signup URL \(signupURL) in the address bar.")
        }
    }
}
