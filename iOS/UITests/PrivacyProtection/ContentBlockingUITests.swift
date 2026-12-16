//
//  ContentBlockingUITests.swift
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

final class ContentBlockingUITests: UITestCase {

    private let fixtureDomain = "privacy-test-pages.site"
    private let fixtureHeading = "1 major tracker loaded via script src"
    private var fixtureURL: String { "https://\(fixtureDomain)/tracker-reporting/1major-via-script.html" }
    private let automationPort = Int.random(in: 49_152...65_535)
    private let automationToken = UUID().uuidString

    override var launchesAppInSetUp: Bool { false }

    override func setUpWithError() throws {
        try super.setUpWithError()
        app.launchArguments += ["-automationPort", String(automationPort)]
        app.launchEnvironment["AUTOMATION_TOKEN"] = automationToken
        app.launch()
    }

    override var additionalLaunchProfile: [String: Any] {
        [
            "debug.disableAnimations": true,
            "debug.trackingProtection.protectedDomains": [fixtureDomain],
            "privacyConfig.features": ["toggleReports": "enabled", "contentBlocking": "enabled"]
        ]
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        app.launchArguments.removeAll { $0 == "-automationPort" || $0 == String(automationPort) }
        app.launchEnvironment.removeValue(forKey: "AUTOMATION_TOKEN")
        // The launch profile removes the fixture's persisted exception after the final dashboard assertion.
        relaunchAppPreservingState()
        app.terminate()
    }

    private var dashboard: XCUIElement {
        app.webViews["PrivacyDashboard.WebView"]
    }

    @MainActor
    func testPrivacyDashboardAndBrowsingMenuToggleSiteProtection() async throws {
        XCTContext.runActivity(named: "Inspect the blocked tracker and disable protections in the dashboard") { _ in
            dismissLaunchPromptAndKeyboard()
            app.openURL(fixtureURL, expecting: fixtureHeading)
            openDashboard()
            assertDashboard(isProtected: true)

            tapDashboardControl(dashboard.buttons["View Tracker Companies"], assertingLabel: "View Tracker Companies")
            assertVisibleInDashboard(dashboard.staticTexts["doubleclick.net"])
            tapDashboardControl(dashboard.buttons["Back"], assertingLabel: "Back")
            tapDashboardControl(dashboard.switches["Disable Protections"], assertingLabel: "Disable Protections")

            assertVisibleInDashboard(dashboard.staticTexts["Site not working? Let us know."])
            tapDashboardControl(dashboard.buttons["Don't Send"], assertingLabel: "Don't Send")
            XCTAssertTrue(dashboard.waitForNonExistence(timeout: UITestTimeouts.navigation))
            let disabledMessage = app.descendants(matching: .any).matching(identifier: "Browser.ActionMessage")
                .containing(.staticText, identifier: "Privacy Protection disabled for \(fixtureDomain)").firstMatch
            XCTAssertTrue(disabledMessage.waitForExistence(timeout: UITestTimeouts.elementExistence),
                          "Expected confirmation that protections were disabled.")
        }

        try await assertVisibleFixtureBody()

        XCTContext.runActivity(named: "Confirm dashboard protections are disabled") { _ in
            openDashboard()
            assertDashboard(isProtected: false)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Enable protections from the browsing menu and let Undo expire") { _ in
            toggleFromBrowsingMenu(enabling: true)
            openDashboard()
            assertDashboard(isProtected: true)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Disable protections from the browsing menu and let Undo expire") { _ in
            toggleFromBrowsingMenu(enabling: false)
            openDashboard()
            assertDashboard(isProtected: false)
            closeDashboard()
        }

        XCTContext.runActivity(named: "Undo enabling protections from the browsing menu") { _ in
            toggleFromBrowsingMenu(enabling: true, undo: true)
            openDashboard()
            assertDashboard(isProtected: false)
        }
    }

    private func assertVisibleFixtureBody(file: StaticString = #filePath, line: UInt = #line) async throws {
        struct Observation: Decodable {
            let message: String
        }

        // WebKit can render the page while exposing only the document title to accessibility.
        let script = """
        if (location.href !== expectedURL || document.visibilityState !== 'visible') return false;
        return Array.from(document.querySelectorAll('body *')).some(element => {
            if (element.children.length || element.innerText?.trim() !== expectedHeading) return false;
            for (let ancestor = element; ancestor; ancestor = ancestor.parentElement) {
                const style = getComputedStyle(ancestor);
                if (style.display === 'none' || style.visibility !== 'visible' || Number(style.opacity) === 0) return false;
            }
            const { left, top, right, bottom, width, height } = element.getBoundingClientRect();
            return width > 0 && height > 0 && top < innerHeight && left < innerWidth && right > 0 && bottom > 0;
        });
        """
        let arguments = try JSONEncoder().encode(["expectedURL": fixtureURL, "expectedHeading": fixtureHeading])
        let encodedArguments = try XCTUnwrap(String(bytes: arguments, encoding: .utf8), file: file, line: line)
        var components = URLComponents(string: "http://[::1]:\(automationPort)/executeWhileLoading")
        components?.queryItems = [
            URLQueryItem(name: "script", value: script),
            URLQueryItem(name: "args", value: encodedArguments)
        ]
        let url = try XCTUnwrap(components?.url, file: file, line: line)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(automationToken)", forHTTPHeaderField: "Authorization")

        let deadline = ProcessInfo.processInfo.systemUptime + UITestTimeouts.navigation
        var lastObservation = "No response"
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            request.timeoutInterval = min(5, remaining)
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let observation = try JSONDecoder().decode(Observation.self, from: data)
                if (response as? HTTPURLResponse)?.statusCode == 200, observation.message == "true" { return }
                lastObservation = observation.message
            } catch {
                lastObservation = error.localizedDescription
            }
            let retryDelay = min(0.25, deadline - ProcessInfo.processInfo.systemUptime)
            guard retryDelay > 0 else { break }
            try await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000))
        }
        XCTFail("Expected visible fixture body '\(fixtureHeading)' at \(fixtureURL). Last observation: \(lastObservation)", file: file, line: line)
    }

    private func dismissLaunchPromptAndKeyboard() {
        let editingOrDictation = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ OR label == %@",
            ["Browser.OmniBar.Button.Dismiss", "UnifiedToggleInput.Button.Dismiss"],
            "Enable Dictation?"))
        _ = editingOrDictation.firstMatch.waitForExistence(timeout: UITestTimeouts.elementExistence)
        let dictation = app.alerts["Enable Dictation?"]
        if dictation.exists {
            dictation.buttons["Not Now"].tap()
            app.dismissLaunchKeyboard()
        } else {
            app.dismissAddressBarEditing()
        }
    }

    private func openDashboard(file: StaticString = #filePath, line: UInt = #line) {
        app.browserWindow.buttons
            .matching(NSPredicate(format: "identifier IN %@", ["PrivacyIcon", "privacy-icon-shield.button"]))
            .firstMatch.tapWhenHittable(in: app, file: file, line: line)
    }

    private func closeDashboard(file: StaticString = #filePath, line: UInt = #line) {
        dashboard.buttons["Done"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(dashboard.waitForNonExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
    }

    private func tapDashboardControl(_ control: XCUIElement, assertingLabel label: String, file: StaticString = #filePath, line: UInt = #line) {
        assertVisibleInDashboard(control, file: file, line: line)
        XCTAssertEqual(control.label, label, file: file, line: line)
        control.tapWhenHittable(in: app, file: file, line: line)
    }

    private func assertDashboard(isProtected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectedStatus = isProtected ? "Protections are ON for this site" : "Protections are OFF for this site"
        let status = dashboard.textFields.matching(NSPredicate(format: "value == %@", expectedStatus)).firstMatch
        assertVisibleInDashboard(status, file: file, line: line)

        let trackerMessage = dashboard.staticTexts["We blocked Google Ads (Google) from loading tracking requests on this page."]
        if isProtected {
            assertVisibleInDashboard(trackerMessage, file: file, line: line)
        } else {
            XCTAssertTrue(trackerMessage.waitForNonExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        }
    }

    private func assertVisibleInDashboard(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: UITestTimeouts.navigation), "Expected \(element).",
                      file: file, line: line)
        let visibleArea = element.frame.intersection(dashboard.frame)
        XCTAssertGreaterThan(visibleArea.width * visibleArea.height, 0, "Expected \(element) to be visible.",
                             file: file, line: line)
    }

    private func toggleFromBrowsingMenu(enabling: Bool, undo: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let menuItemLabel = enabling ? "Enable Privacy Protection" : "Disable Privacy Protection"
        let item = menu.descendants(matching: .any)["Browser.Menu.PrivacyProtection.Toggle"]

        app.dismissAddressBarEditing(file: file, line: line)
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(menu.waitForExistence(timeout: UITestTimeouts.elementExistence), file: file, line: line)
        // Scroll before querying the offscreen row, which the menu may not have exposed to XCTest yet.
        menu.swipeUp(velocity: .slow)
        menu.swipeUpToReveal(item, file: file, line: line)
        XCTAssertEqual(item.label, menuItemLabel, file: file, line: line)
        item.tap()

        let status = enabling ? "enabled" : "disabled"
        let message = app.descendants(matching: .any).matching(identifier: "Browser.ActionMessage")
            .containing(.staticText, identifier: "Privacy Protection \(status) for \(fixtureDomain)").firstMatch
        let undoButton = message.buttons["Browser.Menu.PrivacyProtection.Undo"]
        // Observing Undo on this banner also verifies that the expected confirmation appeared.
        XCTAssertTrue(undoButton.waitForExistence(timeout: UITestTimeouts.elementExistence),
                      "Expected Undo on the \(status) protection confirmation.", file: file, line: line)
        if undo {
            undoButton.tap()
        } else {
            XCTAssertEqual(undoButton.label, "Undo", file: file, line: line)
        }
        XCTAssertTrue(app.descendants(matching: .any)["Browser.ActionMessage"].waitForNonExistence(timeout: 8),
                      "Undo confirmation did not disappear.", file: file, line: line)
    }
}
