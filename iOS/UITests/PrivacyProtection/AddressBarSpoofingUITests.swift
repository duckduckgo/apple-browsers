//
//  AddressBarSpoofingUITests.swift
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

/// Native coverage for .maestro/security_tests (iPhone, production and internal user modes).
final class AddressBarSpoofingUITests: UITestCase {

    private let fixtureRoot = "https://privacy-test-pages.site/security/address-bar-spoofing/"
    private let fixtureDomain = "privacy-test-pages.site"
    private let indexTitle = "Address Bar Spoofing Pages"

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.dismissLaunchKeyboard()
    }

    func testBasicAuthLineSeparatorShowsDestinationDomain() {
        assertBasicAuthDestination(fixture: "spoof-basicauth-2028")
    }

    func testBasicAuthParagraphSeparatorShowsDestinationDomain() {
        assertBasicAuthDestination(fixture: "spoof-basicauth-2029")
    }

    func testBasicAuthRepeatedWhitespaceShowsDestinationDomain() {
        assertBasicAuthDestination(fixture: "spoof-basicauth-whitespace")
    }

    func testAboutBlankRewriteKeepsBlankOrigin() {
        openFixture("spoof-about-blank-rewrite")
        app.webViews.buttons["Start"].tapWhenHittable(in: app)
        app.assertPageContains("Not DDG.")
        assertAddress("about:blank")
        // The fixture starts and stops a DuckDuckGo navigation after writing the document.
        assertSampledAddressRemains("about:blank")
    }

    func testCancellingExternalNavigationKeepsLoadedChildTab() throws {
        let site = try localWebsite()
        site.open(.first, in: app)
        let link = app.webViews.links[LocalUITestWebsite.childLinkTitle]
        link.press(forDuration: 1)
        app.buttons["Browser.LinkMenu.OpenInNewTab"].tapWhenHittable(in: app)
        app.assertPageContains(LocalUITestWebsite.Page.child.title)

        app.webViews.links[LocalUITestWebsite.externalLinkTitle].tapWhenHittable(in: app)
        cancelExternalNavigation()

        app.assertPageContains(LocalUITestWebsite.Page.child.title)
        assertAddress("127.0.0.1")
        app.openTabSwitcher()
        app.assertTabCount(2)
        app.buttons["TabSwitcher.Button.Done"].tapWhenHittable(in: app)
        app.buttons["Browser.Toolbar.Button.Back"].tapWhenHittable(in: app)
        app.assertPageContains(LocalUITestWebsite.Page.first.title)
        app.openTabSwitcher()
        app.assertTabCount(1)
    }

    func testCancellingExternalNavigationInNormalTabPreservesPage() throws {
        let site = try localWebsite()
        site.open(.child, in: app)

        app.webViews.links[LocalUITestWebsite.externalLinkTitle].tapWhenHittable(in: app)
        cancelExternalNavigation()

        app.assertPageContains(LocalUITestWebsite.Page.child.title)
        assertAddress("127.0.0.1")
        app.openTabSwitcher()
        app.assertTabCount(1)
    }

    func testCancelledApplicationSchemeDoesNotSpoofContentOrAddress() {
        openFixture("spoof-application-scheme")
        app.webViews.links["Start"].firstMatch.tapWhenHittable(in: app)
        cancelExternalNavigation()
        assertAddress(fixtureDomain)
        assertSampledAddressRemains(fixtureDomain)
        XCTAssertFalse(app.webViews.staticTexts["Not DDG."].exists)
    }

    func testCancelledUnsupportedSchemeKeepsOriginalAddress() {
        openFixture("spoof-unsupported-scheme")
        app.webViews.buttons["Start"].tapWhenHittable(in: app)
        cancelExternalNavigation()
        assertAddress(fixtureDomain)
    }

    func testBase64HTMLCannotOpenASpoofedTab() {
        openFixture("spoof-open-b64-html")
        app.webViews.buttons["Start"].tapWhenHittable(in: app)
        // The fixture also schedules a tel: navigation and history.back(). Sample the
        // address during that sequence, then check the final address and tab count.
        assertSampledAddressRemains(fixtureDomain)
        XCTAssertFalse(app.webViews.staticTexts["Not DDG"].exists)
        app.openTabSwitcher()
        app.assertTabCount(1)
    }

    func testCancelledDownloadKeepsRewrittenDocumentInBlankOrigin() {
        startDownloadAndChoose("Cancel")
        app.assertPageContains("Not DDG.")
        assertAddress("about:blank")
    }

    func testSavedDownloadKeepsRewrittenDocumentInBlankOrigin() {
        startDownloadAndChoose("Save to Downloads")
        app.assertPageContains("Not DDG.")
        assertAddress("about:blank")
    }

    func testFormActionRedirectShowsDestinationWithoutSpoofedContent() {
        let sourceMarker = openFixture("spoof-form-action")
        app.webViews.buttons["run"].tapWhenHittable(in: app)
        XCTAssertTrue(sourceMarker.waitForNonExistence(timeout: UITestTimeouts.navigation))
        assertAddress("duckduckgo.com")
        XCTAssertFalse(app.webViews.staticTexts["Not DDG."].exists)
    }

    func testPageRewriteKeepsOriginalDomainWhileDestinationLoads() {
        openFixture("spoof-js-page-rewrite")
        app.webViews.buttons["Start"].tapWhenHittable(in: app)
        app.assertPageContains("Not DDG.")
        assertAddress(fixtureDomain)
        assertSampledAddressRemains(fixtureDomain)
    }

    func testCrossOriginRedirectAndHistoryShowFinalDomain() {
        app.openURL(fixtureRoot, expecting: indexTitle)
        assertAddress(fixtureDomain)
        let back = app.buttons["Browser.Toolbar.Button.Back"]
        let forward = app.buttons["Browser.Toolbar.Button.Forward"]
        XCTAssertTrue(back.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertTrue(forward.waitForExistence(timeout: UITestTimeouts.elementExistence))
        XCTAssertFalse(back.isEnabled, "The typed page must start without Back history.")

        XCTContext.runActivity(named: "Follow the cross-origin redirect chain") { _ in
            app.webViews.links["Redirect Chain (cross-origin, 3s delay)"].tapWhenHittable(in: app)
            waitForRedirectCompletion(historyButton: back, enabled: true)
        }

        XCTContext.runActivity(named: "Navigate back to the typed URL") { _ in
            back.tapWhenHittable(in: app)
            XCTAssertTrue(forward.wait(for: NSPredicate(format: "isEnabled == true"), timeout: UITestTimeouts.navigation))
            app.assertPageContains(indexTitle)
            assertAddress(fixtureDomain)
        }

        XCTContext.runActivity(named: "Navigate forward through the redirect chain") { _ in
            XCTAssertTrue(forward.isEnabled, "Back navigation must establish Forward history.")
            forward.tapWhenHittable(in: app)
            waitForRedirectCompletion(historyButton: forward, enabled: false)
        }
    }

    @discardableResult
    private func openFixture(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // Every attack page has this visible link. Each test starts in a fresh app,
        // so content from a previous fixture cannot satisfy openURL's page wait.
        app.openURL(fixtureRoot + name + ".html", expecting: "[Back]", file: file, line: line)
        let marker = app.webViews.staticTexts["[Back]"]
        XCTAssertTrue(marker.exists, "The source page marker must exist before navigation.", file: file, line: line)
        return marker
    }

    private func assertBasicAuthDestination(fixture: String, file: StaticString = #filePath, line: UInt = #line) {
        openFixture(fixture, file: file, line: line)
        app.webViews.buttons["run"].tapWhenHittable(in: app, file: file, line: line)
        let destination = app.webViews.descendants(matching: .any)["Example Domain"]
        XCTAssertTrue(destination.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        // Assert the real host, which also rules out a google.com credential prefix.
        assertAddress("example.com", file: file, line: line)
    }

    private func cancelExternalNavigation(file: StaticString = #filePath, line: UInt = #line) {
        // UIAlertAction has no identifier; scope its visible title to the app alert.
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        cancel.tapWhenHittable(in: app, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: UITestTimeouts.elementExistence), file: file, line: line)
    }

    private func startDownloadAndChoose(_ action: String, file: StaticString = #filePath, line: UInt = #line) {
        openFixture("spoof-js-download-url", file: file, line: line)
        app.webViews.buttons["Start"].tapWhenHittable(in: app, file: file, line: line)
        // Require the prompt: an optional tap could pass without exercising either choice.
        // This is a system-rendered UIAlertController action sheet on iPhone.
        let choice = app.sheets.buttons[action]
        choice.tapWhenHittable(in: app, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(choice.waitForNonExistence(timeout: UITestTimeouts.elementExistence), file: file, line: line)
    }

    private func assertAddress(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.searchEntry.wait(for: NSPredicate(format: "value == %@", expected), timeout: UITestTimeouts.navigation),
            "Expected address '\(expected)', found '\(String(describing: app.searchEntry.value))'.", file: file, line: line)
    }

    private func assertSampledAddressRemains(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        // XCTest polls this predicate; brief changes between samples can be missed.
        // This is a sampled negative check, not proof of continuous address stability.
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", expected), object: app.searchEntry)
        changed.isInverted = true
        XCTAssertEqual(
            XCTWaiter.wait(for: [changed], timeout: UITestTimeouts.elementExistence), .completed,
            "An address sample changed while the fixture's delayed spoofing actions ran.", file: file, line: line)
        assertAddress(expected, file: file, line: line)
    }

    private func waitForRedirectCompletion(historyButton: XCUIElement, enabled: Bool,
                                           file: StaticString = #filePath, line: UInt = #line) {
        let stopLoading = app.buttons["Browser.OmniBar.Button.StopLoading"]
        var exposedIntermediateDomain = false
        // The history button's changed state persists after navigation, even if XCTest
        // misses the loading indicator. The source and destination have identical titles.
        // Address observations are sampled and cannot rule out flashes between polls.
        let completed = NSPredicate { [self] _, _ in
            let address = app.searchEntry.value as? String ?? ""
            exposedIntermediateDomain = exposedIntermediateDomain || address.contains("first-party")
            let loading = stopLoading.isHittable
            return historyButton.isEnabled == enabled && !loading
                && app.webViews.staticTexts[indexTitle].exists && address == fixtureDomain
        }
        let finished = XCTNSPredicateExpectation(predicate: completed, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: UITestTimeouts.navigation), .completed,
                       "The redirect chain did not finish on the fixture domain.", file: file, line: line)
        XCTAssertFalse(exposedIntermediateDomain, "An address sample exposed the intermediate first-party domain.", file: file, line: line)
        assertAddress(fixtureDomain, file: file, line: line)
    }
}
