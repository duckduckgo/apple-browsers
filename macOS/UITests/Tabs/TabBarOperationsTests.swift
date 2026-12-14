//
//  TabBarOperationsTests.swift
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

/// Opening, closing, dragging and overflowing tabs from the tab bar.
/// Dragging a tab out into a new window is covered by `PinnedTabsTests`.
class TabBarOperationsTests: UITestCase {

    private static let overflowTabCount = 40

    private var window: XCUIElement { app.windows.firstMatch }
    private var leftScrollButton: XCUIElement { window.buttons["TabBarViewController.leftScrollButton"] }
    private var rightScrollButton: XCUIElement { window.buttons["TabBarViewController.rightScrollButton"] }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = XCUIApplication.setUp()
        app.enforceSingleWindow()
    }

    // MARK: - Open and close

    func testNewTabButtonOpensTab_andCloseButtonClosesIt() {
        let tabCount = window.tabs.count

        hittableElement(in: window.buttons.matching(identifier: "NewTabButton")).click()
        XCTAssertTrue(window.wait(for: .keyPath(\.tabs.count, equalTo: tabCount + 1), timeout: UITests.Timeouts.elementExistence),
                      "Clicking the new tab button should open a tab")

        let selectedTab = window.tabs.element(matching: \.isSelected, equalTo: true)
        selectedTab.buttons["TabBarViewItem.closeButton"].clickAfterExistenceTestSucceeds()
        XCTAssertTrue(window.wait(for: .keyPath(\.tabs.count, equalTo: tabCount), timeout: UITests.Timeouts.elementExistence),
                      "Clicking the tab's close button should close it")
    }

    func testCmdTOpensTab_andCmdWClosesIt() {
        let tabCount = window.tabs.count

        app.openNewTab()
        XCTAssertTrue(window.wait(for: .keyPath(\.tabs.count, equalTo: tabCount + 1), timeout: UITests.Timeouts.elementExistence),
                      "Cmd+T should open a tab")

        app.closeCurrentTab()
        XCTAssertTrue(window.wait(for: .keyPath(\.tabs.count, equalTo: tabCount), timeout: UITests.Timeouts.elementExistence),
                      "Cmd+W should close the tab")
    }

    // MARK: - Dragging

    func testDraggingTabIntoAnotherOpenWindow_movesTabThere() {
        app.openSite(pageTitle: "Page #1")

        app.openNewWindow()
        app.openSite(pageTitle: "Page #2")
        app.openNewTab()
        app.openSite(pageTitle: "Page #3")

        let secondWindow = app.windows.element(boundBy: 0)
        let firstWindow = app.windows.element(boundBy: 1)
        let firstWindowFrame = firstWindow.frame

        // Windows open on top of each other, so move the second one down to expose the first window's tab bar.
        let newTabButtonFrame = hittableElement(in: secondWindow.buttons.matching(identifier: "NewTabButton")).frame
        let secondWindowTitleBar = secondWindow.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: newTabButtonFrame.maxX + 30 - secondWindow.frame.minX, dy: newTabButtonFrame.midY - secondWindow.frame.minY))
        secondWindowTitleBar.click(forDuration: 0.5, thenDragTo: secondWindowTitleBar.withOffset(CGVector(dx: 0, dy: 300)))
        let secondWindowFrame = secondWindow.frame
        XCTAssertGreaterThan(secondWindowFrame.minY, firstWindowFrame.minY + 100, "The second window should have moved out of the way")

        let draggedTab = secondWindow.tabs.element(matching: \.isSelected, equalTo: true)
        let dropPoint = firstWindow.tabs.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        draggedTab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click(forDuration: 0.5, thenDragTo: dropPoint, withVelocity: .slow, thenHoldForDuration: 0.5)

        let tabsMoved = NSPredicate { _, _ in
            self.tabCount(inWindowWithFrame: firstWindowFrame) == 2 && self.tabCount(inWindowWithFrame: secondWindowFrame) == 1
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tabsMoved, object: nil)], timeout: UITests.Timeouts.elementExistence),
                       .completed,
                       "The dragged tab should move to the first window (tabs in the first window: \(tabCount(inWindowWithFrame: firstWindowFrame)), " +
                       "in the second: \(tabCount(inWindowWithFrame: secondWindowFrame)))")
    }

    // MARK: - Overflow

    func testTabBarOverflow_showsScrollButtons_andNewTabButtonStillWorks() {
        openTabsUntilTheTabBarOverflows()
        XCTAssertTrue(leftScrollButton.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The left scroll button should appear")
        XCTAssertTrue(rightScrollButton.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The right scroll button should appear")

        app.openSite(pageTitle: "Tab opened before the button")
        hittableElement(in: window.buttons.matching(identifier: "NewTabButton")).click()

        let newTab = window.tabs.element(matching: \.isSelected, equalTo: true)
        XCTAssertTrue(newTab.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The new tab should be selected")
        XCTAssertNotEqual(newTab.title, "Tab opened before the button", "The new tab button should open a tab in the overflowing tab bar")
        XCTAssertTrue(rightScrollButton.wait(for: .keyPath(\.isEnabled, equalTo: false), timeout: UITests.Timeouts.elementExistence),
                      "The new tab should be scrolled into view at the end of the tab bar")
    }

    func testTabBarScrollButtons_scrollToTheStartAndTheEnd() {
        openTabsUntilTheTabBarOverflows()
        XCTAssertTrue(leftScrollButton.waitForExistence(timeout: UITests.Timeouts.elementExistence), "The tab bar should show scroll buttons")
        XCTAssertTrue(rightScrollButton.wait(for: .keyPath(\.isEnabled, equalTo: false), timeout: UITests.Timeouts.elementExistence),
                      "The tab bar should start scrolled to the end, where the last tab opened")

        clickRepeatedly(leftScrollButton, until: { !leftScrollButton.isEnabled })
        XCTAssertFalse(leftScrollButton.isEnabled, "The left scroll button should bring the tab bar to its start")
        XCTAssertTrue(rightScrollButton.isEnabled, "The tab bar should be able to scroll right from its start")

        clickRepeatedly(rightScrollButton, until: { !rightScrollButton.isEnabled })
        XCTAssertFalse(rightScrollButton.isEnabled, "The right scroll button should bring the tab bar to its end")
        XCTAssertTrue(leftScrollButton.isEnabled, "The tab bar should be able to scroll left from its end")
    }

    func testTabsCanBeReordered_inAnOverflowingTabBar() {
        openTabsUntilTheTabBarOverflows()
        app.openSite(pageTitle: "Tab A")
        app.openNewTab()
        app.openSite(pageTitle: "Tab B")
        app.openNewTab()
        app.openSite(pageTitle: "Tab C")

        let tabA = window.tabs["Tab A"]
        let tabC = window.tabs["Tab C"]
        XCTAssertTrue(tabA.waitForExistence(timeout: UITests.Timeouts.elementExistence) && tabA.isHittable, "Tab A should be in view")
        XCTAssertTrue(tabC.waitForExistence(timeout: UITests.Timeouts.elementExistence) && tabC.isHittable, "Tab C should be in view")
        XCTAssertLessThan(tabA.frame.minX, tabC.frame.minX)

        tabC.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click(forDuration: 0.5, thenDragTo: tabA.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))

        let reordered = NSPredicate { _, _ in tabC.exists && tabA.exists && tabC.frame.minX < tabA.frame.minX }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reordered, object: nil)], timeout: UITests.Timeouts.elementExistence),
                       .completed,
                       "Tab C should end up before Tab A after dragging it there")
    }

    // MARK: - Utilities

    private func openTabsUntilTheTabBarOverflows() {
        for _ in 0..<Self.overflowTabCount {
            app.openNewTab()
        }
    }

    private func hittableElement(in query: XCUIElementQuery) -> XCUIElement {
        let deadline = Date().addingTimeInterval(UITests.Timeouts.elementExistence)
        repeat {
            if let element = query.allElementsBoundByIndex.first(where: \.isHittable) {
                return element
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        XCTFail("No hittable element in \(query)")
        return query.firstMatch
    }

    private func tabCount(inWindowWithFrame frame: CGRect) -> Int {
        app.windows.allElementsBoundByIndex.first { $0.frame == frame && $0.tabs.firstMatch.exists }?.tabs.count ?? 0
    }

    private func clickRepeatedly(_ button: XCUIElement, until condition: () -> Bool) {
        var clicks = 0
        while !condition() && clicks < 40 {
            button.click()
            clicks += 1
        }
    }
}
