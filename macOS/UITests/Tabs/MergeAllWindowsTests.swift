//
//  MergeAllWindowsTests.swift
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

final class MergeAllWindowsTests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.enforceSingleWindow()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        try super.tearDownWithError()
    }

    func testMergeAllWindowsMovesTabsOfOtherWindowsIntoOne() {
        let first = "First \(UITests.randomPageTitle(length: 6))"
        let second = "Second \(UITests.randomPageTitle(length: 6))"

        app.openSite(pageTitle: first)
        app.openNewWindow()
        XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "A second window should open")
        app.openSite(pageTitle: second)

        app.menuBarItems["Window"].click()
        app.menuItems["Merge All Windows"].clickAfterExistenceTestSucceeds()

        XCTAssertTrue(app.windows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence),
                      "Only one window should remain, found \(app.windows.count)")
        let tabs = app.windows.firstMatch.tabs
        XCTAssertTrue(tabs.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence),
                      "The merged window should hold both tabs, found \(tabs.count)")
        XCTAssertTrue(tabs.matching(NSPredicate(format: "title == %@", first)).firstMatch.exists, "The first window's tab should survive the merge")
        XCTAssertTrue(tabs.matching(NSPredicate(format: "title == %@", second)).firstMatch.exists, "The second window's tab should survive the merge")
    }
}
