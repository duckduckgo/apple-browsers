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
    private var baseURL = ""
    private let timeout: TimeInterval = 15

    private var window: XCUIElement {
        app.windows["Browser.Window.Main"]
    }

    private var searchEntry: XCUIElement {
        window.descendants(matching: .any)["searchEntry"]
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
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "These scenarios use the iPhone layout.")
#if !targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DDG_PERFORMANCE_ALLOW_TAB_RESET"] == "1",
                          "Setup replaces all Alpha tabs. Set DDG_PERFORMANCE_ALLOW_TAB_RESET=1 only on a dedicated test iPhone.")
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
        app.launchEnvironment = ["BASE_URL": baseURL, "PIXEL_BASE_URL": baseURL, "UITESTING": "true"]

        // A long idle period can open an extra new tab over the selected page. Establish a recent return first.
        try prepare(tabs: [])
        backgroundAndTerminate()
    }

    func testLaunchToSearchFocus() {
        let focus = interval("LaunchToSearchFocus")
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), focus], options: options) {
            app.launch()
            verifyTyping()
            app.terminate()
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
            XCTAssertTrue(window.buttons["Browser.Toolbar.Button.Back"].isEnabled)
            openSwitcher()
            let title = window.descendants(matching: .any).matching(NSPredicate(
                format: "identifier IN %@ AND label MATCHES %@",
                ["TabSwitcher.Title", "TabSwitcher.PrivateTabCount"], "\\D*\(tabCount)\\D*"
            )).firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: timeout), "Expected \(tabCount) saved tabs")
            window.buttons["TabSwitcher.Button.Done"].tap()
            backgroundAndTerminate()
        }
    }

    func testResumeToAppReady() throws {
        let resume = interval("ResumeToAppReady")
        try prepare(tabs: [0])
        verifyTap(count: 0)
        var taps = 1
        measure(metrics: [resume], options: options) {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: timeout))
            app.activate()
            // The counter lives only in the document. A relaunch or reload would lose it.
            verifyTap(count: taps)
            taps += 1
        }
    }

    func testSubmitToCoverRemoved() throws {
        try measureSubmission(text: "\(baseURL)/page/1", heading: "Page 1")
    }

    func testSearchResults() throws {
        try measureSubmission(text: "mallards", heading: "Results for mallards")
    }

    private func measureSubmission(text: String, heading: String) throws {
        let navigation = interval("SubmitToCoverRemoved")
        // Give every sample the same starting tab and a fresh WebKit session.
        app.launchArguments = try profile(tabs: [])
        let options = self.options
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [navigation], options: options) {
            app.launch()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: timeout))
            startMeasuring()
            searchEntry.enterText(text, pressReturn: true)
            waitForHeading(heading)
            verifyTap(count: 0)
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
            openSwitcher()
            startMeasuring()
            window.buttons["TabSwitcher.Button.NewTab"].tap()
            verifyTyping()
            let dismiss = ["Browser.OmniBar.Button.Dismiss", "UnifiedToggleInput.Button.Dismiss", "FocusedInput.TopBar.Button.Back"]
            window.buttons.matching(NSPredicate(format: "identifier IN %@", dismiss)).firstMatch.tap()
            selectTab(index: 0)
            waitForHeading("Page 1")
            verifyTap(count: 1)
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
            window.buttons["Browser.Toolbar.Button.Back"].tap()
            waitForHeading("Page 1")
            verifyTap(count: taps)
            window.buttons["Browser.Toolbar.Button.Forward"].tap()
            waitForHeading("Page 0")
            verifyTap(count: taps)
            taps += 1
        }
    }

    private func profile(tabs: [Int]) throws -> [String] {
        let profile: [String: Any] = [
            "onboardingCompleted": true,
            "settings.keyboard.onNewTab": true,
            "tabs": tabs.map { "\(baseURL)/page/\($0)" }
        ]
        let data = try JSONSerialization.data(withJSONObject: profile)
        return ["-launchProfile", try XCTUnwrap(String(data: data, encoding: .utf8))]
    }

    private func prepare(tabs: [Int]) throws {
        app.launchArguments = try profile(tabs: tabs)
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

    private func openSwitcher() {
        window.buttons["Browser.Toolbar.Button.TabSwitcher"].tap()
        XCTAssertTrue(window.buttons["TabSwitcher.Button.Done"].waitForHittable(timeout: timeout))
    }

    private func selectTab(index: Int) {
        openSwitcher()
        let cells = window.collectionViews["TabSwitcher.Collection.Tabs"].cells
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "TabSwitcher.Tab."))
        XCTAssertEqual(cells.count, 2)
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
        server.GET["/page/:number"] = { request in
            guard let number = request.params[":number"].flatMap(Int.init) else { return .badRequest(nil) }
            if calibrate && number > 0 {
                Thread.sleep(forTimeInterval: 0.25)
            }
            return Self.page(heading: "Page \(number)", content: """
            \(Self.counter)
            <p><a href="/page/0">Next page</a></p>
            """)
        }
        server.GET["/"] = { request in
            guard request.queryParams.contains(where: { $0.0 == "q" && $0.1 == "mallards" }) else { return .badRequest(nil) }
            if calibrate {
                Thread.sleep(forTimeInterval: 0.25)
            }
            return Self.page(heading: "Results for mallards", content: """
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
