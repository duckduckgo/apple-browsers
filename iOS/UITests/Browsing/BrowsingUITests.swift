//
//  BrowsingUITests.swift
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

final class BrowsingUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["debug.disableAnimations": true]
    }

    func testWhenURLIsEnteredThenPageLoads() throws {
        let site = try localWebsite()
        site.open(.browsing, in: app)
    }

    func testWhenPageLoadsThenRefreshBecomesAvailable() throws {
        let refreshButton = app.buttons["Browser.OmniBar.Button.Refresh"]
        let site = try localWebsite()

        XCTContext.runActivity(named: "Verify refresh is unavailable on the new-tab page") { _ in
            XCTAssertTrue(
                app.searchEntry.waitForExistence(timeout: UITestTimeouts.navigation),
                "Browser UI did not appear after launch.")
            XCTAssertFalse(refreshButton.isHittable, "Refresh should not be available on the new tab page.")
        }

        XCTContext.runActivity(named: "Load and refresh the test page") { _ in
            site.open(.browsing, in: app)
            site.updateBrowsingPage()
            refreshButton.tapWhenHittable(in: app)
            app.assertPageContains(LocalUITestWebsite.refreshedHeading)
        }
    }

    func testWhenAppRelaunchesThenTabCanNavigateForwardInRestoredHistory() throws {
        let homeContent = app.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT label BEGINSWITH %@", "DuckDuckGo", "DuckDuckGo Terms of Service"))
            .firstMatch
        let termsTitle = "DuckDuckGo Terms of Service"
        let savedTab = try XCTContext.runActivity(named: "Create Forward history and open a second tab") { _ in
            app.dismissAddressBarEditing()
            app.enterSearchText("https://duckduckgo.com\r")
            XCTAssertTrue(homeContent.waitForExistence(timeout: UITestTimeouts.navigation))
            let terms = try XCTUnwrap(revealFooterLink("Terms of Service"))
            // The live link is visible even when the WebKit accessibility node is not hittable.
            terms.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.assertPageContains(termsTitle)

            // The recording scrolls to the footer link, beyond the inline privacy notice.
            XCTAssertNotNil(revealFooterLink("Privacy Policy"))
            // The status-bar tap returns the page to the top and reveals the browser controls.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.01)).tap()
            app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
            XCTAssertTrue(homeContent.waitForExistence(timeout: UITestTimeouts.navigation))

            app.openTabSwitcher()
            let historyTab = app.tabCell(at: 0)
            app.buttons["TabSwitcher.Button.NewTab"].tapWhenHittable(in: app)
            app.enterSearchText("https://example.com\r")
            // Example Domain exposes its document title through web accessibility.
            let exampleTitle = app.webViews.descendants(matching: .any)["Example Domain"].firstMatch
            XCTAssertTrue(exampleTitle.waitForExistence(timeout: UITestTimeouts.navigation))
            return historyTab
        }

        XCTContext.runActivity(named: "Relaunch, reselect the saved tab and navigate Forward") { _ in
            relaunchAppPreservingState()
            app.openTabSwitcher()
            savedTab.buttons["TabSwitcher.Tab.Open"].tapWhenHittable(in: app)
            XCTAssertTrue(homeContent.waitForExistence(timeout: UITestTimeouts.navigation))
            app.buttons["Browser.Toolbar.Button.Forward"].tapWhenHittable(in: app)
            app.assertPageContains(termsTitle)
        }
    }

    private func revealFooterLink(_ label: String) -> XCUIElement? {
        let webView = app.webViews.firstMatch
        let links = app.webViews.links.matching(identifier: label)
        let deadline = Date().addingTimeInterval(UITestTimeouts.navigation)
        while true {
            let viewport = webView.frame.insetBy(dx: 0, dy: 8)
            // The last in-width link is in the footer. The navigation menu also exposes off-canvas links.
            let footer = links.allElementsBoundByIndex.reversed().lazy.map { ($0, $0.frame) }.first { _, frame in
                !frame.isEmpty && frame.minX >= viewport.minX && frame.maxX <= viewport.maxX
            }
            if let (link, frame) = footer, viewport.contains(frame) {
                return link
            }
            guard Date() < deadline else { return nil }

            if let (_, frame) = footer {
                let distance = frame.midY - viewport.midY
                if abs(distance) > viewport.height {
                    if distance > 0 {
                        webView.swipeUp()
                    } else {
                        webView.swipeDown()
                    }
                } else {
                    let startY: CGFloat = distance > 0 ? 0.7 : 0.3
                    let start = webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
                    let end = webView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
                }
            } else {
                webView.swipeUp()
            }
        }
    }

    func testSettingsCanBeOpenedFromNewTabMenu() {
        app.dismissAddressBarEditing()
        app.openSettings()
        app.dismissSettings()
    }

    func testSettingsCanBeOpenedFromWebpageMenu() throws {
        let site = try localWebsite()
        site.open(.browsing, in: app)
        app.openSettings()
        app.dismissSettings()
        app.assertPageContains(LocalUITestWebsite.Page.browsing.title)
    }
}
