//
//  TabManagementUITests.swift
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

final class TabManagementUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        // Avoid XCTest's repeated animation-idle timeouts in tab context menus.
        [
            "debug.disableAnimations": true,
            "settings.keyboard.onNewTab": false,
        ]
    }

    func testWhenTabsAreCreatedSwitchedAndClosedThenRemainingTabIsPreserved() throws {
        let site = try localWebsite()
        let tabs = XCTContext.runActivity(named: "Create two tabs") { _ in
            site.open(.first, in: app)
            app.openNewTab()
            site.open(.second, in: app)

            app.openTabSwitcher()
            app.assertTabCount(2)
            let privacyTab = app.tabCell(at: 0)
            let searchTab = app.tabCell(at: 1)
            XCTAssertTrue(privacyTab.exists, "first tab is missing.")
            XCTAssertTrue(searchTab.exists, "second tab is missing.")
            return (privacy: privacyTab, search: searchTab)
        }

        XCTContext.runActivity(named: "Switch to the first tab") { _ in
            tabs.privacy.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.first.title)
            XCTAssertFalse(
                app.webViews.staticTexts[LocalUITestWebsite.Page.second.title].exists,
                "The other tab's page is still displayed.")
        }

        XCTContext.runActivity(named: "Close the other tab and preserve the selected tab") { _ in
            app.openTabSwitcher()
            tabs.search.buttons["TabSwitcher.Tab.Close"].tapWhenHittable(in: app)
            app.assertTabCount(1)
            XCTAssertTrue(
                tabs.search.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "The closed tab is still in the tab switcher.")
            XCTAssertTrue(tabs.privacy.exists, "Closing another tab removed the first tab.")
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.first.title)
        }
    }

    func testWhenNewWindowLinkOpensChildThenCloseAndBackReturnToParent() {
        let done = app.buttons["TabSwitcher.Button.Done"]
        let parentHeading = "A link that opens in a new window"
        let newWindowLink = app.webViews.links["Opens in new window"]
        let closeLink = app.webViews.links["Close"]

        app.openURL("https://privacy-test-pages.site", expecting: "Privacy Test Pages")
        let exampleLink = app.webViews.links["Links Open in New Window"]
        app.webViews.firstMatch.swipeUpToReveal(exampleLink, timeout: UITestTimeouts.navigation)
        exampleLink.tapWhenHittable(in: app)
        XCTAssertTrue(newWindowLink.waitForExistence(timeout: UITestTimeouts.navigation))
        app.openTabSwitcher()
        assertPrivateTabSwitcherCount("1 Private Tab")
        done.tapWhenHittable(in: app)

        XCTContext.runActivity(named: "Close the child using the page's Close link") { _ in
            newWindowLink.tapWhenHittable(in: app)
            XCTAssertTrue(closeLink.waitForExistence(timeout: UITestTimeouts.navigation))
            app.openTabSwitcher()
            assertPrivateTabSwitcherCount("2 Private Tabs")
            done.tapWhenHittable(in: app)

            XCTAssertTrue(closeLink.waitForExistence(timeout: UITestTimeouts.elementExistence))
            let closeFrame = closeLink.frame
            XCTAssertFalse(closeFrame.isEmpty)
            XCTAssertTrue(app.browserWindow.frame.contains(closeFrame))
            // XCTest can report the JavaScript link as non-hittable in a page-opened child tab.
            closeLink.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.assertPageContains(parentHeading)
        }

        XCTContext.runActivity(named: "Reopen the child and close it using browser Back") { _ in
            newWindowLink.tapWhenHittable(in: app)
            XCTAssertTrue(closeLink.waitForExistence(timeout: UITestTimeouts.navigation))
            app.openTabSwitcher()
            assertPrivateTabSwitcherCount("2 Private Tabs")
            done.tapWhenHittable(in: app)

            app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
            app.assertPageContains(parentHeading)
            app.openTabSwitcher()
            assertPrivateTabSwitcherCount("1 Private Tab")
            done.tapWhenHittable(in: app)
        }
    }

    private func assertPrivateTabSwitcherCount(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        // Fire Mode exposes the same count label on the normal-tabs badge instead of the text title.
        let count = app.browserWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "Expected the tab switcher to display '\(label)'.", file: file, line: line)
    }

    func testWhenBackIsTappedInChildTabThenChildClosesAndParentIsSelected() throws {
        let site = try localWebsite()
        let tabs = XCTContext.runActivity(named: "Create parent and reference tabs") { _ in
            site.open(.first, in: app)
            app.openNewTab()
            site.open(.second, in: app)
            app.openTabSwitcher()
            app.assertTabCount(2)
            let privacyTab = app.tabCell(at: 0)
            let searchTab = app.tabCell(at: 1)
            privacyTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.first.title)
            return (privacy: privacyTab, search: searchTab)
        }

        let childTab = XCTContext.runActivity(named: "Open a link in a child tab") { _ in
            let link = app.webViews.links[LocalUITestWebsite.childLinkTitle]
            XCTAssertTrue(
                link.wait(for: NSPredicate(format: "isHittable == true"), timeout: UITestTimeouts.elementExistence),
                "The link to open in a child tab is not tappable.")
            link.press(forDuration: 1)
            app.buttons["Browser.LinkMenu.OpenInNewTab"].tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.Page.child.title)

            // Verify a child was created, rather than navigating the parent in place.
            app.openTabSwitcher()
            app.assertTabCount(3)
            let parent = tabs.privacy.buttons["TabSwitcher.Tab.Open"]
            XCTAssertTrue(
                parent.label.contains(LocalUITestWebsite.Page.first.title),
                "Opening the child tab changed the parent's page.")
            // The child is inserted immediately after its parent, before the search tab.
            return app.tabCell(at: 1)
        }

        XCTContext.runActivity(named: "Go back to close the child tab and select its parent") { _ in
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)

            app.assertPageContains(LocalUITestWebsite.Page.first.title)
            app.openTabSwitcher()
            app.assertTabCount(2)
            XCTAssertTrue(tabs.privacy.exists)
            XCTAssertTrue(tabs.search.exists)
            XCTAssertFalse(
                childTab.exists,
                "Back did not close the child tab.")
        }
    }

    func testWhenTabSwitcherStyleIsChangedThenGridAndListLayoutsAreApplied() {
        XCTContext.runActivity(named: "Open the default grid tab switcher") { _ in
            app.dismissAddressBarEditing()
            app.openTabSwitcher()
            app.assertTabCount(1)
        }

        let tab = app.tabCell(at: 0)
        let styleButton = app.buttons["TabSwitcher.Button.ViewStyle"]
        XCTAssertTrue(styleButton.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertEqual(styleButton.label, "Switch to list view")
        let gridCellHeight = tab.frame.height

        XCTContext.runActivity(named: "Switch to list view") { _ in
            styleButton.tapWhenHittable(in: app)
            XCTAssertTrue(
                styleButton.wait(for: NSPredicate(format: "label == %@", "Switch to grid view"), timeout: UITestTimeouts.elementExistence),
                "The tab switcher did not change to list view.")
            XCTAssertTrue(
                waitForHeight(of: tab, satisfying: { $0 < gridCellHeight }),
                "The list tab cell did not become shorter than the grid tab cell.")
        }

        let listCellHeight = tab.frame.height
        XCTContext.runActivity(named: "Switch back to grid view") { _ in
            styleButton.tapWhenHittable(in: app)
            XCTAssertTrue(
                styleButton.wait(for: NSPredicate(format: "label == %@", "Switch to list view"), timeout: UITestTimeouts.elementExistence),
                "The tab switcher did not change back to grid view.")
            XCTAssertTrue(
                waitForHeight(of: tab, satisfying: { $0 > listCellHeight }),
                "The grid tab cell did not become taller than the list tab cell.")
        }
    }

    func testWhenTabsAreSelectedThenSelectionStateUpdatesAndSelectedTabCanBeClosed() throws {
        let site = try localWebsite()
        XCTContext.runActivity(named: "Create two tabs") { _ in
            app.dismissAddressBarEditing()
            app.openNewTab()
            site.open(.first, in: app)
            app.openTabSwitcher()
            app.assertTabCount(2)
        }

        XCTContext.runActivity(named: "Enter selection mode") { _ in
            app.buttons["TabSwitcher.Button.Edit"].tapWhenHittable(in: app)
            app.buttons["TabSwitcher.Menu.SelectTabs"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Private Tabs")
        }

        XCTContext.runActivity(named: "Select and deselect all tabs") { _ in
            app.buttons["TabSwitcher.Button.SelectAll"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Selected")
            app.buttons["TabSwitcher.Button.DeselectAll"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Private Tabs")
            XCTAssertTrue(app.buttons["TabSwitcher.Button.SelectAll"].exists)
        }

        XCTContext.runActivity(named: "Close one selected tab") { _ in
            let selectedTab = app.tabCell(at: 0)
            let remainingTab = app.tabCell(at: 1)
            selectedTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("1 Selected")

            app.buttons["TabSwitcher.Button.More"].tapWhenHittable(in: app)
            app.buttons["TabSwitcher.Menu.CloseSelected"].tapWhenHittable(in: app)

            app.buttons
                .matching(identifier: "TabSwitcher.CloseTabs.Confirm")
                .firstMatch
                .tapWhenHittable(in: app)

            app.assertTabCount(1)
            app.assertTabSwitcherTitle("1 Private Tab")
            XCTAssertTrue(
                selectedTab.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "The selected tab remained after it was closed.")
            XCTAssertTrue(remainingTab.exists, "The unselected tab did not survive closing the selected tab.")
        }

        XCTContext.runActivity(named: "Exit selection mode") { _ in
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            XCTAssertTrue(app.buttons["TabSwitcher.Button.ViewStyle"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        }
    }

    func testWhenSelectedContentTabIsClosedThenRemainingTabCanBeSelectedByLongPress() throws {
        let site = try localWebsite()
        let fixtureHost = site.hostAndPort.components(separatedBy: ":")[0]
        let tabs = XCTContext.runActivity(named: "Create two content tabs") { _ in
            app.dismissAddressBarEditing()
            site.open(.first, in: app)
            app.webViews.firstMatch.swipeDown()
            app.openNewTab()
            site.open(.second, in: app)
            app.webViews.firstMatch.swipeDown()
            app.openTabSwitcher()
            app.assertTabCount(2)
            let privateTabCount = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "2 Private Tabs"))
                .firstMatch
            XCTAssertTrue(privateTabCount.waitForExistence(timeout: UITestTimeouts.elementExistence))
            let firstTab = app.tabCell(at: 0)
            let secondTab = app.tabCell(at: 1)
            XCTAssertTrue(firstTab.buttons["TabSwitcher.Tab.Open"].label.contains(LocalUITestWebsite.Page.first.title))
            XCTAssertTrue(firstTab.buttons["TabSwitcher.Tab.Open"].label.contains(fixtureHost))
            XCTAssertTrue(secondTab.buttons["TabSwitcher.Tab.Open"].label.contains(LocalUITestWebsite.Page.second.title))
            XCTAssertTrue(secondTab.buttons["TabSwitcher.Tab.Open"].label.contains(fixtureHost))
            return (first: firstTab, second: secondTab)
        }

        XCTContext.runActivity(named: "Enter selection mode") { _ in
            app.buttons["TabSwitcher.Button.Edit"].tapWhenHittable(in: app)
            app.buttons["TabSwitcher.Menu.SelectTabs"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Private Tabs")
        }

        XCTContext.runActivity(named: "Select and deselect all tabs") { _ in
            app.buttons["TabSwitcher.Button.SelectAll"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Selected")
            app.buttons["TabSwitcher.Button.DeselectAll"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("2 Private Tabs")
            XCTAssertTrue(app.buttons["TabSwitcher.Button.SelectAll"].exists)
        }

        XCTContext.runActivity(named: "Close one selected tab") { _ in
            tabs.first.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("1 Selected")

            app.buttons["TabSwitcher.Button.More"].tapWhenHittable(in: app)
            app.buttons["TabSwitcher.Menu.CloseSelected"].tapWhenHittable(in: app)

            let alert = app.alerts["Close tab?"]
            XCTAssertTrue(alert.waitForExistence(timeout: UITestTimeouts.elementExistence))
            // UIKit can expose nested buttons for the same alert action.
            alert.buttons.matching(identifier: "TabSwitcher.CloseTabs.Confirm").firstMatch.tapWhenHittable(in: app)

            app.assertTabCount(1)
            app.assertTabSwitcherTitle("1 Private Tab")
            XCTAssertTrue(
                tabs.first.wait(for: NSPredicate(format: "exists == false"), timeout: UITestTimeouts.elementExistence),
                "The selected tab remained after it was closed.")
            XCTAssertTrue(tabs.second.exists, "The unselected tab did not survive closing the selected tab.")
        }

        XCTContext.runActivity(named: "Exit selection mode") { _ in
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            XCTAssertTrue(app.buttons["TabSwitcher.Button.ViewStyle"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        }

        XCTContext.runActivity(named: "Long-press the remaining content tab to select it") { _ in
            let secondTab = tabs.second.buttons["TabSwitcher.Tab.Open"]
            XCTAssertTrue(secondTab.label.contains(LocalUITestWebsite.Page.second.title))
            XCTAssertTrue(secondTab.label.contains(fixtureHost))
            secondTab.press(forDuration: 1)
            app.buttons["TabSwitcher.Menu.SelectTab"].tapWhenHittable(in: app)
            app.assertTabSwitcherTitle("1 Selected")
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            XCTAssertTrue(app.buttons["TabSwitcher.Button.ViewStyle"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        }
    }

    func testWhenTabIsLongPressedThenSelectionModeStartsWithThatTabSelected() {
        XCTContext.runActivity(named: "Long-press a home tab") { _ in
            app.dismissAddressBarEditing()
            app.openTabSwitcher()
            app.assertTabCount(1)
            app.tabCell(at: 0).buttons["TabSwitcher.Tab.Open"].press(forDuration: 1)
            app.buttons["TabSwitcher.Menu.SelectTab"].tapWhenHittable(in: app)
        }

        XCTContext.runActivity(named: "Verify and exit selection mode") { _ in
            app.assertTabSwitcherTitle("1 Selected")
            app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
            XCTAssertTrue(app.buttons["TabSwitcher.Button.ViewStyle"].waitForExistence(timeout: UITestTimeouts.elementExistence))
        }
    }

    private func waitForHeight(of element: XCUIElement, satisfying condition: @escaping (CGFloat) -> Bool) -> Bool {
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return condition(element.frame.height)
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: UITestTimeouts.elementExistence) == .completed
    }
}
