//
//  UITestOverridesUITests.swift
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

final class UITestOverridesUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        [
            "featureFlags.uiTestFeatureFlag": true,
            "experiments.uiTestExperiment": "treatment"
        ]
    }

    func testLaunchOverridesEnableFeatureAndSetExperimentCohort() {
        app.dismissLaunchKeyboard()
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        app.buttons["Browser.Menu.Settings"].tapWhenHittable(in: app)

        let options = app.buttons["Settings.Debug.AllOptions"]
        for _ in 0..<8 where !options.isHittable {
            app.swipeUp()
        }
        options.tapWhenHittable(in: app)

        let debug = app.descendants(matching: .any)["Debug.List"]
        XCTAssertTrue(debug.waitForExistence(timeout: UITestTimeouts.navigation))
        let overrides = debug.descendants(matching: .any)["Debug.Screen.UITestOverrides"]
        for _ in 0..<8 where !overrides.isHittable {
            debug.swipeUp()
        }
        overrides.tapWhenHittable(in: app)

        let flag = app.staticTexts["ui-test-override-ff-value"]
        let cohort = app.staticTexts["ui-test-override-experiment-value"]
        XCTAssertTrue(flag.waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertEqual(flag.label, "ENABLED")
        XCTAssertTrue(cohort.waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertEqual(cohort.label, "treatment")
    }
}
