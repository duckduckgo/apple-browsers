//
//  BookmarkAllTabsTests.swift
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

final class BookmarkAllTabsTests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.resetBookmarks()
        app.enforceSingleWindow()
    }

    override func tearDownWithError() throws {
        app?.terminate()
        try super.tearDownWithError()
    }

    func testBookmarkAllTabsCreatesFolderHoldingEveryOpenPage() {
        let first = "Alpha \(UITests.randomPageTitle(length: 6))"
        let second = "Beta \(UITests.randomPageTitle(length: 6))"
        let folderName = "Folder \(UITests.randomPageTitle(length: 6))"

        app.openSite(pageTitle: first)
        app.openNewTab()
        app.openSite(pageTitle: second)

        app.typeKey("d", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.addBookmarkAlertAddButton.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The Bookmark All Tabs dialog should open")
        // The folder name field is focused when the dialog appears and holds a default name.
        app.typeKey("a", modifierFlags: .command)
        app.typeText(folderName)
        app.addBookmarkAlertAddButton.click()

        app.bookmarksMenu.click()
        let folderItem = app.menuItems[folderName]
        XCTAssertTrue(folderItem.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The Bookmarks menu should list the new folder")
        folderItem.hover()
        XCTAssertTrue(folderItem.menuItems[first].waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The folder should contain the first tab's page")
        XCTAssertTrue(folderItem.menuItems[second].exists, "The folder should contain the second tab's page")
        app.typeKey(.escape, modifierFlags: [])
    }
}
