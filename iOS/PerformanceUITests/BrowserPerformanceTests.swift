//
//  BrowserPerformanceTests.swift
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

import Swifter
import UITestingSupport
import XCTest

/// Run with the iOS Performance UI Tests scheme on a dedicated test installation.
final class BrowserPerformanceTests: XCTestCase {
    private let app = XCUIApplication()
    private let server = HttpServer()
    private let requestLock = NSLock()
    private var requestedPages = [Int]()
    private var baseURL = ""
    private let suggestionQuery = "z"
    private let timeout: TimeInterval = 15

    private var window: XCUIElement {
        app.windows["Browser.Window.Main"]
    }

    private var searchEntry: XCUIElement {
        window.descendants(matching: .any)["searchEntry"]
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var backButton: XCUIElement {
        window.buttons[isPad ? "Browser.OmniBar.Button.BrowseBack" : "Browser.Toolbar.Button.Back"]
    }

    private var forwardButton: XCUIElement {
        window.buttons[isPad ? "Browser.OmniBar.Button.BrowseForward" : "Browser.Toolbar.Button.Forward"]
    }

    private var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = iterations
        return options
    }

    private var iterations = 3

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
#if !targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DDG_PERFORMANCE_ALLOW_TAB_RESET"] == "1",
                          "Setup replaces all Alpha tabs. Set DDG_PERFORMANCE_ALLOW_TAB_RESET=1 only on a dedicated test device.")
#endif
        if let value = ProcessInfo.processInfo.environment["DDG_PERFORMANCE_ITERATIONS"] {
            iterations = try XCTUnwrap(Int(value))
            XCTAssertGreaterThan(iterations, 0)
        }
        XCUIDevice.shared.orientation = .portrait
        try startServer()
        addTeardownBlock { [app, server] in
            app.terminate()
            server.stop()
        }
        app.launchEnvironment = [
            "BASE_URL": baseURL,
            "PIXEL_BASE_URL": baseURL,
            "UITESTING": "true",
            "DDG_PERFORMANCE_SUGGESTIONS_PORT": String(try server.port())
        ]

        // A long idle period can open an extra new tab over the selected page. Establish a recent return first.
        try prepare(tabs: [])
        if isPad {
            XCTAssertTrue(window.collectionViews["Browser.TabsBar.Collection"].waitForExistence(timeout: timeout),
                          "Run iPad benchmarks with the browser at full width.")
        }
        backgroundAndTerminate()
    }

    func testLaunchToSearchFocus() {
        let focus = interval("LaunchToSearchFocus")
        let keyboard = interval("LaunchToKeyboard")
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), focus, keyboard], options: options) {
            app.launch()
            verifyTyping()
            app.terminate()
        }
    }

    func testLaunchFromExternalLink() throws {
        try measureExternalLink(tabs: [1])
    }

    func testLaunchFromExternalLinkWithNoPages() throws {
        try measureExternalLink(tabs: [])
    }

    func testLaunchFromShareLink() throws {
        try measureExternalLink(tabs: [1], viaShare: true)
    }

    func testLaunchFromLinkToSavedTab() throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening the app with a URL requires iOS 16.4 or later.")
        }
        // Give the destination real history so opening a duplicate cannot pass.
        try prepare(tabs: [1, 2])
        selectTab(index: 0)
        waitForHeading("Page 1")
        followLink()
        selectTab(index: 1)
        waitForHeading("Page 2")
        backgroundAndTerminate()

        let link = try XCTUnwrap(URL(string: "\(baseURL)/page/0"))
        let external = interval("LaunchToExternalPage", page: 0)
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), external], options: options) {
            requestLock.withLock { requestedPages.removeAll() }
            app.open(link)
            waitForHeading("Page 0")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages.filter { $0 == 0 }.count }, 1)
            backButton.tap()
            waitForHeading("Page 1")
            forwardButton.tap()
            waitForHeading("Page 0")
            verifyTap(count: 1)
            selectTab(index: 1)
            waitForHeading("Page 2")
            backgroundAndTerminate()
        }
    }

    private func measureExternalLink(tabs: [Int], viaShare: Bool = false) throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening the app with a URL requires iOS 16.4 or later.")
        }
        app.launchArguments = try profile(tabs: tabs)
        let prefix = viaShare ? "ddgQuickLink://" : ""
        let link = try XCTUnwrap(URL(string: "\(prefix)\(baseURL)/page/2"))
        let external = interval("LaunchToExternalPage", page: 2)
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), external], options: options) {
            requestLock.withLock { requestedPages.removeAll() }
            app.open(link)
            waitForHeading("Page 2")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages.filter { $0 == 2 }.count }, 1)
            openSwitcher()
            verifyTabCount(tabs.count + 1)
            window.buttons["TabSwitcher.Button.Done"].tap()
            backgroundAndTerminate()
        }
    }

    func testRestore1Tab() throws {
        try measureRestoration(tabCount: 1)
    }

    func testRestore10Tabs() throws {
        try measureRestoration(tabCount: 10)
    }

    func testRestore50Tabs() throws {
        try measureRestoration(tabCount: 50)
    }

    func testRestore100Tabs() throws {
        try measureRestoration(tabCount: 100)
    }

    private func measureRestoration(tabCount: Int) throws {
        // Always select the same page and give it real history before saving the session.
        try prepare(tabs: Array((1...tabCount).reversed()))
        followLink()
        backgroundAndTerminate()
        let restore = interval("LaunchToRestoredPage", page: 0)
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), restore], options: options) {
            app.launch()
            waitForHeading("Page 0")
            verifyTap(count: 0)
            XCTAssertTrue(backButton.isEnabled)
            openSwitcher()
            verifyTabCount(tabCount)
            window.buttons["TabSwitcher.Button.Done"].tap()
            backgroundAndTerminate()
        }
    }

    func testResumeToAppReady() throws {
        let resume = interval("ResumeToAppReady")
        try prepare(tabs: [0])
        verifyTap(count: 0)
        let foregroundFrame = window.frame
        var taps = 1
        measure(metrics: [resume], options: options) {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: timeout))
            app.activate()
            // During the Home Screen animation XCTest can tap the link below the counter.
            let expanded = NSPredicate { element, _ in (element as? XCUIElement)?.frame == foregroundFrame }
            wait(for: [XCTNSPredicateExpectation(predicate: expanded, object: window)], timeout: timeout)
            // The counter lives only in the document. A relaunch or reload would lose it.
            verifyTap(count: taps)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [0])
            taps += 1
        }
    }

    func testResumeFromShareLink() throws {
        try measureResumeFromShareLink(tabs: [1])
    }

    func testResumeFromShareLinkToSavedTab() throws {
        try measureResumeFromShareLink(tabs: [2, 1])
    }

    private func measureResumeFromShareLink(tabs: [Int]) throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening the app with a URL requires iOS 16.4 or later.")
        }
        let original = try XCTUnwrap(tabs.firstIndex(of: 1))
        let link = try XCTUnwrap(URL(string: "ddgQuickLink://\(baseURL)/page/2"))
        let external = interval("ResumeToSharedPage", page: 2)
        let resume = interval("ResumeToAppReady")
        try measureFromPage(tabs: tabs, metrics: [external, resume]) {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: timeout))
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
            XCUIDevice.shared.system.open(link)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout))
            waitForHeading("Page 2")
            verifyTap(count: 0)
            selectTab(index: original)
            waitForHeading("Page 1")
            verifyTap(count: 1)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1, 2])
        }
    }

    func testSubmitURL() throws {
        try measureSubmission(heading: "Page 1") {
            searchEntry.enterText("\(baseURL)/page/1", pressReturn: true)
        }
    }

    func testSearchResults() throws {
        try measureSubmission(heading: "Results for mallards") {
            searchEntry.enterText("mallards", pressReturn: true)
        }
    }

    func testQuickSearch() throws {
        app.launchArguments = try profile(tabs: [])
        let launch = XCTApplicationLaunchMetric(waitUntilResponsive: true)
        measure(metrics: [launch] + quickSearchMetrics(from: "Launch"), options: options) {
            app.launch()
            submitQuickSearch()
        }
    }

    func testQuickSearchFromWidget() throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening the app with a URL requires iOS 16.4 or later.")
        }
        let link = try XCTUnwrap(URL(string: "ddgNewSearch://"))
        app.launchArguments = try profile(tabs: [], keyboardOnNewTab: false)
        let launch = XCTApplicationLaunchMetric(waitUntilResponsive: true)
        measure(metrics: [launch] + quickSearchMetrics(from: "Launch"), options: options) {
            app.open(link)
            submitQuickSearch()
            openSwitcher()
            verifyTabCount(1)
            window.buttons["TabSwitcher.Button.Done"].tap()
            backgroundAndTerminate()
        }
    }

    func testQuickSearchOnLaunchAfterIdle() throws {
        try configureIdleReturn(tabs: [1])
        let launch = XCTApplicationLaunchMetric(waitUntilResponsive: true)
        measure(metrics: [launch] + quickSearchMetrics(from: "Launch"), options: options) {
            requestLock.withLock { requestedPages.removeAll() }
            app.launch()
            submitQuickSearch()
            selectTab(index: 0) {
                XCTAssertEqual(requestLock.withLock { requestedPages }, [], "The saved page should wait for selection.")
            }
            waitForHeading("Page 1")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
            backgroundAndTerminate()
        }
    }

    func testQuickSearchOnResumeAfterIdle() throws {
        guard #available(iOS 16.4, *) else {
            throw XCTSkip("Opening the app with a URL requires iOS 16.4 or later.")
        }
        // A direct link takes precedence over the idle return at launch. Only the return is measured.
        let link = try XCTUnwrap(URL(string: "\(baseURL)/page/1"))
        try configureIdleReturn(tabs: [])
        let ready = interval("ResumeToAppReady")
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [ready] + quickSearchMetrics(from: "Resume"), options: options) {
            requestLock.withLock { requestedPages.removeAll() }
            app.open(link)
            waitForHeading("Page 1")
            verifyTap(count: 0)
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: timeout))
            startMeasuring()
            app.activate()
            submitQuickSearch()
            selectTab(index: 0)
            waitForHeading("Page 1")
            verifyTap(count: 1)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
            app.terminate()
        }
    }

    func testQuickSearchAfterTap() throws {
        app.launchArguments = try profile(tabs: [], keyboardOnNewTab: false)
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: quickSearchMetrics(from: "SearchTap"), options: options) {
            app.launch()
            XCTAssertTrue(searchEntry.waitForHittable(timeout: timeout))
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            startMeasuring()
            searchEntry.tap()
            submitQuickSearch()
        }
    }

    private func configureIdleReturn(tabs: [Int]) throws {
        app.launchEnvironment["UITEST_MODE"] = "1"
        app.launchEnvironment["DDG_PERFORMANCE_SIMULATE_IDLE"] = "1"
        app.launchArguments = try profile(tabs: tabs, afterIdle: true)
    }

    private func quickSearchMetrics(from start: String) -> [XCTMetric] {
        [interval("\(start)ToKeyboard"), interval("\(start)ToPageReady"),
         interval("FirstEditToPageReady"), interval("SubmitToPageReady")]
    }

    private func submitQuickSearch() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
        // Send the key and Return together, without a second automation wait between them.
        app.typeText("q\n")
        waitForHeading("Results for q")
        verifyTap(count: 0)
    }

    func testPickSearchSuggestion() throws {
        let suggestion = setUpSuggestion()
        try measureSubmission(heading: "Results for zebras", additionalMetrics: [suggestion]) {
            app.typeText(suggestionQuery)
            tapSuggestionText()
        }
    }

    func testPickSearchSuggestionFromLoadedPage() throws {
        let suggestion = setUpSuggestion()
        let focus = interval("AddressBarToKeyboard")
        let navigation = interval("SubmitToPageReady")
        try measureFromPage(tabs: [1], metrics: [focus, suggestion, navigation]) {
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            searchEntry.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
            searchEntry.typeText(suggestionQuery)
            tapSuggestionText()
            waitForHeading("Results for zebras")
            verifyTap(count: 0)
            XCTAssertTrue(backButton.isEnabled)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
        }
    }

    private func setUpSuggestion() -> XCTOSSignpostMetric {
        app.launchEnvironment["DDG_PERFORMANCE_SUGGESTION_QUERY"] = suggestionQuery
        return interval("FirstEditToSuggestion")
    }

    private func tapSuggestionText() {
        let row = app.descendants(matching: .any)["Autocomplete.Suggestions.ListItem.SearchPhrase-zebras"]
        XCTAssertTrue(row.waitForExistence(timeout: timeout))
        // The arrow fills in the text without opening the result.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5)).tap()
    }

    private func measureSubmission(heading: String, additionalMetrics: [XCTMetric] = [], submit: () -> Void) throws {
        let navigation = interval("SubmitToPageReady")
        // Give every sample the same starting tab and a fresh WebKit session.
        app.launchArguments = try profile(tabs: [])
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [navigation] + additionalMetrics, options: options) {
            app.launch()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
            startMeasuring()
            submit()
            waitForHeading(heading)
            verifyTap(count: 0)
        }
    }

    private func measureFromPage(tabs: [Int], metrics: [XCTMetric], slideToDelete: Bool? = nil,
                                 openNewTab: Bool = false, action: () -> Void) throws {
        let selected = try XCTUnwrap(tabs.last)
        app.launchArguments = try profile(tabs: tabs, keyboardOnNewTab: !openNewTab, slideToDelete: slideToDelete)
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: metrics, options: options) {
            requestLock.withLock { requestedPages.removeAll() }
            app.launch()
            waitForHeading("Page \(selected)")
            verifyTap(count: 0)
            if openNewTab {
                tapNewTab()
                XCTAssertTrue(window.buttons["Browser.Toolbar.Button.TabSwitcher"].waitForHittable(timeout: timeout))
                XCTAssertFalse(app.keyboards.firstMatch.exists)
            }
            startMeasuring()
            action()
        }
    }

    func testNavigateFromLoadedPage() throws {
        let focus = interval("AddressBarToKeyboard")
        let navigation = interval("SubmitToPageReady")
        try measureFromPage(tabs: [1], metrics: [focus, navigation]) {
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            searchEntry.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
            searchEntry.typeText("\(baseURL)/page/2")
            searchEntry.typeText("\n")
            waitForHeading("Page 2")
            verifyTap(count: 0)
            XCTAssertTrue(backButton.isEnabled)
        }
    }

    func testOpenMenuAndSettings() throws {
        let menu = interval("OpenBrowsingMenu")
        let settings = interval("MenuToSettings")
        try measureFromPage(tabs: [1], metrics: [menu, settings]) {
            window.buttons[isPad ? "Browser.OmniBar.Button.BrowsingMenu" : "Browser.Toolbar.Button.Menu"].tap()
            let list = app.descendants(matching: .any)["Browser.Menu.List"]
            let item = app.descendants(matching: .any)["Browser.Menu.Settings"]
            list.swipeUpToReveal(item, timeout: timeout)
            item.tap()
            XCTAssertTrue(app.descendants(matching: .any)["Settings.List.Main"].waitForExistence(timeout: timeout))
            app.buttons["Settings.Button.Done"].tap()
            verifyTap(count: 1)
        }
    }

    func testOpenFireConfirmation() throws {
        // Permit a launch-only flag override without changing the installation's internal user setting.
        app.launchEnvironment["UITEST_MODE"] = "1"
        let confirmation = interval("OpenFireConfirmation")
        try measureFromPage(tabs: [1, 2], metrics: [confirmation], slideToDelete: true) {
            window.buttons["Browser.Toolbar.Button.Fire"].tap()
            XCTAssertTrue(app.buttons["alert.forget-data.confirm"].waitForExistence(timeout: timeout))
            XCTAssertTrue(app.buttons["Fire.Confirmation.Button.ThisTab"].exists)
            app.buttons["Fire.Confirmation.Button.Close"].tap()
            verifyTap(count: 1)
        }
    }

    func testOpenTabSwitcherFromNewTab() throws {
        let opening = interval("OpenTabSwitcher")
        let navigation = interval("SubmitToPageReady")
        app.launchArguments = try profile(tabs: [], keyboardOnNewTab: false)
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [opening, navigation], options: options) {
            app.launch()
            XCTAssertTrue(window.buttons["Browser.Toolbar.Button.TabSwitcher"].waitForHittable(timeout: timeout))
            startMeasuring()
            openSwitcher()
            verifyTabCount(1)
            window.buttons["TabSwitcher.Button.Done"].tap()
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            searchEntry.enterText("\(baseURL)/page/1", pressReturn: true)
            waitForHeading("Page 1")
            verifyTap(count: 0)
        }
    }

    func testOpenTabSwitcherWith100Tabs() throws {
        let opening = interval("OpenTabSwitcher")
        try measureFromPage(tabs: Array((1...100).reversed()), metrics: [opening]) {
            openSwitcher()
            verifyTabCount(100)
            window.buttons["TabSwitcher.Button.Done"].tap()
            verifyTap(count: 1)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
        }
    }

    func testSelectUnloadedTab() throws {
        try measureSelectionOfFirstTab(count: 2)
    }

    func testSelectDistantUnloadedTab() throws {
        try measureSelectionOfFirstTab(count: 4)
    }

    func testSelectUnloadedTabFromNewTab() throws {
        try measureSelectionOfFirstTab(count: 2, fromNewTab: true)
    }

    private func measureSelectionOfFirstTab(count: Int, fromNewTab: Bool = false) throws {
        let opening = interval("OpenTabSwitcher")
        let dismissal = interval("SelectTabToDismissal")
        let page = interval("SelectTabToPage", page: 1)
        let ready = interval("SelectTabToReady")
        try measureFromPage(tabs: Array(1...count), metrics: [opening, dismissal, page, ready], openNewTab: fromNewTab) {
            selectTab(index: 0, count: fromNewTab ? count + 1 : count) {
                XCTAssertEqual(requestLock.withLock { requestedPages }, [count], "Only the selected page may load before the tap.")
            }
            waitForHeading("Page 1")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [count, 1])
        }
    }

    func testSwitchToPreviousTab() throws {
        let ready = interval("DirectTabToReady")
        let selection = interval("DirectTabToSelection")
        let page = interval("DirectTabToPage", page: 1)
        try measureFromPage(tabs: [1, 2], metrics: [ready, selection, page]) {
            XCTAssertEqual(requestLock.withLock { requestedPages }, [2])
            if isPad {
                window.collectionViews["Browser.TabsBar.Collection"].buttons["Browser.TabsBar.Tab.Open"].tap()
            } else {
                XCTAssertTrue(searchEntry.waitForHittable(timeout: timeout))
                let y = (searchEntry.frame.midY - window.frame.minY) / window.frame.height
                let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: y))
                let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: y))
                start.press(forDuration: 0.1, thenDragTo: end)
            }
            waitForHeading("Page 1")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [2, 1])
        }
    }

    func testNewTabToKeyboard() throws {
        let keyboard = interval("NewTabToKeyboard")
        app.launchArguments = try profile(tabs: [1])
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [keyboard], options: options) {
            app.launch()
            waitForHeading("Page 1")
            verifyTap(count: 0)
            startMeasuring()
            tapNewTab()
            verifyTyping()
            let dismiss = ["Browser.OmniBar.Button.Dismiss", "UnifiedToggleInput.Button.Dismiss", "FocusedInput.TopBar.Button.Back"]
            window.buttons.matching(NSPredicate(format: "identifier IN %@", dismiss)).firstMatch.tap()
            selectTab(index: 0)
            waitForHeading("Page 1")
            verifyTap(count: 1)
        }
    }

    func testNavigateInNewTab() throws {
        let firstEdit = interval("FirstEditToPageReady")
        let navigation = interval("SubmitToPageReady")
        try measureFromPage(tabs: [1], metrics: [firstEdit, navigation]) {
            tapNewTab()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
            searchEntry.enterText("\(baseURL)/page/2", pressReturn: true)
            waitForHeading("Page 2")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1, 2])
        }
    }

    func testQuickSearchInNewTab() throws {
        try measureFromPage(tabs: [1], metrics: quickSearchMetrics(from: "NewTab")) {
            tapNewTab()
            submitQuickSearch()
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1])
        }
    }

    func testOpenLinkInNewTab() throws {
        let preview = interval("LinkMenuToPreview", page: 0)
        let page = interval("OpenLinkToPage", page: 0)
        let ready = interval("OpenLinkToReady")
        try measureFromPage(tabs: [1], metrics: [preview, page, ready]) {
            app.webViews.links["Next page"].press(forDuration: 1)
            let open = app.buttons["Browser.LinkMenu.OpenInNewTab"]
            XCTAssertTrue(open.waitForHittable(timeout: timeout))
            waitForHeading("Page 0")
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1, 0])
            open.tap()
            waitForHeading("Page 0")
            verifyTap(count: 0)
            XCTAssertEqual(requestLock.withLock { requestedPages }, [1, 0, 0])
            backButton.tap()
            waitForHeading("Page 1")
            verifyTap(count: 1)
            openSwitcher()
            verifyTabCount(1)
        }
    }

    func testSwitchBetweenLoadedTabs() throws {
        let selection = interval("SelectTabToDismissal")
        try prepare(tabs: [1, 2])
        verifyTap(count: 0)
        selectTab(index: 0)
        waitForHeading("Page 1")
        verifyTap(count: 0)
        var taps = [1, 1]
        var target = 1
        measure(metrics: [selection], options: options) {
            selectTab(index: target)
            waitForHeading("Page \(target + 1)")
            verifyTap(count: taps[target])
            taps[target] += 1
            target = 1 - target
        }
    }

    func testBackAndForward() throws {
        let back = interval("BackToPage", page: 1)
        let forward = interval("ForwardToPage", page: 0)
        try prepare(tabs: [1])
        verifyTap(count: 0)
        followLink()
        verifyTap(count: 0)
        var taps = 1
        measure(metrics: [back, forward], options: options) {
            backButton.tap()
            waitForHeading("Page 1")
            verifyTap(count: taps)
            forwardButton.tap()
            waitForHeading("Page 0")
            verifyTap(count: taps)
            taps += 1
        }
    }

    private func profile(tabs: [Int],
                         keyboardOnNewTab: Bool = true,
                         slideToDelete: Bool? = nil,
                         afterIdle: Bool = false,
                         daysSinceInstall: Int? = nil) throws -> [String] {
        var profile: [String: Any] = [
            "onboardingCompleted": true,
            "settings.keyboard.onNewTab": keyboardOnNewTab,
            "tabs": tabs.map { "\(baseURL)/page/\($0)" }
        ]
        if let daysSinceInstall {
            profile["debug.daysSinceInstall"] = daysSinceInstall
        }
        if let slideToDelete {
            profile["featureFlags.slideToDelete"] = slideToDelete
        }
        if afterIdle {
            profile["featureFlags.showNTPAfterIdleReturn"] = true
            profile["featureFlags.idleReturnNewTabPageAtLaunch"] = true
            profile["featureFlags.idleReturnNewTabPageOnForeground"] = true
        }
        let data = try JSONSerialization.data(withJSONObject: profile)
        return ["-launchProfile", try XCTUnwrap(String(data: data, encoding: .utf8))]
    }

    private func prepare(tabs: [Int]) throws {
        // Keep the day-one address bar picker and day-seven subscription prompt out of measured launches.
        app.launchArguments = try profile(tabs: tabs, daysSinceInstall: 0)
        app.launch()
        app.launchArguments = []
        if let selected = tabs.last {
            waitForHeading("Page \(selected)")
        } else {
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
        }
    }

    private func backgroundAndTerminate() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: timeout))
        app.terminate()
    }

    private func interval(_ name: String, page: Int? = nil) -> XCTOSSignpostMetric {
        if let page {
            app.launchEnvironment["DDG_PERFORMANCE_URL_\(name)"] = "\(baseURL)/page/\(page)"
        }
        let key = "DDG_PERFORMANCE_METRIC"
        let names = [app.launchEnvironment[key], name].compactMap { $0 }
        app.launchEnvironment[key] = names.joined(separator: ",")
        return XCTOSSignpostMetric(subsystem: "com.duckduckgo.instrumentation", category: "BrowserPerformance", name: name)
    }

    private func tapNewTab() {
        if isPad {
            window.buttons["Browser.TabsBar.Button.NewTab"].tap()
        } else {
            openSwitcher()
            window.buttons["TabSwitcher.Button.NewTab"].tap()
        }
    }

    private func openSwitcher() {
        window.buttons["Browser.Toolbar.Button.TabSwitcher"].tap()
        XCTAssertTrue(window.buttons["TabSwitcher.Button.Done"].waitForHittable(timeout: timeout))
    }

    private func verifyTabCount(_ count: Int) {
        let title = window.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ AND label MATCHES %@",
            ["TabSwitcher.Title", "TabSwitcher.PrivateTabCount"], "\\D*\(count)\\D*"
        )).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: timeout), "Expected \(count) saved tabs")
    }

    private func selectTab(index: Int, count: Int = 2, beforeTap: () -> Void = {}) {
        openSwitcher()
        let cells = window.collectionViews["TabSwitcher.Collection.Tabs"].cells
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "TabSwitcher.Tab."))
        XCTAssertEqual(cells.count, count)
        beforeTap()
        cells.element(boundBy: index).buttons["TabSwitcher.Tab.Open"].tap()
    }

    private func followLink() {
        app.webViews.links["Next page"].tap()
        waitForHeading("Page 0")
    }

    private func waitForHeading(_ heading: String) {
        XCTAssertTrue(app.webViews.staticTexts[heading].waitForExistence(timeout: timeout), "Missing \(heading)")
    }

    private func verifyTyping() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
        app.typeText("q")
        XCTAssertTrue(searchEntry.wait(for: \.value, equals: "q", timeout: timeout))
        app.typeText(XCUIKeyboardKey.delete.rawValue)
    }

    private func verifyTap(count: Int) {
        app.webViews.buttons["Taps \(count)"].tap()
        XCTAssertTrue(app.webViews.buttons["Taps \(count + 1)"].waitForExistence(timeout: timeout))
    }

    private func startServer() throws {
        server.listenAddressIPv4 = "127.0.0.1"
        server["/atb.js"] = { _ in
            .ok(.json(["version": "v1-1", "majorVersion": 1, "minorVersion": 1]))
        }
        server["/exti/"] = { _ in .accepted }
        server["/t/:pixelName"] = { _ in .accepted }
        let calibrate = ProcessInfo.processInfo.environment["DDG_PERFORMANCE_DELAY_PAGE"] == "1"
        server.GET["/page/:number"] = { [weak self] request in
            guard let number = request.params[":number"].flatMap(Int.init) else { return .badRequest(nil) }
            if let self {
                self.requestLock.withLock { self.requestedPages.append(number) }
            }
            if calibrate && number > 0 {
                Thread.sleep(forTimeInterval: 0.25)
            }
            return Self.page(heading: "Page \(number)", content: """
            \(Self.counter)
            <p><a href="/page/0">Next page</a></p>
            """)
        }
        server.GET["/ac/"] = { request in
            guard let query = request.queryParams.first(where: { $0.0 == "q" })?.1 else { return .badRequest(nil) }
            let phrases: [String]
            switch query {
            case "z": phrases = ["zebras"]
            case "q": phrases = ["quail", "quartz", "quilt", "quick lunch", "quince", "quiche"]
            case "mallards": phrases = ["mallards in flight", "mallards in winter"]
            default: phrases = []
            }
            return .ok(.json(phrases.map { ["phrase": $0] }))
        }
        server.GET["/"] = { request in
            guard let query = request.queryParams.first(where: { $0.0 == "q" })?.1,
                  ["mallards", "q", "zebras"].contains(query) else { return .badRequest(nil) }
            if calibrate {
                Thread.sleep(forTimeInterval: 0.25)
            }
            return Self.page(heading: "Results for \(query)", content: """
            <article data-testid="result"><h2>Mallard</h2>\(Self.counter)</article>
            """)
        }
        try server.start(0, forceIPv4: true, priority: .userInitiated)
        baseURL = "http://127.0.0.1:\(try server.port())"
    }

    private static let counter = #"<button onclick="this.textContent = 'Taps ' + ++taps">Taps 0</button>"#

    private static func page(heading: String, content: String) -> HttpResponse {
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width">
        <title>\(heading)</title><h1>\(heading)</h1>
        \(content)
        <script>let taps = 0</script>
        """
        let bytes = Array(html.utf8)
        return .raw(200, "OK", [
            "Cache-Control": "no-store",
            "Content-Type": "text/html; charset=utf-8",
            "Content-Length": String(bytes.count)
        ]) { try $0.write(bytes) }
    }
}

private extension XCUIElement {

    func waitForHittable(timeout: TimeInterval) -> Bool {
        wait(for: NSPredicate(format: "exists == true AND isHittable == true"), timeout: timeout)
    }
}
