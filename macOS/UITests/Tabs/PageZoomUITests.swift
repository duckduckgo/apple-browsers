//
//  PageZoomUITests.swift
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

final class PageZoomUITests: UITestCase {

    private struct LayoutWidthNotReached: Error {}

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.enforceSingleWindow()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        try super.tearDownWithError()
    }

    func testViewMenuZoomInOutAndActualSizeChangePageLayoutWidth() throws {
        let title = "Zoom \(UITests.randomPageTitle(length: 6))"
        let url = UITests.simpleServedPage(titled: title, body: """
        <p id="width"></p>
        <script>
        const show = () => { document.getElementById('width').textContent = 'layout-width=' + window.innerWidth }
        show()
        window.addEventListener('resize', show)
        </script>
        """)
        app.addressBar.pasteURL(url, pressingEnter: true)
        XCTAssertTrue(app.windows.firstMatch.webViews[title].waitForExistence(timeout: UITests.Timeouts.localTestServer))
        let originalWidth = try waitForLayoutWidth(timeout: UITests.Timeouts.localTestServer) { _ in true }

        chooseViewMenuItem("Zoom In")
        let zoomedInWidth = try waitForLayoutWidth { $0 < originalWidth }
        XCTAssertLessThan(zoomedInWidth, originalWidth, "Zooming in should shrink the CSS layout width")

        chooseViewMenuItem("Actual Size")
        _ = try waitForLayoutWidth { $0 == originalWidth }

        chooseViewMenuItem("Zoom Out")
        let zoomedOutWidth = try waitForLayoutWidth { $0 > originalWidth }
        XCTAssertGreaterThan(zoomedOutWidth, originalWidth, "Zooming out should grow the CSS layout width")
    }

    private func chooseViewMenuItem(_ title: String) {
        app.menuBarItems["View"].click()
        app.menuItems[title].clickAfterExistenceTestSucceeds()
    }

    /// Returns the first width the page reports that satisfies `accept`, since the page reports it asynchronously after a resize.
    private func waitForLayoutWidth(timeout: TimeInterval = UITests.Timeouts.elementExistence,
                                    accepting accept: @escaping (Int) -> Bool) throws -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let texts = app.windows.firstMatch.webViews.firstMatch.staticTexts.allElementsBoundByIndex
            for text in texts {
                let value = (text.value as? String) ?? text.label
                if value.hasPrefix("layout-width="), let width = Int(value.dropFirst("layout-width=".count)), accept(width) {
                    return width
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("The page never reported an accepted layout width")
        throw LayoutWidthNotReached()
    }
}
