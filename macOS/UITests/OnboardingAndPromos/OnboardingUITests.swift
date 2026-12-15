//
//  OnboardingUITests.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

final class OnboardingUITests: UITestCase {

    private var welcomeWindow: XCUIElement!

    override func setUpWithError() throws {
        try super.setUpWithError()

        try resetApplicationData()

        launchOnboarding()
    }

    private func launchOnboarding(searchOrChat: Bool = true) {
        app = XCUIApplication.setUp(
            environment: [
                "UITEST_MODE_ONBOARDING": "1"
            ],
            featureFlags: ["onboardingSearchOrChat": searchOrChat],
            // Pin the standard flow even if a previous launch enrolled the app in treatment.
            arguments: [
                "-localOverrideOnboardingFavoritesStepExperiment_cohort", "control",
                "-localOverrideOnboardingSegmentedExperiment_cohort", "control"
            ]
        )
        app.enforceSingleWindow()
        welcomeWindow = app.windows["Welcome"]
    }

    override func tearDownWithError() throws {
        try resetApplicationData()
        try super.tearDownWithError()
    }

    func testOnboardingToBrowsing() throws {
        // The flow without the search or AI chat step, which the remote config can still turn off.
        app.terminate()
        launchOnboarding(searchOrChat: false)

        goToAIChatStep()

        // Start Browsing
        let startBrowsingButton = welcomeWindow.webViews["Welcome"].buttons
            .matching(NSPredicate(format: "title ==[c] %@", "Start Browsing"))
            .firstMatch
        XCTAssertTrue(startBrowsingButton.waitForExistence(timeout: UITests.Timeouts.elementExistence))
        startBrowsingButton.click()

        // AfterOnboarding
        let ddgLogo = app.windows.webViews.groups.containing(.image, identifier: "DuckDuckGo Logo").element
        let tooltip = app.windows.webViews.groups.containing(.staticText, identifier: "Toggle between search and AI chat").element
        XCTAssertTrue(ddgLogo.waitForExistence(timeout: UITests.Timeouts.elementExistence) || tooltip.waitForExistence(timeout: UITests.Timeouts.elementExistence))
    }

    func testSearchOnlyToSearch() throws {
        goToAIChatStep()
        welcomeButton(titled: "Search Only").click()
        welcomeButton(titled: "Next").click()

        XCTAssertTrue(welcomeText(containing: "Now, try a private search!").waitForExistence(timeout: UITests.Timeouts.elementExistence))
        welcomeButton(titled: "in spanish").click()

        assertAddressBar(contains: "duckduckgo.com")
    }

    func testSearchAndDuckAIToSearch() throws {
        goToAIChatStep()
        welcomeButton(titled: "Next").click()

        // Search is selected by default.
        XCTAssertTrue(welcomeText(containing: "Ready to get started?").waitForExistence(timeout: UITests.Timeouts.elementExistence))
        welcomeButton(titled: "in spanish").click()

        assertAddressBar(contains: "duckduckgo.com")
    }

    func testSearchAndDuckAIToDuckAI() throws {
        goToAIChatStep()
        welcomeButton(titled: "Next").click()

        XCTAssertTrue(welcomeText(containing: "Ready to get started?").waitForExistence(timeout: UITests.Timeouts.elementExistence))
        // The mode toggle is a tab, not a button.
        let askAITab = welcomeWindow.webViews["Welcome"].descendants(matching: .any)
            .matching(NSPredicate(format: "title ==[c] %@ OR label ==[c] %@", "Ask AI", "Ask AI"))
            .firstMatch
        XCTAssertTrue(askAITab.waitForExistence(timeout: UITests.Timeouts.elementExistence), "No \"Ask AI\" toggle")
        askAITab.click()
        welcomeButton(titled: "Plan a perfect day in London").click()

        // Contextual onboarding is off in this test mode, so the Duck.ai path's lock and dialogs aren't checked here.
        assertAddressBar(contains: "Duck.ai")
    }

    private func welcomeButton(titled title: String) -> XCUIElement {
        let button = welcomeWindow.webViews["Welcome"].buttons
            .matching(NSPredicate(format: "title CONTAINS[c] %@", title))
            .firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: UITests.Timeouts.elementExistence), "No \"\(title)\" button")
        return button
    }

    private func welcomeText(containing text: String) -> XCUIElement {
        welcomeWindow.webViews["Welcome"].staticTexts
            .matching(.keyPath(\.value, contains: text))
            .firstMatch
    }

    private func assertAddressBar(contains text: String, file: StaticString = #filePath, line: UInt = #line) {
        let addressBar = app.windows.firstMatch.staticTexts[XCUIApplication.AccessibilityIdentifiers.addressBarPassiveTextField]
        let predicate = NSPredicate(format: "value CONTAINS[c] %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: addressBar)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: UITests.Timeouts.navigation), .completed,
                       "Address bar shows \"\(addressBar.value as? String ?? "")\"", file: file, line: line)
    }

    /// Goes through the welcome steps up to the AI Chat step.
    private func goToAIChatStep() {
        // Options button initially disabled on welcome
        let optionsButton = welcomeWindow.buttons["NavigationBarViewController.optionsButton"]
        XCTAssertTrue(optionsButton.waitForExistence(timeout: UITests.Timeouts.elementExistence))
        XCTAssertFalse(optionsButton.isEnabled)

        // Get Started
        XCTAssertTrue(welcomeWindow.webViews["Welcome"].staticTexts["Hi there."].waitForExistence(timeout: UITests.Timeouts.elementExistence))

        // The onboarding buttons have no aria-label/identifier, so WebKit exposes their text via `title` rather than `label`.
        let getStartedButton = welcomeWindow.webViews["Welcome"].buttons
            .matching(NSPredicate(format: "title ==[c] %@", "Let’s get started!"))
            .firstMatch
        XCTAssertTrue(getStartedButton.waitForExistence(timeout: UITests.Timeouts.elementExistence))
        // Use coordinate tap to avoid overlay/hittability quirks
        let centerCoordinate = getStartedButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        centerCoordinate.click()

        // Protections activated
        let protectionsHeading = "Protections activated!"
        XCTAssertTrue(welcomeWindow.webViews["Welcome"].staticTexts[protectionsHeading].waitForExistence(timeout: UITests.Timeouts.elementExistence))

        // Skip making DuckDuckGo the default browser
        click("Skip", leaving: protectionsHeading, step: "Protections activated")

        // Let’s get you set up
        let setUpHeading = "Let’s get you set up!"
        XCTAssertTrue(welcomeWindow.webViews["Welcome"].staticTexts[setUpHeading].waitForExistence(timeout: UITests.Timeouts.elementExistence))

        // Skip the dock and import rows
        for index in 1...2 {
            clickSkip(index, on: "Set up")
        }
        click("Next", leaving: setUpHeading, step: "Set up")

        // Customize Experience
        let customizeHeading = "Let’s customize a few things…"
        XCTAssertTrue(welcomeWindow.webViews["Welcome"].staticTexts[customizeHeading].waitForExistence(timeout: UITests.Timeouts.elementExistence))

        // Skip the bookmarks, session restore, and home shortcut rows
        for index in 1...3 {
            clickSkip(index, on: "Customize")
        }
        click("Next", leaving: customizeHeading, step: "Customize")

        // AI Chat
        let aiChatHeading = welcomeWindow.webViews["Welcome"].staticTexts["Want easy access to private AI Chat?"]
        if !aiChatHeading.waitForExistence(timeout: UITests.Timeouts.elementExistence) {
            XCTFail("AI Chat step didn't appear. \(welcomePageState(named: "AI Chat step missing"))")
        }
    }

    /// Skips the current settings row and waits for the page to react: the row's Skip button fades out and the next
    /// row's appears below it, or the number of Skip buttons changes. A click that the page ignores fails here,
    /// naming the step and row.
    private func clickSkip(_ index: Int, on step: String, file: StaticString = #filePath, line: UInt = #line) {
        let skipButtons = welcomeWindow.webViews["Welcome"].buttons.matching(NSPredicate(format: "title ==[c] %@", "Skip"))
        let skipButton = skipButtons.firstMatch
        guard waitUntilClickable(skipButton) else {
            XCTFail("\(step) step: Skip \(index) isn't clickable. \(welcomePageState(named: "\(step) Skip \(index) not clickable"))",
                    file: file, line: line)
            return
        }

        let countBefore = skipButtons.count
        let frameBefore = skipButton.frame
        skipButton.click()

        let pageReacted = NSPredicate { _, _ in
            guard skipButtons.count == countBefore, let snapshot = try? skipButton.snapshot() else { return true }
            return snapshot.frame != frameBefore
        }
        if !skipButton.wait(for: pageReacted, timeout: UITests.Timeouts.elementExistence) {
            XCTFail("\(step) step: Skip \(index) had no effect. \(welcomePageState(named: "\(step) Skip \(index) no effect"))",
                    file: file, line: line)
        }
    }

    /// Clicks the button that ends a step and waits for the step's heading to go away, so a stuck step fails here
    /// rather than as a missing next step.
    private func click(_ title: String, leaving heading: String, step: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = welcomeWindow.webViews["Welcome"].buttons
            .matching(NSPredicate(format: "title ==[c] %@", title))
            .firstMatch
        guard waitUntilClickable(button) else {
            XCTFail("\(step) step: \(title) isn't clickable. \(welcomePageState(named: "\(step) \(title) not clickable"))", file: file, line: line)
            return
        }
        button.click()

        if !welcomeWindow.webViews["Welcome"].staticTexts[heading].waitForNonExistence(timeout: UITests.Timeouts.elementExistence) {
            XCTFail("\(step) step still visible after \(title). \(welcomePageState(named: "\(step) step still visible"))", file: file, line: line)
        }
    }

    /// The page disables every button on a step while a row's update is in flight, and ignores clicks then.
    private func waitUntilClickable(_ element: XCUIElement) -> Bool {
        element.waitForExistence(timeout: UITests.Timeouts.elementExistence)
            && element.wait(for: \.isEnabled, equals: true, timeout: UITests.Timeouts.elementExistence)
            && element.wait(for: \.isHittable, equals: true, timeout: UITests.Timeouts.elementExistence)
    }

    /// Attaches the app's accessibility hierarchy to the test result and returns the welcome page's visible texts,
    /// so a failure message shows which step was on screen.
    private func welcomePageState(named name: String) -> String {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let texts = welcomeWindow.webViews["Welcome"].staticTexts.allElementsBoundByIndex
            .compactMap { $0.value as? String }
            .filter { !$0.isEmpty }
        return "Welcome page shows: \(texts.joined(separator: " | "))"
    }

    func testDuckAIIsUnavailableDuringOnboarding() throws {
        let button = app.windows.buttons[XCUIApplication.AccessibilityIdentifiers.aiChatButton]

        XCTAssertFalse(button.exists, "AIChat Button should NOT be visible during onboarding")
    }

    func testPassiveAddressBarShowsWelcomeMessage() throws {
        let passiveTextField = app.staticTexts[XCUIApplication.AccessibilityIdentifiers.addressBarPassiveTextField]

        XCTAssertTrue(passiveTextField.waitForExistence(timeout: UITests.Timeouts.elementExistence), "(Passive) AddressBar TextField should be visible")
        XCTAssertEqual(passiveTextField.value as? String, "Welcome")
    }

    func resetApplicationData() throws {
        let bundleID = try XCTUnwrap(XCUIApplication().bundleID)
        let commands = [
            "/usr/bin/defaults delete \(bundleID)",
            "/bin/rm -rf ~/Library/Containers/\(bundleID)/Data/* || true",
            "/usr/bin/defaults write \(bundleID) moveToApplicationsFolderAlertSuppress 1"
        ]

        for command in commands {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", command]

            try process.run()
            process.waitUntilExit()

            if process.terminationStatus != 0 {
                throw NSError(domain: "ProcessErrorDomain", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Command failed: \(command)"])
            }
        }
    }
}
