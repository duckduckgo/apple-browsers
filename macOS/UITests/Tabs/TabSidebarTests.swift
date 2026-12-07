//
//  TabSidebarTests.swift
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

/// The vertical tab sidebar: turning it on and off, selecting, opening, closing and pinning tabs, and collapsing it to a rail.
final class TabSidebarTests: UITestCase {

    private enum Identifiers {
        static let sidebar = "TabSidebar"
        static let tab = "TabSidebar.tab"
        static let pinnedTab = "TabSidebar.pinnedTab"
        static let newTabButton = "TabSidebar.newTabButton"
        static let toggleButton = "TabSidebar.ToggleButton"
        static let optionsButton = "TabSidebar.OptionsButton"
    }

    private enum Titles {
        static let showTabsVertically = "Show Tabs Vertically"
        static let showTabsHorizontally = "Show Tabs Horizontally"
        static let collapse = "Collapse Tab Sidebar"
        static let expand = "Expand Tab Sidebar"
        static let closeTab = "Close Tab"
    }

    private var window: XCUIElement { app.windows.firstMatch }
    private var sidebar: XCUIElement { window.descendants(matching: .any)[Identifiers.sidebar] }
    private var rows: XCUIElementQuery { sidebar.buttons.matching(identifier: Identifiers.tab) }
    private var pinnedRows: XCUIElementQuery { sidebar.buttons.matching(identifier: Identifiers.pinnedTab) }
    private var newTabButton: XCUIElement { sidebar.buttons[Identifiers.newTabButton] }
    private var toggleButton: XCUIElement { window.buttons[Identifiers.toggleButton] }
    private var optionsButton: XCUIElement { window.buttons[Identifiers.optionsButton] }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp(featureFlags: ["verticalTabs": true])
        app.enforceSingleWindow()
        app.resetPinnedTabs()
        showTabsVertically()
    }

    override func tearDownWithError() throws {
        // The setting persists between launches; leave the next test the horizontal tab bar.
        if let app, app.state == .runningForeground, sidebar.exists {
            showTabsHorizontally()
        }
        app?.terminate()
        try super.tearDownWithError()
    }

    func testShowTabsVertically_replacesTabBarWithSidebar() {
        XCTAssertTrue(sidebar.exists)
        XCTAssertFalse(window.tabs.firstMatch.exists, "The horizontal tab bar should be hidden")
        XCTAssertEqual(rows.count, 1)

        showTabsHorizontally()

        XCTAssertTrue(window.tabs.firstMatch.waitForExistence(timeout: UITests.Timeouts.elementExistence),
                      "The horizontal tab bar should come back")
    }

    func testNewTabButton_addsSelectedRow() {
        let count = rows.count

        newTabButton.clickAfterExistenceTestSucceeds()

        XCTAssertTrue(rows.wait(for: \.count, equals: count + 1, timeout: UITests.Timeouts.elementExistence))
        XCTAssertTrue(rows.element(boundBy: count).wait(for: \.isSelected, equals: true, timeout: UITests.Timeouts.elementExistence),
                      "The new tab should be selected")
    }

    func testClickingRow_selectsItsTab() {
        openPage(titled: "Sidebar First")
        app.openNewTab()
        openPage(titled: "Sidebar Second")
        XCTAssertTrue(rows["Sidebar Second"].wait(for: \.isSelected, equals: true, timeout: UITests.Timeouts.elementExistence))

        rows["Sidebar First"].clickAfterExistenceTestSucceeds()

        XCTAssertTrue(rows["Sidebar First"].wait(for: \.isSelected, equals: true, timeout: UITests.Timeouts.elementExistence))
        XCTAssertFalse(rows["Sidebar Second"].isSelected)
        XCTAssertTrue(window.webViews["Sidebar First"].waitForExistence(timeout: UITests.Timeouts.elementExistence))
    }

    func testCloseTabFromContextMenu_removesRow() {
        newTabButton.clickAfterExistenceTestSucceeds()
        XCTAssertTrue(rows.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence))

        rows.element(boundBy: 1).rightClick()
        contextMenuItem(Titles.closeTab).clickAfterExistenceTestSucceeds()

        XCTAssertTrue(rows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence))
    }

    func testPinningTab_movesItToPinnedSection() {
        openPage(titled: "Sidebar Pinned")
        XCTAssertEqual(pinnedRows.count, 0)

        app.pinCurrentTab()

        XCTAssertTrue(pinnedRows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence))
        XCTAssertFalse(rows["Sidebar Pinned"].exists, "A pinned tab leaves the tab list")

        app.unpinCurrentTab()

        XCTAssertTrue(pinnedRows.wait(for: \.count, equals: 0, timeout: UITests.Timeouts.elementExistence))
        XCTAssertTrue(rows["Sidebar Pinned"].waitForExistence(timeout: UITests.Timeouts.elementExistence))
    }

    func testToggleButtonAndShortcut_collapseAndExpandSidebar() {
        XCTAssertTrue(optionsButton.exists, "The open sidebar shows its options button")

        toggleButton.clickAfterExistenceTestSucceeds()

        assertToggleTitle(Titles.expand)
        XCTAssertTrue(optionsButton.waitForNonExistence(timeout: UITests.Timeouts.elementExistence), "The rail hides the options button")
        XCTAssertEqual(rows.count, 1, "The rail still lists the tabs")

        app.typeKey("l", modifierFlags: [.command, .shift])

        assertToggleTitle(Titles.collapse)
        XCTAssertTrue(optionsButton.waitForExistence(timeout: UITests.Timeouts.elementExistence))
    }

    func testDraggingRow_reordersTabs() {
        openPage(titled: "Sidebar First")
        app.openNewTab()
        openPage(titled: "Sidebar Second")
        XCTAssertEqual(rows.element(boundBy: 0).label, "Sidebar First")

        let start = rows["Sidebar Second"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = rows["Sidebar First"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        start.click(forDuration: 0.5, thenDragTo: end)

        let movedFirst = NSPredicate(format: "label == %@", "Sidebar Second")
        XCTAssertTrue(rows.element(boundBy: 0).wait(for: movedFirst, timeout: UITests.Timeouts.elementExistence),
                      "Dragging a row above another should move its tab there")
    }

    func testDraggingRowOutOfSidebar_movesTabToNewWindow() {
        openPage(titled: "Sidebar Stays")
        app.openNewTab()
        openPage(titled: "Sidebar Leaves")

        let row = rows["Sidebar Leaves"]
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.click(forDuration: 0.5, thenDragTo: start.withOffset(CGVector(dx: 400, dy: 0)))

        XCTAssertTrue(app.windows.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence),
                      "Dropping a row away from the sidebar should open its tab in a new window")
        app.closeWindow()
        XCTAssertTrue(app.windows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence))
    }

    func testNewWindow_opensInLastLayoutChosen() {
        toggleButton.clickAfterExistenceTestSucceeds()
        assertToggleTitle(Titles.expand)

        app.openNewWindow()
        XCTAssertTrue(app.windows.wait(for: \.count, equals: 2, timeout: UITests.Timeouts.elementExistence))

        assertToggleTitle(Titles.expand)
        app.closeWindow()
        XCTAssertTrue(app.windows.wait(for: \.count, equals: 1, timeout: UITests.Timeouts.elementExistence))
    }

    // MARK: - Helpers

    private func showTabsVertically() {
        if !sidebar.exists {
            let tab = window.tabs.firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The horizontal tab bar should show a tab")
            tab.rightClick()
            app.menuItems[Titles.showTabsVertically].clickAfterExistenceTestSucceeds()
            XCTAssertTrue(sidebar.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The tab sidebar should appear")
        }
        expandSidebarIfNeeded()
    }

    private func showTabsHorizontally() {
        expandSidebarIfNeeded()
        optionsButton.clickAfterExistenceTestSucceeds()
        app.menuItems[Titles.showTabsHorizontally].clickAfterExistenceTestSucceeds()
        XCTAssertTrue(sidebar.waitForNonExistence(timeout: UITests.Timeouts.elementExistence), "The tab sidebar should go away")
    }

    /// New windows open in the last layout chosen, so a test that collapses the sidebar would otherwise leak into the next.
    private func expandSidebarIfNeeded() {
        XCTAssertTrue(toggleButton.waitForExistence(timeout: UITests.Timeouts.elementExistence))
        if hasTitle(toggleButton, Titles.expand) {
            toggleButton.click()
            assertToggleTitle(Titles.collapse)
        }
    }

    /// `app.openURL` waits on the horizontal tab bar, which sidebar mode hides.
    private func openPage(titled title: String) {
        let addressBar = app.addressBar
        XCTAssertTrue(addressBar.waitForExistence(timeout: UITests.Timeouts.elementExistence))
        addressBar.pasteURL(UITests.simpleServedPage(titled: title), pressingEnter: true)
        XCTAssertTrue(window.webViews[title].waitForExistence(timeout: UITests.Timeouts.localTestServer))
    }

    /// The main menu has items with the same titles, so pick the one on screen.
    private func contextMenuItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let items = app.menuItems.matching(identifier: title)
        let deadline = Date().addingTimeInterval(UITests.Timeouts.elementExistence)
        repeat {
            for index in 0..<items.count where items.element(boundBy: index).isHittable {
                return items.element(boundBy: index)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        XCTFail("No visible \"\(title)\" menu item", file: file, line: line)
        return items.firstMatch
    }

    private func assertToggleTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "title == %@ OR label == %@", title, title)
        XCTAssertTrue(window.buttons[Identifiers.toggleButton].wait(for: predicate, timeout: UITests.Timeouts.elementExistence),
                      "The sidebar toggle should read \"\(title)\"", file: file, line: line)
    }

    private func hasTitle(_ element: XCUIElement, _ title: String) -> Bool {
        element.title == title || element.label == title
    }
}
