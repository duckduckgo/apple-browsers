//
//  IPadDuckAIBarControlsUITests.swift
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

final class IPadDuckAIBarControlsUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "internalUser": true,
            // A retry can reuse the app-group preference changed by the Settings picker.
            "duckAI.searchInput": false,
        ]
    }

    func testDuckAIBarControlsAppearOnlyAfterSwitchingToDuckAIMode() throws {
        let dictationPrompt = app.alerts["Enable Dictation?"]
        if dictationPrompt.waitForExistence(timeout: 5) {
            dictationPrompt.buttons["Not Now"].tap()
        }
        app.dismissLaunchKeyboard()

        app.browserWindow.buttons["Browser.OmniBar.Button.BrowsingMenu"].tapWhenHittable(in: app)
        app.buttons["Settings"].tapWhenHittable(in: app)

        let settings = app.navigationBars["Settings"]
        let aiFeatures = app.navigationBars["AI Features"]
        let settingsList = try settingsSheetList(under: settings)
        let aiFeaturesRow = settingsList.staticTexts["AI Features"]
        settingsList.swipeUpToReveal(aiFeaturesRow, timeout: UITestTimeouts.navigation)
        aiFeaturesRow.tap()

        let aiFeaturesList = try settingsSheetList(under: aiFeatures)
        let searchAndDuckAI = aiFeaturesList.buttons["Settings.AIFeatures.Picker.SearchAndDuckAI"]
        aiFeaturesList.swipeUpToReveal(searchAndDuckAI, timeout: UITestTimeouts.navigation)
        searchAndDuckAI.tapWhenHittable(in: app)
        aiFeatures.buttons["Settings"].tapWhenHittable(in: app)
        settings.buttons["Settings.Button.Done"].tapWhenHittable(in: app)

        app.searchEntry.tapWhenHittable(in: app)
        let buttons = app.browserWindow.buttons
        let searchMode = buttons["Browser.OmniBar.Button.ModeToggle.Search"]
        let duckAIMode = buttons["Browser.OmniBar.Button.ModeToggle.AIChat"]
        XCTAssertTrue(searchMode.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(duckAIMode.isHittableInAppWindow(in: app))

        let model = buttons["AIChat.Omnibar.iPad.ModelPicker"]
        let reasoning = buttons["AIChat.Omnibar.iPad.ReasoningPicker"]
        let tool = buttons["AIChat.Omnibar.iPad.ToolPicker"]
        let attach = buttons["AIChat.Omnibar.iPad.Attach"]
        XCTAssertFalse(model.exists && model.isHittable)
        XCTAssertFalse(reasoning.exists && reasoning.isHittable)
        XCTAssertFalse(tool.exists && tool.isHittable)
        XCTAssertFalse(attach.exists && attach.isHittable)

        duckAIMode.tap()
        XCTAssertTrue(model.wait(for: NSPredicate(format: "isHittable == true"), timeout: 20), "Duck.ai did not load the model picker.")
        XCTAssertTrue(reasoning.isHittable)
        XCTAssertTrue(tool.isHittable)
        XCTAssertTrue(attach.isHittable)
    }

    private func settingsSheetList(under navigationBar: XCUIElement) throws -> XCUIElement {
        XCTAssertTrue(navigationBar.waitForExistence(timeout: UITestTimeouts.navigation))
        let frame = app.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        // The browser's tab strip is still exposed as a collection behind the form sheet.
        return try XCTUnwrap(app.collectionViews.allElementsBoundByIndex.first { $0.frame.contains(center) })
    }
}
