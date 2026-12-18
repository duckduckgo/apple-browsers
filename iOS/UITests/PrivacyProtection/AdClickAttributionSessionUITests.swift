//
//  AdClickAttributionSessionUITests.swift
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

final class AdClickAttributionSessionUITests: UITestCase {

    override var additionalLaunchProfile: [String: Any] {
        ["featureFlags.slideToDelete": false, "debug.disableAnimations": true]
    }

    private var webContent: XCUIElementQuery {
        app.webViews.descendants(matching: .any)
    }

    private var privacyShield: XCUIElement {
        app.browserWindow.buttons
            .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
            .firstMatch
    }

    func testAdClickAttributionPersistsThroughCheckoutInTheSameTab() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        continueCheckout()
        assertAttributedTrackerDetails()
        closeTrackerDetails()
        completeOrder()
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionPersistsWhenAdOpensInANewTab() {
        openSearchResults()
        openInNewTab(webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch)
        app.assertPageContains("Publisher site")
        assertTwoOpenTabs()

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        continueCheckout()
        assertAttributedTrackerDetails()
        closeTrackerDetails()
        completeOrder()
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionPersistsWhenCheckoutOpensInANewTab() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        openInNewTab(webContent["Buy now"].firstMatch)
        app.assertPageContains("Checkout")
        assertTwoOpenTabs()

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        completeOrder(tapHighFiveAfterPay: true)
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionPersistsAcrossTheMultiTabPurchasePath() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        app.assertPageContains("Publisher site")
        webContent["Publisher site"].firstMatch.tapWhenHittable(in: app)
        dismissHighFiveIfShown()
        app.assertPageContains("Green T-shirt")
        webContent["Green T-shirt"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Buy now")
        assertTwoOpenTabs()
        let buyNow = webContent.links["Buy now"].firstMatch
        tapVisibleElementAtCenter(buyNow)
        XCTAssertTrue(webContent.buttons["Pay"].firstMatch.waitForExistence(timeout: UITestTimeouts.navigation))
        completeOrder(tapPayAtVisibleCenter: true)
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionPersistsThroughTheFullSingleTabSession() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        openSingleTabPaymentForm()
        assertUnattributedTrackerDetails()
        closeTrackerDetails()
        assertCheckoutButton("Pay")
        completeOrder(confirmationPrefix: "Order complete")
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionDoesNotFollowIntoANewTab() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        app.assertPageContains("Publisher site")
        app.openNewTab()
        app.openURL("https://www.publisher-company.site/product.html?p=200", expecting: "Red shoes")
        assertTwoOpenTabs()
        app.assertPageContains("Buy now")
        webContent["Buy now"].firstMatch.tapWhenHittable(in: app)
        dismissHighFiveIfShown()
        assertCheckoutButton("Pay")
        completeOrder()
        assertUnattributedTrackerDetails()
    }

    func testCheckoutResumesWithoutAdClickAttributionAfterRestart() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        app.assertPageContains("Publisher site")
        app.assertPageContains("Buy now")
        tapVisibleElementAtCenter(webContent.links["Buy now"].firstMatch)
        dismissHighFiveIfShown()
        assertCheckoutButton("Pay")
        assertAttributedTrackerDetails()
        closeTrackerDetails()

        relaunchAppPreservingState()
        assertCheckoutButton("Pay")
        completeOrder()
        assertUnattributedTrackerDetails()
    }

    func testAdClickAttributionPersistsAcrossBackAndForwardNavigation() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        openSingleTabPaymentForm()
        assertUnattributedTrackerDetails()
        closeTrackerDetails()

        let browseBack = app.buttons["Browser.Toolbar.Button.Back"]
        browseBack.tapWhenHittable(in: app)
        browseBack.tapWhenHittable(in: app)
        let browseForward = app.buttons["Browser.Toolbar.Button.Forward"]
        browseForward.tapWhenHittable(in: app)
        browseForward.tapWhenHittable(in: app)

        assertCheckoutButton("Pay")
        webContent.buttons["Pay"].firstMatch.tapWhenHittable(in: app)
        assertAttributedTrackerDetails()
    }

    func testAdClickAttributionPersistsAcrossCheckoutRefresh() {
        openSearchResults()
        webContent["[Ad 5] SERP Ad (heuristic)"].firstMatch.tapWhenHittable(in: app)
        app.assertPageContains("Publisher site")

        assertAttributedTrackerDetails()
        closeTrackerDetails()
        openSingleTabPaymentForm()
        assertUnattributedTrackerDetails()
        closeTrackerDetails()

        app.buttons["Browser.OmniBar.Button.Refresh"].tapWhenHittable(in: app)
        assertCheckoutButton("Pay")
        webContent.buttons["Pay"].firstMatch.tapWhenHittable(in: app)
        assertAttributedTrackerDetails()
    }

    private func openSearchResults() {
        app.dismissLaunchKeyboard()
        app.openURL("https://www.search-company.site/#ad-id-5", expecting: "[Ad 5] SERP Ad (heuristic)")
    }

    private func openInNewTab(_ link: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            link.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
            "Link did not become tappable.", file: file, line: line)
        link.press(forDuration: 1)
        app.buttons["Browser.LinkMenu.OpenInNewTab"].tapWhenHittable(in: app, file: file, line: line)
    }

    private func assertTwoOpenTabs(file: StaticString = #filePath, line: UInt = #line) {
        let tabCount = app.browserWindow.buttons["Browser.Toolbar.Button.TabSwitcher"].staticTexts["2"].firstMatch
        XCTAssertTrue(
            tabCount.waitForExistence(timeout: UITestTimeouts.elementExistence),
            "The foreground page should have opened in a second tab.", file: file, line: line)
    }

    private func dismissHighFiveIfShown() {
        let highFive = app.buttons["High five!"].firstMatch
        if highFive.wait(
            for: NSPredicate(format: "exists == true AND hittable == true"),
            timeout: UITestTimeouts.elementExistence
        ) {
            highFive.tap()
        }
    }

    private func continueCheckout(file: StaticString = #filePath, line: UInt = #line) {
        webContent["Buy now"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        dismissHighFiveIfShown()
        app.assertPageContains("Checkout", file: file, line: line)
    }

    private func completeOrder(
        tapHighFiveAfterPay: Bool = false,
        tapPayAtVisibleCenter: Bool = false,
        confirmationPrefix: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if tapPayAtVisibleCenter {
            tapVisibleElementAtCenter(webContent.buttons["Pay"].firstMatch, file: file, line: line)
        } else {
            webContent.buttons["Pay"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        }
        if tapHighFiveAfterPay {
            dismissHighFiveIfShown()
        }
        let confirmationPredicate = confirmationPrefix.map {
            NSPredicate(format: "label BEGINSWITH %@", $0)
        } ?? NSPredicate(format: "label CONTAINS %@", "Order complete")
        let confirmation = app.webViews.staticTexts.matching(confirmationPredicate).firstMatch
        assertVisible(
            confirmation, in: app.webViews.firstMatch, message: "Expected order confirmation.", file: file, line: line)
    }

    private func openSingleTabPaymentForm(file: StaticString = #filePath, line: UInt = #line) {
        webContent["Publisher site"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        dismissHighFiveIfShown()
        app.assertPageContains("Green T-shirt", file: file, line: line)
        webContent["Green T-shirt"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        app.assertPageContains("Buy now", file: file, line: line)
        tapVisibleElementAtCenter(webContent.links["Buy now"].firstMatch, file: file, line: line)
        let paymentCompanyButton = webContent.buttons["Pay with payment-company!"].firstMatch
        assertVisible(
            paymentCompanyButton,
            in: app.webViews.firstMatch,
            message: "Expected visible checkout button: Pay with payment-company!",
            file: file,
            line: line)
        tapVisibleElementAtCenter(paymentCompanyButton, file: file, line: line)
        app.assertPageContains("Pay First Party", file: file, line: line)
    }

    private func assertCheckoutButton(
        _ title: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let button = webContent.buttons[title].firstMatch
        assertVisible(
            button,
            in: app.webViews.firstMatch,
            message: "Expected visible checkout button: \(title)",
            file: file,
            line: line)
    }

    private func tapVisibleElementAtCenter(
        _ element: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertTrue(
            app.webViews.firstMatch.frame.contains(element.frame),
            "Element must be visible in the current page viewport.",
            file: file,
            line: line)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func openTrackerCompanies(file: StaticString, line: UInt) {
        privacyShield.tapWhenHittable(in: app, file: file, line: line)

        let dashboard = app.webViews.containing(.button, identifier: "Done").firstMatch
        let trackers = dashboard.buttons["View Tracker Companies"].firstMatch
        guard trackers.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The Privacy Dashboard did not load the tracker companies button.", file: file, line: line)
            return
        }
        trackers.tapWhenHittable(in: app, file: file, line: line)
    }

    private func assertAttributedTrackerDetails(file: StaticString = #filePath, line: UInt = #line) {
        openTrackerCompanies(file: file, line: line)
        let blockedExplanation = "The following third-party domains’ requests were blocked from loading because they were identified as tracking requests. "
            + "If a company's requests are loaded, it can allow them to profile you."
        assertDashboardContent(blockedExplanation, file: file, line: line)
        assertDashboardContent("About our Web Tracking Protections", file: file, line: line)
        assertDashboardContent("Ad Company", matchingSuffix: true, file: file, line: line)
        assertDashboardContent("ad-company.site", file: file, line: line)
        webContent["Back"].firstMatch.tapWhenHittable(in: app, file: file, line: line)

        webContent["View Non-Tracker Companies"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        let loadedExplanation = "The following third-party domains’ requests were loaded. "
            + "If a company's requests are loaded, it can allow them to profile you, though our other web tracking protections still apply."
        let attributionExplanation = "The following domain’s requests were loaded because a publisher-company.site ad on DuckDuckGo was recently clicked. "
            + "These requests help evaluate ad effectiveness. All ads on DuckDuckGo are non-profiling."
        assertDashboardContent(loadedExplanation, file: file, line: line)
        assertDashboardContent("About our Web Tracking Protections", file: file, line: line)
        assertDashboardContent(attributionExplanation, file: file, line: line)
        assertDashboardContent("How our search ads impact our protections", file: file, line: line)
        assertDashboardContent("Ad Company", matchingSuffix: true, file: file, line: line)
        assertDashboardContent("convert.ad-company.site", file: file, line: line)
    }

    private func assertUnattributedTrackerDetails(file: StaticString = #filePath, line: UInt = #line) {
        openTrackerCompanies(file: file, line: line)
        let blockedExplanation = "The following third-party domains’ requests were blocked from loading because they were identified as tracking requests. "
            + "If a company's requests are loaded, it can allow them to profile you."
        assertDashboardContent(blockedExplanation, file: file, line: line)
        assertDashboardContent("About our Web Tracking Protections", file: file, line: line)
        assertDashboardContent("Ad Company", matchingSuffix: true, file: file, line: line)
        assertDashboardContent("ad-company.site", file: file, line: line)
        assertDashboardContent("convert.ad-company.site", file: file, line: line)
        webContent["Back"].firstMatch.tapWhenHittable(in: app, file: file, line: line)

        webContent["View Non-Tracker Companies"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        assertDashboardContent("We did not identify any requests from third-party domains.", file: file, line: line)
        assertDashboardContent("About our Web Tracking Protections", file: file, line: line)
    }

    private func closeTrackerDetails(file: StaticString = #filePath, line: UInt = #line) {
        webContent["Back"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        webContent["Done"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(
            privacyShield.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.elementExistence),
            "Browser did not become interactive after closing the Privacy Dashboard.",
            file: file,
            line: line)
    }

    private func assertDashboardContent(
        _ text: String,
        matchingSuffix: Bool = false,
        file: StaticString,
        line: UInt
    ) {
        let predicate = NSPredicate(format: matchingSuffix ? "label ENDSWITH %@" : "label == %@", text)
        let dashboard = app.webViews.containing(NSPredicate(format: "label == %@", "Back")).firstMatch
        let content = dashboard.descendants(matching: .any).matching(predicate).firstMatch
        assertVisible(content, in: dashboard, message: "Expected Privacy Dashboard content: \(text)", file: file, line: line)
    }

    private func assertVisible(
        _ element: XCUIElement, in viewport: XCUIElement, message: String, file: StaticString, line: UInt
    ) {
        let visible = NSPredicate { _, _ in
            guard element.exists, viewport.exists else { return false }
            let visibleFrame = viewport.frame.intersection(self.app.browserWindow.frame)
            let visiblePart = element.frame.intersection(visibleFrame)
            return !visiblePart.isEmpty
        }
        XCTAssertTrue(
            element.wait(for: visible, timeout: UITestTimeouts.navigation), message, file: file, line: line)
    }
}
