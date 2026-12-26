//
//  XCUIApplication+CreditCards.swift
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

    func openCreditCards(file: StaticString = #filePath, line: UInt = #line) {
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
        buttons["Autofill.Settings.CreditCards"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            navigationBars["Credit Cards"].waitForExistence(timeout: UITestTimeouts.navigation),
            "Credit Cards did not appear.", file: file, line: line)
    }

    func closeCreditCards(file: StaticString = #filePath, line: UInt = #line) {
        // BackButton is UIKit's standard navigation control; Credit Cards has no separate app-owned back action.
        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            descendants(matching: .any)["Autofill.Settings.List"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Passwords & Autofill settings did not reappear.", file: file, line: line)

        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            descendants(matching: .any)["Settings.List.Main"]
                .waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Settings did not reappear after closing Credit Cards.", file: file, line: line)
        buttons["Settings.Button.Done"].tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            searchEntry.waitForHittableInAppWindow(in: self, timeout: UITestTimeouts.elementExistence),
            "Browser did not reappear after dismissing Settings.", file: file, line: line)
    }

    func authenticateForCreditCardAccessIfNeeded(
        using springboard: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let reason = springboard.staticTexts["Unlock device to access credit cards"]
        guard reason.waitForExistence(timeout: 3) else { return }
        let passcodeField = springboard.secureTextFields.firstMatch
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(
            reason: reason,
            passcodeField: passcodeField,
            file: file,
            line: line)
    }

    func addCreditCard(
        number: String,
        securityCode: String,
        cardholderName: String,
        nickname: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let addCard = buttons["Autofill.CreditCards.AddEmptyState"]
        guard addCard.wait(for: NSPredicate(format: "isHittable == true"), timeout: UITestTimeouts.navigation),
              addCard.label == "Add Card" else {
            XCTFail("The empty credit-card list did not show its Add Card action.", file: file, line: line)
            return
        }
        addCard.tap()
        textFields["Field_CardNumber"]
            .enterText(number, file: file, line: line)
        textFields["Field_SecurityCode"]
            .enterText(securityCode, file: file, line: line)
        textFields["Field_CardName"]
            .enterText(cardholderName, file: file, line: line)
        let nicknameField = textFields["Field_CardNickname"]
        descendants(matching: .any)["Autofill.CreditCards.Details.List"]
            .swipeUpToReveal(nicknameField, file: file, line: line)
        nicknameField
            .enterText(nickname, file: file, line: line)
        buttons["Autofill.CreditCards.Save"].tapWhenHittable(in: self, file: file, line: line)

        XCTAssertTrue(
            creditCardItem(named: nickname).waitForExistence(timeout: UITestTimeouts.navigation),
            "Saved credit card '\(nickname)' did not appear.", file: file, line: line)
    }

    func creditCardItem(named name: String) -> XCUIElement {
        // The row ID identifies the app-owned control; its title is content under test.
        buttons.matching(identifier: "Autofill.CreditCards.Item")
            .containing(.staticText, identifier: name)
            .firstMatch
    }

    func assertCreditCard(named name: String, number: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = creditCardItem(named: name)
        descendants(matching: .any)["Autofill.CreditCards.List"]
            .scrollVerticallyToReveal(item, file: file, line: line)
        XCTAssertTrue(item.waitForExistence(timeout: UITestTimeouts.elementExistence), "Credit card '\(name)' did not appear.", file: file, line: line)
        item.tapWhenHittable(in: self, file: file, line: line)
        XCTAssertTrue(
            staticTexts[number].waitForExistence(timeout: UITestTimeouts.elementExistence),
            "Credit card '\(name)' did not show number '\(number)'.", file: file, line: line)
        // BackButton is UIKit's standard navigation control; Credit Cards has no separate app-owned back action.
        navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: self, file: file, line: line)
    }
}
