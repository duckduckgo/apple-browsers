//
//  SwipeTabsUITests.swift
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

final class SwipeTabsUITests: UITestCase {

    func testWhenSwipingAcrossAddressBarThenPreviousTabIsSelectedAndAddressBarNavigates() throws {
        let site = try localWebsite()
        site.open(.first, in: app)
        app.openNewTab()
        site.open(.second, in: app)

        let addressBar = app.searchEntry
        XCTAssertTrue(addressBar.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation))
        let window = app.browserWindow
        let addressBarY = (addressBar.frame.midY - window.frame.minY) / window.frame.height
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: addressBarY))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: addressBarY))
        start.press(forDuration: 0.1, thenDragTo: end)

        app.assertPageContains(LocalUITestWebsite.Page.first.title)
        XCTAssertFalse(
            app.webViews.staticTexts[LocalUITestWebsite.Page.second.title].exists,
            "The second tab remained selected after swiping.")

        site.open(.child, in: app)
    }
}
